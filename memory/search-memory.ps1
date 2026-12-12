#Requires -Version 7.0
<#
.SYNOPSIS
  记忆检索：在 memory\cards\ 里按「标题 / 别名 / 关键词 / 正文」找卡；只回锚点 + 结论一行，不整卡回吐。

.DESCRIPTION
  2026-12-12 记忆改成「一卡一条」（wiki 卡形态）后，检索从「先核、再索引、再卷」变成：
  - 普通查询：扫 cards\ 的 frontmatter（title / aliases / keywords / topic）+ 正文，空格切词、AND 语义
  - -CoreOnly：只查 home.md 的常驻结论行（快，用于「这规矩是什么」这类问题）
  - -Digest：不切词，改用卡自报的 keywords 打分（OR 语义、恒 exit 0），专供一整句任务描述，派单与体检用它
  - 命中输出 `[e56] 卡标题`；`-Raw` 才打印整张卡
  - 排序（2026-12-12 落地）：生效在前、仅历史次之、已被取代一律垫底；同层按「分数 + 引用加成」排，
    同分新卡优先。引用数 = 被几张卡 `[[链接]]` 指向，进核再 +1 —— 这就是「晋级」在检索侧的体现：
    被反复引用的卡越查越靠前，被取代的卡再像也不抢答。

  锚点兼容：`e56`（卡 id）、`05#e56`（旧卷号写法，现在是 alias）都能命中同一张卡。

.PARAMETER Query
  关键词。空格分隔多个词＝全部都要命中（AND）；`-Query e56` 可按卡号直取。

.PARAMETER Topic
  收窄主题（frontmatter 的 topic）：骨架/路由/闸门/护栏/副本/仓库/记忆/环境/工具/纪律/事故/账本/闭环/验收/备份。

.PARAMETER Status
  收窄状态：生效 / 已被取代 / 仅历史。

.PARAMETER Since
  只回该日期（含）之后的卡，形如 2026-12-01。

.PARAMETER Max
  最多回几条，默认 5。宁可让你二次收窄，也不一次糊一大片。

.PARAMETER Raw
  回原文：打印命中第一条的整张卡（仍受 -Max 的「取第一条」约束）。

.PARAMETER CoreOnly
  只查核（home.md 的常驻结论行），不碰卡片。

.PARAMETER Digest
  派单器专用的紧凑块（dispatch.ps1 / run.ps1 强制执行）：OR 语义、每条只回一行、无命中或参数为空也 exit 0。

.EXAMPLE
  pwsh memory\search-memory.ps1 -Query "脱敏 推送"
  pwsh memory\search-memory.ps1 -Query "e56" -Raw
  pwsh memory\search-memory.ps1 -Query "哈希" -Topic 副本 -Max 3

.OUTPUTS
  退出码：0 有命中（-Digest 恒 0）；1 无命中；2 参数或路径不对。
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
$cardsRoot = Join-Path $memDir 'cards'
$homePath = Join-Path $memDir 'home.md'
if (-not (Test-Path -LiteralPath $cardsRoot)) { [Console]::Error.WriteLine("缺记忆卡目录：$cardsRoot"); exit 2 }
if (-not (Test-Path -LiteralPath $homePath)) { [Console]::Error.WriteLine("缺核：$homePath"); exit 2 }

$sinceDate = ''
if ($Since) { try { $null = [datetime]::ParseExact($Since, 'yyyy-MM-dd', $null); $sinceDate = $Since } catch { [Console]::Error.WriteLine("-Since 格式应为 yyyy-MM-dd：$Since"); exit 2 } }
if ($Status -and $Status -notin @('生效', '已被取代', '仅历史', 'superseded')) {
  [Console]::Error.WriteLine("-Status 只认 生效 / 已被取代 / 仅历史：$Status")
  exit 2
}

# ---- 读卡 ----
$cards = @()
foreach ($f in (Get-ChildItem -LiteralPath $cardsRoot -Recurse -File -Filter '*.md')) {
  $text = [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8)
  $fm = @{}; $aliases = @(); $keywords = @(); $body = ''
  if ($text -match '(?s)^---\r?\n(.*?)\r?\n---\r?\n?(.*)$') {
    $fmText = $Matches[1]; $body = $Matches[2]
    foreach ($ln in ($fmText -split "`r?`n")) {
      if ($ln -match '^([a-z_]+):\s*(.*)$') {
        $k = $Matches[1]; $v = $Matches[2].Trim()
        if ($k -in @('aliases', 'keywords', 'tags')) {
          $arr = @($v.Trim('[', ']') -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
          if ($k -eq 'aliases') { $aliases = $arr }
          if ($k -eq 'keywords') { $keywords = $arr }
          $fm[$k] = ($arr -join ' ')
        } else { $fm[$k] = $v }
      }
    }
  }
  if (-not $fm['card_id']) { continue }
  $cards += [pscustomobject]@{
    Id = $fm['card_id']; Base = $f.BaseName; Path = $f.FullName
    Title = $fm['title']; Topic = $fm['topic']; Status = $fm['status']; Date = $fm['created']
    Aliases = $aliases; Keywords = $keywords; Body = $body; Refs = 0; InCore = $false
    Text = (($fm['title']) + ' ' + ($aliases -join ' ') + ' ' + ($keywords -join ' ') + ' ' + $body)
  }
}

# ---- 引用数与核引用：晋级判据的机械口径（2026-12-12） ----
# 层级不手填，按事实算：被几张卡 [[链接]] 引用 + 是否进核 + 存在多久。手填的分级一定会僵在某一级。
$refCount = @{}
foreach ($c in $cards) {
  foreach ($m in [regex]::Matches($c.Body, '\[\[([^\]\|#]+)')) {
    $t = $m.Groups[1].Value.Trim()
    if ($t -match '^\d{4}-\d{2}-\d{2}$' -or $t -eq $c.Base) { continue }
    if ($refCount.ContainsKey($t)) { $refCount[$t]++ } else { $refCount[$t] = 1 }
  }
}
$coreIds = @()
foreach ($ln in (Get-Content -LiteralPath $homePath -Encoding UTF8)) {
  if ($ln -match '→\s(?:\d{2}#)?(e\d+)\s*$') { $coreIds += $Matches[1] }
}
foreach ($c in $cards) {
  if ($refCount.ContainsKey($c.Base)) { $c.Refs = $refCount[$c.Base] }
  if ($coreIds -contains $c.Id) { $c.InCore = $true }
}

# 排序口径（README「过滤口径」那条契约的实现）：状态分层在前，分数与引用加成在后，同分新卡优先。
function Get-StatusRank($s) { if ($s -eq 'superseded') { return 2 } elseif ($s -eq '仅历史') { return 1 } else { return 0 } }
function Get-PromoteBoost($c) { $b = 0; if ($c.InCore) { $b += 1 }; if ($c.Refs -ge 2) { $b += 1 }; return $b }

# ---- 过滤 ----
if ($Topic) { $cards = @($cards | Where-Object { $_.Topic -like "*$Topic*" }) }
if ($Since) { $cards = @($cards | Where-Object { $_.Date -ge $sinceDate }) }
if ($Status) {
  $want = switch ($Status) { '已被取代' { 'superseded' } 'superseded' { 'superseded' } default { $Status } }
  $cards = @($cards | Where-Object { $_.Status -eq $want })
}

function Get-StatusFlag($s) {
  if ($s -eq 'superseded') { return '（已被取代）' }
  if ($s -eq '仅历史') { return '（仅历史）' }
  return ''
}

# ---- 核：只查 home.md 的结论行 ----
if ($CoreOnly) {
  $terms = @($Query -split '\s+' | Where-Object { $_ })
  $hits = @()
  foreach ($ln in (Get-Content -LiteralPath $homePath -Encoding UTF8)) {
    if ($ln -notmatch '^-\s') { continue }
    $ok = $true
    foreach ($t in $terms) { if (-not $ln.ToLower().Contains($t.ToLower())) { $ok = $false; break } }
    if ($ok) { $hits += $ln }
  }
  if ($hits.Count -eq 0) { "无足够相关条目"; exit $(if ($Digest) { 0 } else { 1 }) }
  "核里命中 $($hits.Count) 条："
  $hits | Select-Object -First $Max | ForEach-Object { $_ }
  exit 0
}

$scored = @()

if ($Digest) {
  $q = $Query.ToLower()
  foreach ($c in $cards) {
    $hit = @()
    foreach ($k in $c.Keywords) {
      $kl = $k.ToLower()
      if ($kl.Length -ge 2 -and $q.Contains($kl)) { $hit += $k }
    }
    if ($c.Title -and $q.Contains($c.Title.ToLower())) { $hit += '标题' }
    foreach ($a in $c.Aliases) { if ($a -match '^e\d+$' -and $q.Contains($a.ToLower())) { $hit += $a } }
    if ($hit.Count -gt 0) { $scored += [pscustomobject]@{ Card = $c; Score = ($hit.Count * 10); Hit = $hit } }
  }
  $scored = @($scored | Sort-Object @{Expression={Get-StatusRank $_.Card.Status}}, @{Expression={-($_.Score + (Get-PromoteBoost $_.Card))}}, @{Expression={$_.Card.Date}; Descending=$true} | Select-Object -First $Max)
  if ($scored.Count -eq 0) { "无足够相关条目"; exit 0 }
  "命中 $($scored.Count) 条，按相关度取前 $($scored.Count) 条"
  foreach ($s in $scored) {
    $kw = ($s.Hit | Select-Object -First 3) -join '+'
    "- [$($s.Card.Id)] $($s.Card.Title)`u{3000}（关键词：$kw）"
  }
  exit 0
}

$tokens = @($Query -split '\s+' | Where-Object { $_ })

# 直取：查询形如 e56 / 05#e56 时按 id / alias 精确命中，不参与打分（避免被别卡正文里的链接带跑）
if ($tokens.Count -eq 1 -and $tokens[0] -match '^(?:\d{2}#)?(e\d+)$') {
  $wantId = $Matches[1]
  $hitCards = @($cards | Where-Object { $_.Id -eq $wantId -or $_.Aliases -contains $wantId -or $_.Aliases -contains $tokens[0] })
  if ($hitCards.Count -eq 0) { "无足够相关条目"; exit 1 }
  if ($Raw) {
    $one = $hitCards[0]
    "—— [$($one.Id)] $($one.Title) ——"
    Get-Content -LiteralPath $one.Path -Encoding UTF8
  } else {
    foreach ($one in ($hitCards | Select-Object -First $Max)) {
      "[$($one.Id)] $($one.Title)$(Get-StatusFlag $one.Status)"
      "    $($one.Base).md · $($one.Date) · 主题 $($one.Topic)"
    }
  }
  exit 0
}

foreach ($c in $cards) {
  $ok = $true; $score = 0
  foreach ($t in $tokens) {
    $tl = $t.ToLower()
    if ($c.Title.ToLower().Contains($tl)) { $score += 3 }
    elseif (($c.Aliases -join ' ').ToLower().Contains($tl)) { $score += 3 }
    elseif (($c.Keywords -join ' ').ToLower().Contains($tl)) { $score += 2 }
    elseif ($c.Text.ToLower().Contains($tl)) { $score += 1 }
    else { $ok = $false; break }
  }
  if ($ok) { $scored += [pscustomobject]@{ Card = $c; Score = $score } }
}

$scored = @($scored | Sort-Object @{Expression={Get-StatusRank $_.Card.Status}}, @{Expression={-($_.Score + (Get-PromoteBoost $_.Card))}}, @{Expression={$_.Card.Date}; Descending=$true})
if ($scored.Count -eq 0) { "无足够相关条目"; exit 1 }

$take = @($scored | Select-Object -First $Max)
if ($Raw) {
  $one = $take[0].Card
  "—— [$($one.Id)] $($one.Title) ——"
  Get-Content -LiteralPath $one.Path -Encoding UTF8
} else {
  "命中 $($scored.Count) 条，显示 $($take.Count) 条（-Max 可调，-Topic/-Since/-Status 可收窄）："
  ""
  foreach ($s in $take) {
    "[$($s.Card.Id)] $($s.Card.Title)$(Get-StatusFlag $s.Card.Status)"
    "    $($s.Card.Base).md · $($s.Card.Date) · 主题 $($s.Card.Topic)"
  }
}
exit 0