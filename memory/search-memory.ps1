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

.PARAMETER IncludeStale
  也召回「仅历史」卡。默认不召回（退役卡不再抢答，2026-12-13 慢线注入）；按 id 直取不受此限。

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
  [string]$Project = '',
  [string]$Status = '',
  [string]$Since = '',
  [int]$Max = 5,
  [switch]$Raw,
  [switch]$CoreOnly,
  [switch]$Digest,
  [switch]$Neighbors,
  [ValidateSet('slow', 'fast', 'both')][string]$Scope = 'slow',
  [switch]$Explain,
  [switch]$IncludeStale,
  [double]$BetaTime = 1.4,
  [double]$BetaRole = 1.4,
  [double]$BetaConf = 1.4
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
    Title = $fm['title']; Topic = $fm['topic']; Status = $fm['status']; Date = $fm['created']; Updated = $fm['updated']
    Project = $fm['project']; ProjectKey = $fm['project_key']
    Aliases = $aliases; Keywords = $keywords; Body = $body; Refs = 0; InCore = $false
    UseScore = $(if ($fm['use_score']) { [double]$fm['use_score'] } else { 0.0 }); Flags = ([string]$fm['review_flags'])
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
  # use_score / review_flags 由 tools\slow.ps1 写回卡面，这里直接吃（2026-12-13）
  if ($coreIds -contains $c.Id) { $c.InCore = $true }
}

# 排序口径（README「过滤口径」那条契约的实现）：状态分层在前，分数与引用加成在后，同分新卡优先。
function Get-StatusRank($s) { if ($s -eq 'superseded') { return 2 } elseif ($s -eq '仅历史') { return 1 } else { return 0 } }
function Get-PromoteBoost($c) { $b = 0; if ($c.InCore) { $b += 1 }; if ($c.Refs -ge 2) { $b += 1 }; return $b }
# 慢线注入（2026-12-13）：use_score = 命中按 90 天半衰减加权，封顶 15 分，和关键词分同一量级
function Get-UseBoost($c) { $u = 0.0; try { $u = [double]$c.UseScore } catch { $u = 0.0 }; if ($u -le 0) { return 0.0 }; return [math]::Round([math]::Min(15.0, $u * 5.0), 2) }
function Get-FinalScore($s) { return ((([double]$s.Score) + (Get-PromoteBoost $s.Card) + (Get-UseBoost $s.Card)) * [double]$s.Fac) }

# ---- 三因子（GAM：temporal / role / confidence，2026-12-13）----
# 只在同层内乘，不动 Get-StatusRank（作废垫底是硬契约）。默认 β=1.4，可用 -BetaX 调；
# 全设 1.0 等价于关闭，三因子出问题时的第一档降级。
function Test-TimeIntent([string]$q) {
  return ($q -match '今天|昨天|前天|上次|最近|最新|这两天|本周|上周|这个月|上个月|\d{4}[-/年]\d{1,2}')
}
function Test-ConfIntent([string]$q) {
  return ($q -match '判据|验收|证据|凭什么|可靠|算数|对不对|怎么验|验证')
}
function Get-RoleTopics([string]$q) {
  $t = @()
  if ($q -match 'planner|规划|计划|拆解|定方案') { $t += @('决策', '骨架', '验收') }
  if ($q -match 'researcher|调研|检索|查资料|找依据') { $t += @('技能', '环境', '工具', '记忆') }
  if ($q -match 'builder|实现|修改|写法|落代码|动手') { $t += @('事故', '工具', '骨架') }
  if ($q -match 'reviewer|评审|审查|打分|打回') { $t += @('验收', '纪律') }
  if ($q -match 'router|路由|派单|车道|分派') { $t += @('路由', '闸门') }
  if ($q -match '偏好|习惯|风格|我一般|平时|喜欢|讨厌|画像|懂我|怎么给|怎么派|说话') { $t += @('画像') }
  return @($t | Select-Object -Unique)
}
function Get-Factors($c, [string]$q) {
  $ft = 1.0; $fr = 1.0; $fc = 1.0
  if (Test-TimeIntent $q) {
    $age = 999.0
    $stamp = if ($c.Updated) { $c.Updated } else { $c.Date }
    if ($stamp) { try { $age = ((Get-Date) - [datetime]::Parse($stamp)).TotalDays } catch { } }
    if ($age -le 3) { $ft = $BetaTime } elseif ($age -gt 14) { $ft = 1.0 / $BetaTime }
  }
  $roles = @(Get-RoleTopics $q)
  if ($roles.Count -gt 0 -and $roles -contains $c.Topic) { $fr = $BetaRole }
  if ((Test-ConfIntent $q) -and $c.Status -eq '生效') {
    $judge = ''
    if ($c.Body -match '(?ms)##\s*判据\s*\r?\n+(.+?)(\r?\n##\s|\z)') { $judge = $Matches[1].Trim() }
    if ($judge) { $fc = $BetaConf }
  }
  return [pscustomobject]@{ T = $ft; R = $fr; C = $fc; Mul = ($ft * $fr * $fc) }
}

# ---- 双粒度：摘要层（## 一句话）先给，要明细再 -Raw ----
function Get-OneLine([string]$b) {
  if ($b -match '(?ms)##\s*一句话\s*\r?\n+(.+?)(\r?\n##\s|\z)') {
    $s = ($Matches[1].Trim() -replace '\s+', ' ' -replace '[`*]', '')
    if ($s.Length -gt 56) { $s = $s.Substring(0, 56) + '…' }
    return $s
  }
  return ''
}

# ---- 快线（EPG）：未巩固事件只当证据，不当结论 ----
function Show-FastHits([string]$q) {
  $fastRoot = Join-Path $memDir 'fast'
  if (-not (Test-Path -LiteralPath $fastRoot)) { return }
  $absorbedTo = 0
  $stPath = Join-Path $fastRoot '_state.json'
  if (Test-Path -LiteralPath $stPath) { try { $absorbedTo = [int](Get-Content -LiteralPath $stPath -Raw -Encoding UTF8 | ConvertFrom-Json).lastSeq } catch { } }
  $ft = @(Split-QueryTerms $q)
  if ($ft.Count -eq 0) { $ft = @($q) }
  $rows = @()
  foreach ($f in (Get-ChildItem -LiteralPath $fastRoot -Recurse -File -Filter 'f*.md' -ErrorAction SilentlyContinue)) {
    $t = [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8)
    $id = ''; if ($t -match '(?m)^id:\s*(f\d+)') { $id = $Matches[1] }
    $sq = 0; if ($t -match '(?m)^seq:\s*(\d+)') { $sq = [int]$Matches[1] }
    if ($sq -le $absorbedTo) { continue }   # 已巩固进慢线的事件不再当快线报（流水不改，靠游标判）
    $say = ''
    if ($t -match '(?s)##\s*原话\s*\r?\n+(.+?)(\r?\n##\s|\z)') { $say = ($Matches[1].Trim() -replace '\s+', ' ') }
    $hits = 0
    foreach ($x in $ft) { if ($t.ToLower().Contains($x.ToLower())) { $hits++ } }
    if ($hits -gt 0) { $rows += [pscustomobject]@{ Id = $id; Say = $say; Hits = $hits } }
  }
  if ($rows.Count -eq 0) {
    "快线：无命中（未巩固事件里也没有）"
    return
  }
  $take = @($rows | Sort-Object Hits -Descending | Select-Object -First $Max)
  ""
  "快线命中 $($rows.Count) 条（未巩固：只当证据，不当结论）："
  foreach ($r in $take) {
    "[$($r.Id)] （快线·未巩固）"
    "    $($r.Say)"
  }
}

# ---- 慢线度量：记命中（2026-12-13，慢线寿命管理的地基） ----
# 只追加、只存查询哈希不存原文；缺这张流水，退役与晋级都只能拍脑袋。
function Write-HitLog([string[]]$ids) {
  # 只记人查：派单/体检的 -Digest 是机器检索，记进来会把「被流程反复查」当成「人常用」（2026-12-13 实测 e38 被刷 15 次）
  if ($Digest) { return }
  $ids = @($ids | Where-Object { $_ } | Select-Object -Unique)
  if (-not $ids.Count) { return }
  try {
    $hp = Join-Path $memDir '_hits.jsonl'
    $qh = ''
    try {
      $sha = [System.Security.Cryptography.SHA256]::Create()
      $bytes = [Text.Encoding]::UTF8.GetBytes((([string]$Query).ToLower()))
      $qh = ([BitConverter]::ToString($sha.ComputeHash($bytes)) -replace '-', '').Substring(0, 12).ToLower()
    } catch { $qh = '' }
    $row = [pscustomobject]@{ ts = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); cards = $ids; qh = $qh; scope = $Scope; via = 'human' }
    [IO.File]::AppendAllText($hp, (($row | ConvertTo-Json -Compress) + "`n"), (New-Object System.Text.UTF8Encoding($false)))
  } catch { }
}

# ---- 慢线回流：记「查了但没东西」（2026-12-13，第七帽 tend 的输入） ----
# 零命中如果连痕迹都不留，慢线就只能看见"热"，看不见"缺"——每周该补什么就全靠猜。
function Write-GapLog {
  if ($Digest) { return }
  try {
    $gp = Join-Path $memDir '_gaps.jsonl'
    $qh = ''
    try {
      $sha = [System.Security.Cryptography.SHA256]::Create()
      $bytes = [Text.Encoding]::UTF8.GetBytes((([string]$Query).ToLower()))
      $qh = ([BitConverter]::ToString($sha.ComputeHash($bytes)) -replace '-', '').Substring(0, 12).ToLower()
    } catch { $qh = '' }
    # 只留前 24 字，够人认出「问的是什么」，又不至于把整句隐私写进流水（2026-12-13：没摘要的话缺口无法补卡）
    $qBrief = ([string]$Query).Trim() -replace '\s+', ' '
    if ($qBrief.Length -gt 24) { $qBrief = $qBrief.Substring(0, 24) }
    $row = [pscustomobject]@{ ts = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); qh = $qh; q = $qBrief; scope = $Scope }
    [IO.File]::AppendAllText($gp, (($row | ConvertTo-Json -Compress) + "`n"), (New-Object System.Text.UTF8Encoding($false)))
  } catch { }
}
# ---- 过滤 ----
$allCards = $cards
if ($Topic) { $cards = @($cards | Where-Object { $_.Topic -like "*$Topic*" }) }
# 项目归属：默认不筛（单脑单记忆）；给了 -Project 就只留该项目的卡 + 全局卡（project_key=global）
if ($Project) { $cards = @($cards | Where-Object { $_.Project -eq $Project -or $_.ProjectKey -eq $Project -or $_.ProjectKey -eq 'global' }) }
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
    if ($hit.Count -gt 0) {
      if (-not $IncludeStale -and -not $Status -and $c.Status -eq '仅历史') { continue }
      $fx = Get-Factors $c $Query
      $scored += [pscustomobject]@{ Card = $c; Score = ($hit.Count * 10); Hit = $hit; Fac = $fx.Mul; FX = $fx }
    }
  }
  $scored = @($scored | Sort-Object @{Expression={Get-StatusRank $_.Card.Status}}, @{Expression={-(Get-FinalScore $_)}}, @{Expression={$_.Card.Date}; Descending=$true} | Select-Object -First $Max)
  if ($scored.Count -eq 0) { "无足够相关条目"; exit 0 }
  "命中 $($scored.Count) 条，按相关度取前 $($scored.Count) 条"
  foreach ($s in $scored) {
    $kw = ($s.Hit | Select-Object -First 3) -join '+'
    "- [$($s.Card.Id)] $($s.Card.Title)`u{3000}（关键词：$kw）"
  }
  Write-HitLog @($scored | ForEach-Object { $_.Card.Id })
  if ($Scope -eq 'both') { Show-FastHits $Query }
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
      $ol = Get-OneLine $one.Body
      if ($ol) { "    ≈ $ol" }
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

# 只查快线：EPG 层不存在结论，只回证据行
if ($Scope -eq 'fast') {
  $fh = @()
  $fastRoot0 = Join-Path $memDir 'fast'
  if (Test-Path -LiteralPath $fastRoot0) {
    $abs0 = 0
    $st0 = Join-Path $fastRoot0 '_state.json'
    if (Test-Path -LiteralPath $st0) { try { $abs0 = [int](Get-Content -LiteralPath $st0 -Raw -Encoding UTF8 | ConvertFrom-Json).lastSeq } catch { } }
    foreach ($f in (Get-ChildItem -LiteralPath $fastRoot0 -Recurse -File -Filter 'f*.md')) {
      $t = [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8)
      $id = ''; if ($t -match '(?m)^id:\s*(f\d+)') { $id = $Matches[1] }
      $sq0 = 0; if ($t -match '(?m)^seq:\s*(\d+)') { $sq0 = [int]$Matches[1] }
      if ($sq0 -le $abs0) { continue }
      $say = ''
      if ($t -match '(?s)##\s*原话\s*\r?\n+(.+?)(\r?\n##\s|\z)') { $say = ($Matches[1].Trim() -replace '\s+', ' ') }
      $hits = 0; foreach ($x in $terms) { if ($t.ToLower().Contains($x.ToLower())) { $hits++ } }
      if ($hits -gt 0) { $fh += [pscustomobject]@{ Id = $id; Say = $say; Hits = $hits } }
    }
  }
  if ($fh.Count -eq 0) { "无足够相关条目"; exit 1 }
  $take0 = @($fh | Sort-Object Hits -Descending | Select-Object -First $Max)
  "快线命中 $($fh.Count) 条（EPG 层，未巩固）："
  foreach ($r in $take0) { "[$($r.Id)] （快线·未巩固）"; "    $($r.Say)" }
  exit 0
}
$qBigrams = @(Get-Bigrams $Query)
$bgTotal = $qBigrams.Count
$strictHits = @()
$fuzzyHits = @()

foreach ($c in $cards) {
  if (-not $IncludeStale -and -not $Status -and $c.Status -eq '仅历史') { continue }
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
  $fx = Get-Factors $c $Query
  if ($okStrict) { $strictHits += [pscustomobject]@{ Card = $c; Score = $scoreStrict; Tier = 3; Fac = $fx.Mul; FX = $fx } }
  elseif ($termCover -ge 0.6) { $fuzzyHits += [pscustomobject]@{ Card = $c; Score = [int]($termCover * 100) + $scoreSplit; Tier = 2; Fac = $fx.Mul; FX = $fx } }
  elseif (($cover * 0.6 + $termCover * 0.4) -ge 0.10) { $fuzzyHits += [pscustomobject]@{ Card = $c; Score = [int](($cover * 0.6 + $termCover * 0.4) * 100) + $scoreSplit; Tier = 1; Fac = $fx.Mul; FX = $fx } }
}

# 严格命中有结果就只回严格结果（多词 AND 语义不许被拆词稀释）；全空才走拆词/2-gram 兜底。
# 这条边界是测试台 Q2「多词半命中→无」逼出来的：兜底只能救「查空」，不能把不该中的卡顶上来。
# 边界：查询里显式打了空格、且每个词都是短关键词（≤5 字）＝用户在指定 AND 条件，只走严格匹配，
# 兜底不许把不该中的卡顶上来（测试台 Q2）。像「mustMatch 现在到底要登记几件」这种词里夹英文的长句，
# 本质还是句子，允许兜底。
$longTok = @($tokens | Where-Object { $_.Length -ge 6 }).Count -gt 0
$allowFuzzy = ($tokens.Count -le 1) -or $longTok
$scored = if ($strictHits.Count -gt 0 -or -not $allowFuzzy) { @($strictHits) } else { @($fuzzyHits) }

# ---- 画像直连：口语问句 → claim（memory\query-rules.md），命中按 60 分顶上 ----
# 只用于画像卡；项目知识仍走正常检索，避免这里变成第二套索引。
$rulePath = Join-Path $memDir 'query-rules.md'
if (Test-Path -LiteralPath $rulePath) {
  $boost = @{}
  foreach ($ln in (Get-Content -LiteralPath $rulePath -Encoding UTF8)) {
    if ($ln -match '^\s*-\s*(.+?)\s*=>\s*(e\d+)\s*$') {
      $pat = $Matches[1]; $cid = $Matches[2]
      if ($Query -match $pat) { $boost[$cid] = 60 }
    }
  }
  if ($boost.Count -gt 0) {
    $rebuilt = @()
    foreach ($s in $scored) {
      if ($boost.ContainsKey($s.Card.Id)) {
        $rebuilt += [pscustomobject]@{ Card = $s.Card; Score = ([double]$s.Score + $boost[$s.Card.Id]); Tier = $s.Tier; Fac = $s.Fac; FX = $s.FX }
      } else { $rebuilt += $s }
    }
    $have = @{}
    foreach ($s in $rebuilt) { $have[$s.Card.Id] = $true }
    foreach ($cid in $boost.Keys) {
      if ($have.ContainsKey($cid)) { continue }
      $card = $cards | Where-Object { $_.Id -eq $cid -or $_.Aliases -contains $cid } | Select-Object -First 1
      if (-not $card) { continue }
      $fx = Get-Factors $card $Query
      $rebuilt += [pscustomobject]@{ Card = $card; Score = [double]$boost[$cid]; Tier = 3; Fac = $fx.Mul; FX = $fx }
    }
    $scored = $rebuilt
  }
}

$scored = @($scored | Sort-Object @{Expression={Get-StatusRank $_.Card.Status}}, @{Expression={-$_.Tier}}, @{Expression={-(Get-FinalScore $_)}}, @{Expression={$_.Card.Date}; Descending=$true})
if ($scored.Count -eq 0) { Write-GapLog; "无足够相关条目"; exit 1 }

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
    if ($s.Card.Flags) { "    ⚠ 慢线标记：$($s.Card.Flags)" }
    $ol = Get-OneLine $s.Card.Body
    if ($ol) { "    ≈ $ol" }
    "    $($s.Card.Base).md · $($s.Card.Date) · 主题 $($s.Card.Topic)"
    if ($Explain) { "    × 时间{0:N2} × 角色{1:N2} × 置信{2:N2} × 用量+{3:N1} → 分 {4:N1}" -f $s.FX.T, $s.FX.R, $s.FX.C, (Get-UseBoost $s.Card), (Get-FinalScore $s) }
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
Write-HitLog @($take | ForEach-Object { $_.Card.Id })
if ($Scope -eq 'both') { Show-FastHits $Query }
exit 0