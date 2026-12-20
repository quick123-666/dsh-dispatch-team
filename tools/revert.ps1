#Requires -Version 7.0
<#
.SYNOPSIS
  回退唯一入口：把目标从快照/旧备份覆盖回来，必须带用户原话批准。

.DESCRIPTION
  为什么只能走这里：豆包桌面不跑 pre-tool-use 钩子，靠命令级规则（R 系列）拦不住
  「用旧备份盖新文件」这类动作。所以把回退收敛成唯一入口，由 run.ps1 的 M7
  （哈希倒退检测）事后核台账：没有 work\revert\ 的批准记录，倒退就红。

  无 -Approval 一律 exit 3；无 -Apply 只出方案不动盘；执行前再落一份退前快照。

.EXAMPLE
  pwsh tools\revert.ps1 -Target control\wiring.json -From _snapshots\x\wiring.json -Reason "同步失败要退" -Approval "退回去"
  pwsh tools\revert.ps1 -Target control\wiring.json -From _snapshots\x\wiring.json -Reason "同步失败要退" -Approval "退回去" -Apply
#>
param(
  [string]$Target = '',
  [string]$From = '',
  [string]$Reason = '',
  [string]$Approval = '',
  [switch]$Apply
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot

function Fail([string]$msg, [int]$code = 3) {
  [Console]::Error.WriteLine($msg)
  exit $code
}

if (-not $Target) { Fail '[用法] 缺 -Target（要退回的文件或目录）' 1 }
if (-not $From)   { Fail '[用法] 缺 -From（从哪份快照/备份退）' 1 }
if (-not $Reason) { Fail '[用法] 缺 -Reason（为什么退）' 1 }
if ([string]::IsNullOrWhiteSpace($Approval)) {
  Fail '[未批准] 缺 -Approval：退回已有产物必须带用户原话（"加"这种一个字也算），不许自己决定。' 3
}

$t = if ([IO.Path]::IsPathRooted($Target)) { $Target } else { Join-Path $root $Target }
$f = if ([IO.Path]::IsPathRooted($From)) { $From } else { Join-Path $root $From }
if (-not (Test-Path -LiteralPath $f)) { Fail "[缺件] 来源不存在：$f" 4 }
if (-not (Test-Path -LiteralPath $t)) { Fail "[缺件] 目标不存在：$t（要新建就别走回退，直接写）" 4 }
if ($t -eq $f) { Fail '[无意义] 目标和来源是同一个路径' 1 }

$files = @()
if ((Get-Item -LiteralPath $f).PSIsContainer) {
  $files = @(Get-ChildItem -LiteralPath $f -Recurse -File)
} else {
  $files = @(Get-Item -LiteralPath $f)
}
function Rel([string]$p) { return $p.Replace(($root.TrimEnd('\') + '\'), '') }

Write-Output '== 回退方案 =='
Write-Output "  目标：$t"
Write-Output "  来源：$f"
Write-Output "  理由：$Reason"
Write-Output "  批准：$Approval"
Write-Output "  影响：$($files.Count) 个文件"
if ($files.Count -le 20) { foreach ($x in $files) { Write-Output "    - $(Rel $x.FullName)" } }
$curHash = if ((Get-Item -LiteralPath $t).PSIsContainer) { '(目录)' } else { (Get-FileHash -LiteralPath $t -Algorithm SHA256).Hash.Substring(0, 12) }
$srcHash = if ((Get-Item -LiteralPath $f).PSIsContainer) { '(目录)' } else { (Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash.Substring(0, 12) }
Write-Output "  当前 $curHash → 退回 $srcHash"

if (-not $Apply) {
  Write-Output ''
  Write-Output '只出方案，未动盘。确认后加 -Apply 执行。'
  exit 0
}

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$pre = Join-Path $root ('_snapshots\revert-pre-' + $stamp)
New-Item -ItemType Directory -Path $pre -Force | Out-Null
$leaf = Split-Path $t -Leaf
try {
  if ((Get-Item -LiteralPath $t).PSIsContainer) {
    Copy-Item -LiteralPath $t -Destination (Join-Path $pre $leaf) -Recurse -Force
  } else {
    Copy-Item -LiteralPath $t -Destination (Join-Path $pre $leaf) -Force
  }
} catch {
  Fail ("[快照失败] " + $_.Exception.Message) 1
}

try {
  if ((Get-Item -LiteralPath $f).PSIsContainer) {
    if (-not (Get-Item -LiteralPath $t).PSIsContainer) { Fail '[冲突] 来源是目录、目标是文件' 2 }
    Copy-Item -Path (Join-Path $f '*') -Destination $t -Recurse -Force
  } else {
    Copy-Item -LiteralPath $f -Destination $t -Force
  }
} catch {
  Fail ("[执行失败] " + $_.Exception.Message + "；退前快照在 $pre") 1
}

$ledgerDir = Join-Path $root 'work\revert'
if (-not (Test-Path -LiteralPath $ledgerDir)) { New-Item -ItemType Directory -Path $ledgerDir -Force | Out-Null }
$afterHash = if ((Get-Item -LiteralPath $t).PSIsContainer) { '(目录)' } else { (Get-FileHash -LiteralPath $t -Algorithm SHA256).Hash }
$rec = [pscustomobject]@{
  at         = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
  target     = (Rel $t)
  from       = (Rel $f)
  reason     = $Reason
  approval   = $Approval
  files      = $files.Count
  before     = $curHash
  after      = $afterHash
  preSnapshot = (Rel $pre)
}
[IO.File]::WriteAllText((Join-Path $ledgerDir ($stamp + '.json')), ($rec | ConvertTo-Json -Depth 4), (New-Object System.Text.UTF8Encoding($false)))

Write-Output ''
Write-Output "已回退：$($files.Count) 个文件；台账 work\revert\$stamp.json；退前快照 $pre"
exit 0