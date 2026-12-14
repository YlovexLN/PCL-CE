// 从官方 PCL-CE 单文件发版或已编译的 PCL.Core.dll 中提取构建期密钥。
// 用法: node extract-keys.mjs <file.exe|PCL.Core.dll>
import fs from "node:fs";
import zlib from "node:zlib";

const file = process.argv[2];
if (!file) {
  console.error("usage: node extract-keys.mjs <file.exe|PCL.Core.dll>");
  process.exit(2);
}

const buf = fs.readFileSync(file);
const n = buf.length;

function read7(pos) {
  let v = 0, shift = 0;
  for (;;) {
    const b = buf[pos++];
    v |= (b & 0x7f) << shift;
    if ((b & 0x80) === 0) return { v, pos };
    shift += 7;
    if (shift > 21) throw new Error("bad 7-bit int");
  }
}

function parseEntries(start, count) {
  let pos = start;
  const entries = [];
  try {
    for (let i = 0; i < count; i++) {
      if (pos + 25 > n) return null;
      const off = Number(buf.readBigInt64LE(pos)); pos += 8;
      const size = Number(buf.readBigInt64LE(pos)); pos += 8;
      const csize = Number(buf.readBigInt64LE(pos)); pos += 8;
      const type = buf[pos++];
      const p = read7(pos); pos = p.pos;
      const plen = p.v;
      if (plen <= 0 || plen > 300 || pos + plen > n) return null;
      const path = buf.subarray(pos, pos + plen).toString("utf8"); pos += plen;
      if (!/^[\x20-\x7e]+$/.test(path)) return null;
      if (off < 0 || off > n || size < 0 || size > n) return null;
      entries.push({ off, size, csize, type, path });
    }
  } catch { return null; }
  return pos === n ? { entries } : null;
}

function findManifest() {
  const scanStart = Math.max(0, n - 400_000);
  for (let h = scanStart; h + 16 < n; h++) {
    try {
      const major = buf.readUInt32LE(h);
      const minor = buf.readUInt32LE(h + 4);
      const count = buf.readInt32LE(h + 8);
      if (major < 5 || major > 9 || minor !== 0 || count <= 0 || count > 5000) continue;
      let pos = h + 12;
      const id = read7(pos); pos = id.pos;
      if (id.v <= 0 || id.v > 64 || pos + id.v > n) continue;
      const idStr = buf.subarray(pos, pos + id.v).toString("utf8");
      if (!/^[\x20-\x7e]+$/.test(idStr)) continue;
      pos += id.v;
      for (let p = pos; p <= pos + 256 && p + 16 < n; p++) {
        const r = parseEntries(p, count);
        if (r) return r;
      }
    } catch {}
  }
  return null;
}

let core = null;
let data;
const manifest = findManifest();
if (manifest) {
  core = manifest.entries.find(e => e.path === "PCL.Core.dll");
  if (!core) {
    console.error("FAIL: PCL.Core.dll not found in bundle");
    process.exit(3);
  }
  const raw = buf.subarray(core.off, core.off + (core.csize > 0 ? core.csize : core.size));
  data = core.csize > 0 ? zlib.inflateRawSync(raw) : raw;
} else {
  data = buf;
  core = { off: 0, size: n, csize: 0, path: file };
}

function findUtf16(text) {
  return data.indexOf(Buffer.from(text, "utf16le"));
}

// 在 UTF-16 字节流中按字节定位，避免整体解码时的奇数偏移问题。
function grab(key, pattern, window = 1200) {
  const kp = Buffer.from(key, "utf16le");
  const at = data.indexOf(kp);
  if (at < 0) return null;
  const tail = data.subarray(at + kp.length, Math.min(data.length, at + kp.length + window));
  const m = tail.toString("utf16le").match(pattern);
  return m ? m[0] : null;
}

console.error("core: size=" + data.length + " csize=" + (core.csize || 0) + " hasKey=" + (findUtf16("MS_CLIENT_ID") >= 0));

const clientId = grab("MS_CLIENT_ID", /[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i);
const cfKey = grab("CURSEFORGE_API_KEY", /\$2[aby]\$\d{2}\$[A-Za-z0-9./]{40,}/);

if (!clientId || !cfKey) {
  console.error("FAIL: secrets not found (clientId=" + !!clientId + ", cfKey=" + !!cfKey + ")");
  process.exit(4);
}

const out = [
  "PCL_MS_CLIENT_ID=" + clientId,
  "PCL_CURSEFORGE_API_KEY=" + cfKey,
].join("\n") + "\n";
process.stdout.write(out);
if (process.env.GITHUB_ENV) fs.appendFileSync(process.env.GITHUB_ENV, out);
console.error("OK: extracted MS client id and CurseForge key");
