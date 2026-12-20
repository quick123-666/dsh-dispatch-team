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
    '闸门与闭环' = @('闸门', '闭环')
    '路由与验收' = @('路由', '验收')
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

# 每页预算（字节）：lint 红线是 5 KB，这里留约 1 KB 给 frontmatter、标题与尾部链接
$pageBudget = 3600

$pageCounts = @{}
foreach ($g in $mapGroups.Keys) {
    $pick = $cards | Where-Object { $_.Topic -in $mapGroups[$g] }
    $itemLines = @()
    foreach ($c in $pick) {
        $suffix = if ($c.Status -eq 'superseded') { '（已被取代）' } elseif ($c.Status -eq '仅历史') { '（仅历史）' } else { '' }
        $itemLines += "- [[$($c.Base)|$($c.Id) · $($c.Title)]]$suffix"
    }

    # 按字节切页：单页写不下就开续页（MOC-<组>-2 / -3）。不用 @($arr, x) 拼接（子数组会被当单元素）
    $pages = [System.Collections.Generic.List[object]]::new()
    $cur = @(); $curBytes = 0
    foreach ($ln in $itemLines) {
        $b = [Text.Encoding]::UTF8.GetByteCount($ln) + 2
        if ($cur.Count -gt 0 -and ($curBytes + $b) -gt $pageBudget) {
            $pages.Add([object]@($cur)); $cur = @(); $curBytes = 0
        }
        $cur += $ln; $curBytes += $b
    }
    if ($cur.Count -gt 0) { $pages.Add([object]@($cur)) }
    if ($pages.Count -eq 0) { $pages.Add([object]@()) }
    $pageCounts[$g] = $pages.Count

    $pageN = 1
    foreach ($pg in $pages) {
        $name = if ($pageN -eq 1) { "MOC-$g" } else { "MOC-$g-$pageN" }
        $title = if ($pageN -eq 1) { "MOC · $g" } else { "MOC · $g（续 $pageN）" }
        $out = @()
        $out += '---'
        $out += 'type: map'
        $out += "title: $title"
        $out += "updated: $(Get-Date -Format 'yyyy-MM-dd')"
        $out += '---'
        $out += ''
        $out += "# $title"
        $out += ''
        $out += "> 主题入口，覆盖：$(($mapGroups[$g]) -join ' / ')。由 ``tools\build-memory-index.ps1`` 生成，别手改。"
        if ($pages.Count -gt 1) { $out += "> 本组共 $($pages.Count) 页（按字节切页，单页预算 $pageBudget B，lint 红线 5 KB）。" }
        $out += ''
        $out += "## 卡片（本页 $(@($pg).Count) 张 / 全组 $($pick.Count) 张）"
        $out += ''
        $out += @($pg)
        $out += ''
        $out += '## 相邻入口'
        $out += ''
        if ($pageN -gt 1) { $out += "- [[MOC-$g]]（本组第 1 页）" }
        if ($pageN -lt $pages.Count) { $out += "- [[MOC-$g-$($pageN + 1)]]（本组下一页）" }
        foreach ($o in ($mapGroups.Keys | Where-Object { $_ -ne $g })) { $out += "- [[MOC-$o]]" }
        $out += "- [[home]]"
        $out += ''
        $writes += [pscustomobject]@{ Path = (Join-Path $mapsDir "$name.md"); Content = ($out -join "`r`n") }
        $pageN++
    }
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
    $pagesTag = if ($pageCounts[$g] -gt 1) { "（$($pageCounts[$g]) 页）" } else { '' }
    $idx += "| [[MOC-$g]]$pagesTag | $n |"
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
