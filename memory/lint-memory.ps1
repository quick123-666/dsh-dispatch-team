#Requires -Version 7.0
<#
.SYNOPSIS
  记忆体检：核 / 卷 / 索引四条红线 + 块头字段 + 锚点可解析。

.DESCRIPTION
  阈值全部借 kb-project-spec-tables 的体积口径，不另造数：
  - 核（常驻）≤ 3.5 KB，≤ 30 条，单条 ≤ 70 字（含日期与锚点，判据是整行长度）
  - 单卷 ≤ 12 KB（整份读一次的上限）
  - 索引 + 最重卷 ≤ 12 KB（单次读入）
  - 块头字段齐全（日期 / 状态 / 主题 / 关键词 / 结论），状态与主题在词表内
  - 核里每个 `卷#eN` 锚点都能在对应卷找到 `### eN`

.PARAMETER Json
  出机读 JSON。

.PARAMETER CoreMaxKB
  核上限，默认 3.5。

.PARAMETER CoreMaxEntries
  核条目数上限，默认 30（2026-12-12 从 20 上调；体积线 3.5 KB 仍独立生效，条数与体积哪条先到就卡哪条）。

.PARAMETER VolumeMaxKB
  单卷上限，默认 12。

.PARAMETER ReadBudgetKB
  索引 + 最重卷上限，默认 12。

.EXAMPLE
  pwsh memory\lint-memory.ps1
  pwsh memory\lint-memory.ps1 -Json

.OUTPUTS
  退出码：0 全过；1 有红线不过；2 路径缺件。
#>
[CmdletBinding()]
param(
  [switch]$Json,
  [double]$CoreMaxKB = 3.5,
  [int]$CoreMaxEntries = 30,
  [double]$VolumeMaxKB = 12,
  [double]$ReadBudgetKB = 12
)

$ErrorActionPreference = 'Stop'
$memDir = $PSScriptRoot
$core = Join-Path $memDir 'MEMORY.md'
$idx = Join-Path $memDir 'archive\INDEX.md'
$arcRoot = Join-Path $memDir 'archive'

if (-not (Test-Path -LiteralPath $core)) { [Console]::Error.WriteLine("缺核心记忆：$core"); exit 2 }
if (-not (Test-Path -LiteralPath $idx)) { [Console]::Error.WriteLine("缺归档索引：$idx"); exit 2 }

$problems = [System.Collections.Generic.List[string]]::new()
$topics = @('骨架', '决策', '路由', '闸门', '护栏', '副本', '仓库', '记忆', '技能', '环境', '工具', '纪律', '事故', '账本', '闭环', '验收', '备份')
$statuses = @('生效', '已被取代', '仅历史')

# ---- 1. 核 ----
$coreBytes = (Get-Item -LiteralPath $core).Length
$coreKB = $coreBytes / 1KB
if ($coreKB -gt $CoreMaxKB) { $problems.Add(("核超限：{0:N2} KB > {1} KB —— 把结论降级进卷，核只留锚点" -f $coreKB, $CoreMaxKB)) }

$coreLines = Get-Content -LiteralPath $core -Encoding UTF8
$entries = @($coreLines | Where-Object { $_ -match '^-\s' })
if ($entries.Count -gt $CoreMaxEntries) { $problems.Add("核条目超限：$($entries.Count) 条 > $CoreMaxEntries 条") }

$anchors = @()
foreach ($e in $entries) {
  if ($e.Length -gt 70) { $problems.Add("核条目过长（$($e.Length) 字，上限 70 含日期与锚点）：$($e.Substring(0, [Math]::Min(40, $e.Length)))…") }
  if ($e -notmatch '^-\s\d{4}-\d{2}-\d{2}\s\[(生效|已被取代|仅历史)\]\s(.+?)\s→\s(\d{2})#e(\d+)$') {
    $problems.Add("核条目格式不对（要 `- 日期 [状态] 结论 → 卷#eN`）：$($e.Substring(0, [Math]::Min(40, $e.Length)))…")
    continue
  }
  $anchors += [pscustomobject]@{ Vol = $Matches[3]; No = [int]$Matches[4]; Line = $e }
}

# ---- 2. 卷 ----
$vols = @(Get-ChildItem -LiteralPath $arcRoot -Recurse -File -Filter '*.md' -ErrorAction SilentlyContinue | Where-Object Name -ne 'INDEX.md')
if ($vols.Count -eq 0) { $problems.Add('一个归档卷都没有：先按 memory\README.md 建卷') }

foreach ($v in $vols) {
  $kb = $v.Length / 1KB
  if ($kb -gt $VolumeMaxKB) { $problems.Add(("卷超限：{0} = {1:N2} KB > {2} KB —— 按主题再拆一卷" -f $v.Name, $kb, $VolumeMaxKB)) }

  $text = Get-Content -LiteralPath $v.FullName -Encoding UTF8
  $blocks = 0
  for ($i = 0; $i -lt $text.Count; $i++) {
    if ($text[$i] -notmatch '^###\s+e(\d+)\s') { continue }
    $blocks++
    $head = $text[$i]
    $chunk = @()
    for ($j = $i + 1; $j -lt [Math]::Min($i + 8, $text.Count); $j++) {
      if ($text[$j] -match '^###\s') { break }
      $chunk += $text[$j]
    }
    $blob = $chunk -join "`n"
    foreach ($field in '日期', '状态', '主题', '关键词', '结论') {
      if ($blob -notmatch "$field：\S") { $problems.Add(("{0} 的 {1} 缺「{2}：」字段" -f $v.Name, $head, $field)) }
    }
    if ($blob -match '状态：(\S+)') { if ($statuses -notcontains $Matches[1]) { $problems.Add(("{0} 的 {1} 状态非法：{2}" -f $v.Name, $head, $Matches[1])) } }
    if ($blob -match '主题：(\S+)') { if ($topics -notcontains $Matches[1]) { $problems.Add(("{0} 的 {1} 主题不在词表：{2}" -f $v.Name, $head, $Matches[1])) } }
    # 关键词是检索的唯一词典（-Digest 按它打分），所以它本身要过硬：
    # ≥2 个词（一个词等于没得比）、每个词 ≥2 字（单字会把全库拉进来）、不许重复
    if ($blob -match '(?m)^-\s关键词：(.+)$') {
      $kws = @(($Matches[1] -split '[\/、,，]') | ForEach-Object { $_.Trim() } | Where-Object { $_ })
      if ($kws.Count -lt 2) { $problems.Add(("{0} 的 {1} 关键词少于 2 个：{2}" -f $v.Name, $head, ($kws -join '/'))) }
      $short = @($kws | Where-Object { $_.Length -lt 2 })
      if ($short.Count -gt 0) { $problems.Add(("{0} 的 {1} 关键词有单字词：{2}（会命中过多）" -f $v.Name, $head, ($short -join ','))) }
      $dup = @($kws | Group-Object | Where-Object Count -gt 1 | ForEach-Object Name)
      if ($dup.Count -gt 0) { $problems.Add(("{0} 的 {1} 关键词重复：{2}" -f $v.Name, $head, ($dup -join ','))) }
    }
  }
  if ($blocks -eq 0) { $problems.Add("$($v.Name) 里没有 `### eN` 条目块") }
}

# ---- 3. 索引 + 最重卷 ----
$idxKB = (Get-Item -LiteralPath $idx).Length / 1KB
$heaviest = ($vols | Sort-Object Length -Descending | Select-Object -First 1)
$heaviestKB = if ($heaviest) { $heaviest.Length / 1KB } else { 0 }
if (($idxKB + $heaviestKB) -gt $ReadBudgetKB) {
  $problems.Add(("单次读入超限：索引 {0:N2} KB + 最重卷 {1:N2} KB = {2:N2} KB > {3} KB" -f $idxKB, $heaviestKB, ($idxKB + $heaviestKB), $ReadBudgetKB))
}

# ---- 4. 锚点可解析 ----
foreach ($a in $anchors) {
  $target = $vols | Where-Object { $_.Name -like "$($a.Vol)-*" } | Select-Object -First 1
  if (-not $target) { $problems.Add("核锚点指向不存在的卷：$($a.Vol)（$($a.Line.Substring(0,[Math]::Min(30,$a.Line.Length)))…）"); continue }
  $has = Get-Content -LiteralPath $target.FullName -Encoding UTF8 | Where-Object { $_ -match "^###\s+e$($a.No)\s" }
  if (-not $has) { $problems.Add("核锚点 $($a.Vol)#e$($a.No) 在 $($target.Name) 里找不到") }
}

# ---- 输出 ----
$summary = [pscustomobject]@{
  coreKB       = [math]::Round($coreKB, 2)
  coreEntries  = $entries.Count
  volumes      = $vols.Count
  heaviestKB   = [math]::Round($heaviestKB, 2)
  indexKB      = [math]::Round($idxKB, 2)
  readTotalKB  = [math]::Round($idxKB + $heaviestKB, 2)
  problems     = @($problems)
  ok           = ($problems.Count -eq 0)
}

if ($Json) { $summary | ConvertTo-Json -Depth 4; if ($summary.ok) { exit 0 } else { exit 1 } }

"记忆体检"
"  核      {0} 条  {1:N2} KB  (≤ {2} KB)" -f $summary.coreEntries, $summary.coreKB, $CoreMaxKB
"  卷      {0} 份  最重 {1:N2} KB  (≤ {2} KB)" -f $summary.volumes, $summary.heaviestKB, $VolumeMaxKB
"  索引    {0:N2} KB  单次读入 {1:N2} KB  (≤ {2} KB)" -f $summary.indexKB, $summary.readTotalKB, $ReadBudgetKB
if ($problems.Count -eq 0) {
  "结论：OK"
  exit 0
}
""
"问题 $($problems.Count) 条："
$problems | ForEach-Object { "  - $_" }
exit 1

