# install.ps1 —— 把 dsh-plugin 装进 DSH desktop profile（路线 B）
#
# 做什么（全部可回滚，装之前先落快照）：
#   1. 复制本目录到 ~/.dsh/plugins/dsh-dispatch-team-guard（排除 *.bak*）
#   2. 在 ~/.dsh/profiles/desktop/package.json 里登记依赖 + bundles（改前备份）
#   3. 在 profiles/desktop/node_modules 建一个 junction 指向插件目录（不跑 pnpm，不动 lockfile）
#
# 不做什么：不重启宿主。**装完要重启 DSH 才生效**（插件在启动时加载）。
#
# 跑法：
#   pwsh -NoProfile -File .\dsh-plugin\install.ps1 -WhatIf   # 只看要改什么
#   pwsh -NoProfile -File .\dsh-plugin\install.ps1 -Apply    # 真装
#   pwsh -NoProfile -File .\dsh-plugin\install.ps1 -Uninstall # 撤回（删依赖、删 junction）
#
# 退出码：0 成功 / 2 前置不满足 / 3 需人接手

param(
    [switch]$Apply,
    [switch]$Uninstall,
    [switch]$WhatIf
)
$ErrorActionPreference = 'Stop'

$pluginName = 'dsh-dispatch-team-guard'
$here       = Split-Path -Parent $PSScriptRoot
$srcDir     = Join-Path $here 'dsh-plugin'
$dshHome    = Join-Path $env:USERPROFILE '.dsh'
$dstDir     = Join-Path $dshHome "plugins\$pluginName"
$profileDir = Join-Path $dshHome 'profiles\desktop'
$pkgFile    = Join-Path $profileDir 'package.json'
$nmDir      = Join-Path $profileDir 'node_modules'
$nmLink     = Join-Path $nmDir $pluginName

function Say([string]$text) { Write-Output $text }

if (-not (Test-Path $srcDir)) { Say "找不到插件源目录：$srcDir"; exit 2 }
if (-not (Test-Path $pkgFile)) { Say "找不到 profile 配置：$pkgFile"; exit 2 }

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'

if ($Uninstall) {
    Copy-Item $pkgFile "$pkgFile.bak-uninstall-$stamp"
    $cfg = Get-Content $pkgFile -Raw -Encoding utf8 | ConvertFrom-Json
    $deps = $cfg.dependencies
    if ($deps.PSObject.Properties.Name -contains $pluginName) { $deps.PSObject.Properties.Remove($pluginName) }
    $cfg.dsh.profile.bundles = @($cfg.dsh.profile.bundles | Where-Object { $_ -ne $pluginName })
    [IO.File]::WriteAllText($pkgFile, ($cfg | ConvertTo-Json -Depth 8), (New-Object Text.UTF8Encoding($false)))
    if (Test-Path $nmLink) { [IO.Directory]::Delete($nmLink) }
    Say "已撤回登记（重启宿主后插件不再加载）。插件目录保留：$dstDir"
    exit 0
}

Say "源：$srcDir"
Say "目标：$dstDir"
Say "登记：$pkgFile"

if ($WhatIf -or -not $Apply) {
    Say ''
    Say '（预演，未改动任何文件；要真装加 -Apply）'
    Say "  1. 复制 $srcDir → $dstDir"
    Say "  2. 备份 $pkgFile → $pkgFile.bak-guard-$stamp"
    Say "  3. dependencies 加 `"$pluginName`": `"file:...`"，bundles 末尾加 `"$pluginName`""
    Say "  4. 建 junction $nmLink → $dstDir（不跑 pnpm）"
    Say '  5. 重启 DSH 后生效；回滚：本脚本 -Uninstall'
    exit 0
}

# 1) 复制插件（排除备份）
if (Test-Path $dstDir) { Remove-Item $dstDir -Recurse -Force }
New-Item -ItemType Directory -Path $dstDir -Force | Out-Null
Get-ChildItem $srcDir -File | Where-Object { $_.Name -notlike '*.bak*' } | ForEach-Object {
    Copy-Item $_.FullName (Join-Path $dstDir $_.Name) -Force
}
foreach ($sub in @('docs', 'locale')) {
    $s = Join-Path $srcDir $sub
    if (Test-Path $s) { Copy-Item $s (Join-Path $dstDir $sub) -Recurse -Force }
}
Say "[1/4] 已复制插件 → $dstDir"

# 2) 登记 package.json
Copy-Item $pkgFile "$pkgFile.bak-guard-$stamp"
$cfg  = Get-Content $pkgFile -Raw -Encoding utf8 | ConvertFrom-Json
$dep  = "file:$($dstDir -replace '\\', '/')"
$deps = $cfg.dependencies
if ($deps.PSObject.Properties.Name -contains $pluginName) { $deps.$pluginName = $dep }
else { $deps | Add-Member -NotePropertyName $pluginName -NotePropertyValue $dep }
$bundles = @($cfg.dsh.profile.bundles)
if ($bundles -notcontains $pluginName) { $bundles = @($bundles) + $pluginName }
$cfg.dsh.profile.bundles = $bundles
[IO.File]::WriteAllText($pkgFile, ($cfg | ConvertTo-Json -Depth 8), (New-Object Text.UTF8Encoding($false)))
Say "[2/4] 已登记依赖 + bundles（备份 $pkgFile.bak-guard-$stamp）"

# 3) junction（绕开 pnpm，不动 lockfile）
if (-not (Test-Path $nmDir)) { New-Item -ItemType Directory -Path $nmDir -Force | Out-Null }
if (Test-Path $nmLink) { [IO.Directory]::Delete($nmLink) }
New-Item -ItemType Junction -Path $nmLink -Target $dstDir | Out-Null
Say "[3/4] 已建 junction → $nmLink"

# 4) 装完自检：脚本路径在不在、规则读不读得出来
$hook = Join-Path $here 'control\guard\pre-tool-use.ps1'
if (-not (Test-Path $hook)) { Say "[4/4] 警告：$hook 不存在，插件会按「不生效」退出"; exit 3 }
Say "[4/4] 护栏脚本在：$hook"
Say ''
Say '装好了。**重启 DSH 才生效**（插件启动时加载）。'
Say '重启后的验收：① logs\tool-log.jsonl 每次工具调用 +1；② 写项目外路径应被拒并回 [R9-outside]；③ run.ps1 仍 exit 0。'
Say "回滚：pwsh -NoProfile -File .\dsh-plugin\install.ps1 -Uninstall"
exit 0