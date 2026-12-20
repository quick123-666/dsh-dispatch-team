#Requires -Version 7.0
<#
.SYNOPSIS
  记忆体检：核 / 卡片 / 索引 / 地图 四组红线（2026-12-12 起「一卡一条」形态）。

.DESCRIPTION
  阈值：核（常驻）≤ 3.5 KB / ≤ 30 条 / 单条 ≤ 70 字；单卡 ≤ 4 KB；_index ≤ 1 KB；maps 单页 ≤ 5 KB；
  「索引 + 最重单页 ≤ 12 KB」是单次读入预算。

  检查项：
  - 核：体积、条数、单条长度、行格式（`- 日期 [状态] 文字 → eN`）、锚点能在卡片里找到、
        锚点指向的卡必须是「生效」（核只放现行口径）
  - 卡：frontmatter 必填字段齐全；card_id / 文件名 / alias 三者各自唯一且互不冲突；单卡体积；
        必填段非空（一句话 / 要点 / 行为锚点）；状态在词表内；superseded 必须带 superseded_by 且目标存在；
        同一标题不许出现两张（一个概念裂成多页）；文件名不许是 hash 形（要语义短名）
  - 层级：按「被几张卡引用 + 存在多久」算出 常青 / 生效 / 草稿，只报告不判红 —— 手填的分级会僵死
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
  地图单页上限，默认 5（2026-12-17：闸门主题在巩固峰值会到 4.22 KB，4 KB 是按 32 张卡估的）。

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
  [double]$MapMaxKB = 5,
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
$topics = @('骨架', '决策', '路由', '闸门', '护栏', '副本', '仓库', '记忆', '技能', '环境', '工具', '纪律', '事故', '账本', '闭环', '验收', '备份', '画像')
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
    Title = $fm['title']; Created = $fm['created']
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

# 核只放现行口径：指向 superseded / 仅历史 的条目必须换锚点或删（2026-12-12 加）
foreach ($id in $anchorIds) {
  $cc = $cards | Where-Object { $_.Id -eq $id } | Select-Object -First 1
  if ($cc -and $cc.Status -ne '生效') { $problems.Add("核条目指向非生效卡（$($cc.Status)）：$id → $($cc.Base) —— 核只放现行口径") }
}

# 同标题多页：一个概念裂成多页（wiki 母版的老毛病），必须合并成一张
$dupTitles = @($cards | Where-Object Title | Group-Object Title | Where-Object { $_.Count -gt 1 })
foreach ($d in $dupTitles) { $problems.Add("同标题多页（应合并）：$($d.Name) 有 $($d.Count) 张") }

# 文件名不许是 hash 形（母版那种 kb-self-growth-src-004e8cbb.md）：语义短名是硬规矩，改名也要过这条
foreach ($c in $cards) { if ($c.Base -match '[0-9a-f]{6,}$') { $problems.Add("文件名是 hash 形（应改语义短名）：$($c.Base)") } }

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

# ---- 2.5 层级（晋级判据，2026-12-12 加） ----
# 三档由事实算、不靠人填（手填的分级一定会僵死在某一级）：
#   常青 = 生效 + 被 ≥2 张卡引用 + 存在 ≥14 天；草稿 = 生效 + <7 天且零引用；其余算生效。
$refCount = @{}
foreach ($c in $cards) {
  foreach ($m in [regex]::Matches($c.Text, '\[\[([^\]\|#]+)')) {
    $t = $m.Groups[1].Value.Trim()
    if ($t -match '^\d{4}-\d{2}-\d{2}$' -or $t -eq $c.Base) { continue }
    if ($refCount.ContainsKey($t)) { $refCount[$t]++ } else { $refCount[$t] = 1 }
  }
}
$tiers = @{ '常青' = 0; '生效' = 0; '草稿' = 0 }
$nowDate = Get-Date
foreach ($c in $cards) {
  if ($c.Status -ne '生效') { continue }
  $refs = 0; if ($refCount.ContainsKey($c.Base)) { $refs = $refCount[$c.Base] }
  $age = 999
  if ($c.Created) { try { $age = ($nowDate - [datetime]::ParseExact($c.Created, 'yyyy-MM-dd', $null)).Days } catch { } }
  if ($refs -ge 2 -and $age -ge 14) { $tiers['常青']++ }
  elseif ($age -lt 7 -and $refs -eq 0) { $tiers['草稿']++ }
  else { $tiers['生效']++ }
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

# ---- 4. 快线（EPG）红线，2026-12-13 ----
# 快线是原始证据层，不是结论层：字段齐、体积小、不出链、不进核。
$fastRoot = Join-Path $memDir 'fast'
$fastCount = 0
if (Test-Path -LiteralPath $fastRoot) {
  foreach ($f in (Get-ChildItem -LiteralPath $fastRoot -Recurse -File -Filter 'f*.md')) {
    if ($f.BaseName -notmatch '^f\d{1,3}-') { $problems.Add("快线文件名不是 fNNN-短名：$($f.BaseName)"); continue }
    $fastCount++
    $kb = $f.Length / 1KB
    if ($kb -gt 2) { $problems.Add(("快线事件超限：{0} = {1:N2} KB > 2 KB" -f $f.BaseName, $kb)) }
    $t = [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8)
    if ($t -notmatch '(?m)^---\r?$') { $problems.Add("快线事件缺 frontmatter：$($f.BaseName)"); continue }
    foreach ($k in @('type', 'tier', 'seq', 'id', 'topic_guess', 'created', 'source')) {
      if ($t -notmatch ('(?m)^' + $k + ':\s*\S')) { $problems.Add("快线事件缺字段 $k：$($f.BaseName)") }
    }
    if ($t -notmatch '(?m)^tier:\s*fast\s*$') { $problems.Add("快线事件 tier 不是 fast：$($f.BaseName)") }
    if ($t -match '\[\[') { $problems.Add("快线事件不许出链（会污染引用计数与晋级）：$($f.BaseName)") }
    if ($t -match '(?m)^id:\s*(f\d+)') {
      $fid = $Matches[1]
      if ($t -match '(?m)^seq:\s*(\d+)' -and ([int]$Matches[1] -ne [int]($fid.Substring(1)))) {
        $problems.Add("快线事件 seq 与 id 不一致：$($f.BaseName)")
      }
    }
  }
  if (@($coreLines) -match '(?m)^-\s.*\bf\d+\b') { $problems.Add('核里引用了快线事件（核只许指向慢线生效卡）') }
}

# ---- 汇总 ----
$status = 'OK'
if ($problems.Count -gt 0) { $status = 'FAIL' }
$summary = [pscustomobject]@{
  结论 = $status
  核 = ('{0} 条  {1:N2} KB  (≤ {2} KB / ≤ {3} 条)' -f $entries.Count, $coreKB, $CoreMaxKB, $CoreMaxEntries)
  卡 = ('{0} 张  最重 {1:N2} KB  (≤ {2} KB)' -f $cards.Count, ($cards | Measure-Object KB -Maximum).Maximum, $CardMaxKB)
  快线 = ('{0} 件（EPG 层，不进核）' -f $fastCount)
  索引 = ('{0:N2} KB + 最重 {1:N2} KB = {2:N2} KB  (≤ {3} KB)' -f $idxKB, $heaviest, $readTotal, $ReadBudgetKB)
  层级 = ('常青 {0} / 生效 {1} / 草稿 {2}' -f $tiers['常青'], $tiers['生效'], $tiers['草稿'])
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
  "  层级    $($summary.层级)"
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