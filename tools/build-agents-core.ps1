<#
.SYNOPSIS
  把两个生成块写进 AGENTS.md：记忆核（memory\home.md 的「事实」段）与流程盘点（Process Stocktake）。
.DESCRIPTION
  豆包桌面不解析 @import，但每轮都会重读 AGENTS.md，所以把「结论」和「我停在哪」复制进
  AGENTS 是唯一能每轮自动进上下文的办法。本脚本负责保持两边一致，别手改 AGENTS 里那两块。
  用法：tools\build-agents-core.ps1          重新生成两块
        tools\build-agents-core.ps1 -Check   只校验（不一致 / 锁不一致 → exit 1 或 2）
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
$hBegin = '<!-- BEGIN handoff (generated from 流程盘点\_index.json; do not edit) -->'
$hEnd = '<!-- END handoff -->'
$pstRoot = '<KNOWLEDGE_BASE>\流程盘点'
$pstIdx = Join-Path $pstRoot '_index.json'
$pstLock = Join-Path $pstRoot '_lock.json'
$utf8 = New-Object System.Text.UTF8Encoding($false)

function Read-Text([string]$p) { [IO.File]::ReadAllText($p, [Text.Encoding]::UTF8) }
function Write-Text([string]$p, [string]$t) { [IO.File]::WriteAllText($p, $t, $utf8) }

# ── 块一：记忆核（事实段 - 日期 [状态] 正文 → eN）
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

# ── 块二：流程盘点（Process Stocktake）注入两行
$hItems = New-Object System.Collections.Generic.List[string]
$idx = $null
if (Test-Path -LiteralPath $pstIdx) {
    try {
        $idx = Get-Content -LiteralPath $pstIdx -Raw -Encoding UTF8 | ConvertFrom-Json
        $hItems.Add("- [f1] $($idx.inject.locate)")
        $hItems.Add("- [f2] $($idx.inject.status) → $($idx.inject.pointer)")
    }
    catch {
        $hItems.Add("- [!] 流程盘点 _index.json 解析失败：$($_.Exception.Message)")
    }
}
else {
    $hItems.Add('- [!] 流程盘点缺失：<KNOWLEDGE_BASE>\流程盘点\_index.json')
}

function Format-Block([string]$b, [string]$e, $lines) { return ((@($b) + $lines + @($e)) -join "`r`n") }

$blockText = Format-Block $begin $end $items
$hBlockText = Format-Block $hBegin $hEnd $hItems

$agents = Read-Text $agentsPath
$pattern = '(?s)' + [regex]::Escape($begin) + '.*?' + [regex]::Escape($end)
$hPattern = '(?s)' + [regex]::Escape($hBegin) + '.*?' + [regex]::Escape($hEnd)

function Test-One([string]$text, [string]$pat, [string]$expect, [string]$label) {
    $mm = [regex]::Match($text, $pat)
    if (-not $mm.Success) { return "AGENTS.md 里没有注入块标记（$label）：跑时不带 -Check 重新生成" }
    if (($mm.Value -replace "`r`n", "`n") -eq ($expect -replace "`r`n", "`n")) { return '' }
    return "注入块与真源不一致（$label）"
}

# ── 锁校验：盘点文件手改未记账
function Test-PstLock {
    if (-not $idx -or -not (Test-Path -LiteralPath $pstLock)) { return '' }
    $lock = Get-Content -LiteralPath $pstLock -Raw -Encoding UTF8 | ConvertFrom-Json
    $bad = @()
    foreach ($p in $idx.projects) {
        $fp = Join-Path $pstRoot $p.file
        if (-not (Test-Path -LiteralPath $fp)) { $bad += "缺文件：$($p.file)"; continue }
        $rec = $lock.files.PSObject.Properties[$p.file]
        if (-not $rec) { $bad += "未记账：$($p.file)"; continue }
        $now = (Get-FileHash -LiteralPath $fp -Algorithm SHA256).Hash.ToLower()
        if ($now -ne $rec.Value.sha256) { $bad += "手改未记账：$($p.file)" }
    }
    return ($bad -join '；')
}

if ($Check) {
    $errs = @()
    $e1 = Test-One $agents $pattern $blockText 'memory-core'
    $e2 = Test-One $agents $hPattern $hBlockText 'handoff'
    if ($e1) { $errs += $e1 }
    if ($e2) { $errs += $e2 }
    $e3 = Test-PstLock
    if ($e3) { $errs += $e3 }
    if ($errs.Count -eq 0) {
        Write-Output "两注入块与真源一致（核 $($items.Count) 条 / 交接 $($hItems.Count) 条），盘点锁一致"
        exit 0
    }
    foreach ($x in $errs) { Write-Output $x }
    if ($e3) { Write-Output '盘点被手改：跑 pwsh tools\pst.ps1 set 记账，或 tools\pst.ps1 init 重算锁' }
    Write-Output '跑 tools\build-agents-core.ps1 重新生成 → .\run.ps1 -UpdateHash → sync.ps1 -Apply'
    exit 1
}

if ($agents -notmatch $pattern) { Write-Output "AGENTS.md 里没有注入块标记：$begin"; exit 2 }
if ($agents -notmatch $hPattern) { Write-Output "AGENTS.md 里没有交接块标记：$hBegin"; exit 2 }

$updated = [regex]::Replace($agents, $pattern, $blockText.Replace('$', '$$'))
$updated = [regex]::Replace($updated, $hPattern, $hBlockText.Replace('$', '$$'))
Write-Text $agentsPath $updated
Write-Output "已写入 AGENTS.md：核 $($items.Count) 条 + 交接 $($hItems.Count) 条，文件 $((Get-Item $agentsPath).Length) B"
exit 0
