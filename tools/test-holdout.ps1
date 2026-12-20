<#
.SYNOPSIS
  真实留出集：从会话轨迹里抽真实提问，测「检索到底能不能捞到东西」。
.DESCRIPTION
  questions.md 的 34 条是自己写的，改检索的人知道答案，容易过拟合。
  这里换一套题：从 .sessions 下的 trajectory.jsonl 里取 role=user 的真实提问，
  不给标准答案，只判三件事——查空没有、top-N 里有没有卡、邻居有没有带出来。
  用法：pwsh -NoProfile -File .\tools\test-holdout.ps1 [-Sample 20] [-Max 3] [-Csv 路径]
#>
param(
  [int]$Sample = 20,
  [int]$Max = 3,
  [string]$Csv = '',
  [string]$Sessions = "$env:LOCALAPPDATA\<APP>\User Data\Default\.<APP>\agent_mode\workspace\.sessions",
  [string]$Root = ''
)

$ErrorActionPreference = 'Stop'
if (-not $Root) { $Root = Split-Path -Parent $PSScriptRoot }
$search = Join-Path $Root 'memory\search-memory.ps1'
if (-not (Test-Path $search)) { throw "找不到 $search" }
if (-not (Test-Path $Sessions)) { throw "找不到会话根 $Sessions" }
if (-not $Csv) { $Csv = Join-Path $Root ("memory\holdout-" + (Get-Date -Format 'yyyyMMdd') + ".csv") }

$skipPatterns = @(
  '^#', '^===', '^\[', 'TASK_FOCUS', 'TASK_GOAL', 'CURRENT_STATE', 'KEY_FACTS',
  '^https?://', '^\s*$'
)

$raw = New-Object System.Collections.Generic.List[string]
foreach ($f in (Get-ChildItem -LiteralPath $Sessions -Recurse -Filter 'trajectory.jsonl' -File -ErrorAction SilentlyContinue)) {
  foreach ($line in [IO.File]::ReadLines($f.FullName)) {
    if ($line.Length -lt 20) { continue }
    try { $o = $line | ConvertFrom-Json } catch { continue }
    if ($o.role -ne 'user') { continue }
    $c = [string]$o.content
    if ($c.Length -lt 8 -or $c.Length -gt 120) { continue }
    if ($c.Contains("`n")) { continue }
    $bad = $false
    foreach ($p in $skipPatterns) { if ($c -match $p) { $bad = $true; break } }
    if ($bad) { continue }
    $raw.Add($c.Trim())
  }
}

$uniq = @($raw | Sort-Object -Unique)
# 去掉 questions.md 里已经当考题用过的，避免自己考自己
$qfile = Join-Path $Root 'memory\questions.md'
if (Test-Path $qfile) {
  $known = [IO.File]::ReadAllText($qfile)
  $uniq = @($uniq | Where-Object { -not $known.Contains($_) })
}

# 确定性抽样：按内容的 sha256 排序取前 N，换机器换时间抽到的是同一批
$sorted = @($uniq | Sort-Object { $sha = [Security.Cryptography.SHA256]::Create(); ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($_)))) })
$pool = $sorted.Count
$picked = @($sorted | Select-Object -First ([Math]::Min($Sample, $sorted.Count)))

"留出集：轨迹里可用提问 $($raw.Count) 条，去重后 $($uniq.Count) 条，本次抽 $($picked.Count) 条（-Max $Max）"
""

$rows = @()
$i = 0
foreach ($q in $picked) {
  $i++
  $out = @(& pwsh -NoProfile -File $search -Query $q -Max $Max -Neighbors 2>&1)
  $text = $out -join "`n"
  $hits = @([regex]::Matches($text, '^\[(e\d+)\]', 'Multiline'))
  $nbs = @([regex]::Matches($text, '↳ \[(e\d+)\]'))
  $empty = ($hits.Count -eq 0)
  $rows += [pscustomobject]@{
    No       = $i
    Query    = $q
    Hits     = $hits.Count
    Top1     = if ($hits.Count -gt 0) { $hits[0].Groups[1].Value } else { '' }
    Neighbors = $nbs.Count
    Empty    = $empty
  }
}

$emptyCnt = @($rows | Where-Object { $_.Empty }).Count
$withNb = @($rows | Where-Object { $_.Neighbors -gt 0 }).Count
$avgHits = if ($rows.Count -gt 0) { [Math]::Round((($rows | Measure-Object Hits -Sum).Sum / $rows.Count), 2) } else { 0 }

"结果：查空 $emptyCnt / $($rows.Count)；带出邻居 $withNb / $($rows.Count)；平均命中 $avgHits 条"
""
$rows | Format-Table -AutoSize No, Hits, Top1, Neighbors, Query | Out-String -Width 200

$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine('no,query,hits,top1,neighbors,empty')
foreach ($r in $rows) {
  $qq = '"' + ($r.Query -replace '"', '""') + '"'
  [void]$sb.AppendLine("$($r.No),$qq,$($r.Hits),$($r.Top1),$($r.Neighbors),$($r.Empty)")
}
[IO.File]::WriteAllText($Csv, $sb.ToString(), (New-Object System.Text.UTF8Encoding($false)))
"表格已写：$Csv"

# 退出码：默认只判「查空率不超过 2 成」，不给标准答案就不假装能判对错
$ratio = if ($rows.Count -gt 0) { $emptyCnt / $rows.Count } else { 1 }
if ($ratio -gt 0.2) { "FAIL：查空率 $([Math]::Round($ratio*100))% 超过 20%"; exit 1 }
exit 0