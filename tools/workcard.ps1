#Requires -Version 7.0
<#
.SYNOPSIS
  派单工作牌：按「这一轮要干什么」挑出该带进上下文的东西，写成一页。

.DESCRIPTION
  三档，各走各的通道，不混在一个池里比分数：
  1 硬约束：用户的放行原话（work\gate\history.jsonl）+ 卡上 kind=user 的结论 —— 命中必进，不被定额裁
  2 同类错：kind=error 的卡（我犯过的错），按 topic / 关键词匹配取最近 2 条；历史卡没有 kind 的算 legacy，也进这一档但标注
  3 骨架：不重复内容，只指向 AGENTS.md 的记忆核块

  选完留证：work\cards\<日期>-<时分>-<slug>.md 里写清「候选几条 → 进了哪几条 → 每条依据 → 丢掉的及原因」。
  一条都没匹配上，写 memory\_gaps.jsonl（type=inject），交给蒸馏落待补卡——不许硬凑。

.PARAMETER Task
  本轮任务描述（原话最好）。

.PARAMETER Role
  当前角色（planner / researcher / builder / reviewer / router），只作留痕。

.PARAMETER Topics
  可选的 topic 列表，逗号分隔；命中即算强匹配。

.PARAMETER Files
  可选的变更面，逗号分隔；写进工作牌当上下文。

.PARAMETER AsText
  直接把工作牌正文打到 stdout（派单时嵌进 prompt 用），同时照常落文件。

.PARAMETER Json
  输出结构化结果。

.EXAMPLE
  pwsh tools\workcard.ps1 "给雅乐台补多轨" -Role builder
  pwsh tools\workcard.ps1 "改脚本前先备份" -AsText
#>
[CmdletBinding()]
param(
  [Parameter(Position = 0)][string]$Task = '',
  [string]$Role = '',
  [string]$Topics = '',
  [string]$Files = '',
  [switch]$AsText,
  [switch]$Json
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$cardsRoot = Join-Path $repo 'memory\cards'
$gateHistory = Join-Path $repo 'work\gate\history.jsonl'
$gapsFile = Join-Path $repo 'memory\_gaps.jsonl'
$outDir = Join-Path $repo 'work\cards'
$utf8 = New-Object System.Text.UTF8Encoding($false)

if (-not $Task.Trim()) { [Console]::Error.WriteLine('用法：pwsh tools\workcard.ps1 "任务描述" [-Role builder] [-Topics a,b] [-Files x,y] [-AsText]'); exit 1 }
if (-not (Test-Path -LiteralPath $cardsRoot)) { [Console]::Error.WriteLine("缺卡目录：$cardsRoot"); exit 4 }
if (-not (Test-Path -LiteralPath $outDir)) { New-Item -ItemType Directory -Path $outDir -Force | Out-Null }

# ---------- 中文二分匹配（不用分词库：取二字组交集，停用字先剔） ----------
$stopChar = '的了是在和与及把我你他她它这那不有个一要就都而对为以上下中里说做没问题'
function Get-Grams([string]$s) {
  $t = ($s -replace '[\s\p{P}\p{S}]', '')
  $set = New-Object System.Collections.Generic.HashSet[string]
  if ($t.Length -lt 2) { if ($t) { [void]$set.Add($t) }; return ,$set }
  for ($i = 0; $i -lt $t.Length - 1; $i++) {
    $g = $t.Substring($i, 2)
    if ($stopChar.Contains($g[0]) -and $stopChar.Contains($g[1])) { continue }
    [void]$set.Add($g)
  }
  return ,$set
}
function Get-Overlap($a, $b) { $n = 0; foreach ($x in $a) { if ($b.Contains($x)) { $n++ } }; return $n }

$taskGrams = Get-Grams $Task
$topicList = @($Topics -split '[,，;；\s]+' | Where-Object { $_ })
$fileList = @($Files -split '[,，;；]+' | Where-Object { $_ })

# ---------- 读卡 ----------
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
  $oneLine = ''
  if ($body -match '(?ms)^##\s*一句话\s*$(.*?)(?=^##\s|\z)') {
    $oneLine = (($Matches[1] -split "`r?`n") | Where-Object { $_.Trim() } | Select-Object -First 1)
    if ($oneLine) { $oneLine = $oneLine.Trim() }
  }
  $score = 0.0
  try { $score = [double]$fm['use_score'] } catch { $score = 0.0 }
  return [pscustomobject]@{
    Path = $f.FullName; Id = [string]$fm['card_id']; Title = [string]$fm['title']
    Status = [string]$fm['status']; Topic = [string]$fm['topic']; Kind = [string]$fm['kind']
    Evidence = [string]$fm['evidence_ids']; Created = [string]$fm['created']; Keywords = [string]$fm['keywords']
    ProjectKey = [string]$fm['project_key']; UseScore = $score; OneLine = $oneLine
  }
}
$cards = @()
foreach ($f in (Get-ChildItem -LiteralPath $cardsRoot -Recurse -File -Filter '*.md')) {
  $c = Read-Card $f
  if ($c.Id -and $c.Status -ne '退役') { $cards += $c }
}

# ---------- 档1：用户的放行原话（真原话，逐字） ----------
$approvals = @()
if (Test-Path -LiteralPath $gateHistory) {
  foreach ($ln in (Get-Content -LiteralPath $gateHistory -Encoding UTF8)) {
    if (-not $ln.Trim()) { continue }
    try { $o = $ln | ConvertFrom-Json } catch { continue }
    if (-not $o.approval) { continue }
    $approvals += [pscustomobject]@{ Ts = [string]$o.ts; Task = [string]$o.task; Text = [string]$o.approval }
  }
}
# 快线事件里存了逐字原话的（user_words 非空）也算原话来源；这是 2026-12-13 之前最缺的一环
$fastRoot = Join-Path $repo 'memory\fast'
if (Test-Path -LiteralPath $fastRoot) {
  foreach ($f in (Get-ChildItem -LiteralPath $fastRoot -Recurse -File -Filter 'f*.md' -ErrorAction SilentlyContinue)) {
    $head = ''
    foreach ($line in (Get-Content -LiteralPath $f.FullName -Encoding UTF8 -TotalCount 60)) {
      if ($line -eq '---' -and $head) { break }
      if ($line -match '^user_words:\s*(.+)$') { $head = $Matches[1].Trim().Trim('"'); break }
    }
    if (-not $head) { continue }
    $approvals = @($approvals) + [pscustomobject]@{ Ts = $f.BaseName; Task = ''; Text = $head }
  }
}
$hard = @()
$weak = @()
foreach ($a in ($approvals | Select-Object -Last 60)) {
  if ($a.Text -match '^（') { continue }
  $ovA = Get-Overlap $taskGrams (Get-Grams $a.Text)
  $ovT = Get-Overlap $taskGrams (Get-Grams $a.Task)
  # 门槛 3 个二字组（2026-12-13 试跑修正）：1-2 处重合基本都是「直接」「不要」这类口水词，会把无关原话当约束
  if ($ovA -ge 3) { $hard += [pscustomobject]@{ Ref = "原话·$($a.Ts)"; Text = $a.Text; Why = "原话本身重合 $ovA 处"; Kind = 'user'; Ov = $ovA } }
  elseif ($ovT -ge 3) { $hard += [pscustomobject]@{ Ref = "原话·$($a.Ts)"; Text = $a.Text; Why = "同一件事（任务重合 $ovT 处）"; Kind = 'user'; Ov = $ovT } }
  elseif ($ovA -ge 1 -and $ovT -ge 1) { $weak += [pscustomobject]@{ Ref = "原话·$($a.Ts)"; Text = $a.Text; Why = "只擦到 $([Math]::Max($ovA,$ovT)) 个二字组（多半是「直接/不要」这类口水词）" } }
}
foreach ($c in ($cards | Where-Object { $_.Kind -eq 'user' })) {
  $ov = Get-Overlap $taskGrams (Get-Grams ($c.Title + ' ' + $c.Keywords + ' ' + $c.Topic))
  if ($ov -ge 2 -or ($topicList -and $topicList -contains $c.Topic)) {
    $hard += [pscustomobject]@{ Ref = "[$($c.Id)] $($c.Title)"; Text = $c.Title; Why = "kind=user，命中 $ov 处"; Kind = 'user'; Ov = $ov }
  }
}
$hard = @($hard | Sort-Object Ov -Descending | Select-Object -First 5)

# ---------- 档0：画像（全局 kind=user，不靠字面命中，每轮都带） ----------
# 理由（2026-12-14）：画像卡讲的是他「怎么干活」，与本轮任务字面必无重合；
# 只靠 taskGrams 命中等于永远不进牌，那就还是「不更懂他」。取 use_score 最高的 2 条。
$persona = @()
$seenPersona = @{}
foreach ($c in ($cards | Where-Object { $_.Kind -eq 'user' -and $_.ProjectKey -eq 'global' -and $_.Status -eq '生效' })) {
  if ($seenPersona.ContainsKey($c.Id)) { continue }
  $seenPersona[$c.Id] = $true
  $persona += [pscustomobject]@{ Ref = "[$($c.Id)] $($c.Title)"; Text = $c.OneLine; Why = "画像（全局，use_score $($c.UseScore)）"; Score = [double]$c.UseScore; Id = $c.Id }
}
$personaTop = @($persona | Sort-Object -Property @{ Expression = 'Score'; Descending = $true }, @{ Expression = 'Id' } | Select-Object -First 2)

# ---------- 档2：我犯过的错（kind=error；历史卡 legacy 也算，标注清楚） ----------
$errs = @()
foreach ($c in $cards) {
  if ($c.Kind -eq 'user') { continue }
  $isErr = ($c.Kind -eq 'error')
  $isLegacy = (-not $c.Kind)
  if (-not ($isErr -or $isLegacy)) { continue }
  $topicHit = ($topicList -and $topicList -contains $c.Topic)
  $ov = Get-Overlap $taskGrams (Get-Grams ($c.Title + ' ' + $c.Keywords + ' ' + $c.Topic))
  # 相似度 = 字面命中 + topic 命中算 1 分；error 卡门槛 1 分，legacy 卡门槛 2 分（防止整片 topic 灌进来）
  $score = $ov + $(if ($topicHit) { 1 } else { 0 })
  if ($isErr -and $score -lt 1) { continue }
  if ($isLegacy -and $score -lt 2) { continue }
  $tag = if ($isErr) { 'kind=error' } else { 'legacy（未标 kind）' }
  $dt = [datetime]::MinValue
  try { $dt = [datetime]::Parse($c.Created) } catch { }
  $errs += [pscustomobject]@{ Ref = "[$($c.Id)] $($c.Title)"; Why = "$tag，相似$score（字面 $ov$(if ($topicHit) { ' + topic' } else { '' })）"; Kind = 'error'; Ov = $score; Created = $dt; Legacy = $isLegacy }
}
$errsAll = @($errs | Sort-Object -Property @{ Expression = 'Ov'; Descending = $true }, @{ Expression = 'Created'; Descending = $true })
$errTop = @($errsAll | Select-Object -First 2)
$errDrop = @($errsAll | Select-Object -Skip 2)

# ---------- 丢掉的 ----------
$dropped = @()
foreach ($d in $errDrop) { $dropped += [pscustomobject]@{ Ref = $d.Ref; Why = "超定额（同类错只取 2 条），命中 $($d.Ov)" } }
foreach ($w in $weak) { $dropped += [pscustomobject]@{ Ref = $w.Ref; Why = "原话未达门槛：" + $w.Why } }

# ---------- 缺口 ----------
$gapNote = ''
if (-not $hard.Count -and -not $errTop.Count) {
  $gapNote = '本轮工作牌三档全空：没有匹配到用户原话，也没有匹配到同类错卡'
  $line = [ordered]@{ ts = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); type = 'inject'; q = $Task; note = $gapNote } | ConvertTo-Json -Compress
  [IO.File]::AppendAllText($gapsFile, ($line + "`n"), $utf8)
}

# ---------- 落文件 ----------
$stamp = Get-Date -Format 'yyyyMMdd-HHmm'
$slug = ($Task -replace '[\s\p{P}\p{S}]', '')
if ($slug.Length -gt 16) { $slug = $slug.Substring(0, 16) }
if (-not $slug) { $slug = 'task' }
$outPath = Join-Path $outDir ("{0}-{1}.md" -f $stamp, $slug)

$md = New-Object System.Collections.Generic.List[string]
$md.Add("# 工作牌 $((Get-Date).ToString('yyyy-MM-dd HH:mm'))")
$md.Add('')
$md.Add("- 任务：$Task")
if ($Role) { $md.Add("- 角色：$Role") }
if ($topicList) { $md.Add("- topic：$($topicList -join ' / ')") }
if ($fileList) { $md.Add("- 变更面：$($fileList -join ' / ')") }
$md.Add("- 生成：``pwsh tools\workcard.ps1 ""$Task""``")
$md.Add('')
$md.Add('## 0 画像（全局 kind=user，不靠字面命中，每轮都带）')
$md.Add('')
if ($personaTop.Count) { foreach ($p in $personaTop) { $md.Add("- $($p.Ref)：$($p.Text) —— 依据：$($p.Why)") } }
else { $md.Add('- （无：还没有全局生效画像卡）') }
$md.Add('')
$md.Add('## 1 硬约束（用户原话，命中必进，不被定额裁）')
$md.Add('')
if ($hard.Count) { foreach ($h in $hard) { $md.Add("- $($h.Ref)：「$($h.Text)」 —— 依据：$($h.Why)") } }
else { $md.Add('- （无命中：没有一条原话与这轮任务字面重合）') }
$md.Add('')
$md.Add('## 2 同类错（我犯过的，按同类取最近 2 条）')
$md.Add('')
if ($errTop.Count) { foreach ($e in $errTop) { $md.Add("- $($e.Ref) —— 依据：$($e.Why)") } }
else { $md.Add('- （无命中：没有同类错卡）') }
$md.Add('')
$md.Add('## 3 骨架（不在这里重复）')
$md.Add('')
$md.Add('- 去读 AGENTS.md 的「本轮常驻：记忆核」块，每轮已经在上下文里；这页只补针对本轮的东西。')
$md.Add('')
$md.Add('## 4 未进与原因（dropped）')
$md.Add('')
if ($dropped.Count) {
  foreach ($d in ($dropped | Select-Object -First 6)) { $md.Add("- $($d.Ref)：$($d.Why)") }
  if ($dropped.Count -gt 6) { $md.Add("- ……其余 $($dropped.Count - 6) 条同样超定额，不逐条列") }
}
else { $md.Add('- 无（没有因定额被裁掉的候选）') }
$md.Add('')
$md.Add('## 5 缺口')
$md.Add('')
$md.Add("- $($gapNote ? $gapNote : '无；' + '候选 ' + ($hard.Count + $errsAll.Count) + ' 条，进 ' + ($hard.Count + $errTop.Count) + ' 条')")
[IO.File]::WriteAllText($outPath, (($md -join "`n") + "`n"), $utf8)

if ($Json) {
  [ordered]@{
    task = $Task; role = $Role; file = $outPath
    picked = [ordered]@{ hard = $hard.Count; error = $errTop.Count }
    dropped = $dropped.Count; gap = [bool]$gapNote
    items = @($hard + $errTop)
  } | ConvertTo-Json -Depth 8
  exit 0
}

if ($AsText) {
  ($md -join "`n")
  exit 0
}

"工作牌：$outPath"
"  硬约束 $($hard.Count) 条 / 同类错 $($errTop.Count) 条 / 丢掉 $($dropped.Count) 条"
if ($gapNote) { "  缺口已记：$gapsFile" }
exit 0