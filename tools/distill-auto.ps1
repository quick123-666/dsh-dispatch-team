#Requires -Version 7.0
<#
.SYNOPSIS
  无人值守的蒸馏周治理：weekly 真跑 → 重登记哈希 → 四副本同步。

.DESCRIPTION
  由计划任务 DSH-蒸馏周治理 触发。蒸馏的原则是「机械可判的当场生效，不等审批」，
  但 weekly 会改核、重建 AGENTS 注入块，而 AGENTS 在 mustMatch 里 —— 所以真跑之后
  必须把 -UpdateHash 与 sync -Apply 一起做掉，否则下一次 run.ps1 会因为哈希与副本不一致报红。

  任一步退出码非 0 立即停，透传该退出码：
  没写成的核不许被重登记，没对齐的哈希不许被同步。

  -DryRun  只跑 slow.ps1 weekly -DryRun（出提案不动盘），不重登记也不同步。

.EXAMPLE
  pwsh tools\distill-auto.ps1
  pwsh tools\distill-auto.ps1 -DryRun
#>
param([switch]$DryRun)

$ErrorActionPreference = 'Stop'
$selfRoot = Split-Path -Parent $PSScriptRoot
$syncScript = '<APPDATA>/<APP>\User Data\Default\.<APP>\agent_mode\workspace\.user_skills\dsh-dispatch-maintain\scripts\sync.ps1'

# 关键：三步都必须跑在四副本的正本（copies.json 里的 repo 项），否则在副本里
# 生成的 hash-manifest 会比源新，sync 会以「目标更新被拒」拒绝覆盖。
$repo = $selfRoot
$copiesFile = Join-Path $selfRoot 'control\copies.json'
if (Test-Path $copiesFile) {
  try {
    $cj = Get-Content $copiesFile -Raw -Encoding UTF8 | ConvertFrom-Json
    $r = $cj.copies | Where-Object { $_.name -eq 'repo' } | Select-Object -First 1
    if ($r -and (Test-Path $r.path)) { $repo = $r.path }
  } catch {}
}

$logDir = Join-Path $repo 'logs'
if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
$log = Join-Path $logDir ('distill-auto-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.md')

$lines = [System.Collections.Generic.List[string]]::new()
$null = $lines.Add('# 蒸馏自动治理 ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))

$pwsh = (Get-Process -Id $PID).Path
if (-not $pwsh) { $pwsh = 'C:\Program Files\PowerShell\7\pwsh.exe' }

function Invoke-Step {
  param([string]$Name, [string[]]$Argv)
  $null = $lines.Add('')
  $null = $lines.Add('## ' + $Name)
  $o = & $pwsh @Argv 2>&1
  $code = $LASTEXITCODE
  foreach ($l in $o) { $null = $lines.Add('    ' + [string]$l) }
  $null = $lines.Add('  exit=' + $code)
  return $code
}

$wArgv = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $repo 'tools\slow.ps1'), 'weekly')
if ($DryRun) { $wArgv += '-DryRun' }
$c1 = Invoke-Step -Name 'slow.ps1 weekly' -Argv $wArgv

$c2 = 0; $c3 = 0
if ($c1 -ne 0) {
  $null = $lines.Add('')
  $null = $lines.Add('weekly 未通过（exit=' + $c1 + '），重登记与同步都不做 —— 没写成的核不许被重登记')
} elseif ($DryRun) {
  $null = $lines.Add('')
  $null = $lines.Add('## 重登记与同步')
  $null = $lines.Add('  -DryRun：跳过（没写盘就没有哈希要重登记）')
} else {
  $c2 = Invoke-Step -Name 'run.ps1 -UpdateHash' -Argv @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $repo 'run.ps1'), '-UpdateHash', '-Quiet')
  if ($c2 -ne 0) {
    $null = $lines.Add('')
    $null = $lines.Add('重登记失败（exit=' + $c2 + '），不同步 —— 哈希没对齐的副本不许推出去')
  } else {
    $c3 = Invoke-Step -Name 'sync.ps1 -Apply' -Argv @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $syncScript, '-Apply')
  }
}

[IO.File]::WriteAllText($log, ($lines -join "`n"), (New-Object System.Text.UTF8Encoding($false)))

$fail = @($c1, $c2, $c3) | Where-Object { $_ -ne 0 } | Select-Object -First 1
if ($fail) {
  [Console]::Error.WriteLine("蒸馏自动治理失败：exit=$fail  日志=$log")
  exit [int]$fail
}
"蒸馏自动治理完成：$log"
exit 0