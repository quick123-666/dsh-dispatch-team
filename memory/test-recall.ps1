#Requires -Version 7.0
<#
.SYNOPSIS
  记忆召回回归：把 memory\questions.md 里的问法逐条跑一遍 -Digest，看期望锚点有没有出现在前 N 条。

.DESCRIPTION
  为什么要有它：检索靠条目自己的「关键词」字段打分，词写歪了或打分改坏了，
  表现都是「查了，但没命中」——静默失败，不测就发现不了（2026-12-12 实测 20 条里漏 4 条）。

  判定规则（与 questions.md 表头约定一致）：
  - 期望写 `卷#条目`：输出里出现 `[卷#条目]` 或 `[核→卷#条目]` 即通过
  - 期望写 `（无命中）`：输出必须是「无足够相关条目」，命中任何条目都算失败
  - 期望写 `-` 或空：不校验，只记录实际命中（给还没定期望值的新条目留位）

.PARAMETER Max
  每次检索看前几条，默认 6。比 -Digest 默认的 3 宽，避免「排第 4 也算召回得到」被误判失败。

.PARAMETER Json
  出机读 JSON。

.PARAMETER Only
  只跑指定编号，如 `-Only 6,10,30`（调一条时不用等全表）。

.EXAMPLE
  pwsh memory\test-recall.ps1
  pwsh memory\test-recall.ps1 -Json
  pwsh memory\test-recall.ps1 -Only 30

.OUTPUTS
  退出码：0 全过（含 skip）；1 有失败；2 路径或表格式不对。
#>
[CmdletBinding()]
param(
  [int]$Max = 6,
  [switch]$Json,
  [int[]]$Only = @(),
  [ValidateSet('Digest', 'Default')][string]$Mode = 'Digest'
)

$ErrorActionPreference = 'Stop'
$memDir = $PSScriptRoot
$tablePath = Join-Path $memDir 'questions.md'
$search = Join-Path $memDir 'search-memory.ps1'
if (-not (Test-Path -LiteralPath $tablePath)) { [Console]::Error.WriteLine("缺回归表：$tablePath"); exit 2 }
if (-not (Test-Path -LiteralPath $search)) { [Console]::Error.WriteLine("缺检索脚本：$search"); exit 2 }

# 只认「| 数字 | 期望 | 问法 |」三列行，表头和说明行跳过
$cases = @()
foreach ($line in (Get-Content -LiteralPath $tablePath -Encoding UTF8)) {
  if ($line -notmatch '^\|\s*(\d+)\s*\|\s*([^|]*?)\s*\|\s*([^|]+?)\s*\|\s*$') { continue }
  $cases += [pscustomobject]@{ No = [int]$Matches[1]; Expect = $Matches[2].Trim(); Query = $Matches[3].Trim() }
}
if ($cases.Count -eq 0) { [Console]::Error.WriteLine('回归表里没解析出任何用例（表格式变了吗？）'); exit 2 }
if ($Only.Count -gt 0) { $cases = @($cases | Where-Object { $Only -contains $_.No }) }

$rows = @()
foreach ($c in $cases) {
  $sargs = @('-Query', $c.Query, '-Max', $Max)
  if ($Mode -eq 'Digest') { $sargs += '-Digest' }
  $out = @(& pwsh -NoProfile -File $search @sargs 2>&1) -join "`n"
  $noHit = $out -match '无足够相关条目'
  $verdict = ''
  if ($c.Expect -eq '（无命中）') {
    $verdict = if ($noHit) { 'pass' } else { 'fail' }
  } elseif (-not $c.Expect -or $c.Expect -eq '-') {
    $verdict = 'skip'
  } else {
    $a = [regex]::Escape($c.Expect)
    $verdict = if ($out -match "\[$a\]" -or $out -match "\[核→$a\]") { 'pass' } else { 'fail' }
  }
  # 实际命中的锚点，供失败时一眼看是错配还是查空
  $got = @([regex]::Matches($out, '\[(核→)?((?:\d{2}#)?e\d+)\]') | ForEach-Object { $_.Groups[1].Value + $_.Groups[2].Value }) | Select-Object -First 3
  $rows += [pscustomobject]@{
    No = $c.No; Expect = $c.Expect; Verdict = $verdict
    Got = $(if ($got) { $got -join ',' } else { '（查空）' })
    Query = $c.Query
  }
}

$pass = @($rows | Where-Object Verdict -eq 'pass').Count
$fail = @($rows | Where-Object Verdict -eq 'fail')
$skip = @($rows | Where-Object Verdict -eq 'skip').Count

if ($Json) {
  [pscustomobject]@{ total = $rows.Count; pass = $pass; fail = $fail.Count; skip = $skip; rows = $rows } | ConvertTo-Json -Depth 5
  if ($fail.Count) { exit 1 } else { exit 0 }
}

"记忆召回回归（前 $Max 条内命中即算过）"
"  用例 {0} 条：pass {1} / fail {2} / skip {3}" -f $rows.Count, $pass, $fail.Count, $skip
if ($fail.Count -gt 0) {
  ""
  "失败明细："
  foreach ($f in $fail) { "  #{0} 期望 {1}，实际 {2} —— {3}" -f $f.No, $f.Expect, $f.Got, $f.Query }
  exit 1
}
"结论：OK"
exit 0