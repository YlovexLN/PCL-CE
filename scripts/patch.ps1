$ErrorActionPreference = 'Stop'
$root = if ($args.Length -ge 1) { $args[0] } else { (Get-Location).Path }

function Patch-File([string]$relative, [scriptblock]$mutate) {
    $path = Join-Path $root $relative
    $bytes = [IO.File]::ReadAllBytes($path)
    $hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
    $text = [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8)
    $newText = & $mutate $text
    if ($newText -eq $text) { throw "no change applied: $relative" }
    $enc = New-Object Text.UTF8Encoding($hasBom)
    [IO.File]::WriteAllText($path, $newText, $enc)
    Write-Host "patched: $relative"
}

# 1) 关闭地区限制
Patch-File 'PCL.Core/App/Region/RegionPolicy.cs' {
    param($t)
    $old = 'public bool IsRestricted => Classification is RegionClassification.Mainland or RegionClassification.Unknown;'
    if (-not $t.Contains($old)) { throw 'region policy target not found' }
    $t.Replace($old, 'public bool IsRestricted => false;')
}

# 2) 默认主页：预设模式 + 新预设 16
Patch-File 'PCL.Core/App/Config.cs' {
    param($t)
    $oldType = '[ConfigItem<int>("UiCustomType", 0, ConfigSource.Local)]'
    $oldPreset = '[ConfigItem<int>("UiCustomPreset", 0, ConfigSource.Local)]'
    if (-not $t.Contains($oldType)) { throw 'UiCustomType target not found' }
    if (-not $t.Contains($oldPreset)) { throw 'UiCustomPreset target not found' }
    $t.Replace($oldType, '[ConfigItem<int>("UiCustomType", 3, ConfigSource.Local)]').Replace($oldPreset, '[ConfigItem<int>("UiCustomPreset", 16, ConfigSource.Local)]')
}

# 3) 预设下拉新增一项
Patch-File 'Plain Craft Launcher 2/Pages/PageSetup/PageSetupUI.xaml' {
    param($t)
    $anchor = '                            <local:MyComboBoxItem Content="{DynamicResource Setup.Ui.Homepage.Preset.McOfficialFeed}"/>'
    if (-not $t.Contains($anchor)) { throw 'combo anchor not found' }
    $t.Replace($anchor, $anchor + "`r`n" + '                            <local:MyComboBoxItem Content="防骗提醒" />')
}

# 4) 新预设 16 的分支与卡片内容
Patch-File 'Plain Craft Launcher 2/Pages/PageLaunch/PageLaunchRight.xaml.cs' {
    param($t)
    $card = @'
                case 16:
                    LogWrapper.Info("[Page] 主页预设：防骗提醒");
                    content = @"<local:MyCard Title=""防骗提醒"" Margin=""0,0,0,15"" CanSwap=""False"">
    <StackPanel Margin=""25,40,23,11"">
        <TextBlock TextWrapping=""Wrap"" LineHeight=""17"" FontWeight=""Bold"" Text=""本工具完全免费。任何人以购买、付费或赞助为名向你收费，都是骗子，请勿上当受骗。"" />
    </StackPanel>
</local:MyCard>

<local:MyCard Title=""使用说明"" Margin=""0,0,0,15"" CanSwap=""True"">
    <StackPanel Margin=""25,40,23,11"">
        <TextBlock TextWrapping=""Wrap"" LineHeight=""17"" Text=""这是一个已经解除下载限制的 PCL 启动器，下载游戏、导入整合包都能正常用。详细说明见压缩包里的 使用与声明.txt。"" />
    </StackPanel>
</local:MyCard>";
                    break;

'@
    $pattern = '(?s)return;\s*\}\s*\}\s*ModBase\.RunInUi\(\(\) => LoadContent\(content\)\);'
    $newText = [regex]::Replace($t, $pattern, { param($m) "return;`r`n`r`n" + $card + "            }`r`n        }`r`n`r`n        ModBase.RunInUi(() => LoadContent(content));" })
    if ($newText -eq $t) { throw 'switch tail not found' }
    $newText
}

Write-Host 'PCL-CE patch done'