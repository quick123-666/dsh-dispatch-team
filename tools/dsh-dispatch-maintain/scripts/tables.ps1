# tables.ps1 —— 维护本项目五张规范总表与踩坑台账
# 用法：
#   pwsh -NoProfile -File scripts\tables.ps1            # 结构自查（快）
#   pwsh -NoProfile -File scripts\tables.ps1 -Lint      # 追加跑 kb-project-spec-tables 的体检
# 退出码：0 = 全过；1 = 有 blocker 或结构不符
param(
  [switch]$Lint,
  [Parameter(ValueFromRemainingArguments = $true)]$Rest
)
if ($Rest) { [Console]::Error.WriteLine("未知参数：$($Rest -join ' ')（只认 -Lint）"); exit 1 }

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$cfg = Get-Content -LiteralPath (Join-Path (Split-Path $here -Parent) 'config\project.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$dir = $cfg.projectDir
if (-not (Test-Path -LiteralPath $dir)) { [Console]::Error.WriteLine("项目夹不存在：$dir"); exit 1 }

$anchors = [ordered]@{
  'SDP'     = @{ A = '-SDP-规范总表-'; N = [int]$cfg.tables.expect.SDP }
  'SDD'     = @{ A = '-SDD-规范总表-'; N = [int]$cfg.tables.expect.SDD }
  'CODE'    = @{ A = '-编程规范总表-'; N = [int]$cfg.tables.expect.CODE }
  'PLAN'    = @{ A = '-计划验收规范总表-'; N = [int]$cfg.tables.expect.PLAN }
  'PITFALL' = @{ A = '-踩坑与反例规范总表-'; N = [int]$cfg.tables.expect.PITFALL }
}

$bad = @()
$lines = @()
foreach ($k in $anchors.Keys) {
  $f = Get-ChildItem -LiteralPath $dir -File -Filter '*规范总表*.md' | Where-Object { $_.Name -like "*$($anchors[$k].A)*" } | Select-Object -First 1
  if (-not $f) { $bad += "$k 缺失"; $lines += "  $k  缺失"; continue }
  $rows = @([IO.File]::ReadAllLines($f.FullName, [Text.Encoding]::UTF8) | Where-Object { $_ -match '^\| [A-Z]\d{0,2}-\d{2} ' })
  $empty = @($rows | Where-Object { (($_ -split '\|')[-2]).Trim() -eq '' }).Count
  $colBad = @($rows | Where-Object { (($_ -split '\|').Count - 2) -ne 5 }).Count
  if ($rows.Count -ne $anchors[$k].N) { $bad += "$k 行数 $($rows.Count)/$($anchors[$k].N)" }
  if ($empty -gt 0) { $bad += "$k 空填 $empty 格" }
  if ($colBad -gt 0) { $bad += "$k 列数异常 $colBad 行" }
  $lines += "  {0,-7} 行={1}/{2} 空填={3} 列异常={4} {5}" -f $k, $rows.Count, $anchors[$k].N, $empty, $colBad, $f.Name
}

# 台账
$reg = Get-ChildItem -LiteralPath $dir -File -Filter '*-踩坑登记-*.md' | Select-Object -First 1
if (-not $reg) { $bad += '台账缺失（K-45 不过）'; $lines += '  PITLOG  缺失' }
else {
  $pt = @([IO.File]::ReadAllLines($reg.FullName, [Text.Encoding]::UTF8) | Where-Object { $_ -match '^\| PIT-\d{3} \|' })
  $colBad = @($pt | Where-Object { (($_ -split '\|').Count - 2) -ne 16 }).Count
  $nums = @($pt | ForEach-Object { [int](($_ -split '\|')[1]).Trim().Substring(4) })
  $continuous = $true
  for ($i = 0; $i -lt $nums.Count; $i++) { if ($nums[$i] -ne ($i + 1)) { $continuous = $false } }
  $states = @($pt | ForEach-Object { (($_ -split '\|')[13]).Trim() })
  $illegal = @($states | Where-Object { $_ -notin @('open', 'armed', 'retired') }).Count
  $armed = @($states | Where-Object { $_ -eq 'armed' }).Count
  $armedIncomplete = 0
  foreach ($r in $pt) {
    $c = $r -split '\|'
    if ($c[13].Trim() -ne 'armed') { continue }
    $case = $c[10].Trim(); $slot = $c[9].Trim(); $ver = $c[14].Trim(); $fpb = $c[11].Trim()
    if ($case -like '缺口*' -or $slot.Length -eq 0 -or $ver.Length -eq 0 -or $fpb -eq '0') { $armedIncomplete++ }
  }
  if ($colBad -gt 0) { $bad += "台账列异常 $colBad 行" }
  if (-not $continuous) { $bad += '台账编号不连续' }
  if ($illegal -gt 0) { $bad += "台账状态词非法 $illegal 行" }
  if ($armedIncomplete -gt 0) { $bad += "armed 缺四件 $armedIncomplete 行" }
  $lines += "  PITLOG  行={0} 列异常={1} 连续={2} 非法状态={3} armed={4}" -f $pt.Count, $colBad, $continuous, $illegal, $armed
}

# 模块台账
if (-not (Test-Path -LiteralPath (Join-Path $dir 'module-registry.json'))) { $bad += 'module-registry.json 缺失'; $lines += '  模块台账  缺失' }
else { $lines += '  模块台账  在位（module-registry.json + 模块台账.md）' }

$lines | ForEach-Object { $_ }

# 可选：跑官方体检（临时库镜像，避开全库旧格式崩溃）
if ($Lint) {
  $skill = $cfg.tables.lintSkill
  $lintPath = Join-Path $skill 'scripts\lint-spec-tables.ps1'
  if (-not (Test-Path -LiteralPath $lintPath)) { $bad += "缺体检脚本：$lintPath" }
  else {
    $tmp = Join-Path $env:TEMP ("dsh-tables-" + (Get-Date -Format 'HHmmss'))
    $base = '<KNOWLEDGE_BASE>\5-Docs\软件开发计划SDP与总体设计SDD'
    try {
      New-Item -ItemType Directory -Path (Join-Path $tmp '3-Projects\dsh-dispatch-team') -Force | Out-Null
      New-Item -ItemType Directory -Path (Join-Path $tmp '5-Docs\软件开发计划SDP与总体设计SDD') -Force | Out-Null
      if (Test-Path -LiteralPath $base) {
        $dstRoot = Join-Path $tmp '5-Docs\软件开发计划SDP与总体设计SDD'
        foreach ($src in (Get-ChildItem -LiteralPath $base -Recurse -File | Where-Object { $_.Extension -eq '.md' })) {
          $rel = $src.FullName.Substring($base.Length + 1)
          $dst = Join-Path $dstRoot $rel
          $parent = Split-Path $dst -Parent
          if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
          Copy-Item -LiteralPath $src.FullName -Destination $dst -Force
        }
      }
      $projMirror = Join-Path $tmp '3-Projects\dsh-dispatch-team'
      foreach ($src in (Get-ChildItem -LiteralPath $dir -File | Where-Object { $_.Extension -eq '.md' -or $_.Extension -eq '.json' })) {
        Copy-Item -LiteralPath $src.FullName -Destination $projMirror -Force
      }
      $out = Join-Path '<KNOWLEDGE_BASE>\kb-logs' ("spec-tables-lint-dsh-" + (Get-Date -Format 'yyyyMMdd') + ".json")
      $r = & pwsh -NoProfile -ExecutionPolicy Bypass -File $lintPath -Vault $tmp -InstancesOnly -Out $out 2>&1
      $code = $LASTEXITCODE
      $hit = ($r | Where-Object { $_ -like '*files=*blockers=*' } | Select-Object -First 1)
      $summary = if ($hit) { ($hit -replace '^.*?(files=)', '$1').Trim() } else { '未取到汇总行' }
      "  官方体检：$summary（exit=$code）"
      "  报告：$out"
      if ($code -ne 0) { $bad += "官方体检 exit=$code" }
    } catch {
      $bad += "官方体检异常：第 $($_.InvocationInfo.ScriptLineNumber) 行 $($_.Exception.Message)"
    } finally {
      Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
  }
}

if ($bad.Count -eq 0) { '结论：表结构全过'; exit 0 }
else { "结论：$($bad.Count) 项不过"; $bad | ForEach-Object { "  ! $_" }; exit 1 }
