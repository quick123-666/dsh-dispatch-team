#Requires -Version 7.0
<#
.SYNOPSIS
  记忆体检：核 / 卡片 / 索引 / 地图 四组红线（2026-12-12 起「一卡一条」形态）。

.DESCRIPTION
  阈值：核（常驻）≤ 3.5 KB / ≤ 30 条 / 单条 ≤ 70 字；单卡 ≤ 4 KB；_index ≤ 1 KB；maps 单页 ≤ 4 KB；
  「索引 + 最重单页 ≤ 12 KB」是单次读入预算。

  检查项：
  - 核：体积、条数、单条长度、行格式（`- 日期 [状态] 文字 → eN`）、锚点能在卡片里找到
  - 卡：frontmatter 必填字段齐全；card_id / 文件名 / alias 三者各自唯一且互不冲突；单卡体积；
        必填段非空（一句话 / 要点 / 行为锚点）；状态在词表内；superseded 必须带 superseded_by 且目标存在
  - 安全：卡内不许出现本机路径形状（用户名目录、鲸鱼卡仓库路径等）
  - 链接：`[[卡名]]` 必须指向存在的卡（日期链接 `[[2026-12-12]]` 不校验）
  - 索引：_index / maps 体积；索引与 maps 是否过期（调 tools\build-memory-index.ps1 -Check）

.PARAMETER Json
  出机读 JSON。

.PARAMETER CoreMaxKB
  核上限，默认 3.5。

.PARAMETER CoreMaxEntries
  核条目数上限，默认 30（体积线独立生效，哪条先到就卡哪条）。

.PARAMETER CardMaxKB
  单卡上限，默认 4。

.PARAMETER IndexMaxKB
  索引上限，默认 1。

.PARAMETER MapMaxKB
  地图单页上限，默认 4。

.PARAMETER ReadBudgetKB
  索引 + 最重单页上限，默认 12。

.EXAMPLE
  pwsh memory\lint-memory.ps1
  pwsh memory\lint-memory.ps1 -CardMaxKB 2.0     # 负例：故意调小，必须报红

.OUTPUTS
  退出码：0 全过；1 有红线不过；2 路径缺件。
#>
[CmdletBinding()]
param(
  [switch]$Json,
  [double]$CoreMaxKB = 3.5,
  [int]$CoreMaxEntries = 30,
  [double]$CardMaxKB = 4,
  [double]$IndexMaxKB = 1,
  [double]$MapMaxKB = 4,
  [double]$ReadBudgetKB = 12
)

$ErrorActionPreference = 'Stop'
$memDir = $PSScriptRoot
$repo = Split-Path -Parent $memDir
$homePath = Join-Path $memDir 'home.md'
$cardsRoot = Join-Path $memDir 'cards'
$mapsDir = Join-Path $memDir 'maps'
$indexPath = Join-Path $memDir '_index.md'

if (-not (Test-Path -LiteralPath $homePath)) { [Console]::Error.WriteLine("缺核：$homePath（应为 home.md）"); exit 2 }
if (-not (Test-Path -LiteralPath $cardsRoot)) { [Console]::Error.WriteLine("缺卡片目录：$cardsRoot"); exit 2 }
if (-not (Test-Path -LiteralPath $indexPath)) { [Console]::Error.WriteLine("缺索引：$indexPath"); exit 2 }

$problems = [System.Collections.Generic.List[string]]::new()
$topics = @('骨架', '决策', '路由', '闸门', '护栏', '副本', '仓库', '记忆', '技能', '环境', '工具', '纪律', '事故', '账本', '闭环', '验收', '备份')
$statuses = @('生效', '仅历史', 'superseded')
$localPathPat = 'C:\\Users\\|D:\\新建文件夹|dsh chajian|whale-card-main|<USER>\\'

# ---- 1. 核 ----
$coreKB = (Get-Item -LiteralPath $homePath).Length / 1KB
if ($coreKB -gt $CoreMaxKB) { $problems.Add(("核超限：{0:N2} KB > {1} KB —— 结论挪进卡片，核只留一行指针" -f $coreKB, $CoreMaxKB)) }

$coreLines = Get-Content -LiteralPath $homePath -Encoding UTF8
$entries = @($coreLines | Where-Object { $_ -match '^-\s' })
if ($entries.Count -gt $CoreMaxEntries) { $problems.Add("核条目超限：$($entries.Count) 条 > $CoreMaxEntries 条") }

$anchorIds = @()
foreach ($e in $entries) {
  if ($e.Length -gt 70) { $problems.Add("核条目过长（$($e.Length) 字，上限 70 含日期与锚点）：$($e.Substring(0, [Math]::Min(40, $e.Length)))…") }
  if ($e -notmatch '^-\s\d{4}-\d{2}-\d{2}\s\[(生效|已被取代|仅历史|superseded)\]\s(.+?)\s→\s(?:(\d{2})#)?(e\d+)$') {
    $problems.Add("核条目格式不对（应形如 `- 2026-12-12 [生效] 结论 → e56`）：$($e.Substring(0, [Math]::Min(40, $e.Length)))…")
    continue
  }
  $anchorIds += $Matches[4]
}

# ---- 2. 卡片 ----
$cardFiles = @(Get-ChildItem -LiteralPath $cardsRoot -Recurse -File -Filter '*.md')
if ($cardFiles.Count -eq 0) { $problems.Add('卡片目录是空的') }

$cards = @()
foreach ($f in $cardFiles) {
  $bytes = $f.Length
  $kb = $bytes / 1KB
  if ($kb -gt $CardMaxKB) { $problems.Add(("单卡超限：{0} = {1:N2} KB > {2} KB" -f $f.BaseName, $kb, $CardMaxKB)) }
  $text = [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8)
  if ($text -match $localPathPat) { $problems.Add("卡里有本机路径形状（会被脱敏副本带出去）：$($f.BaseName)") }

  $fm = @{}; $aliases = @()
  if ($text -notmatch '(?s)^---\r?\n(.*?)\r?\n---\r?\n') { $problems.Add("缺 frontmatter：$($f.BaseName)"); continue }
  $fmText = $Matches[1]
  foreach ($ln in ($fmText -split "`r?`n")) {
    if ($ln -match '^([a-z_]+):\s*(.*)$') {
      $k = $Matches[1]; $v = $Matches[2].Trim()
      if ($k -eq 'aliases') { $aliases = @($v.Trim('[', ']') -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
      $fm[$k] = $v
    }
  }
  foreach ($need in @('type', 'status', 'created', 'updated', 'title', 'project', 'project_key', 'topic', 'card_id', 'tags', 'aliases', 'keywords', 'origin')) {
    if (-not $fm.ContainsKey($need) -or -not $fm[$need]) { $problems.Add("卡缺字段 $need：$($f.BaseName)") }
  }
  if ($fm['status'] -and $fm['status'] -notin $statuses) { $problems.Add("状态不在词表（$($fm['status'])）：$($f.BaseName)") }
  if ($fm['topic'] -and $fm['topic'] -notin $topics) { $problems.Add("主题不在词表（$($fm['topic'])）：$($f.BaseName)") }
  if ($fm['status'] -eq 'superseded') {
    if ($fm['superseded_by'] -notmatch '^\[\[(.+?)(\|.*)?\]\]$') { $problems.Add("superseded 但没写 superseded_by：$($f.BaseName)") }
  }
  # 段内容取到下一个 '## ' 之前再判空：原来写 '\s*\S' 会被下一段的 '#' 满足，
  # 空段后面紧跟标题时漏检（2026-12-12 负例 L5 抓到）。
  foreach ($sec in @('一句话', '要点', '行为锚点')) {
    $sm = [regex]::Match($text, "(?ms)^## $sec[ \t]*\r?\n(.*?)(?=^## |\z)")
    if (-not $sm.Success -or -not $sm.Groups[1].Value.Trim()) { $problems.Add("缺内容段「## $sec」：$($f.BaseName)") }
  }

  $cards += [pscustomobject]@{
    Base = $f.BaseName; Id = $fm['card_id']; Topic = $fm['topic']; Status = $fm['status']
    Aliases = $aliases; SupersededBy = $fm['superseded_by']; Text = $text; KB = $kb
  }
}

# 唯一性：card_id / 文件名 / alias
$dupIds = @($cards | Group-Object Id | Where-Object { $_.Count -gt 1 -and $_.Name })
foreach ($d in $dupIds) { $problems.Add("card_id 重复：$($d.Name) 出现 $($d.Count) 次") }
$dupNames = @($cards | Group-Object Base | Where-Object { $_.Count -gt 1 })
foreach ($d in $dupNames) { $problems.Add("文件名重复：$($d.Name)") }
$aliasMap = @{}
foreach ($c in $cards) {
  foreach ($a in (@($c.Id) + $c.Aliases)) {
    if (-not $a) { continue }
    if ($aliasMap.ContainsKey($a) -and $aliasMap[$a] -ne $c.Base) { $problems.Add("alias 重复：$a 同时挂在 $($aliasMap[$a]) 和 $($c.Base)") }
    $aliasMap[$a] = $c.Base
  }
}

# 核锚点必须落在真卡上
foreach ($id in $anchorIds) {
  if (-not ($cards | Where-Object { $_.Id -eq $id })) { $problems.Add("核锚点指向不存在的卡：$id") }
}

# 核里同一锚点只能出现一次：两行指同一张卡说明该合并成一行（2026-12-12 全面测试抓到 e51 重复指向）
$dupAnchors = @($anchorIds | Group-Object | Where-Object { $_.Count -gt 1 })
foreach ($d in $dupAnchors) { $problems.Add("核里同一锚点重复：$($d.Name) 出现 $($d.Count) 次 —— 合并成一行，多条结论挂双链") }

# superseded_by 目标必须存在
foreach ($c in ($cards | Where-Object { $_.Status -eq 'superseded' })) {
  if ($c.SupersededBy -match '^\[\[(.+?)(\|.*)?\]\]$') {
    $target = $Matches[1]
    if (-not ($cards | Where-Object { $_.Base -eq $target -or $_.Aliases -contains $target })) {
      $problems.Add("superseded_by 指向不存在的卡：$target（在 $($c.Base)）")
    }
  }
}

# 链接必须能落地（日期链接不校验）
foreach ($c in $cards) {
  foreach ($m in [regex]::Matches($c.Text, '\[\[([^\]\|#]+)(?:[#\|][^\]]*)?\]\]')) {
    $t = $m.Groups[1].Value.Trim()
    if ($t -match '^\d{4}-\d{2}-\d{2}$') { continue }
    if ($t -match '^MOC-' -or $t -eq 'home') { continue }
    if (-not ($cards | Where-Object { $_.Base -eq $t -or $_.Aliases -contains $t })) {
      $problems.Add("死链：[[" + $t + "]]（在 $($c.Base)）")
    }
  }
}

# ---- 3. 索引与地图 ----
$idxKB = (Get-Item -LiteralPath $indexPath).Length / 1KB
if ($idxKB -gt $IndexMaxKB) { $problems.Add(("索引超限：{0:N2} KB > {1} KB" -f $idxKB, $IndexMaxKB)) }

$heaviest = 0.0; $heaviestName = ''
if (Test-Path -LiteralPath $mapsDir) {
  foreach ($m in (Get-ChildItem -LiteralPath $mapsDir -File -Filter '*.md')) {
    $mkb = $m.Length / 1KB
    if ($mkb -gt $MapMaxKB) { $problems.Add(("地图超限：{0} = {1:N2} KB > {2} KB" -f $m.BaseName, $mkb, $MapMaxKB)) }
    if ($mkb -gt $heaviest) { $heaviest = $mkb; $heaviestName = $m.BaseName }
  }
}
foreach ($c in $cards) { if ($c.KB -gt $heaviest) { $heaviest = $c.KB; $heaviestName = $c.Base } }
$readTotal = $idxKB + $heaviest
if ($readTotal -gt $ReadBudgetKB) { $problems.Add(("索引 + 最重单页超预算：{0:N2} + {1:N2} = {2:N2} KB > {3} KB（最重：{4}）" -f $idxKB, $heaviest, $readTotal, $ReadBudgetKB, $heaviestName)) }

$builder = Join-Path $repo 'tools\build-memory-index.ps1'
if (Test-Path -LiteralPath $builder) {
  $chk = & pwsh -NoProfile -File $builder -Check 2>&1 | Out-String
  if ($LASTEXITCODE -ne 0) { $problems.Add("索引过期（跑 tools\build-memory-index.ps1 重新生成）：$($chk.Trim())") }
}

# ---- 汇总 ----
$status = 'OK'
if ($problems.Count -gt 0) { $status = 'FAIL' }
$summary = [pscustomobject]@{
  结论 = $status
  核 = ('{0} 条  {1:N2} KB  (≤ {2} KB / ≤ {3} 条)' -f $entries.Count, $coreKB, $CoreMaxKB, $CoreMaxEntries)
  卡 = ('{0} 张  最重 {1:N2} KB  (≤ {2} KB)' -f $cards.Count, ($cards | Measure-Object KB -Maximum).Maximum, $CardMaxKB)
  索引 = ('{0:N2} KB + 最重 {1:N2} KB = {2:N2} KB  (≤ {3} KB)' -f $idxKB, $heaviest, $readTotal, $ReadBudgetKB)
  地图 = ('{0} 页' -f $(if (Test-Path -LiteralPath $mapsDir) { (Get-ChildItem -LiteralPath $mapsDir -File -Filter '*.md').Count } else { 0 }))
  问题 = $problems
}

if ($Json) {
  $summary | ConvertTo-Json -Depth 4
} else {
  '记忆体检'
  "  核      $($summary.核)"
  "  卡      $($summary.卡)"
  "  索引    $($summary.索引)"
  "  地图    $($summary.地图)"
  if ($problems.Count -gt 0) {
    ''
    '不过：'
    foreach ($p in $problems) { "  ✗ $p" }
  }
  "结论：$status"
}
if ($problems.Count -gt 0) { exit 1 }
exit 0