<#
.SYNOPSIS
  把记忆核（memory\home.md 的「事实」段）生成进 AGENTS.md 的注入块。
.DESCRIPTION
  豆包桌面不解析 @import，但每轮都会重读 AGENTS.md，所以把核的结论复制到 AGENTS
  是唯一能「每轮自动进上下文」的办法。本脚本负责保持两边一致，别手改 AGENTS 里那块。
  用法：tools\build-agents-core.ps1          重新生成
        tools\build-agents-core.ps1 -Check   只校验是否与核一致（不一致 exit 1）
#>
[CmdletBinding()]
param(
    [switch]$Check
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$corePath = Join-Path $repo 'memory\home.md'
$agentsPath = Join-Path $repo 'AGENTS.md'
$begin = '<!-- BEGIN memory-core (generated from memory\home.md; do not edit) -->'
$end = '<!-- END memory-core -->'
$utf8 = New-Object System.Text.UTF8Encoding($false)

function Read-Text([string]$p) { [IO.File]::ReadAllText($p, [Text.Encoding]::UTF8) }
function Write-Text([string]$p, [string]$t) { [IO.File]::WriteAllText($p, $t, $utf8) }

# 只取「事实」段里的条目：- 日期 [状态] 正文 → eN
$core = Read-Text $corePath
$items = New-Object System.Collections.Generic.List[string]
$inFacts = $false
foreach ($line in ($core -split "`r?`n")) {
    if ($line -match '^##\s*事实') { $inFacts = $true; continue }
    if ($line -match '^##\s') { if ($inFacts) { break } ; continue }
    if (-not $inFacts) { continue }
    if ($line -match '^-\s+\d{4}-\d{2}-\d{2}\s+\[([^\]]+)\]\s+(.+?)\s+→\s+(e\d+)\s*$') {
        $items.Add("- [$($Matches[3])] $($Matches[2])")
    }
}
if ($items.Count -eq 0) { Write-Output '解析核失败：没有取到任何条目'; exit 2 }

$block = @($begin) + $items + @($end)
$blockText = ($block -join "`r`n")

$agents = Read-Text $agentsPath
$pattern = '(?s)' + [regex]::Escape($begin) + '.*?' + [regex]::Escape($end)
if ($agents -notmatch $pattern) { Write-Output "AGENTS.md 里没有注入块标记：$begin"; exit 2 }
$current = [regex]::Match($agents, $pattern).Value

if ($Check) {
    # 行尾统一按 LF 比较：Edit 工具会把整份文件重写成 LF，CRLF 差异不该报「不一致」
    if (($current -replace "`r`n", "`n") -eq ($blockText -replace "`r`n", "`n")) { Write-Output "注入块与核一致（$($items.Count) 条）"; exit 0 }
    $curN = ([regex]::Matches($current, '(?m)^- ')).Count
    Write-Output "注入块与核不一致：核 $($items.Count) 条 / AGENTS 里 $curN 条。跑 tools\build-agents-core.ps1 重新生成"
    exit 1
}

$updated = [regex]::Replace($agents, $pattern, $blockText.Replace('$', '$$'))
Write-Text $agentsPath $updated
Write-Output "已写入 AGENTS.md 注入块：$($items.Count) 条，文件 $((Get-Item $agentsPath).Length) B"
exit 0