#Requires -Version 7.0
<#
.SYNOPSIS
  快线事件登记（EPG 对应层）：一条原话一件，只追加不改，永不进核。

.DESCRIPTION
  GAM 的 Event Progression Graph 在本项目的落地：
  - 事件落在 memory\fast\<年>-<月>\fNNN-<语义短名>.md，必填 type/tier/seq/id/topic_guess/created/source
  - 单件 ≤ 2 KB；禁出链（`[[`），避免污染慢线的引用计数与晋级判据
  - 事件写完不改：巩固进度只记在 memory\fast\_state.json 的 lastSeq，不回头改事件
  - 巩固由 tools\consolidate.ps1 按语义边界触发，这里只负责收

  2026-12-16 多账号并行写（A 档）：序号改成「号段预分配」，账号分房间。
  - 号段：`_seq-alloc.json` 记全局 last 与每账号已租号段；每个账号一次租 -SeqSpan 个号，
    租到后在号段里本地发号。租号与发号都进 `.seq.lock`（CreateNew 独占 + 30 秒陈旧自愈）。
    并发只会浪费号（空洞），不会重号；空洞记 `_seq-alloc.jsonl` 可追溯。
  - 房间：-Account 非空时写 memory\fast\<account>\<年>-<月>\，frontmatter 多一行 `account:`；
    不带 -Account 的老调用照旧写 memory\fast\<年>-<月>\，序号同样走分配器（不重号）。
  - 只隔离写入，不隔离召回：检索递归扫 memory\fast，_index.jsonl 一行一件供跨账号列举。

.EXAMPLE
  pwsh tools\fast-log.ps1 -Add "闸门五项缺一不可，放行原话只认人说的" -Topic 闸门
  pwsh tools\fast-log.ps1 -Add "先快照再改 mustMatch" -Topic 纪律 -Keywords 快照,哈希
  pwsh tools\fast-log.ps1 -Ask "要不要合并这两个夹" -UserWords "是一个就合并" -Add "归属确认后合并同名项目" -Topic 项目
  pwsh tools\fast-log.ps1 -Account doubao-default -Add "…" -UserWords "…"

.OUTPUTS
  退出码：0 写入成功（打印事件路径与 id）；2 参数不对；6 号段锁超时（不改任何文件）。
#>
[CmdletBinding()]
param(
  [string]$Add = '',
  [string]$Topic = '记忆',
  [string]$Source = '会话原话',
  [string[]]$Keywords = @(),
  [string]$At = '',
  [string]$UserWords = '',
  [string]$Ask = '',
  [string]$Note = '',
  # 账号房间键：doubao-default / doubao-profile2 / work-profile2 …；空 = 老路径（不分房间）
  [string]$Account = '',
  # 一次租多少个号（并发越大可以越大；空洞=租了没用完的数）
  [int]$SeqSpan = 5,
  # 只给测试/迁移用：默认 PSScriptRoot 的上一级 memory\fast
  [string]$FastRoot = ''
)

$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($Add)) {
  [Console]::Error.WriteLine('拒绝：-Add 不能为空（一条原话一件事件）。')
  exit 2
}
if ($Account -and $Account -notmatch '^[a-zA-Z0-9._-]{1,40}$') {
  [Console]::Error.WriteLine('拒绝：-Account 只许字母数字点横线下划线，最长 40。')
  exit 2
}

$repo = Split-Path -Parent $PSScriptRoot
$fastRoot = if ($FastRoot) { $FastRoot } else { Join-Path $repo 'memory\fast' }
$seqPath = Join-Path $fastRoot '_seq.json'
$allocPath = Join-Path $fastRoot '_seq-alloc.json'
$allocLog = Join-Path $fastRoot '_seq-alloc.jsonl'
$indexPath = Join-Path $fastRoot '_index.jsonl'
$lockPath = Join-Path $fastRoot '.seq.lock'
$utf8 = New-Object System.Text.UTF8Encoding($false)
if (-not (Test-Path -LiteralPath $fastRoot)) { New-Item -ItemType Directory -Path $fastRoot -Force | Out-Null }

function Enter-SeqLock([string]$Path, [int]$TimeoutSec = 20) {
  $deadline = (Get-Date).AddSeconds($TimeoutSec)
  while ($true) {
    try {
      return [IO.File]::Open($Path, [IO.FileMode]::CreateNew, [IO.FileAccess]::ReadWrite, [IO.FileShare]::Read)
    } catch {
      # 陈旧锁：30 秒没动就判死（写号段是毫秒级操作，超过 30 秒必然是残留）
      try {
        $fi = Get-Item -LiteralPath $Path -ErrorAction Stop
        if (((Get-Date) - $fi.LastWriteTime).TotalSeconds -gt 30) { Remove-Item -LiteralPath $Path -Force -ErrorAction Stop; continue }
      } catch { }
      if ((Get-Date) -ge $deadline) { throw "seq-lock timeout: $Path" }
      Start-Sleep -Milliseconds 80
    }
  }
}

function Get-DiskMaxSeq {
  $max = 0
  foreach ($f in (Get-ChildItem -LiteralPath $fastRoot -Recurse -File -Filter 'f*.md' -ErrorAction SilentlyContinue)) {
    if ($f.BaseName -match '^f(\d{3,})') { $n = [int]$Matches[1]; if ($n -gt $max) { $max = $n } }
  }
  return $max
}

function Get-NextSeq([string]$Acct, [int]$Span) {
  $lockFs = Enter-SeqLock $lockPath
  try {
    $alloc = [ordered]@{ last = 0; blocks = [ordered]@{} }
    if (Test-Path -LiteralPath $allocPath) {
      try {
        $a = Get-Content -LiteralPath $allocPath -Raw -Encoding UTF8 | ConvertFrom-Json -AsHashtable
        if ($a) {
          if ($a.last) { $alloc.last = [int]$a.last }
          if ($a.blocks) { foreach ($k in $a.blocks.Keys) { $alloc.blocks[$k] = $a.blocks[$k] } }
        }
      } catch { }
    }
    if (Test-Path -LiteralPath $seqPath) {
      try { $s = [int](Get-Content -LiteralPath $seqPath -Raw -Encoding UTF8 | ConvertFrom-Json).last; if ($s -gt $alloc.last) { $alloc.last = $s } } catch { }
    }
    $diskMax = Get-DiskMaxSeq
    if ($diskMax -gt $alloc.last) { $alloc.last = $diskMax }

    $seq = 0; $usedBlock = $false
    if ($Acct -and $alloc.blocks.Contains($Acct)) {
      $b = $alloc.blocks[$Acct]
      if ([int]$b.next -le [int]$b.end) { $seq = [int]$b.next; $b.next = $seq + 1; $usedBlock = $true }
    }
    if ($seq -eq 0) {
      $from = $alloc.last + 1
      $to = $alloc.last + $(if ($Acct) { [Math]::Max(1, $Span) } else { 1 })
      $seq = $from
      $alloc.last = $to
      if ($Acct) { $alloc.blocks[$Acct] = [ordered]@{ next = $from + 1; end = $to } }
    }

    [IO.File]::WriteAllText($allocPath, ($alloc | ConvertTo-Json -Depth 5), $utf8)
    $lastLine = [ordered]@{ at = (Get-Date).ToString('o'); account = $(if ($Acct) { $Acct } else { '-' }); seq = $seq; last = $alloc.last; block_reuse = $usedBlock; pid = $PID } | ConvertTo-Json -Compress
    [IO.File]::AppendAllText($allocLog, $lastLine + "`n", $utf8)
    return [pscustomobject]@{ Seq = $seq; Last = [int]$alloc.last }
  } finally {
    try { $lockFs.Dispose() } catch { }
    try { Remove-Item -LiteralPath $lockPath -Force -ErrorAction SilentlyContinue } catch { }
  }
}

$when = if ($At) { [datetime]::Parse($At) } else { Get-Date }
$ym = $when.ToString('yyyy-MM')
$dir = Join-Path $fastRoot $(if ($Account) { Join-Path $Account $ym } else { $ym })
New-Item -ItemType Directory -Path $dir -Force | Out-Null

$slug = ($Add -replace '[\s，。？！、；：""''「」『』（）【】《》,\.\?!/\\|:;\(\)\[\]<>…—\-]+', '-').Trim('-')
if ($slug.Length -gt 18) { $slug = $slug.Substring(0, 18).Trim('-') }
if (-not $slug) { $slug = '事件' }

try { $allocated = Get-NextSeq $Account $SeqSpan }
catch {
  [Console]::Error.WriteLine("号段锁不可用，未写任何事件：$($_.Exception.Message)")
  exit 6
}
$seq = $allocated.Seq
$id = 'f' + $seq
$file = Join-Path $dir ("{0}-{1}.md" -f $id, $slug)
if (Test-Path -LiteralPath $file) {
  [Console]::Error.WriteLine("拒绝：目标文件已存在（号段异常）：$file")
  exit 6
}

$kw = @($Keywords | Where-Object { $_ })
if ($kw.Count -eq 0) { $kw = @($Topic) }
$kwLine = '[' + ($kw -join ', ') + ']'

$body = @(
  '---'
  'type: memory-event'
  'tier: fast'
  ("seq: {0}" -f $seq)
  ("id: {0}" -f $id)
  ("account: {0}" -f $(if ($Account) { $Account } else { 'shared' }))
  ("topic_guess: {0}" -f $Topic)
  ("created: {0}" -f $when.ToString('yyyy-MM-ddTHH:mm:ss'))
  ("source: {0}" -f $Source)
  ("keywords: {0}" -f $kwLine)
  ("user_words: {0}" -f $(if ($UserWords) { '"' + ($UserWords -replace '"','""' -replace "`r?`n",' / ') + '"' } else { '""' }))
  ("ask: {0}" -f $(if ($Ask) { '"' + ($Ask -replace '"','""' -replace "`r?`n",' / ') + '"' } else { '""' }))
  '---'
  ''
)
if ($Ask) {
  $askShown = $Ask.Trim(); if ($askShown.Length -gt 200) { $askShown = $askShown.Substring(0, 200) + '…（截断）' }
  $body += @('## 我问（助手原话，用于慢线统计「我问了什么」）','',$askShown,'')
}
if ($UserWords) {
  $body += @('## 原话（用户逐字，未经改写）','',$UserWords.Trim(),'')
  $body += @('## 处理','', $(if ($Note) { $Note.Trim() } else { $Add.Trim() }), '')
} else {
  $body += @('## 处理','',$Add.Trim(),'')
  $body += @('', '- 原话缺口：本事件没有逐字原话（机器自动登记），不算用户原话，不进「硬约束」档。')
}
[IO.File]::WriteAllText($file, ($body -join "`n"), $utf8)

[IO.File]::WriteAllText($seqPath, ('{"last": ' + $allocated.Last + '}' + "`n"), $utf8)

# 跨账号列举只读这一份：一行一件，追加不改
$rel = "memory/fast/" + $(if ($Account) { "$Account/" } else { '' }) + "$ym/$id-$slug.md"
$idxLine = [ordered]@{ at = $when.ToString('o'); account = $(if ($Account) { $Account } else { 'shared' }); seq = $seq; id = $id; topic = $Topic; path = $rel; source = $Source } | ConvertTo-Json -Compress
[IO.File]::AppendAllText($indexPath, $idxLine + "`n", $utf8)

"已登记快线事件：[$id] seq=$seq · $Topic$(if ($Account) { ' · ' + $Account })"
"    $file"
exit 0
