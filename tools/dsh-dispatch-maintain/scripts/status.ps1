# status.ps1 —— 只读巡检：四份骨架的一致性、仓库状态、远端与规范表概况
# 用法：pwsh -NoProfile -File scripts\status.ps1 [-Json]
# 退出码：0 = 无漂移；1 = 有漂移或缺件
param(
  [switch]$Json,
  [Parameter(ValueFromRemainingArguments = $true)]$Rest
)
if ($Rest) { [Console]::Error.WriteLine("未知参数：$($Rest -join ' ')（只认 -Json）"); exit 1 }

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$cfgPath = Join-Path (Split-Path $here -Parent) 'config\project.json'
if (-not (Test-Path -LiteralPath $cfgPath)) { [Console]::Error.WriteLine("缺配置文件：$cfgPath"); exit 1 }
$cfg = Get-Content -LiteralPath $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json

$copies = @($cfg.copies)
$must = @($cfg.mustMatch)
$docs = @($cfg.docs)
$drift = @()
$missing = @()
$copyInfo = @()

foreach ($c in $copies) {
  $exists = Test-Path -LiteralPath $c.path
  # 只数维护面内的文件（mustMatch + docs）；chat 副本住在会话根层，整层文件数无意义
  $wl = @($cfg.mustMatch) + @($cfg.docs)
  $fileCount = 0
  if ($exists) { foreach ($f in $wl) { if (Test-Path -LiteralPath (Join-Path $c.path $f)) { $fileCount++ } } }
  $copyInfo += [pscustomobject]@{ name = $c.name; path = $c.path; role = $c.role; exists = $exists; files = $fileCount; expect = $wl.Count }
}

# 1) mustMatch 逐文件比对
$matrix = @()
foreach ($f in $must) {
  $hashes = @{}
  foreach ($c in $copies) {
    $p = Join-Path $c.path $f
    if (Test-Path -LiteralPath $p) { $hashes[$c.name] = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.Substring(0, 10) }
    else { $hashes[$c.name] = 'MISSING'; $missing += "$($c.name)/$f" }
  }
  $distinct = @($hashes.Values | Select-Object -Unique)
  $state = if ($distinct.Count -le 1) { 'ok' } else { 'drift' }
  if ($state -eq 'drift') { $drift += $f }
  $matrix += [pscustomobject]@{ file = $f; state = $state; copies = ($hashes.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join '  ' }
}

# 2) docs 是否每处都在
$docMissing = @()
foreach ($d in $docs) {
  foreach ($c in $copies) {
    if (-not (Test-Path -LiteralPath (Join-Path $c.path $d))) { $docMissing += "$($c.name)/$d" }
  }
}

# 3) 仓库与远端
$repo = $copies | Where-Object { $_.role -eq 'truth+push' } | Select-Object -First 1
$gitState = 'n/a'; $head = 'n/a'; $remoteSha = 'unknown'
if ($repo -and (Test-Path -LiteralPath (Join-Path $repo.path '.git'))) {
  Push-Location $repo.path
  try {
    $dirty = @(git status --porcelain)
    $gitState = if ($dirty.Count -eq 0) { 'clean' } else { "dirty:$($dirty.Count)" }
    $head = (git rev-parse --short HEAD)
  } catch { $gitState = 'git-error' }
  Pop-Location
  $gh = 'C:\Program Files\GitHub CLI\gh.exe'
  if (Test-Path -LiteralPath $gh) {
    try { $remoteSha = (& $gh api "repos/$($cfg.remote)/commits/main" --jq '.sha[0:7]' 2>$null) } catch { $remoteSha = 'unknown' }
  }
}

# 4) 规范表概况
$tbl = @()
$projectDir = $cfg.projectDir
if (Test-Path -LiteralPath $projectDir) {
  $anchors = [ordered]@{ SDP = '-SDP-规范总表-'; SDD = '-SDD-规范总表-'; CODE = '-编程规范总表-'; PLAN = '-计划验收规范总表-'; PITFALL = '-踩坑与反例规范总表-' }
  foreach ($k in $anchors.Keys) {
    $f = Get-ChildItem -LiteralPath $projectDir -File -Filter '*规范总表*.md' |
      Where-Object { $_.Name -like "*$($anchors[$k])*" } | Select-Object -First 1
    if (-not $f) { $tbl += [pscustomobject]@{ table = $k; rows = 0; expect = $cfg.tables.expect.$k; empty = 0; state = 'missing' }; continue }
    $rows = @([IO.File]::ReadAllLines($f.FullName, [Text.Encoding]::UTF8) | Where-Object { $_ -match '^\| [A-Z]\d{0,2}-\d{2} ' })
    $empty = @($rows | Where-Object { (($_ -split '\|')[-2]).Trim() -eq '' }).Count
    $state = if ($rows.Count -eq $cfg.tables.expect.$k -and $empty -eq 0) { 'ok' } else { 'check' }
    $tbl += [pscustomobject]@{ table = $k; rows = $rows.Count; expect = $cfg.tables.expect.$k; empty = $empty; state = $state }
  }
  $reg = Get-ChildItem -LiteralPath $projectDir -File -Filter '*-踩坑登记-*.md' | Select-Object -First 1
  if ($reg) {
    $pt = @([IO.File]::ReadAllLines($reg.FullName, [Text.Encoding]::UTF8) | Where-Object { $_ -match '^\| PIT-\d{3} \|' })
    $badCols = @($pt | Where-Object { (($_ -split '\|').Count - 2) -ne 16 }).Count
    $armed = @($pt | Where-Object { (($_ -split '\|')[13]).Trim() -eq 'armed' }).Count
    $tbl += [pscustomobject]@{ table = 'PITLOG'; rows = $pt.Count; expect = -1; empty = $badCols; state = if ($badCols -eq 0) { 'ok' } else { 'check' } ; armed = $armed }
  } else { $tbl += [pscustomobject]@{ table = 'PITLOG'; rows = 0; expect = -1; empty = 0; state = 'missing' } }
} else { $tbl += [pscustomobject]@{ table = 'projectDir'; rows = 0; expect = -1; empty = 0; state = 'missing' } }

$bad = ($drift.Count + $missing.Count + $docMissing.Count)
$badTables = @($tbl | Where-Object { $_.state -ne 'ok' -and $_.state -ne 'n/a' }).Count

if ($Json) {
  [pscustomobject]@{
    copies = $copyInfo; drift = $drift; missing = $missing; docsMissing = $docMissing
    matrix = $matrix; git = $gitState; head = $head; remote = $remoteSha; tables = $tbl
    verdict = if ($bad -eq 0 -and $badTables -eq 0) { 'OK' } else { 'DRIFT' }
  } | ConvertTo-Json -Depth 6
} else {
  '=== dsh-dispatch-team 维护面 ==='
  foreach ($c in $copyInfo) { '{0,-9} {1,-6} {2,5}  {3}' -f $c.name, $(if ($c.exists) { '在线' } else { '缺失' }), "$($c.files)/$($c.expect) 件", $c.path }
  ''
  if ($drift.Count -eq 0 -and $missing.Count -eq 0) { "mustMatch: $($must.Count)/$($must.Count) 一致（四份）" }
  else {
    "mustMatch 漂移：$($drift -join '、')；缺件：$($missing -join '、')"
    foreach ($m in $matrix | Where-Object { $_.state -ne 'ok' }) { "  - $($m.file)  $($m.copies)" }
  }
  if ($docMissing.Count -eq 0) { "docs: $($docs.Count) 份 × 四处在位" } else { "docs 缺件：$($docMissing -join '、')" }
  ''
  "git: $gitState  HEAD=$head  远端 main=$remoteSha"
  ''
  '规范表：'
  foreach ($t in $tbl) {
    if ($t.expect -lt 0) { '  {0,-7} 行={1} 列异常={2} armed={3} {4}' -f $t.table, $t.rows, $t.empty, $t.armed, $t.state }
    else { '  {0,-7} 行={1}/{2} 空填={3} {4}' -f $t.table, $t.rows, $t.expect, $t.empty, $t.state }
  }
  ''
  if ($bad -eq 0 -and $badTables -eq 0) { '结论：OK' } else { "结论：DRIFT（漂移 $($drift.Count) / 缺件 $($missing.Count + $docMissing.Count) / 表异常 $badTables）" }
}
if ($bad -eq 0 -and $badTables -eq 0) { exit 0 } else { exit 1 }
