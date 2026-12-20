#Requires -Version 7.0
<#
.SYNOPSIS
  蒸馏（寿命管理）：日结算 + 周治理。快线只采集证据，这里管"谁在被用、谁该退、谁能进核"，**蒸馏出的结论直接生效**。

.DESCRIPTION
  分层：L0 事件（memory\fast，只追加）→ L1 卡（memory\cards）→ L2 核（memory\home.md）→ L3 归档（memory\_archive）
  - daily：读 memory\_hits.jsonl（检索命中流水）→ 算每张卡 hit_count_90d / last_hit / cite_count，
    写回卡面 use_* 字段，出 memory\slow\usage.json 与 logs\slow-<日期>.md
  - weekly：退役 / 合并 / 进核 三类**机械可判**的，跑完即生效（不再等 -Apply / -ApplyCore）；
    可能冲突只打标记（语义判断留给人）；要只看提案加 -DryRun
  - 纪律：蒸馏不改卡正文（退役/合并只改 frontmatter 状态）、不删卡；进核后自动重建 AGENTS 注入块，lint 不过就按备份回滚

.PARAMETER Action
  daily（默认）/ weekly

.PARAMETER DryRun
  只看提案不动盘（旧行为）。不给就是直接生效。

.PARAMETER Apply
  兼容旧用法：daily 时写卡面 use_*；不给也照写（除非 -DryRun）。

.PARAMETER HitDays
  命中统计窗口，默认 90 天。

.PARAMETER RetireDays
  退役判据：多久没被命中算"睡了"，默认 90 天。

.PARAMETER MergeThreshold
  合并判据：标题 2-gram Jaccard 下限，默认 0.5。

.EXAMPLE
  pwsh tools\slow.ps1 daily              # 日结算并写回卡面（直接生效）
  pwsh tools\slow.ps1 weekly             # 出提案并当场执行：退役/合并/进核
  pwsh tools\slow.ps1 weekly -DryRun     # 只看提案，不动盘

.OUTPUTS
  退出码：0 正常；1 生效后校验不过（已回滚）；2 参数/路径不对。
#>
[CmdletBinding()]
param(
  [ValidateSet('daily', 'weekly')][string]$Action = 'daily',
  [switch]$DryRun,
  [switch]$Apply,
  [switch]$Json,
  [int]$HitDays = 90,
  [int]$RetireDays = 90,
  [int]$PruneDays = 90,
  [int]$MaxHitRows = 500,
  [switch]$ApplyCore,
  [double]$MergeThreshold = 0.5,
  [int]$QaDays = 30,
  [string]$SessionsRoot = ''
)

# 2026-12-13 口径变更：蒸馏直接生效。默认 Apply=ApplyCore=真，-DryRun 退回"只出提案"。
# 显式传 -Apply / -ApplyCore 仍然被尊重（只为兼容老命令与门禁脚本）。
$explicitApply = $PSBoundParameters.ContainsKey('Apply')
$explicitCore = $PSBoundParameters.ContainsKey('ApplyCore')
if ($DryRun) {
  $Apply = $false; $ApplyCore = $false
} else {
  if (-not $explicitApply) { $Apply = $true }
  if (-not $explicitCore) { $ApplyCore = $true }
}

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$memDir = Join-Path $repo 'memory'
$cardsRoot = Join-Path $memDir 'cards'
$homePath = Join-Path $memDir 'home.md'
$hitsPath = Join-Path $memDir '_hits.jsonl'
$slowDir = Join-Path $memDir 'slow'
$statePath = Join-Path $slowDir '_state.json'
$usagePath = Join-Path $slowDir 'usage.json'
$archiveRoot = Join-Path $memDir '_archive'
$propRoot = Join-Path $repo 'work\slow-proposals'
$logsRoot = Join-Path $repo 'logs'
$utf8 = New-Object System.Text.UTF8Encoding($false)

if (-not (Test-Path -LiteralPath $cardsRoot)) { [Console]::Error.WriteLine("缺卡片目录：$cardsRoot"); exit 2 }
if (-not (Test-Path -LiteralPath $homePath)) { [Console]::Error.WriteLine("缺核：$homePath"); exit 2 }
foreach ($d in @($slowDir, $archiveRoot, $propRoot, $logsRoot)) {
  if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
}

function Get-Bigrams([string]$s) {
  $plain = [regex]::Replace($s.ToLower(), '[^\p{L}\p{N}]', '')
  $bg = [System.Collections.Generic.HashSet[string]]::new()
  for ($i = 0; $i -lt $plain.Length - 1; $i++) { [void]$bg.Add($plain.Substring($i, 2)) }
  return $bg
}

function Get-Jaccard($a, $b) {
  if ($a.Count -eq 0 -or $b.Count -eq 0) { return 0.0 }
  $inter = 0
  foreach ($x in $a) { if ($b.Contains($x)) { $inter++ } }
  $union = $a.Count + $b.Count - $inter
  if ($union -le 0) { return 0.0 }
  return [double]$inter / $union
}

function Read-Card([System.IO.FileInfo]$f) {
  $text = [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8)
  $fm = @{}
  $body = $text
  if ($text -match '(?s)^---\r?\n(.*?)\r?\n---\r?\n?(.*)$') {
    $body = $Matches[2]
    foreach ($ln in ($Matches[1] -split "`r?`n")) {
      if ($ln -match '^([a-zA-Z_]+):\s*(.*)$') { $fm[$Matches[1]] = $Matches[2].Trim() }
    }
  }
  return [pscustomobject]@{
    Path = $f.FullName; Base = $f.BaseName; Fm = $fm; Body = $body
    Id = [string]$fm['card_id']; Title = [string]$fm['title']; Status = [string]$fm['status']
    Topic = [string]$fm['topic']; Created = [string]$fm['created']; Updated = [string]$fm['updated']
    Kind = [string]$fm['kind']; Evidence = [string]$fm['evidence_ids']
  }
}

# ---- 读卡 ----
$cards = @()
foreach ($f in (Get-ChildItem -LiteralPath $cardsRoot -Recurse -File -Filter '*.md')) {
  $c = Read-Card $f
  if (-not $c.Id) { continue }
  $cards += $c
}
if (-not $cards.Count) { [Console]::Error.WriteLine('没有可解析的卡（缺 card_id）'); exit 2 }

# -ApplyCore 显式调用时只吃「上一次」跑出来的补丁（一条命令不既生成又执行）；默认生效模式在同一次跑里生成并执行。
if ($ApplyCore -and $explicitCore) {
  $patchEarly = Join-Path $propRoot (("{0}-core-patch.md" -f (Get-Date -Format 'yyyy-MM-dd')))
  if (-not (Test-Path -LiteralPath $patchEarly)) {
    [Console]::Error.WriteLine("没有当天补丁：$patchEarly（先跑一次 weekly 看过再 -ApplyCore）")
    exit 2
  }
}

# ---- 核里引用到的卡 ----
$coreIds = [System.Collections.Generic.HashSet[string]]::new()
$coreLines = 0
foreach ($ln in (Get-Content -LiteralPath $homePath -Encoding UTF8)) {
  if ($ln -match '^-\s') { $coreLines++ }
  foreach ($m in [regex]::Matches($ln, '→\s*(e\d+)')) { [void]$coreIds.Add($m.Groups[1].Value) }
}

# ---- 命中流水（先在内存里裁掉窗口外的行，-Apply 时落盘，文件不会无限长）----
$pruneCut = (Get-Date).AddDays(-$PruneDays)
$allLines = @()
if (Test-Path -LiteralPath $hitsPath) {
  $allLines = @([IO.File]::ReadAllLines($hitsPath, [Text.Encoding]::UTF8) | Where-Object { $_.Trim() })
}
$keptLines = New-Object System.Collections.Generic.List[string]
foreach ($ln in $allLines) {
  try { $o = $ln | ConvertFrom-Json } catch { continue }
  $t0 = $null
  try { $t0 = [datetime]::Parse([string]$o.ts) } catch { $t0 = $null }
  if ($t0 -and $t0 -lt $pruneCut) { continue }
  $keptLines.Add($ln)
}
$keptArr = if ($keptLines.Count -gt $MaxHitRows) { @($keptLines | Select-Object -Last $MaxHitRows) } else { @($keptLines) }
$pruned = $allLines.Count - $keptArr.Count
if ($Apply -and $pruned -gt 0 -and (Test-Path -LiteralPath $hitsPath)) {
  Copy-Item -LiteralPath $hitsPath -Destination ($hitsPath + '.bak') -Force
  [IO.File]::WriteAllText($hitsPath, (($keptArr -join "`n") + "`n"), $utf8)
}

# .bak 的寿命（2026-12-13）：同名覆盖，所以永远只有一份；超过 2MB 或 60 天没动就搬进 memory\_archive。
# 备份不该在 memory\ 底下无限代际堆积，也不该悄悄删——挪走，留着能回溯。
$bakPath = $hitsPath + '.bak'
$bakArchived = ''
if ($Apply -and (Test-Path -LiteralPath $bakPath)) {
  $bi = Get-Item -LiteralPath $bakPath
  if ($bi.Length -gt 2MB -or ((Get-Date) - $bi.LastWriteTime).TotalDays -gt 60) {
    $bakArchived = "hitlog-bak-{0}.jsonl" -f (Get-Date -Format 'yyyyMMdd-HHmmss')
    Move-Item -LiteralPath $bakPath -Destination (Join-Path $archiveRoot $bakArchived) -Force
  }
}

$cut = (Get-Date).AddDays(-$HitDays)
$hitCount = @{}; $lastHit = @{}; $decayScore = @{}
$rows = 0
foreach ($ln in $keptArr) {
  try { $o = $ln | ConvertFrom-Json } catch { continue }
  $ts = $null
  try { $ts = [datetime]::Parse([string]$o.ts) } catch { continue }
  if ($ts -lt $cut) { continue }
  $rows++
  foreach ($id in @($o.cards)) {
    if (-not $id) { continue }
    $hitCount[$id] = 1 + [int]$hitCount[$id]
    if (-not $lastHit.ContainsKey($id) -or $ts -gt $lastHit[$id]) { $lastHit[$id] = $ts }
    # 半衰减（2026-12-13 蒸馏注入）：一次命中按 0.5^(年龄/90) 计权，老热度自然褪色，未命中的卡不会因为"考古"永远排前面
    $ageDays = [math]::Max(0.0, ((Get-Date) - $ts).TotalDays)
    $decayScore[$id] = [math]::Pow(0.5, $ageDays / 90.0) + [double]$decayScore[$id]
  }
}

# ---- 卡与卡之间的提及（cite）：其他卡正文里出现 eXX，加上核引用 ----
$mention = @{}
foreach ($c in $cards) {
  foreach ($o in $cards) {
    if ($o.Id -eq $c.Id) { continue }
    if ($o.Body -match ('(?<![a-zA-Z0-9])' + [regex]::Escape($c.Id) + '(?![0-9])')) { $mention[$c.Id] = 1 + [int]$mention[$c.Id] }
  }
}
$cite = @{}
foreach ($c in $cards) { $cite[$c.Id] = [int]$mention[$c.Id] }
# 引用拆两口（2026-12-13）：卡间提及 = 同事引用；进核 = 人批过的分量。两者混成一个数会让"被引用一次"和"进核"等价。
$coreRef = @{}
foreach ($c in $cards) { $coreRef[$c.Id] = if ($coreIds.Contains($c.Id)) { 1 } else { 0 } }

# ---- 零命中回流（2026-12-13）：检索查空时 search-memory 写 _gaps.jsonl，这里汇总成「该补什么」
$gapsPath = Join-Path $memDir '_gaps.jsonl'
$gapRows = 0; $gapTop = @()
if (Test-Path -LiteralPath $gapsPath) {
  $gcut = (Get-Date).AddDays(-7)
  $gacc = @{}
  $gq = @{}
  foreach ($ln in (Get-Content -LiteralPath $gapsPath -Encoding UTF8)) {
    if (-not $ln.Trim()) { continue }
    try { $o = $ln | ConvertFrom-Json } catch { continue }
    $ts = $null
    try { $ts = [datetime]::Parse([string]$o.ts) } catch { continue }
    if ($ts -lt $gcut) { continue }
    $gapRows++
    $k = [string]$o.qh
    if (-not $k) { continue }
    $gacc[$k] = 1 + [int]$gacc[$k]
    if ($o.q) { $gq[$k] = [string]$o.q }
  }
  $gapTop = @($gacc.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 5 | ForEach-Object { [pscustomobject]@{ qh = $_.Key; times = $_.Value; q = [string]$gq[$_.Key] } })
}

# ---- 问答流水（2026-12-14 加）：读库内会话转写 work\sessions\<date>\<sid>.md 的「## 用户」与「## 助手（提问）」
# 目的只有一个：更懂用户——他反复问什么、我在哪些地方必须追问。只读这两块，不碰终答与工具足迹。
# 产出 memory\slow\qa.json（统计 + 候选），不塞回核；要进核必须走卡与晋级。
$qaDir = if ($SessionsRoot) { $SessionsRoot } else {
  # 不硬编码本机路径：repo 在 <库根>\3-Projects\dsh-dispatch-team\repo，向上四级即库根
  $vaultGuess = Split-Path (Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent) -Parent
  Join-Path $vaultGuess 'work\sessions'
}
$qaOutPath = Join-Path $memDir 'slow\qa.json'
$qaTopics = @(
  @{ k = '交付与验收'; re = '验收|完成|做完|检查|体检|跑通|报错|修|缺陷|bug|退' }
  @{ k = '派单与流程'; re = '派单|七帽|帽子|闸|车道|收口|放行|方案|计划' }
  @{ k = '记忆与蒸馏'; re = '记忆|蒸馏|慢线|快线|卡|核|召回|画像|更懂|注入' }
  @{ k = '界面与交互'; re = '页面|视图|面板|界面|按钮|点|布局|工作台|看板' }
  @{ k = '仓库与推送'; re = '仓|git|gitea|推送|提交|commit|push|分支|远端' }
  @{ k = '知识库与笔记'; re = '知识库|笔记|obsidian|入库|文档|索引|卡' }
  @{ k = '创作与媒体'; re = '小说|音频|视频|封面|图|音乐|配音|朗读|编钟|古筝' }
  @{ k = '模型与工具'; re = '模型|agent|skill|插件|cli|ollama|mcp|api|gpu' }
)
$qa = [ordered]@{
  generatedAt = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
  source      = $qaDir
  windowDays  = $QaDays
  sessions    = 0
  userLines   = 0
  askLines    = 0
  days        = 0
  byDate      = @()
  topics      = @()
  recentUser  = @()
  recentAsk   = @()
  pairs       = @()
  pairCount   = 0
  gap         = ''
}
$qUser = New-Object System.Collections.Generic.List[object]
$qAsk = New-Object System.Collections.Generic.List[object]
$qPair = New-Object System.Collections.Generic.List[object]
if (-not (Test-Path -LiteralPath $qaDir)) {
  $qa.gap = "会话转写目录不存在：$qaDir（先跑 KB-会话采集）"
} else {
  $nSes = 0; $nUser = 0; $nAsk = 0
  $qCut = (Get-Date).Date.AddDays(-$QaDays)
  $qFiles = @(Get-ChildItem -LiteralPath $qaDir -Recurse -File -Filter '*.md' -ErrorAction SilentlyContinue |
    Where-Object { $_.LastWriteTime -ge $qCut })
  $qDates = @{}
  foreach ($f in $qFiles) {
    $dname = Split-Path (Split-Path $f.FullName -Parent) -Leaf
    $d = $null
    try { $d = [datetime]::ParseExact($dname, 'yyyy-MM-dd', $null) } catch { $d = $null }
    if (-not $d -or $d -lt $qCut) { continue }
    $nSes = [int]$nSes + 1
    $qDates[$dname] = 1 + [int]$qDates[$dname]
    $sec = ''
    foreach ($ln in [IO.File]::ReadAllLines($f.FullName, [Text.Encoding]::UTF8)) {
      if ($ln -match '^##\s+(.+?)\s*$') { $sec = $Matches[1]; continue }
      if ($sec -like '*用户*' -and $ln -match '^\[U\d+\]\s*(.+)$') {
        $t = $Matches[1].Trim(); if (-not $t) { continue }
        $nUser = [int]$nUser + 1
        $qUser.Add([pscustomobject]@{ d = $dname; sid = $f.BaseName; t = $t })
      } elseif ($sec -like '*提问*' -and $ln -match '^\[Q\d+\]\s*(.+)$') {
        $t = $Matches[1].Trim(); if (-not $t -or $t -like '*无提问*') { continue }
        $nAsk = [int]$nAsk + 1
        $qAsk.Add([pscustomobject]@{ d = $dname; sid = $f.BaseName; t = $t })
      }
      elseif ($sec -like '*问答配对*' -and $ln -match '^\[P\d+\]\s*我问[：:]\s*(.+?)\s*⇒\s*他答[：:]\s*(.+)$') {
        $qq = $Matches[1].Trim(); $aa = $Matches[2].Trim()
        if (-not $qq -or -not $aa -or $aa -like '（*）') { continue }
        $qPair.Add([pscustomobject]@{ d = $dname; sid = $f.BaseName; q = $qq; a = $aa })
      }
    }
  }
  $qa.sessions = $nSes; $qa.userLines = $nUser; $qa.askLines = $nAsk
  $qa.pairCount = $qPair.Count
  $qa.pairs = @($qPair | Select-Object -Last 20 | ForEach-Object { [pscustomobject]@{ date = $_.d; q = $_.q; a = $_.a } })
  $qa.days = $qDates.Count
  $qa.byDate = @($qDates.GetEnumerator() | Sort-Object Key -Descending | Select-Object -First 14 | ForEach-Object { [pscustomobject]@{ date = $_.Key; sessions = $_.Value } })
  $tAcc = @{}
  # List<T> 与 object[] 相加会抛 ArgumentException（2026-12-14 实测），这里显式合并
  $qAll = New-Object System.Collections.Generic.List[object]
  foreach ($x in $qUser) { $qAll.Add($x) }
  foreach ($x in $qAsk) { $qAll.Add($x) }
  foreach ($row in $qAll) {
    $hit = '其它'
    $tt = [string]$row.t
    if ($tt.Length -le 3) { $hit = '短指令' }
    elseif ($tt -match '定时任务|cron|计划任务|执行任务|SYSTEM|自动化') { $hit = '自动化消息' }
    else { foreach ($tp in $qaTopics) { if ($tt -match $tp.re) { $hit = $tp.k; break } } }
    $tAcc[$hit] = 1 + [int]$tAcc[$hit]
  }
  $qaTotal = [math]::Max(1, ($qa.userLines + $qa.askLines))
  $qa.topics = @($tAcc.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 8 | ForEach-Object {
      [pscustomobject]@{ topic = $_.Key; n = $_.Value; pct = [math]::Round(100.0 * $_.Value / $qaTotal, 1) }
    })
  $qa.recentUser = @($qUser | Select-Object -Last 10 | ForEach-Object { [pscustomobject]@{ date = $_.d; text = $_.t } })
  # 他反复说的那几句话 = 画像信号（去掉自动化文本与 3 字以内指令）
  $uAcc = @{}
  foreach ($u in $qUser) {
    $t2 = [string]$u.t
    if ($t2.Length -lt 4) { continue }
    if ($t2 -match '定时任务|cron|计划任务|执行任务|SYSTEM|自动化') { continue }
    $uAcc[$t2] = 1 + [int]$uAcc[$t2]
  }
  $qa.topUser = @($uAcc.GetEnumerator() | Where-Object { $_.Value -ge 2 } | Sort-Object Value -Descending | Select-Object -First 10 | ForEach-Object { [pscustomobject]@{ n = $_.Value; text = $_.Key } })
  $qa.recentAsk = @($qAsk | Select-Object -Last 10 | ForEach-Object { [pscustomobject]@{ date = $_.d; text = $_.t } })
}
if (Test-Path -LiteralPath (Split-Path $qaOutPath -Parent)) {
  [IO.File]::WriteAllText($qaOutPath, (($qa | ConvertTo-Json -Depth 5) + "`n"), $utf8)
}

function Get-LastTouch([string]$id, [string]$created) {
  if ($lastHit.ContainsKey($id)) { return $lastHit[$id] }
  try { return [datetime]::Parse($created) } catch { return [datetime]::MinValue }
}

# ---- daily ----
if ($Action -eq 'daily') {
  $today = (Get-Date -Format 'yyyy-MM-dd')
  $changed = 0
  $rank = @()
  foreach ($c in $cards) {
    $h = [int]$hitCount[$c.Id]
    $lt = Get-LastTouch $c.Id $c.Created
    $ltStr = if ($lt -eq [datetime]::MinValue) { '' } else { $lt.ToString('yyyy-MM-dd') }
    $rank += [pscustomobject]@{ Id = $c.Id; Title = $c.Title; Hits = $h; Score = [math]::Round([double]$decayScore[$c.Id], 3); LastHit = $ltStr; Cite = [int]$cite[$c.Id]; Status = $c.Status }
    if (-not $Apply) { continue }
    $text = [IO.File]::ReadAllText($c.Path, [Text.Encoding]::UTF8)
    if ($text -notmatch '(?s)^---\r?\n(.*?)\r?\n---\r?\n?(.*)$') { continue }
    $fmText = $Matches[1]; $body = $Matches[2]
    $keep = @($fmText -split "`r?`n" | Where-Object { $_ -notmatch '^use_' })
    $newFm = @($keep) + @(
      ("use_hits_{0}d: {1}" -f $HitDays, $h)
      ("use_last_hit: {0}" -f $(if ($ltStr) { $ltStr } else { '-' }))
      ("use_cited: {0}" -f [int]$cite[$c.Id])
      ("use_score: {0:N3}" -f [double]$decayScore[$c.Id])
      ("use_updated: {0}" -f $today)
    )
    $newText = "---`n" + ($newFm -join "`n") + "`n---`n" + $body
    if ($newText -ne $text) {
      [IO.File]::WriteAllText($c.Path, $newText, $utf8)
      $changed++
    }
  }

  $top = @($rank | Where-Object { $_.Hits -gt 0 } | Sort-Object Hits -Descending | Select-Object -First 5)
  $summary = [ordered]@{
    lastDaily = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    cards = $cards.Count
    coreLines = $coreLines
    coreBudget = 30
    hitRows = $rows
    hitPruned = $pruned
    hitBakArchived = $bakArchived
    hitWindowDays = $HitDays
    cardsChanged = $changed
    top = $top
    gapRows = $gapRows
    gapTop = $gapTop
    qa = [ordered]@{ sessions = $qa.sessions; userLines = $qa.userLines; askLines = $qa.askLines; days = $qa.days; windowDays = $QaDays; gap = $qa.gap }
  }
  [IO.File]::WriteAllText($usagePath, (($summary | ConvertTo-Json -Depth 5) + "`n"), $utf8)

  $state = [ordered]@{}
  if (Test-Path -LiteralPath $statePath) {
    try {
      $old = Get-Content -LiteralPath $statePath -Raw -Encoding UTF8 | ConvertFrom-Json
      foreach ($p in $old.PSObject.Properties) { $state[$p.Name] = $p.Value }
    } catch { }
  }
  $state['lastDaily'] = $summary.lastDaily
  [IO.File]::WriteAllText($statePath, (($state | ConvertTo-Json -Depth 4) + "`n"), $utf8)

  $report = @()
  $report += "# 蒸馏日结算 $today"
  $report += ''
  $report += ("- 卡 {0} 张；核 {1}/{2}；命中流水 {3} 行（窗口 {4} 天）" -f $cards.Count, $coreLines, 30, $rows, $HitDays)
  $report += ("- 本次写回卡面 use_*：{0} 张（-Apply {1}）" -f $changed, [bool]$Apply)
  if ($top.Count) {
    $report += ''
    $report += '## 命中前 5'
    foreach ($t in $top) { $report += ("- [{0}] {1} · {2} 次 · 末次 {3}" -f $t.Id, $t.Title, $t.Hits, $t.LastHit) }
  }
  $report += ''
  $report += '## 问答（更懂用户）'
  if ($qa.gap) {
    $report += ("- 缺口：{0}" -f $qa.gap)
  } else {
    $report += ("- 会话 {0} 份 / {1} 天；你的原话 {2} 条；我的提问 {3} 条（窗口 {4} 天）" -f $qa.sessions, $qa.days, $qa.userLines, $qa.askLines, $QaDays)
    if ($qa.topics.Count) { $report += ("- 主题：" + (($qa.topics | Select-Object -First 4 | ForEach-Object { "$($_.topic) $($_.n)（$($_.pct)%）" }) -join ' · ')) }
    if ($qa.topUser.Count) { $report += ("- 他反复说的：" + (($qa.topUser | Select-Object -First 5 | ForEach-Object { "$($_.n)x $($_.text)" }) -join ' · ')) }
    if ($qa.pairs.Count) {
      $report += ("- 最近一问一答 {0} 组（共 {1} 组）：" -f $qa.pairs.Count, $qa.pairCount)
      foreach ($r in ($qa.pairs | Select-Object -Last 3)) { $report += ("  - {0} · 我问：{1} ⇒ 他答：{2}" -f $r.date, $r.q, $r.a) }
    } elseif ($qa.recentAsk.Count) {
      $report += '- 最近我的提问（该会话还没配对成功）：'
      foreach ($r in ($qa.recentAsk | Select-Object -Last 3)) { $report += ("  - {0} · {1}" -f $r.date, $r.text) }
    }
    $report += ("- 台账：{0}" -f $qaOutPath)
  }
  $logFile = Join-Path $logsRoot ("slow-{0}.md" -f $today)
  [IO.File]::AppendAllText($logFile, (($report -join "`n") + "`n`n"), $utf8)

  if ($Json) { $summary | ConvertTo-Json -Depth 5 } else {
    "蒸馏日结算：卡 $($cards.Count) / 核 $coreLines/30 / 命中流水 $rows 行 / 写回 $changed 张（-Apply=$([bool]$Apply)）"
    foreach ($t in $top) { "  [$($t.Id)] $($t.Hits) 次 · 末次 $($t.LastHit) · $($t.Title)" }
    if ($qa.gap) { "  问答：$($qa.gap)" } else { "  问答：会话 $($qa.sessions) 份 · 你的原话 $($qa.userLines) 条 · 我的提问 $($qa.askLines) 条 · 一问一答 $($qa.pairCount) 组" }
    "  → $qaOutPath"
    "  → $usagePath"
  }
  exit 0
}

# ---- weekly：只出提案 ----
$retire = @()
$promote = @()
$blockedPromote = @()
foreach ($c in $cards) {
  if ($c.Status -ne '生效') { continue }
  if ($coreIds.Contains($c.Id)) { continue }
  $lt = Get-LastTouch $c.Id $c.Created
  $silent = if ($lt -eq [datetime]::MinValue) { 9999 } else { ((Get-Date) - $lt).TotalDays }
  $h = [int]$hitCount[$c.Id]
  $ct = [int]$cite[$c.Id]
  if ($silent -gt $RetireDays -and $ct -eq 0 -and -not $coreIds.Contains($c.Id)) {
    $retire += [pscustomobject]@{ Id = $c.Id; Title = $c.Title; Topic = $c.Topic; SilentDays = [int]$silent; Hits = $h; Cite = $ct }
  }
  # 2026-12-13 定案：**资格只看 kind + evidence，热度只定先后**。
  # 旧写法把 h>=3/ct>=2 当门槛，等于「没被检索过的卡永远没资格进核」——资格又回到了热度上。
  $isUserish = ($c.Kind -eq 'user' -or $c.Kind -eq 'error')
  $hasEvidence = ($c.Evidence -and $c.Evidence -ne '[]' -and $c.Evidence -ne 'none')
  if ($isUserish -and $hasEvidence) {
    $promote += [pscustomobject]@{ Id = $c.Id; Title = $c.Title; Hits = $h; CardCite = $ct; CoreRef = 0; Score = ($h * 1.0 + $ct * 2.0); Kind = $c.Kind }
  } elseif ($h -ge 3 -or $ct -ge 2) {
    # 只有「热度够」的才值得写进「热度够但没资格」——零命中的 system 卡列出来是噪音
    $blockedPromote += [pscustomobject]@{ Id = $c.Id; Title = $c.Title; Hits = $h; CardCite = $ct; Why = $(if (-not $isUserish) { 'system/未标 kind：不是关于用户的判断' } else { '缺 evidence_ids：没挂原话或事故证据' }) }
  }
}

# 冲突候选：同 topic、结论句（「一句话」段）高度重合 —— 两卡说的是同一件事，但可能结论相反。
# 机械判定只负责挑出「像同一件事的两张卡」，是不是矛盾由人品读；命中冲突的对子不再进合并候选。
function Get-SectionText([string]$body, [string]$name) {
  if ($body -match ("(?s)##\s*" + [regex]::Escape($name) + "\s*\r?\n(.*?)(\r?\n##\s|\z)")) {
    return ($Matches[1] -replace '\s+', ' ').Trim()
  }
  return ''
}
$conflict = @()
$conflictKeys = [System.Collections.Generic.HashSet[string]]::new()
$byTopicAll = $cards | Where-Object { $_.Status -eq '生效' -and $_.Topic } | Group-Object Topic
foreach ($g in $byTopicAll) {
  $arr = @($g.Group)
  for ($i = 0; $i -lt $arr.Count; $i++) {
    for ($j = $i + 1; $j -lt $arr.Count; $j++) {
      $a = $arr[$i]; $b = $arr[$j]
      $sa = Get-SectionText $a.Body '一句话'
      $sb = Get-SectionText $b.Body '一句话'
      if (-not $sa -or -not $sb) { continue }
      $jc = Get-Jaccard (Get-Bigrams $sa) (Get-Bigrams $sb)
      if ($jc -ge 0.6) {
        $conflict += [pscustomobject]@{
          A = $a.Id; ATitle = $a.Title; ASay = $sa.Substring(0, [Math]::Min(40, $sa.Length))
          B = $b.Id; BTitle = $b.Title; BSay = $sb.Substring(0, [Math]::Min(40, $sb.Length))
          Topic = $g.Name; Jaccard = [math]::Round($jc, 3)
        }
        [void]$conflictKeys.Add("$($a.Id)|$($b.Id)")
        [void]$conflictKeys.Add("$($b.Id)|$($a.Id)")
      }
    }
  }
}

# 合并候选：同 topic、标题近似（与冲突命中的对子互斥）
$merge = @()
foreach ($g in $byTopicAll) {
  $arr = @($g.Group)
  for ($i = 0; $i -lt $arr.Count; $i++) {
    for ($j = $i + 1; $j -lt $arr.Count; $j++) {
      $a = $arr[$i]; $b = $arr[$j]
      if ($conflictKeys.Contains("$($a.Id)|$($b.Id)")) { continue }
      # 核里还引用着的卡不许被合并掉：一旦 superseded，lint 会判「核条目指向非生效卡」而整条回滚
      if ($coreIds.Contains($a.Id) -or $coreIds.Contains($b.Id)) { continue }
      $jc = Get-Jaccard (Get-Bigrams $a.Title) (Get-Bigrams $b.Title)
      if ($jc -ge $MergeThreshold) {
        $merge += [pscustomobject]@{ A = $a.Id; ATitle = $a.Title; B = $b.Id; BTitle = $b.Title; Topic = $g.Name; Jaccard = [math]::Round($jc, 3) }
      }
    }
  }
}

$today = (Get-Date -Format 'yyyy-MM-dd')
$promote = @($promote | Sort-Object Score -Descending | Select-Object -First 5)

# ---- 核：出核候选 + 进核补丁（P2）----
# 出核：核里那条指向的卡已经不存在 / 不是「生效」了 —— 这类条目留着就是旧口径常驻
$coreEntryPat = '^-\s\d{4}-\d{2}-\d{2}\s\[(生效|已被取代|仅历史|superseded)\]\s(.+?)\s→\s(?:(\d{2})#)?(e\d+)$'
$homeLines = @([IO.File]::ReadAllLines($homePath, [Text.Encoding]::UTF8))
$coreEnts = @()
for ($i = 0; $i -lt $homeLines.Count; $i++) {
  if ($homeLines[$i] -match $coreEntryPat) {
    $coreEnts += [pscustomobject]@{ Index = $i; Line = $homeLines[$i]; Status = $Matches[1]; Text = $Matches[2]; Anchor = $Matches[4] }
  }
}
$coreExit = @()
foreach ($ce in $coreEnts) {
  $cc = $cards | Where-Object { $_.Id -eq $ce.Anchor } | Select-Object -First 1
  if (-not $cc) { $coreExit += [pscustomobject]@{ Anchor = $ce.Anchor; Text = $ce.Text; Reason = '卡不存在'; Suggest = '删掉这条' }; continue }
  if ($cc.Status -ne '生效') {
    $sug = '删掉这条'
    if ($cc.Fm -and $cc.Fm['superseded_by']) { $sug = "改指 $($cc.Fm['superseded_by'])" }
    $coreExit += [pscustomobject]@{ Anchor = $ce.Anchor; Text = $ce.Text; Reason = "卡的 status=$($cc.Status)"; Suggest = $sug }
  }
}

# 进核：取晋级第一名 + 它的「一句话」，预算满 30 条时同时指定挤掉哪条
$coreNew = $null; $coreNewAnchor = $null; $coreVictim = $null
if ($promote.Count) {
  $p0 = $promote[0]
  $pc = $cards | Where-Object { $_.Id -eq $p0.Id } | Select-Object -First 1
  $sent = if ($pc) { Get-SectionText $pc.Body '一句话' } else { '' }
  if ($sent) {
    $prefix = "- $today [生效] "
    $suffix = " → $($p0.Id)"
    $max = 70 - $prefix.Length - $suffix.Length
    if ($sent.Length -gt $max) { $sent = $sent.Substring(0, [Math]::Max(1, $max - 1)) + '…' }
    $coreNew = $prefix + $sent + $suffix
    $coreNewAnchor = $p0.Id
  }
  if ($coreEnts.Count -ge 30) {
    $cands = @()
    foreach ($ce in ($coreEnts | Where-Object { $_.Status -eq '生效' })) {
      $cc = $cards | Where-Object { $_.Id -eq $ce.Anchor } | Select-Object -First 1
      if (-not $cc) { continue }
      if ($lastHit.ContainsKey($ce.Anchor) -and ((Get-Date) - $lastHit[$ce.Anchor]).TotalDays -lt 7) { continue }
      # 新结论不该被挤掉：卡created 不到 7 天的先放过
      $created = $null
      try { $created = [datetime]::Parse([string]$cc.Created) } catch { $created = $null }
      if ($created -and ((Get-Date) - $created).TotalDays -lt 7) { continue }
      $cands += [pscustomobject]@{ Anchor = $ce.Anchor; Index = $ce.Index; Hits = [int]$hitCount[$ce.Anchor]; Cite = [int]$cite[$ce.Anchor]; Line = $ce.Line }
    }
    $coreVictim = $cands | Sort-Object Hits, Cite | Select-Object -First 1
    # 全被「7 天内命中/7 天内新建」护住时，不得闭眼乱挤：只允许挤「零命中 + 零引用 + 满 30 天」的老条目；
    # 连这种都没有，就不进核、把候选排队（挤错一条常驻结论的代价，比晚一周进核大得多）
    if (-not $coreVictim) {
      $cands2 = @()
      foreach ($ce in ($coreEnts | Where-Object { $_.Status -eq '生效' })) {
        if ($coreNewAnchor -and $ce.Anchor -eq $coreNewAnchor) { continue }
        if ([int]$hitCount[$ce.Anchor] -gt 0 -or [int]$cite[$ce.Anchor] -gt 0) { continue }
        $cc2 = $cards | Where-Object { $_.Id -eq $ce.Anchor } | Select-Object -First 1
        $created2 = $null
        if ($cc2) { try { $created2 = [datetime]::Parse([string]$cc2.Created) } catch { $created2 = $null } }
        $age = if ($created2) { ((Get-Date) - $created2).TotalDays } else { 999 }
        if ($age -lt 30) { continue }
        $cands2 += [pscustomobject]@{ Anchor = $ce.Anchor; Index = $ce.Index; Hits = [int]$hitCount[$ce.Anchor]; Cite = [int]$cite[$ce.Anchor]; Line = $ce.Line }
      }
      $coreVictim = $cands2 | Sort-Object Hits, Cite | Select-Object -First 1
    }
  }
}

$out = [ordered]@{
  date = $today; action = 'weekly'; applied = $false
  cards = $cards.Count; coreLines = $coreLines; coreBudget = 30; hitRows = $rows; hitWindowDays = $HitDays
  counts = [ordered]@{ retire = $retire.Count; merge = $merge.Count; promote = $promote.Count; blockedPromote = $blockedPromote.Count; conflict = $conflict.Count; coreExit = $coreExit.Count }
  retire = @($retire | Sort-Object SilentDays -Descending)
  conflict = @($conflict | Sort-Object Jaccard -Descending)
  merge = $merge
  coreExit = $coreExit
  coreNew = $coreNew
  coreVictim = $(if ($coreVictim) { [ordered]@{ anchor = $coreVictim.Anchor; hits = $coreVictim.Hits; cite = $coreVictim.Cite } } else { $null })
  promote = $promote
  blockedPromote = $blockedPromote
  note = '蒸馏直接生效：退役/合并/进核跑完即落地；-DryRun 才只出提案'
}
[IO.File]::WriteAllText((Join-Path $propRoot ("{0}-weekly.json" -f $today)), (($out | ConvertTo-Json -Depth 6) + "`n"), $utf8)

# 缺口落到待办（2026-12-13）：只写进周报没人认领，下周还是同一行。落 memory\router\（待办不进核）。
$gapTodoPath = ''
$gapTodoRel = ''
if ($gapRows -gt 0) {
  $todoDir = Join-Path $memDir 'router'
  if (-not (Test-Path -LiteralPath $todoDir)) { New-Item -ItemType Directory -Path $todoDir -Force | Out-Null }
  $gapTodoPath = Join-Path $todoDir ("待补卡-{0}.md" -f $today)
  $gapTodoRel = "memory\router\待补卡-$today.md"
  $tl = @("# 待补卡 $today", '', "近 7 天检索零命中 $gapRows 次。下面每一条都是「问过但没有卡」：补卡，别改检索词。", '')
  foreach ($g in $gapTop) {
    $label = if ($g.q) { $g.q } else { $g.qh }
    $tl += ("- [ ] 「{0}」× {1} → 补一张卡（标题与一句话写成下次能被检索命中的样子）" -f $label, $g.times)
  }
  $tl += ''
  $tl += '补完勾掉；weekly 每次重算，新缺口另起一份。'
  [IO.File]::WriteAllText($gapTodoPath, (($tl -join "`n") + "`n"), $utf8)
}

$md = @()
$md += "# 蒸馏周治理提案 $today"
$md += ''
$md += ("- 卡 {0} 张；核 {1}/{2}；命中流水 {3} 行（窗口 {4} 天）" -f $cards.Count, $coreLines, 30, $rows, $HitDays)
$md += ("- 候选：退役 {0} / 合并 {1} / 晋级 {2} / 可能冲突 {3}" -f $retire.Count, $merge.Count, $promote.Count, $conflict.Count)
$md += ''
$md += '## 可能冲突（同主题、「一句话」高度重合，待人判读，永不自动处理）'
if ($conflict.Count) {
  foreach ($x in $conflict) {
    $md += ("- [{0}] {1}  ↔  [{2}] {3} · 重合 {4} · 主题 {5}" -f $x.A, $x.ATitle, $x.B, $x.BTitle, $x.Jaccard, $x.Topic)
    $md += ("    - {0}：{1}" -f $x.A, $x.ASay)
    $md += ("    - {0}：{1}" -f $x.B, $x.BSay)
  }
  $md += '- 判读方式：两卡若说同一件事，留一条更准的、把另一条改「superseded + superseded_by」；若是不同侧面，改「一句话」把它们区分开。'
} else { $md += '- 无' }
$md += '## 退役候选（90 天没命中、零引用、不在核）'
if ($retire.Count) { foreach ($r in $retire) { $md += ("- [{0}] {1} · 静默 {2} 天 · 命中 {3} · 引用 {4} · 主题 {5}" -f $r.Id, $r.Title, $r.SilentDays, $r.Hits, $r.Cite, $r.Topic) } } else { $md += '- 无' }
$md += ''
$md += '## 合并候选（同主题、标题近似）'
if ($merge.Count) { foreach ($m in $merge) { $md += ("- [{0}] {1}  ↔  [{2}] {3} · Jaccard {4} · 主题 {5}" -f $m.A, $m.ATitle, $m.B, $m.BTitle, $m.Jaccard, $m.Topic) } } else { $md += '- 无' }
$md += ''
$md += '## 晋级（只认 kind=user/error 且挂了 evidence_ids 的卡；核满时只挤保护期外的老条目）'
if ($promote.Count) { foreach ($p in $promote) { $md += ("- [{0}] {1} · kind={5} · 命中 {2} · 卡间引用 {3} · 分 {4}" -f $p.Id, $p.Title, $p.Hits, $p.CardCite, $p.Score, $p.Kind) } } else { $md += '- 无（没有 kind=user/error 且挂证据的卡，别硬塞）' }
if ($blockedPromote.Count) {
  $md += ''
  $md += '### 热度够但没资格进核（不进，留着看）'
  $md += ''
  foreach ($b in ($blockedPromote | Select-Object -First 8)) { $md += ("- [{0}] {1} · {2}" -f $b.Id, $b.Title, $b.Why) }
  if ($blockedPromote.Count -gt 8) { $md += ("- ……其余 {0} 条同样没资格" -f ($blockedPromote.Count - 8)) }
}
$md += ''
$md += '## 该补什么（近 7 天检索零命中回流，含查询摘要；蒸馏的「缺口」输入）'
if ($gapRows -gt 0) {
  $gtxt = ($gapTop | ForEach-Object { if ($_.q) { "「$($_.q)」×$($_.times)" } else { "$($_.qh)×$($_.times)" } }) -join ', '
  $md += ("- 零命中 {0} 次；高频：{1}" -f $gapRows, $gtxt)
  $md += '- 用法：同一件事被反复查空，就该补一张卡，而不是改检索词'
  if ($gapTodoPath) { $md += ("- 待办已落：「{0}」" -f $gapTodoRel) }
} else { $md += '- 无（近 7 天没有查空的记录）' }
$md += ''
$md += '## 问答（更懂用户：我反复被问什么、在哪儿必须追问）'
if ($qa.gap) {
  $md += ("- 缺口：{0}" -f $qa.gap)
} else {
  $md += ("- {0} 份会话 / {1} 天；你的原话 {2} 条；我的提问 {3} 条（窗口 {4} 天）" -f $qa.sessions, $qa.days, $qa.userLines, $qa.askLines, $QaDays)
  if ($qa.topics.Count) {
    foreach ($t in $qa.topics) { $md += ("- 主题 {0} · {1} 条 · {2}%" -f $t.topic, $t.n, $t.pct) }
  }
  if ($qa.topUser.Count) {
    $md += '- 他反复说的（画像信号，≥2 次；≥5 次且核里没对应判断的，下轮该补卡）：'
    foreach ($u in $qa.topUser) { $md += ("  - {0}x {1}" -f $u.n, $u.text) }
  }
  if ($qa.pairs.Count) {
    $md += ("- 最近一问一答（他当时怎么答的，决定下次还问不这么问）：共 {0} 组" -f $qa.pairCount)
    foreach ($r in ($qa.pairs | Select-Object -Last 6)) { $md += ("  - {0} · 我问：{1} ⇒ 他答：{2}" -f $r.date, $r.q, $r.a) }
  }
  if ($qa.recentAsk.Count) {
    $md += '- 未配对的提问（助手问了、他那轮没答）：'
    foreach ($r in ($qa.recentAsk | Select-Object -Last 5)) { $md += ("  - {0} · {1}" -f $r.date, $r.text) }
  }
  $md += ("- 台账：{0}；高频主题缺卡时按「该补什么」补卡，不另造第二套" -f 'memory\slow\qa.json')
}
$md += ''
$md += '## 该出核（核里那条指向的卡已不在「生效」或不存在，待人批）'
if ($coreExit.Count) {
  foreach ($x in $coreExit) { $md += ("- [{0}] {1} · {2} · 建议：{3}" -f $x.Anchor, $x.Text, $x.Reason, $x.Suggest) }
} else { $md += '- 无' }
$md += ''
$md += '## 进核（默认已写 home.md 并重建 AGENTS 注入块；这一块是留痕）'
if ($coreNew) {
  $md += ('- 进：`{0}`' -f $coreNew)
  if ($coreVictim) { $md += ('- 挤：`{0}`（命中 {1} · 引用 {2}）' -f $coreVictim.Line, $coreVictim.Hits, $coreVictim.Cite) } else { $md += '- 挤：无（核还没到 30 条）' }
  $md += ''
  $md += '```diff'
  if ($coreVictim) { $md += ('- ' + $coreVictim.Line) }
  $md += ('+ ' + $coreNew)
  $md += '```'
} else { $md += '- 无（没有可进核的候选，或候选卡没有「一句话」）' }
$patchPath = Join-Path $propRoot ("{0}-core-patch.md" -f $today)
[IO.File]::WriteAllText($patchPath, (($md -join "`n") + "`n"), $utf8)
[IO.File]::WriteAllText((Join-Path $propRoot ("{0}-weekly.md" -f $today)), (($md -join "`n") + "`n"), $utf8)
[IO.File]::AppendAllText((Join-Path $logsRoot ("slow-{0}.md" -f $today)), (($md -join "`n") + "`n`n"), $utf8)

# ---- 审阅标记回流（2026-12-13）：可能冲突写进卡面 review_flags，检索时随结果带出 ----
# 只打标记、不动结论；标记消失也自动清掉，避免卡面越写越脏。
if ($Apply) {
  $flagWant = @{}
  foreach ($x in $conflict) { $flagWant[$x.A] = "可能冲突:$($x.B)"; $flagWant[$x.B] = "可能冲突:$($x.A)" }
  $flagChanged = 0
  foreach ($c in $cards) {
    $text = [IO.File]::ReadAllText($c.Path, [Text.Encoding]::UTF8)
    if ($text -notmatch '(?s)^---\r?\n(.*?)\r?\n---\r?\n?(.*)$') { continue }
    $fmText = $Matches[1]; $body = $Matches[2]
    $fmLines = @($fmText -split "`r?`n")
    $hasFlag = @($fmLines | Where-Object { $_ -match '^review_flags:' }).Count -gt 0
    $want = [string]$flagWant[$c.Id]
    if (-not $want -and -not $hasFlag) { continue }
    $keep = @($fmLines | Where-Object { $_ -notmatch '^review_flags:' })
    if ($want) { $keep += ("review_flags: {0}" -f $want) }
    $newText = "---`n" + ($keep -join "`n") + "`n---`n" + $body
    if ($newText -ne $text) { [IO.File]::WriteAllText($c.Path, $newText, $utf8); $flagChanged++ }
  }
  if ($flagChanged) { "  审阅标记：$flagChanged 张卡更新" }
}

# ---- 进核执行（P2）：机械可判，跑完即生效；失败按备份回滚 ----
# 定义成函数是为了「先退役/合并，再进核」——进核会重建 AGENTS 注入块，必须最后做。
$coreDid = $false
function Invoke-CorePromotion {
  if (-not $coreNew) { return '（没有可进核的候选：晋级榜为空，或候选卡缺「一句话」）' }
  if ($coreEnts | Where-Object { $_.Anchor -eq $coreNewAnchor }) { return "（核里已经有 $coreNewAnchor，跳过）" }
  if ($coreEnts.Count -ge 30 -and -not $coreVictim) { return "（核已满 30 条，$coreNewAnchor 的候选都还在保护期或被引用，本次不挤——排队到下轮）" }
  $stamp2 = Get-Date -Format 'yyyyMMdd-HHmmss'
  $coreBak = "$homePath.bak-$stamp2"
  Copy-Item -LiteralPath $homePath -Destination $coreBak -Force
  $newLines = New-Object System.Collections.Generic.List[string]
  for ($i = 0; $i -lt $homeLines.Count; $i++) {
    if ($coreVictim -and $i -eq [int]$coreVictim.Index) { continue }
    $newLines.Add($homeLines[$i])
  }
  # 插入点必须是「## 事实」段的末尾：build-agents-core 只吃这一段，插到段外等于没进核
  $factAt = -1
  for ($i = 0; $i -lt $newLines.Count; $i++) { if ($newLines[$i] -match '^##\s*事实') { $factAt = $i; break } }
  if ($factAt -lt 0) {
    Copy-Item -LiteralPath $coreBak -Destination $homePath -Force
    [Console]::Error.WriteLine('核里找不到「## 事实」段，无法进核，已回滚')
    exit 1
  }
  $at = $newLines.Count
  for ($i = $factAt + 1; $i -lt $newLines.Count; $i++) { if ($newLines[$i] -match '^##\s') { $at = $i; break } }
  while ($at - 1 -gt $factAt -and -not $newLines[$at - 1].Trim()) { $at-- }
  $ins = New-Object System.Collections.Generic.List[string]
  $ins.Add($coreNew)
  $ins.Add('')
  $newLines.InsertRange($at, $ins)
  [IO.File]::WriteAllText($homePath, (($newLines -join "`n") + "`n"), $utf8)

  $coreTool = Join-Path $repo 'tools\build-agents-core.ps1'
  & pwsh -NoProfile -File $coreTool *> $null
  $genOk = ($LASTEXITCODE -eq 0)
  $lintOut = & pwsh -NoProfile -File (Join-Path $memDir 'lint-memory.ps1') 2>&1 | Out-String
  if (-not $genOk -or $LASTEXITCODE -ne 0) {
    Copy-Item -LiteralPath $coreBak -Destination $homePath -Force
    & pwsh -NoProfile -File $coreTool *> $null
    [Console]::Error.WriteLine('进核后校验不过，已回滚 home.md：')
    [Console]::Error.WriteLine($lintOut.Trim())
    exit 1
  }
  $script:coreDid = $true
  $doneMsg = "已进核：$coreNewAnchor$(if ($coreVictim) { "（挤掉 $($coreVictim.Anchor)）" } else { '' })；备份 $coreBak"
  [IO.File]::AppendAllText((Join-Path $logsRoot ("slow-{0}.md" -f $today)), ($doneMsg + "`n"), $utf8)
  return $doneMsg
}

# ---- 执行（P1）：退役与合并（机械可判，跑完即生效）----
$acted = [ordered]@{ retire = 0; merge = 0 }
if ($Apply -and ($retire.Count -or $merge.Count)) {
  $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
  $bakDir = Join-Path $archiveRoot ("_bak-" + $stamp)
  $arcDir = Join-Path $archiveRoot (Get-Date -Format 'yyyy-MM')
  foreach ($d in @($bakDir, $arcDir)) { if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null } }

  function Set-Status([string]$path, [string]$status, [string]$extra) {
    $t = [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8)
    if ($t -notmatch '(?s)^---\r?\n(.*?)\r?\n---\r?\n?(.*)$') { return $false }
    $fm = $Matches[1] -replace '(?m)^status:\s*.*$', ("status: " + $status)
    $body = $Matches[2]
    [IO.File]::WriteAllText($path, ("---`n" + $fm + "`n" + $extra + "`n---`n" + $body), $utf8)
    return $true
  }

  try {
    foreach ($r in $retire) {
      $c = $cards | Where-Object { $_.Id -eq $r.Id } | Select-Object -First 1
      if (-not $c) { continue }
      Copy-Item -LiteralPath $c.Path -Destination (Join-Path $bakDir ($c.Base + '.md')) -Force
      Copy-Item -LiteralPath $c.Path -Destination (Join-Path $arcDir ($c.Base + '.md')) -Force
      $extra = ("retired_at: {0}`nretire_reason: {1} 天未命中且零引用" -f $today, $RetireDays)
      if (Set-Status $c.Path '仅历史' $extra) { $acted.retire++ }
    }
    foreach ($m in $merge) {
      $a = $cards | Where-Object { $_.Id -eq $m.A } | Select-Object -First 1
      $b = $cards | Where-Object { $_.Id -eq $m.B } | Select-Object -First 1
      if (-not $a -or -not $b) { continue }
      # 引用多者留下；引用打平时留**新的**（2026-12-13 修：原写法 -ge 平票留 A，把更新的卡杀掉，蒸馏等于倒着走）
      $ca = [int]$cite[$a.Id]; $cb = [int]$cite[$b.Id]
      if ($ca -gt $cb) { $keep = $a }
      elseif ($cb -gt $ca) { $keep = $b }
      else {
        $ta = [datetime]::MinValue; $tb = [datetime]::MinValue
        try { $ta = [datetime]::Parse($a.Created) } catch { }
        try { $tb = [datetime]::Parse($b.Created) } catch { }
        $keep = if ($tb -gt $ta) { $b } else { $a }
      }
      $kill = if ($keep.Id -eq $a.Id) { $b } else { $a }
      Copy-Item -LiteralPath $kill.Path -Destination (Join-Path $bakDir ($kill.Base + '.md')) -Force
      $extra = ("superseded_by: [[{0}]]`nmerged_at: {1}`nmerge_reason: 同主题标题近似（Jaccard {2}）" -f $keep.Base, $today, $m.Jaccard)
      if (Set-Status $kill.Path 'superseded' $extra) { $acted.merge++ }
    }
  } catch {
    [Console]::Error.WriteLine("执行出错，按备份回滚：$($_.Exception.Message)")
    foreach ($f in (Get-ChildItem -LiteralPath $bakDir -File -ErrorAction SilentlyContinue)) {
      $tgt = Get-ChildItem -LiteralPath $cardsRoot -Recurse -File -Filter $f.Name | Select-Object -First 1
      if ($tgt) { Copy-Item -LiteralPath $f.FullName -Destination $tgt.FullName -Force }
    }
    exit 1
  }

  # 索引跟上再体检；不过就按备份回滚，不留半改状态
  $idxTool = Join-Path $repo 'tools\build-memory-index.ps1'
  if (Test-Path -LiteralPath $idxTool) { & pwsh -NoProfile -File $idxTool *> $null }
  $lint = Join-Path $memDir 'lint-memory.ps1'
  $lintOut = & pwsh -NoProfile -File $lint 2>&1 | Out-String
  if ($LASTEXITCODE -ne 0) {
    foreach ($f in (Get-ChildItem -LiteralPath $bakDir -File -ErrorAction SilentlyContinue)) {
      $tgt = Get-ChildItem -LiteralPath $cardsRoot -Recurse -File -Filter $f.Name | Select-Object -First 1
      if ($tgt) { Copy-Item -LiteralPath $f.FullName -Destination $tgt.FullName -Force }
    }
    if (Test-Path -LiteralPath $idxTool) { & pwsh -NoProfile -File $idxTool *> $null }
    [Console]::Error.WriteLine('治理后 lint 不过，已按备份回滚：')
    [Console]::Error.WriteLine($lintOut.Trim())
    exit 1
  }
  $msg = "已执行：退役 $($acted.retire) 张（status→仅历史，归档副本在 $arcDir）/ 合并 $($acted.merge) 张（superseded）；备份在 $bakDir"
  [IO.File]::AppendAllText((Join-Path $logsRoot ("slow-{0}.md" -f $today)), ($msg + "`n"), $utf8)
  $out.applied = $true
  $out.actions = $acted
}

# ---- 进核（P2）放在最后：它会把核写进 AGENTS 注入块，先退役合并再动核 ----
$coreMsg = ''
if ($ApplyCore) {
  $coreMsg = Invoke-CorePromotion
  if ($coreMsg) { "  $coreMsg" }
  $out.core = $coreMsg
}

if ($Json) { $out | ConvertTo-Json -Depth 6 } else {
  "蒸馏周治理：卡 $($cards.Count) / 核 $coreLines/30 / 退役 $($retire.Count) / 合并 $($merge.Count) / 有资格晋级 $($promote.Count) / 热度够但没证据 $($blockedPromote.Count) / 可能冲突 $($conflict.Count)（-DryRun=$([bool]$DryRun)）"
  if ($coreNew -and $coreDid) { "  进核：" + $coreNew + $(if ($coreVictim) { "（挤 $($coreVictim.Anchor)）" } else { '' }) }
  if ($coreExit.Count) { "  该出核 $($coreExit.Count) 条：$((($coreExit | ForEach-Object { $_.Anchor }) -join ', '))" }
  foreach ($x in ($conflict | Select-Object -First 3)) { "  冲突? [$($x.A)] ↔ [$($x.B)] · 重合 $($x.Jaccard) · $($x.ATitle)" }
  foreach ($r in ($retire | Select-Object -First 5)) { "  退役? [$($r.Id)] 静默 $($r.SilentDays) 天 · $($r.Title)" }
  foreach ($m in ($merge | Select-Object -First 3)) { "  合并? [$($m.A)] ↔ [$($m.B)] · Jaccard $($m.Jaccard)" }
  foreach ($p in ($promote | Select-Object -First 3)) { "  晋级? [$($p.Id)] 命中 $($p.Hits) · 卡间引用 $($p.CardCite) · $($p.Title)" }
  if ($Apply -or $ApplyCore) { "  已生效：退役 $($acted.retire) / 合并 $($acted.merge) / 进核 $(if ($coreDid) { '1 条' } else { '0 条' })" } else { "（-DryRun：只出提案，没有写任何盘）" }
  "  → $(Join-Path $propRoot ("{0}-weekly.md" -f $today))"
if ($gapTodoPath) { "  待补卡：$gapTodoRel" }
}
exit 0