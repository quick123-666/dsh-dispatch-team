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

# -Digest：一整句任务描述会被 AND 语义卡死（非要每个词都出现才算命中），
# 所以只取前 8 个像词的关键词，并改成 OR。普通查询维持 AND。
$terms = @($Query -split '\s+' | Where-Object { $_ })
if ($Digest) {
  $terms = @($terms | Where-Object { $_.Length -ge 2 -and $_ -match '[\p{L}\p{N}]' } | Select-Object -Unique -First 8)
  if ($terms.Count -eq 0) { Write-Output '（查过：任务描述里没有可用关键词）'; exit 0 }
}
$sinceDate = $null
if ($Since) { try { $sinceDate = [datetime]::ParseExact($Since, 'yyyy-MM-dd', $null) } catch { [Console]::Error.WriteLine("-Since 格式应为 yyyy-MM-dd：$Since"); exit 2 } }
# 状态词表外一律拒：写错一个字就静默返回 0 条，等于把「查过没命中」变成假证据
if ($Status -and $Status -notin @('生效', '已被取代', '仅历史')) {
  [Console]::Error.WriteLine("-Status 只认 生效 / 已被取代 / 仅历史：$Status")
  exit 2
}

function Test-Match {
  param([string]$Text)
  if ($Digest) {
    foreach ($t in $terms) { if ($Text -match [regex]::Escape($t)) { return $true } }
    return $false
  }
  foreach ($t in $terms) { if ($Text -notmatch [regex]::Escape($t)) { return $false } }
  return $true
}

$hits = @()
$topicByAnchor = @{}   # "03#e42" -> 记忆；核条目没有主题字段，靠它指向的卷条目判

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
      $hits += [pscustomobject]@{
        Layer = '卷'; Anchor = "$volNo#$id"; Where = "archive\$($v.Directory.Name)\$($v.Name)"
        LineNo = $start + 1; Text = $(if ($title -eq $concl) { $title } else { "$title —— $concl" }); Block = ($block -join "`n").TrimEnd(); Superseded = ($blob -match '状态：已被取代')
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
  $hits += [pscustomobject]@{
    Layer = '核'; Anchor = $(if ($anchor) { $anchor } else { '（无锚点）' }); Where = 'MEMORY.md'; LineNo = 0
    Text = $eBody; Block = $line.Trim(); Superseded = ($eStatus -eq '已被取代')
  }
}

# ---- -Digest：给派单器的一行一条，恒 exit 0 ----
if ($Digest) {
  if ($hits.Count -eq 0) {
    Write-Output "（查过记忆：无命中「$(($terms -join ' ') )」，按无先例处理）"
    exit 0
  }
  $pick = @($hits |
    Sort-Object @{ Expression = { if ($_.Superseded) { 1 } else { 0 } } }, @{ Expression = { if ($_.Layer -eq '核') { 0 } else { 1 } } } |
    Select-Object -First $Max)
  Write-Output "命中 $($hits.Count) 条，取前 $($pick.Count) 条（查过记忆，非空即是结论）"
  foreach ($h in $pick) {
    $line = ($h.Text -replace '\s+', ' ').Trim()
    if ($line.Length -gt 90) { $line = $line.Substring(0, 90) + '…' }
    Write-Output "- [$($h.Anchor)] $line"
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


