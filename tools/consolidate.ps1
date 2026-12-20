#Requires -Version 7.0
<#
.SYNOPSIS
  语义边界触发巩固：把快线（EPG）里成段的事件压成慢线（TAN）的一张卡。

.DESCRIPTION
  对应 GAM 的 Semantic-Event-Triggered State Switching：
  - 只读 seq > _state.json 的 lastSeq 的事件，事件本身不改（流水只追加）
  - 相邻两件的词面边界：2-gram Jaccard < -Threshold 或 topic_guess 变化 → 切段
  - 兜底强制切：单段 > -MaxSpan 件，或跨 > -SpanDays 天（防边界漏判导致永不巩固，
    对应论文里 40% 分割噪声下仍要稳的那条性质）
  - 单件转正：一个事件自成一段时等不到「伙伴」（闸收尾事件两两词面互不相似，Jaccard 必然切开），
    所以龄 ≥ -LonelyDays 天（默认 2）的单件段直接落卡，不然高信号事件永久沉底、游标也推不动
  - 游标只推到「连续已消费」处：待积的单件不会被一跃而过；已在卡里的（卡面 origin）不重复落卡
  - 默认 -DryRun 只打印提案；-Apply 才落卡，落完立刻跑 lint，红就删卡回滚、不推进游标
  - 实话：这是**词面边界**（确定性、离线、可回归），不是 embedding 语义；-Embed 接口留给以后

.EXAMPLE
  pwsh tools\consolidate.ps1
  pwsh tools\consolidate.ps1 -Apply
  pwsh tools\consolidate.ps1 -Threshold 0.2 -MaxSpan 6 -Json

.OUTPUTS
  退出码：0 无事可做或试跑成功；1 -Apply 落卡后 lint 不过（已回滚）；2 参数/路径不对。
#>
[CmdletBinding()]
param(
  [switch]$Apply,
  [double]$Threshold = 0.10,
  [int]$MaxSpan = 8,
  [double]$SpanDays = 3,
  [int]$MinEvents = 2,
  [double]$LonelyDays = 2,
  [switch]$Json
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$memDir = Join-Path $repo 'memory'
$fastRoot = Join-Path $memDir 'fast'
$statePath = Join-Path $fastRoot '_state.json'
$cardsRoot = Join-Path $memDir 'cards'
$lint = Join-Path $memDir 'lint-memory.ps1'
$utf8 = New-Object System.Text.UTF8Encoding($false)

if (-not (Test-Path -LiteralPath $fastRoot)) { [Console]::Error.WriteLine("缺快线目录：$fastRoot"); exit 2 }
if (-not (Test-Path -LiteralPath $cardsRoot)) { [Console]::Error.WriteLine("缺卡片目录：$cardsRoot"); exit 2 }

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

function Read-Event([System.IO.FileInfo]$f) {
  $t = [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8)
  $fm = @{}
  if ($t -match '(?s)^---\r?\n(.*?)\r?\n---\r?\n?(.*)$') {
    $fmText = $Matches[1]; $bodyAll = $Matches[2]
    foreach ($ln in ($fmText -split "`r?`n")) {
      if ($ln -match '^([a-z_]+):\s*(.*)$') { $fm[$Matches[1]] = $Matches[2].Trim() }
    }
  } else { $bodyAll = $t }
  $say = ''
  # 原话段标题可能带后缀（fast-log 写的是「## 原话（用户逐字，未经改写）」），
  # 只认 `## 原话` 会把整段正文连同小标题一起吃进来：卡标题被污染成 `##-原话-用户`，
  # 「## 一句话」段落成另一个标题 → lint 判缺内容段 → 整批落卡回滚（2026-12-14 两次实测）。
  if ($bodyAll -match '(?s)##\s*原话[^\r\n]*\r?\n+(.+?)(\r?\n##\s|\z)') { $say = ($Matches[1].Trim() -replace '\s+', ' ') }
  elseif ($bodyAll.Trim()) { $say = ($bodyAll.Trim() -replace '\s+', ' ') }
  $seq = 0
  if ($fm['seq']) { $seq = [int]$fm['seq'] }
  return [pscustomobject]@{
    Id = $fm['id']; Seq = $seq; Topic = $fm['topic_guess']; Created = $fm['created']
    Text = $say; Base = $f.BaseName; Path = $f.FullName; Bigrams = (Get-Bigrams $say)
  }
}

# ---- 读游标 ----
$lastSeq = 0
if (Test-Path -LiteralPath $statePath) {
  try { $lastSeq = [int](Get-Content -LiteralPath $statePath -Raw -Encoding UTF8 | ConvertFrom-Json).lastSeq } catch { $lastSeq = 0 }
}

# ---- 读未巩固事件 ----
# 已在卡里的快线事件（卡面 `origin: memory/fast/<年月>/fXX-…`）不再落第二遍：
# 游标一旦被手工回拨（补漏），重复落卡就是垃圾。
$carded = [System.Collections.Generic.HashSet[string]]::new()
foreach ($cf in (Get-ChildItem -LiteralPath $cardsRoot -Recurse -File -Filter '*.md')) {
  $ct = [IO.File]::ReadAllText($cf.FullName, [Text.Encoding]::UTF8)
  foreach ($m in [regex]::Matches($ct, '(?m)^origin:\s*memory/fast/[^\r\n]*?(f\d+)-')) { [void]$carded.Add($m.Groups[1].Value) }
}
$allNew = @()
foreach ($f in (Get-ChildItem -LiteralPath $fastRoot -Recurse -File -Filter 'f*.md')) {
  $e = Read-Event $f
  if ($e.Seq -gt $lastSeq) { $allNew += $e }
}
$allNew = @($allNew | Sort-Object Seq)
$events = @($allNew | Where-Object { -not $carded.Contains([string]$_.Id) })

if ($events.Count -eq 0) {
  if ($Json) { [pscustomobject]@{ lastSeq = $lastSeq; segments = 0; note = '无未巩固事件' } | ConvertTo-Json -Depth 4 } else { "无未巩固事件（lastSeq=$lastSeq）。" }
  exit 0
}

# ---- 切段 ----
# 用 List[object] 装段：PowerShell 的管道会把「数组的数组」摊平，段结构会被拆散
$segments = [System.Collections.Generic.List[object]]::new()
$cur = [System.Collections.Generic.List[object]]::new()
$cur.Add($events[0])
$startTime = [datetime]::Parse($events[0].Created)
for ($i = 1; $i -lt $events.Count; $i++) {
  $prev = $cur[$cur.Count - 1]; $next = $events[$i]
  $j = Get-Jaccard $prev.Bigrams $next.Bigrams
  $topicChanged = ($prev.Topic -ne $next.Topic) -and $prev.Topic -and $next.Topic
  $boundary = ($j -lt $Threshold) -or $topicChanged
  $overSpan = ($cur.Count -ge $MaxSpan)
  $overDays = $false
  try { $overDays = (([datetime]::Parse($next.Created)) - $startTime).TotalDays -gt $SpanDays } catch { }
  if ($boundary -or $overSpan -or $overDays) {
    $segments.Add($cur)
    $cur = [System.Collections.Generic.List[object]]::new()
    $cur.Add($next)
    $startTime = [datetime]::Parse($next.Created)
  } else { $cur.Add($next) }
}
$segments.Add($cur)

$report = @()
$eligible = [System.Collections.Generic.List[object]]::new()
$nowTs = Get-Date
foreach ($seg in $segments) {
  $first = $seg[0]; $last = $seg[$seg.Count - 1]
  $fd = [datetime]::MinValue; $ld = [datetime]::MinValue
  try { $fd = [datetime]::Parse($first.Created) } catch { }
  try { $ld = [datetime]::Parse($last.Created) } catch { }
  # 单件段转正：一篇只有一个事件的段永远等不到「伙伴」（闸收尾事件两两词面互不相似，
  # Jaccard 必然切开），不放行就等于高信号事件永久沉在快线里、游标也永远推不动。
  $ageDays = if ($fd -ne [datetime]::MinValue) { ($nowTs - $fd).TotalDays } else { 0 }
  $aged = ($seg.Count -lt $MinEvents) -and ($ageDays -ge $LonelyDays)
  $report += [pscustomobject]@{
    Range = "$($first.Id)…$($last.Id)"; Count = $seg.Count; Topic = $first.Topic
    First = $fd; Last = $ld; Text = $first.Text
    AgeDays = [math]::Round($ageDays, 1); Aged = $aged
  }
  if ($seg.Count -ge $MinEvents -or $aged) { $eligible.Add($seg) }
}
if ($Json -and -not $Apply) {
  [pscustomobject]@{ lastSeq = $lastSeq; segments = $report; eligible = $eligible.Count; applied = 0 } | ConvertTo-Json -Depth 5
  exit 0
}

"未巩固事件 $($events.Count) 件 → 切出 $($segments.Count) 段（可落卡 $($eligible.Count) 段，阈值 Jaccard<$Threshold / 段≤$MaxSpan 件 / 跨≤$SpanDays 天 / 单件满 $LonelyDays 天转正）"
foreach ($s in $report) {
  $mark = if ($s.Count -ge $MinEvents) { '✓' } elseif ($s.Aged) { '✓转正' } else { '·待积' }
  "  $mark $($s.Range) · $($s.Count) 件 · 龄 $($s.AgeDays) 天 · $($s.Topic) · $($s.First.ToString('MM-dd HH:mm'))→$($s.Last.ToString('MM-dd HH:mm'))"
  "      $($s.Text)"
}
if (-not $Apply) { "（试跑：没有写任何文件。要落卡加 -Apply）"; exit 0 }
if ($eligible.Count -eq 0) { "（没有达到 -MinEvents=$MinEvents 或 -LonelyDays=$LonelyDays 的段，游标不动）"; exit 0 }

# ---- 落卡 ----
$maxE = 0
foreach ($f in (Get-ChildItem -LiteralPath $cardsRoot -Recurse -File -Filter '*.md')) {
  $head = [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8)
  if ($head -match '(?m)^card_id:\s*e(\d+)') { $n = [int]$Matches[1]; if ($n -gt $maxE) { $maxE = $n } }
}
$vocab = @('骨架', '决策', '路由', '闸门', '护栏', '副本', '仓库', '记忆', '技能', '环境', '工具', '纪律', '事故', '账本', '闭环', '验收', '备份')
$created = @()
$e = $maxE
foreach ($seg in $eligible) {
  $e++
  $first = $seg[0]; $last = $seg[-1]
  $topic = if ($vocab -contains $first.Topic) { $first.Topic } else { '记忆' }
  $brief = ($first.Text -replace '[\s，。？！、；：""''「」『』（）【】《》,\.\?!/\\|:;\(\)\[\]<>…—\-]+', '-').Trim('-')
  $brief = $brief.Trim('#').Trim('-')                       # 兜底：摘要不能是 Markdown 标题
  if ($brief.Length -gt 8) { $brief = $brief.Substring(0, 8).Trim('-') }
  if (-not $brief) { $brief = '未命名段' }
  $title = "快线巩固 $($first.Id)–$($last.Id)：$brief"
  $fname = ($title -replace '[\\/:*?"<>|]+', '-')
  if ($fname.Length -gt 30) { $fname = $fname.Substring(0, 30).Trim('-') }
  $cardPath = Join-Path (Join-Path $cardsRoot (Get-Date -Format 'yyyy-MM')) ($fname + '.md')
  $one = $first.Text
  if ($one -match '^\s*#') { $one = $brief }            # 兜底：一句话不能是标题，否则 lint 判缺内容段
  if ($one.Length -gt 60) { $one = $one.Substring(0, 60) }
  $points = @()
  foreach ($ev in $seg) { $points += ("- [{0}] {1} — {2}" -f $ev.Id, $ev.Created, $ev.Text) }
  $kws = ((@(@($seg | ForEach-Object { $_.Topic }) + '快线巩固') | Select-Object -Unique) -join ', ')
  $lines = @(
    '---'
    'type: memory'
    'status: 生效'
    ("created: {0}" -f (Get-Date -Format 'yyyy-MM-dd'))
    ("updated: {0}" -f (Get-Date -Format 'yyyy-MM-dd'))
    ("title: {0}" -f $title)
    'project: dsh-dispatch-team'
    'project_key: dsh-dispatch'
    ("topic: {0}" -f $topic)
    ("card_id: e{0}" -f $e)
    ("tags: [memory/{0}, memory/{1}]" -f $topic, (Get-Date -Format 'yyyy-MM'))
    ("aliases: [e{0}, {1}]" -f $e, $title)
    ("keywords: [{0}]" -f $kws)
    ("origin: memory/fast/{0}/{1}" -f (Get-Date -Format 'yyyy-MM'), $first.Base)
    '---'
    ''
    '## 一句话'
    ''
    $one
    ''
    '## 要点'
    ''
    ($points -join "`n")
    ''
    '## 行为锚点'
    ''
    ("- {0} · e{1} · 源快线 {2}…{3}" -f (Get-Date -Format 'yyyy-MM-dd'), $e, $first.Id, $last.Id)
    ''
  )
  [IO.File]::WriteAllText($cardPath, ($lines -join "`n"), $utf8)
  $created += [pscustomobject]@{ Id = "e$e"; Path = $cardPath; Title = $title; Events = $seg.Count }
}

"已落卡 $($created.Count) 张："
foreach ($c in $created) { "  [$($c.Id)] $($c.Title)（$($c.Events) 件）" }

# 索引先跟上再体检（2026-12-13 实测）：索引是落卡前生成的，新卡必然不在里面，
# lint 会把「索引过期」判成红 → 刚落的卡当场被删、游标不动，自动巩固 100% 回滚。
$idxTool = Join-Path $repo 'tools\build-memory-index.ps1'
function Update-MemoryIndex {
  if (Test-Path -LiteralPath $idxTool) { & pwsh -NoProfile -File $idxTool *> $null }
}
Update-MemoryIndex

$lintOut = & pwsh -NoProfile -File $lint 2>&1 | Out-String
if ($LASTEXITCODE -ne 0) {
  foreach ($c in $created) { try { [IO.File]::Delete($c.Path) } catch { [Console]::Error.WriteLine("删卡失败，需人工删：$($c.Path)") } }
  Update-MemoryIndex
  [Console]::Error.WriteLine('lint 不过，已删卡回滚（游标未推进）：')
  [Console]::Error.WriteLine($lintOut.Trim())
  exit 1
}

# 游标只推到「连续已消费」的位置：不能直接取最大 seq——待积的单件段（比如闸收尾事件）
# 会被一跃而过，再也拿不回来（2026-12-14 实测：f25–f28 就是这样被跳掉的）。
$consumed = [System.Collections.Generic.HashSet[int]]::new()
foreach ($seg in $eligible) { foreach ($ev in $seg) { [void]$consumed.Add([int]$ev.Seq) } }
$newLast = $lastSeq
foreach ($ev in $allNew) {
  if ($consumed.Contains([int]$ev.Seq) -or $carded.Contains([string]$ev.Id)) { $newLast = [int]$ev.Seq; continue }
  break                                                     # 撞到第一件没消费的就停，后面的下次再来
}
$state = [ordered]@{ lastSeq = $newLast; lastRun = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); lastCards = @($created | ForEach-Object { $_.Id }); note = '事件不改，只推进游标'; indexNote = '索引/MOC 已随落卡重建（tools\build-memory-index.ps1）' }
[IO.File]::WriteAllText($statePath, (($state | ConvertTo-Json -Depth 4) + "`n"), $utf8)
"lint 通过；游标推进到 seq=$newLast。"
"注意：memory\_index.md 与 maps\ 已随之重建（tools\build-memory-index.ps1）。"
exit 0