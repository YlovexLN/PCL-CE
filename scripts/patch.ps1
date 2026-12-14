$ErrorActionPreference = 'Stop'
$root = if ($args.Length -ge 1) { $args[0] } else { (Get-Location).Path }

function Get-Text([string]$rel) {
    $p = Join-Path $root $rel
    return @{ Path = $p; Text = [IO.File]::ReadAllText($p, [Text.Encoding]::UTF8) }
}
function Save-Text([string]$rel, [string]$text) {
    $p = Join-Path $root $rel
    $bytes = [IO.File]::ReadAllBytes($p)
    $hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
    $enc = New-Object Text.UTF8Encoding($hasBom)
    [IO.File]::WriteAllText($p, $text, $enc)
    Write-Host "patched: $rel"
}
function Replace-Exact([string]$rel, [string]$old, [string]$new) {
    $f = Get-Text $rel
    if (-not $f.Text.Contains($old)) { throw "target not found: $rel" }
    Save-Text $rel ($f.Text.Replace($old, $new))
}

# 1) 关闭地区限制
Replace-Exact 'PCL.Core/App/Region/RegionPolicy.cs' 'public bool IsRestricted => Classification == RegionClassification.Mainland;' 'public bool IsRestricted => false;'

# 2) 默认主页：预设模式 + 新预设 16
Replace-Exact 'PCL.Core/App/Config.cs' '[ConfigItem<int>("UiCustomType", 0, ConfigSource.Local)]' '[ConfigItem<int>("UiCustomType", 3, ConfigSource.Local)]'
Replace-Exact 'PCL.Core/App/Config.cs' '[ConfigItem<int>("UiCustomPreset", 0, ConfigSource.Local)]' '[ConfigItem<int>("UiCustomPreset", 16, ConfigSource.Local)]'

# 3) 预设表：新增 Notice 类型与 16 号预设
Replace-Exact 'PCL.Launcher/Views/Pages/Homepage/HomepagePresetTable.cs' "    NewsFeed`r`n}" "    NewsFeed,`r`n`r`n    Notice`r`n}"
$p1 = '        new(15, "Setup.Ui.Homepage.Preset.McOfficialFeed", HomepageSourceKind.NewsFeed, null)'
$p2 = '    ];'
Replace-Exact 'PCL.Launcher/Views/Pages/Homepage/HomepagePresetTable.cs' ($p1 + "`r`n" + $p2) ($p1 + ",`r`n        new(16, `"Setup.Ui.Homepage.Preset.AntiScam`", HomepageSourceKind.Notice, null)`r`n" + $p2)

# 4) 解析：Notice 分支
$f = Get-Text 'PCL.Launcher/Views/Pages/Homepage/HomepageContent.cs'
$t = [regex]::Replace($f.Text, '(\r?\n)(\s*)_ => ResolvePresetRemote\(preset, onNetworkDownload, onBackgroundUpdated\)', "`$1`$2HomepageSourceKind.Notice => new HomepageContent`r`n`$2{`r`n`$2    Kind = HomepageSourceKind.Notice,`r`n`$2    TitleKey = preset.NameKey`r`n`$2},`r`n`$1`$2_ => ResolvePresetRemote(preset, onNetworkDownload, onBackgroundUpdated)")
if ($t -eq $f.Text) { throw 'content switch not patched' }
Save-Text 'PCL.Launcher/Views/Pages/Homepage/HomepageContent.cs' $t

# 5) 渲染：Notice case
Replace-Exact 'PCL.Launcher/Views/Pages/Launch/PageLaunchRight.axaml.cs' '            case HomepageSourceKind.NewsFeed:' "            case HomepageSourceKind.Notice:`r`n                _panCustom.Children.Clear();`r`n                _panCustom.Children.Add(HomepageCardRenderer.CreateNotice());`r`n                break;`r`n`r`n            case HomepageSourceKind.NewsFeed:"

# 6) 渲染器：新增卡片方法
$f = Get-Text 'PCL.Launcher/Views/Pages/Homepage/HomepageCardRenderer.cs'
$t = $f.Text
$idx = $t.LastIndexOf('}')
$methods = @'

    public static Control CreateNotice()
    {
        var panel = new StackPanel();
        panel.Children.Add(CreateNoticeCard("防骗提醒",
            "本工具完全免费。任何人以购买、付费或赞助为名向你收费，都是骗子，请勿上当受骗。", true));
        panel.Children.Add(CreateNoticeCard("使用说明",
            "这是一个已经解除下载限制的 PCL 启动器，下载游戏、导入整合包都能正常用。详细说明见压缩包里的 使用与声明.txt。", false));
        return panel;
    }

    private static MyCard CreateNoticeCard(string title, string text, bool bold)
    {
        var card = new MyCard
        {
            Title = title,
            Margin = new Thickness(0, 0, 0, 15)
        };
        var body = new TextBlock
        {
            Margin = new Thickness(25, 38, 23, 15),
            TextWrapping = TextWrapping.Wrap,
            Text = text
        };
        if (bold) body.FontWeight = FontWeight.Bold;
        card.Children.Add(body);
        return card;
    }
'@
if ($idx -lt 0) { throw 'renderer end not found' }
$t = $t.Substring(0, $idx) + $methods + "`r`n" + $t.Substring($idx)
Save-Text 'PCL.Launcher/Views/Pages/Homepage/HomepageCardRenderer.cs' $t

# 7) 设置页下拉新增一项
$xOld = '                            <ui:MyComboBoxItem Content="{loc:Loc Setup.Ui.Homepage.Preset.McOfficialFeed}" />'
$xNew = $xOld + "`r`n" + '                            <ui:MyComboBoxItem Content="{loc:Loc Setup.Ui.Homepage.Preset.AntiScam}" />'
Replace-Exact 'PCL.Launcher/Views/Pages/Setup/PageSetupUI.axaml' $xOld $xNew

# 8) 设置页索引上限 15 -> 16
Replace-Exact 'PCL.Launcher/ViewModels/Setup/PageSetupUIViewModel.cs' "                Config.Preference.Homepage.SelectedPreset,`r`n                0,`r`n                15);" "                Config.Preference.Homepage.SelectedPreset,`r`n                0,`r`n                16);"

# 9) 本地化条目
$locs = @{
  'PCL.Localization/Languages/zh-CN.axaml' = @('你知道吗？', '防骗提醒')
  'PCL.Localization/Languages/zh-TW.axaml' = @('你知道嗎？', '防騙提醒')
  'PCL.Localization/Languages/en-US.axaml' = @('Trivia', 'Anti-Scam Notice')
  'PCL.Localization/Languages/en-GB.axaml' = @('Trivia', 'Anti-Scam Notice')
}
foreach ($rel in $locs.Keys) {
    $old = '    <sys:String x:Key="Setup.Ui.Homepage.Preset.Trivia">' + $locs[$rel][0] + '</sys:String>'
    $new = $old + "`r`n    <sys:String x:Key=`"Setup.Ui.Homepage.Preset.AntiScam`">" + $locs[$rel][1] + '</sys:String>'
    Replace-Exact $rel $old $new
}

# 10) 关闭遥测与哈希校验：去掉生命周期启动特性
Replace-Exact 'PCL.Core/App/Essentials/TelemetryService.cs' "    [LifecycleStart]`r`n    private static async Task _StartAsync()" "    // [LifecycleStart] 补丁：关闭遥测与哈希校验`r`n    private static async Task _StartAsync()"

# 11) 注入官方发版的密钥（构建时从环境变量读取，不写进仓库）
$msId = $env:PCL_MS_CLIENT_ID
$cfKey = $env:PCL_CURSEFORGE_API_KEY
if ([string]::IsNullOrWhiteSpace($msId) -or [string]::IsNullOrWhiteSpace($cfKey)) {
    throw 'missing PCL_MS_CLIENT_ID / PCL_CURSEFORGE_API_KEY'
}
$secretsTemplate = @'
// <auto-generated />
#nullable enable
namespace PCL.Core.Utils.OS;

public static partial class EnvironmentInterop
{
    private static readonly System.Collections.Generic.Dictionary<string, string?> SecretDictionary = new()
    {
        ["MS_CLIENT_ID"] = @"__MSID__",
        ["CURSEFORGE_API_KEY"] = @"__CFKEY__",
    };
}
'@
$secretsContent = $secretsTemplate.Replace('__MSID__', $msId).Replace('__CFKEY__', $cfKey)
$secretsPath = Join-Path $root 'PCL.Core/Utils/OS/EnvironmentInterop.Secrets.cs'
[IO.File]::WriteAllText($secretsPath, $secretsContent, (New-Object Text.UTF8Encoding($false)))
Write-Host 'patched: secrets injected'

# 12) 停用原来的密钥生成器（改由上面的文件提供）
$f = Get-Text 'PCL.Core.SourceGenerators/EnvironmentInteropGenerator.cs'
$t = $f.Text -replace '\[Generator\(LanguageNames\.CSharp\)\]', '// 补丁：密钥改由 EnvironmentInterop.Secrets.cs 提供'
if ($t -eq $f.Text) { throw 'generator attribute not found' }
Save-Text 'PCL.Core.SourceGenerators/EnvironmentInteropGenerator.cs' $t

Write-Host 'PCL-CE patch done'