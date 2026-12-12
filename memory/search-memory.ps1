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
  [switch]$Digest,
  [switch]$Neighbors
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
$allCards = $cards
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

# ---- 拆词：中文长句没有空格，整句当一个 token 必然查空（2026-12-12，借鉴 Schema-Mem 的 K_q=LLM(q)，这里做成确定性版本） ----
function Split-QueryTerms([string]$q) {
  $s = [regex]::Replace($q, '[，。？！、；：""''「」『』（）【】《》,\.\?!/\\|:;\(\)\[\]<>…—]', ' ')
  $stops = @('怎么办', '怎么样', '为什么', '是什么', '是不是', '有没有', '能不能', '要不要', '会不会', '请问', '到底', '现在', '还是', '还有', '什么', '怎么', '为何', '如何', '哪些', '哪个', '可以', '我们', '他们', '这个', '那个', '然后', '因为', '所以', '但是', '如果', '就是', '已经', '需要', '应该', '时候', '东西', '问题', '情况', '关于', '对于', '以及', '或者', '而且', '不过', '其实', '真的', '老是', '一下', '的', '了', '吗', '呢', '吧', '啊', '呀', '我', '你', '他', '她', '它', '在', '有', '和', '与', '就', '都', '也', '还', '把', '被', '给', '让', '对', '这', '那', '会', '要', '能', '很', '太', '再', '又', '才', '只', '更', '最', '个', '们')
  foreach ($w in $stops) { $s = $s.Replace($w, ' ') }
  return @($s -split '\s+' | Where-Object { $_.Length -ge 2 })
}

# 字符二元组：拆词后仍可能切不开（如「关键词写得太泛」），用 2-gram 覆盖率兜底，治「整句查空」
function Get-Bigrams([string]$s) {
  $plain = [regex]::Replace($s.ToLower(), '[^\p{L}\p{N}]', '')
  $bg = @()
  for ($i = 0; $i -lt $plain.Length - 1; $i++) { $bg += $plain.Substring($i, 2) }
  return @($bg | Select-Object -Unique)
}

# 单个词块打分：命中返回 3/2/1，未命中返回 0；长块用自身 2-gram 六成命中兜底
function Test-TermHit([string]$t, [string]$title, [string]$kw, [string]$text) {
  $tl = $t.ToLower()
  if ($title.Contains($tl)) { return 3 }
  if ($kw.Contains($tl)) { return 2 }
  if ($text.Contains($tl)) { return 1 }
  $tb = @(Get-Bigrams $tl)
  if ($tb.Count -gt 0) {
    $h = 0; foreach ($b in $tb) { if ($text.Contains($b)) { $h++ } }
    if (($h / $tb.Count) -ge 0.6) { return 1 }
  }
  return 0
}

$terms = @(Split-QueryTerms $Query)
$qBigrams = @(Get-Bigrams $Query)
$bgTotal = $qBigrams.Count
$strictHits = @()
$fuzzyHits = @()

foreach ($c in $cards) {
  $ct = $c.Text.ToLower()
  # tier 3：原拼写整句 token 全中（最严，行为与改造前一致）
  $okStrict = $true; $scoreStrict = 0
  foreach ($t in $tokens) {
    $tl = $t.ToLower()
    if ($c.Title.ToLower().Contains($tl)) { $scoreStrict += 3 }
    elseif (($c.Aliases -join ' ').ToLower().Contains($tl)) { $scoreStrict += 3 }
    elseif (($c.Keywords -join ' ').ToLower().Contains($tl)) { $scoreStrict += 2 }
    elseif ($ct.Contains($tl)) { $scoreStrict += 1 }
    else { $okStrict = $false; break }
  }
  # tier 2：拆词后内容块的覆盖率（中文长问句里总有一两个词不落在卡上，全中太严，用覆盖率）
  $termHit = 0; $scoreSplit = 0
  $kw = ($c.Keywords -join ' ').ToLower()
  $ttl = $c.Title.ToLower()
  foreach ($t in $terms) {
    $h = Test-TermHit $t $ttl $kw $ct
    if ($h -gt 0) { $termHit++; $scoreSplit += $h }
  }
  $termCover = if ($terms.Count -gt 0) { $termHit / $terms.Count } else { 0 }
  # tier 1：2-gram 覆盖率，治「拆词后每个块都切不准」的句子
  $cover = 0.0
  if ($bgTotal -gt 0) {
    $hit = 0; foreach ($b in $qBigrams) { if ($ct.Contains($b)) { $hit++ } }
    $cover = $hit / $bgTotal
  }
  if ($okStrict) { $strictHits += [pscustomobject]@{ Card = $c; Score = $scoreStrict; Tier = 3 } }
  elseif ($termCover -ge 0.6) { $fuzzyHits += [pscustomobject]@{ Card = $c; Score = [int]($termCover * 100) + $scoreSplit; Tier = 2 } }
  elseif (($cover * 0.6 + $termCover * 0.4) -ge 0.10) { $fuzzyHits += [pscustomobject]@{ Card = $c; Score = [int](($cover * 0.6 + $termCover * 0.4) * 100) + $scoreSplit; Tier = 1 } }
}

# 严格命中有结果就只回严格结果（多词 AND 语义不许被拆词稀释）；全空才走拆词/2-gram 兜底。
# 这条边界是测试台 Q2「多词半命中→无」逼出来的：兜底只能救「查空」，不能把不该中的卡顶上来。
# 边界：查询里显式打了空格、且每个词都是短关键词（≤5 字）＝用户在指定 AND 条件，只走严格匹配，
# 兜底不许把不该中的卡顶上来（测试台 Q2）。像「mustMatch 现在到底要登记几件」这种词里夹英文的长句，
# 本质还是句子，允许兜底。
$longTok = @($tokens | Where-Object { $_.Length -ge 6 }).Count -gt 0
$allowFuzzy = ($tokens.Count -le 1) -or $longTok
$scored = if ($strictHits.Count -gt 0 -or -not $allowFuzzy) { @($strictHits) } else { @($fuzzyHits) }

$scored = @($scored | Sort-Object @{Expression={Get-StatusRank $_.Card.Status}}, @{Expression={-$_.Tier}}, @{Expression={-($_.Score + (Get-PromoteBoost $_.Card))}}, @{Expression={$_.Card.Date}; Descending=$true})
if ($scored.Count -eq 0) { "无足够相关条目"; exit 1 }

$take = @($scored | Select-Object -First $Max)
if ($Raw) {
  $one = $take[0].Card
  "—— [$($one.Id)] $($one.Title) ——"
  Get-Content -LiteralPath $one.Path -Encoding UTF8
} else {
  "命中 $($scored.Count) 条，显示 $($take.Count) 条（-Max 可调，-Topic/-Since/-Status 可收窄）："
  ""
  $shown = @()
  foreach ($s in $take) {
    "[$($s.Card.Id)] $($s.Card.Title)$(Get-StatusFlag $s.Card.Status)"
    "    $($s.Card.Base).md · $($s.Card.Date) · 主题 $($s.Card.Topic)"
    $shown += $s.Card.Id
    if ($Neighbors) {
      $sec = ''
      if ($s.Card.Body -match '(?s)##\s*关联\s*\r?\n(.*?)(\r?\n##\s|\z)') { $sec = $Matches[1] }
      $names = @([regex]::Matches($sec, '\[\[([^\]\|#]+)') | ForEach-Object { $_.Groups[1].Value.Trim() })
      $nb = @()
      foreach ($n in $names) {
        if ($n -match '^\d{4}-\d{2}-\d{2}$') { continue }
        $hit = $allCards | Where-Object { $_.Base -eq $n -and $shown -notcontains $_.Id -and $nb -notcontains $_ } | Select-Object -First 1
        if ($hit -and $hit.Status -ne 'superseded') { $nb += $hit }
      }
      foreach ($h in ($nb | Select-Object -First 2)) {
        "    ↳ [$($h.Id)] $($h.Title)（邻居）"
        $shown += $h.Id
      }
    }
  }
}
exit 0