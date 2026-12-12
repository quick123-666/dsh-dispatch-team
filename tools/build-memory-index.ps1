# build-memory-index.ps1 —— 从 cards\ 生成 maps\ 下的 MOC 与 _index.md
#
# 用法：pwsh -NoProfile -File tools\build-memory-index.ps1 [-Check]
#   -Check  只比对不写盘，用于 lint：索引过期就 exit 1
#
# 为什么用脚本生成：索引和地图是「卡片的投影」，手写必然漂移（本项目已因第二份真相踩过两次）。
param([switch]$Check)

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$mem = Join-Path $repo 'memory'
$cardsRoot = Join-Path $mem 'cards'
$mapsDir = Join-Path $mem 'maps'
$indexPath = Join-Path $mem '_index.md'

# 主题 → 地图（一个地图收哪几个主题，改这里就够）
$mapGroups = [ordered]@{
    '规则与纪律' = @('护栏', '纪律', '决策', '骨架')
    '闸门与路由' = @('闸门', '路由', '闭环', '验收')
    '仓库与副本' = @('仓库', '副本', '备份', '账本')
    '事故与写法' = @('事故')
    '记忆与账号' = @('记忆')
    '环境与工具' = @('环境', '工具')
}

$cards = @()
foreach ($f in (Get-ChildItem -LiteralPath $cardsRoot -Recurse -File -Filter '*.md')) {
    $lines = Get-Content -LiteralPath $f.FullName -Encoding UTF8 -TotalCount 40
    $fm = @{}
    foreach ($ln in $lines) {
        if ($ln -match '^([a-z_]+):\s*(.*)$') { $fm[$Matches[1]] = $Matches[2].Trim() }
        if ($ln -eq '---' -and $fm.Count -gt 0 -and $ln -eq '---') { }
    }
    $cards += [pscustomobject]@{
        Path = $f.FullName
        Base = $f.BaseName
        Id = $fm['card_id']
        Topic = $fm['topic']
        Status = $fm['status']
        Title = $fm['title']
        Date = $fm['created']
    }
}
$cards = $cards | Where-Object { $_.Id } | Sort-Object { [int]($_.Id -replace '^e', '') }

function New-Link($c) { return "- [[$($c.Base)|$($c.Id) · $($c.Title)]]" }

$writes = @()

foreach ($g in $mapGroups.Keys) {
    $pick = $cards | Where-Object { $_.Topic -in $mapGroups[$g] }
    $out = @()
    $out += '---'
    $out += 'type: map'
    $out += "title: MOC · $g"
    $out += "updated: $(Get-Date -Format 'yyyy-MM-dd')"
    $out += '---'
    $out += ''
    $out += "# MOC · $g"
    $out += ''
    $out += "> 主题入口，覆盖：$(($mapGroups[$g]) -join ' / ')。由 ``tools\build-memory-index.ps1`` 生成，别手改。"
    $out += ''
    $out += "## 卡片（$($pick.Count) 张）"
    $out += ''
    foreach ($c in $pick) {
        $suffix = if ($c.Status -eq 'superseded') { '（已被取代）' } elseif ($c.Status -eq '仅历史') { '（仅历史）' } else { '' }
        $out += "- [[$($c.Base)|$($c.Id) · $($c.Title)]]$suffix"
    }
    $out += ''
    $out += '## 相邻入口'
    $out += ''
    foreach ($o in ($mapGroups.Keys | Where-Object { $_ -ne $g })) { $out += "- [[MOC-$o]]" }
    $out += "- [[home]]"
    $out += ''
    $writes += [pscustomobject]@{ Path = (Join-Path $mapsDir "MOC-$g.md"); Content = ($out -join "`r`n") }
}

$idx = @()
$idx += '# 记忆索引'
$idx += ''
$idx += '> 一卡一条，卡住 `memory\cards\<年-月>\`；`eN` 是别名不是文件名。本文件与 `maps\` 由 `tools\build-memory-index.ps1` 生成。'
$idx += ''
$idx += '| 入口 | 卡片 |'
$idx += '| --- | --- |'
foreach ($g in $mapGroups.Keys) {
    $n = ($cards | Where-Object { $_.Topic -in $mapGroups[$g] }).Count
    $idx += "| [[MOC-$g]] | $n |"
}
$idx += ''
$idx += '常驻结论：[[home]]'
$idx += ''
$writes += [pscustomobject]@{ Path = $indexPath; Content = ($idx -join "`r`n") }

if ($Check) {
    $bad = 0
    foreach ($w in $writes) {
        if (-not (Test-Path -LiteralPath $w.Path)) { "！缺文件：$($w.Path)"; $bad++; continue }
        $cur = [IO.File]::ReadAllText($w.Path, [Text.Encoding]::UTF8)
        if ($cur.TrimEnd() -ne $w.Content.TrimEnd()) { "！过期：$($w.Path)"; $bad++ }
    }
    if ($bad -gt 0) { "索引过期 $bad 处 —— 跑 pwsh -NoProfile -File tools\build-memory-index.ps1 重新生成"; exit 1 }
    "索引一致（$($writes.Count) 个文件）"
    exit 0
}

if (-not (Test-Path -LiteralPath $mapsDir)) { New-Item -ItemType Directory -Force -Path $mapsDir | Out-Null }
foreach ($w in $writes) { [IO.File]::WriteAllText($w.Path, $w.Content, (New-Object Text.UTF8Encoding $false)) }
"已生成：$($writes.Count) 个文件（maps × $($mapGroups.Count) + _index）"
"卡片：$($cards.Count) 张"