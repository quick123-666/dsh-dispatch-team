#Requires -Version 7.0
<#
.SYNOPSIS
  三层记忆检索：先核、再索引、再卷；只回锚点 + 结论一行，不整卷回吐。

.DESCRIPTION
  为什么要这套顺序：核常驻（3.5 KB 内），大部分「现在该怎么做」的问题在核里就有；
  核答不了才查索引定位卷，最后才在卷里按 `### eN` 切块匹配——命中也只回一块的结论行，
  避免把 12 KB 整卷塞回上下文。

  二级命中（-Raw）才给原文块，仍然只给命中的那几块。

.PARAMETER Query
  关键词。空格分隔多个词＝全部都要命中（AND）；`-Query e33` 可按条目号直取。

.PARAMETER Topic
  收窄主题，取自词表：骨架/路由/闸门/护栏/副本/仓库/记忆/技能/环境/工具/纪律/事故/账本/闭环/验收/备份。

.PARAMETER Status
  收窄状态：生效 / 已被取代 / 仅历史。

.PARAMETER Since
  只回该日期（含）之后的条目，形如 2026-12-01。

.PARAMETER Max
  最多回几条，默认 5。宁可让你二次收窄，也不一次糊一大片。

.PARAMETER Raw
  回原文块（仍受 -Max 限制）。

.PARAMETER CoreOnly
  只查核，不碰卷（快，用于「这规矩是什么」这类问题）。

.PARAMETER Digest
  派单器专用的紧凑块（2026-12-11 起被 dispatch.ps1 / run.ps1 强制执行）。
  与普通查询的三点不同，都是为了让「一整句任务描述」也能出提示：
  - 匹配改成 OR（任一关键词命中即算），普通查询是 AND；
  - 每条只回一行「[锚点] 结论」，超过 90 字截断；
  - 无命中、甚至参数为空，也 exit 0（这是钩子，不是查询，不能把调用方卡死）。

.EXAMPLE
  pwsh memory\search-memory.ps1 -Query "中文路径"
  pwsh memory\search-memory.ps1 -Query "哈希" -Topic 副本 -Max 3
  pwsh memory\search-memory.ps1 -Query "e33" -Raw

.OUTPUTS
  退出码：0 有命中；1 无命中；2 参数或路径不对。
#>
[CmdletBinding()]
param(
  [string]$Query = '',
  [string]$Topic = '',
  [string]$Status = '',
  [string]$Since = '',
  [int]$Max = 5,
  [switch]$Raw,
  [switch]$CoreOnly,
  [switch]$Digest
)

$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($Query)) {
  if ($Digest) { Write-Output '（查过：任务描述为空，无可检索关键词）'; exit 0 }
  [Console]::Error.WriteLine('拒绝：必须给 -Query（关键词，多个用空格分隔）。'); exit 2
}
if ($Max -lt 1) { [Console]::Error.WriteLine('-Max 至少 1。'); exit 2 }

$memDir = $PSScriptRoot
$core = Join-Path $memDir 'MEMORY.md'
$idx = Join-Path $memDir 'archive\INDEX.md'
$arcRoot = Join-Path $memDir 'archive'
if (-not (Test-Path -LiteralPath $core)) { [Console]::Error.WriteLine("缺核心记忆：$core"); exit 2 }

# 两种模式两种切词，别混：
#   普通查询 —— 按空格切 + AND（人自己挑词，够用）
#   -Digest  —— 不切词，改用「每条记忆自己的 关键词： 字段」当词典打分（见文件尾 -Digest 分支）。
#               为什么不用 n-gram：中文整句按空格切只剩一个 term（2026-12-11 实测，
#               「这一版评审没过要不要打回去重做」对核里那条「评审 <95 打回」判无命中）；
#               n-gram 切出来又全是「下派」「改一」这种跨词碎块，按命中数打分会让长条目
#               （字多、碎词多）压过真答案（同日实测：该命中的核条目被两条无关长块顶掉）。
#               块头的「关键词」字段 47/47 条都有，是现成的人给词典，比猜词准。
$terms = @($Query -split '\s+' | Where-Object { $_ })
$sinceDate = $null
if ($Since) { try { $sinceDate = [datetime]::ParseExact($Since, 'yyyy-MM-dd', $null) } catch { [Console]::Error.WriteLine("-Since 格式应为 yyyy-MM-dd：$Since"); exit 2 } }
# 状态词表外一律拒：写错一个字就静默返回 0 条，等于把「查过没命中」变成假证据
if ($Status -and $Status -notin @('生效', '已被取代', '仅历史')) {
  [Console]::Error.WriteLine("-Status 只认 生效 / 已被取代 / 仅历史：$Status")
  exit 2
}

function Test-Match {
  param([string]$Text)
  # -Digest 先全收，再由文件尾按「关键词」字段打分筛选：命中判定不靠词表猜，靠条目自报
  if ($Digest) { return $true }
  foreach ($t in $terms) { if ($Text -notmatch [regex]::Escape($t)) { return $false } }
  return $true
}

# 关键词字段：`- 关键词：路由/唯一/角色卡` 或 `中文路径 / stdin / UTF-8`，两种写法都要吃得下
function Get-Keywords([string]$blob) {
  if ($blob -notmatch '(?m)^-\s关键词：(.+)$') { return @() }
  return @(($Matches[1] -split '[\/、,，]') | ForEach-Object { $_.Trim() } | Where-Object { $_.Length -ge 2 })
}

# 去虚字后再比：人写「留个底」，词表是「留底」，只差一个「个」就整个漏掉（2026-12-12 实测）。
# 只对 -Digest 的关键词比对用，普通查询不动——查询是精确语义，去掉虚字反而会误中。
function Get-Norm([string]$s) {
  return ($s -replace '[的了是个一要不会把与和这那些吗呢吧啊么就都还也]', '')
}

$hits = @()
$topicByAnchor = @{}   # "03#e42" -> 记忆；核条目没有主题字段，靠它指向的卷条目判
$kwByAnchor = @{}      # "03#e6" -> 关键词数组；核条目靠它借卷条目的词典来打分

# ---- 第一跳：索引（只在没指定主题时给「去哪卷」的提示）----
# 索引行既无日期/状态，也没有词表主题（它那列是卷名），一旦按 -Topic / -Since / -Status 收窄就必须排除它
if (-not $CoreOnly -and -not $sinceDate -and -not $Status -and -not $Topic -and (Test-Path -LiteralPath $idx)) {
  foreach ($row in (Get-Content -LiteralPath $idx -Encoding UTF8 | Where-Object { $_ -match '^\|' -and $_ -notmatch '^\|\s*-' })) {
    if (Test-Match -Text $row) {
      $hits += [pscustomobject]@{ Layer = '索引'; Anchor = '（卷定位）'; Where = 'archive\INDEX.md'; LineNo = 0; Text = ($row -replace '\s{2,}', ' ').Trim(); Block = $row; Superseded = $false }
    }
  }
}

# ---- 第三跳：卷（按 ### 切块，只取结论行）----
if (-not $CoreOnly) {
  $vols = @(Get-ChildItem -LiteralPath $arcRoot -Recurse -File -Filter '*.md' -ErrorAction SilentlyContinue | Where-Object Name -ne 'INDEX.md')
  foreach ($v in $vols) {
    $lines = Get-Content -LiteralPath $v.FullName -Encoding UTF8
    for ($i = 0; $i -lt $lines.Count; $i++) {
      if ($lines[$i] -notmatch '^###\s+(e\d+)\s+·\s+(.+)$') { continue }
      $id = $Matches[1]; $title = $Matches[2]
      $start = $i
      $block = @($lines[$i])
      $end = $i + 1
      while ($end -lt $lines.Count -and $lines[$end] -notmatch '^###\s') { $block += $lines[$end]; $end++ }
      $blob = $block -join "`n"

      $volNo = ($v.Name -split '-')[0]
      if ($blob -match '主题：(\S+)') { $topicByAnchor["$volNo#$id"] = $Matches[1] }
      $kw = @(Get-Keywords $blob)
      if ($kw.Count -gt 0) { $kwByAnchor["$volNo#$id"] = $kw }

      if (-not (Test-Match -Text $blob)) { continue }
      if ($Topic -and $blob -notmatch "主题：$([regex]::Escape($Topic))(\s|｜|$)") { continue }
      if ($Status) { if ($blob -notmatch "状态：$([regex]::Escape($Status))(\s|｜|$)") { continue } }
      if ($sinceDate) {
        if ($blob -match '\-\s日期：(\d{4}-\d{2}-\d{2})') {
          $d = [datetime]::ParseExact($Matches[1], 'yyyy-MM-dd', $null)
          if ($d -lt $sinceDate) { continue }
        } else { continue }
      }

      $concl = if ($blob -match '\-\s结论：(.+)') { $Matches[1].Trim() } else { $title }
      $volNo = ($v.Name -split '-')[0]
      $eTopic = if ($blob -match '主题：(\S+)') { $Matches[1] } else { '' }
      $hits += [pscustomobject]@{
        Layer = '卷'; Anchor = "$volNo#$id"; Where = "archive\$($v.Directory.Name)\$($v.Name)"
        LineNo = $start + 1; Text = $(if ($title -eq $concl) { $title } else { "$title —— $concl" }); Block = ($block -join "`n").TrimEnd(); Superseded = ($blob -match '状态：已被取代'); Keywords = $kw; Topic = $eTopic
      }
      $i = $end - 1
    }
  }
}

# ---- 第三跳：核（-Since / -Status 对核条目同样生效；-Topic 按锚点所在卷的主题判）----
foreach ($line in (Get-Content -LiteralPath $core -Encoding UTF8)) {
  if ($line -notmatch '^-\s') { continue }
  if (-not (Test-Match -Text $line)) { continue }
  if ($line -notmatch '^-\s(\d{4}-\d{2}-\d{2})\s\[([^\]]+)\]\s(.+)$') { continue }
  $eDate = $Matches[1]; $eStatus = $Matches[2]; $eBody = $Matches[3]
  if ($Status -and $eStatus -ne $Status) { continue }
  if ($sinceDate -and [datetime]::ParseExact($eDate, 'yyyy-MM-dd', $null) -lt $sinceDate) { continue }
  $anchor = ''
  if ($eBody -match '(\d{2})#(e\d+)') { $anchor = "$($Matches[1])#$($Matches[2])" }
  if ($Topic) {
    # 判不出主题就剔除，不静默放行（否则 -Topic 在核这一层形同虚设）
    if (-not $anchor -or -not $topicByAnchor.ContainsKey($anchor) -or $topicByAnchor[$anchor] -ne $Topic) { continue }
  }
  # 核条目自己没有 关键词 字段：借它指向的卷条目的词典，再把正文里 ≥4 字的连续中文段当补充词
  $kw = @()
  if ($anchor -and $kwByAnchor.ContainsKey($anchor)) { $kw += $kwByAnchor[$anchor] }
  foreach ($seg in ($eBody -split '[^\p{IsCJKUnifiedIdeographs}A-Za-z0-9]+')) {
    if ($seg.Length -ge 4) { $kw += $seg }
  }
  $hits += [pscustomobject]@{
    Layer = '核'; Anchor = $(if ($anchor) { $anchor } else { '（无锚点）' }); Where = 'MEMORY.md'; LineNo = 0
    Text = $eBody; Block = $line.Trim(); Superseded = ($eStatus -eq '已被取代'); Keywords = @($kw | Select-Object -Unique)
    Topic = $(if ($anchor -and $topicByAnchor.ContainsKey($anchor)) { $topicByAnchor[$anchor] } else { '' })
  }
}

# ---- -Digest：给派单器的一行一条，恒 exit 0 ----
if ($Digest) {
  # 打分 = 命中关键词的长度之和（长词更具体，权重更高）。
  # 门槛 3：一个 ≥3 字的词，或两个 2 字词，才算「这条跟任务有关」，滤掉只沾一个常用二字的。
  # 索引行不参与（它没有条目，只是「去哪卷」的目录）。
  # 两个通道打分：
  #   ① 主题命中 +3 —— 主题来自固定词表（闸门/副本/记忆…），是「这条属于哪类任务」的粗分类，最稳；
  #   ② 关键词命中 +词长 —— 长词更具体，加权更高；关键词普遍很短（「评审/95/blocker」），
  #      所以门槛定 2：命中一个二字词就算相关，靠排序和 -Max 3 收口，不靠阈值硬卡。
  # 索引行不参与（它没有条目，只是「去哪卷」的目录）。
  $scored = @()
  $qNorm = Get-Norm $Query
  foreach ($h in $hits) {
    if ($h.Layer -eq '索引') { continue }
    $score = 0
    $why = @()
    if ($h.Topic -and $Query.IndexOf($h.Topic, [StringComparison]::OrdinalIgnoreCase) -ge 0) { $score += 3; $why += "主题:$($h.Topic)" }
    foreach ($k in @($h.Keywords)) {
      if (-not $k) { continue }
      $kN = Get-Norm $k
      $hit = ($Query.IndexOf($k, [StringComparison]::OrdinalIgnoreCase) -ge 0) -or
             ($kN.Length -ge 2 -and $qNorm.IndexOf($kN, [StringComparison]::OrdinalIgnoreCase) -ge 0)
      if ($hit) { $score += $k.Length; $why += $k }
    }
    if ($score -lt 2) { continue }
    $scored += [pscustomobject]@{ Hit = $h; Score = $score; Matched = (($why | Select-Object -Unique) -join '+') }
  }
  if ($scored.Count -eq 0) {
    Write-Output "（查过记忆：无足够相关条目（任务句既没命中主题、也没命中条目关键词），按无先例处理）"
    exit 0
  }
  # 去重：核条目和它指向的卷条目是同一件事（核那条写着「→ 03#e6」），
  # 同时出现等于白占一格。同锚点留核那条——那是常驻层口径，卷是全文。
  $byAnchor = @{}
  foreach ($s in ($scored | Sort-Object @{ Expression = { if ($_.Hit.Layer -eq '核') { 0 } else { 1 } } }, @{ Expression = { - $_.Score } })) {
    $key = if ($s.Hit.Anchor -match '^\d{2}#e\d+$') { $s.Hit.Anchor } else { "x-$([guid]::NewGuid())" }
    if (-not $byAnchor.ContainsKey($key)) { $byAnchor[$key] = $s }
  }
  $scored = @($byAnchor.Values)
  $pick = @($scored |
    Sort-Object @{ Expression = { if ($_.Hit.Superseded) { 1 } else { 0 } } }, @{ Expression = { - $_.Score } }, @{ Expression = { if ($_.Hit.Layer -eq '核') { 0 } else { 1 } } } |
    Select-Object -First $Max)
  Write-Output "命中 $($scored.Count) 条，按相关度取前 $($pick.Count) 条"
  foreach ($p in $pick) {
    $h = $p.Hit
    # 核条目自带「→ 03#e6」这种指向，不能让它冒充卷锚点：标成 核→03#e6，一眼看出这是常驻层结论
    $tag = if ($h.Layer -eq '核') { if ($h.Anchor -match '^\d{2}#e\d+$') { "核→$($h.Anchor)" } else { '核' } } else { $h.Anchor }
    $line = ($h.Text -replace '\s+', ' ').Trim()
    if ($line.Length -gt 90) { $line = $line.Substring(0, 90) + '…' }
    Write-Output "- [$tag] $line　（关键词：$($p.Matched)）"
  }
  exit 0
}

if ($hits.Count -eq 0) {
  Write-Output "无命中：$Query"
  exit 1
}

# 未被取代优先；-Raw 时卷优先（要原文就得给块，核心条目没有块）；否则核优先（当前有效口径）
$coreRank = if ($Raw) { 1 } else { 0 }
$volRank  = if ($Raw) { 0 } else { 1 }
$ordered = @($hits | Sort-Object `
    @{ Expression = { if ($_.Superseded) { 1 } else { 0 } } }, `
    @{ Expression = { if ($_.Layer -eq '核') { $coreRank } elseif ($_.Layer -eq '卷') { $volRank } else { 2 } } }, `
    @{ Expression = { $_.Anchor } })
$shown = $ordered | Select-Object -First $Max

Write-Output "命中 $($hits.Count) 条，显示 $($shown.Count) 条（-Max 可调，-Topic/-Since 可收窄）："
Write-Output ''
foreach ($h in $shown) {
  if ($Raw -and $h.Layer -eq '卷') {
    Write-Output "[$($h.Anchor)] $($h.Where) 第 $($h.LineNo) 行"
    Write-Output $h.Block
    Write-Output ''
  } else {
    $tail = if ($h.LineNo -gt 0) { " · 第 $($h.LineNo) 行" } else { '' }
    Write-Output "[$($h.Layer)] $($h.Anchor)$tail"
    Write-Output "    $($h.Text)"
    if ($h.Layer -eq '卷') { Write-Output "    → Read `"$($h.Where)`" -Offset $($h.LineNo)" }
    Write-Output ''
  }
}

exit 0


