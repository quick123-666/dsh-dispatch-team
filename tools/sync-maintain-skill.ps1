#Requires -Version 7.0
<#
.SYNOPSIS
  把 repo\tools\dsh-dispatch-maintain 同步到 user_skills\dsh-dispatch-maintain（单向）。

.DESCRIPTION
  为什么要这一步：skill 只能从 `user_skills\` 被加载，但它的真相源在这个项目仓库里（`repo\tools\`）。
  于是 repo 那份是「正本」，`user_skills\` 那份是「可加载副本」。

  方向锁死：只允许 repo → user_skills。反过来改 user_skills 那份会被下一次同步静默覆盖，所以这里拒绝反向——
  检测到 user_skills 更新（比 repo 新，容差 5 秒）就停手，让人先决定是回写还是丢弃。

  排除：`*.bak*`（备份快照不进仓库，也不往回同步）、`.git`。

.PARAMETER Apply
  真同步。不加只打印计划。

.PARAMETER Force
  越过「副本更新」闸，强制用 repo 覆盖 user_skills（被覆盖的那份会先落 `.bak-<时间戳>`）。

.EXAMPLE
  pwsh "<KNOWLEDGE_BASE>\3-Projects\dsh-dispatch-team\repo\tools\sync-maintain-skill.ps1"          # 预演
  pwsh "<KNOWLEDGE_BASE>\3-Projects\dsh-dispatch-team\repo\tools\sync-maintain-skill.ps1" -Apply    # 同步

.OUTPUTS
  退出码：0 已同步或无需同步；1 有文件失败或被「副本更新」闸拒绝；2 路径缺件。
#>
[CmdletBinding()]
param(
  [switch]$Apply,
  [switch]$Force
)

$ErrorActionPreference = 'Stop'

$repoSkill = Join-Path $PSScriptRoot 'dsh-dispatch-maintain'
$loadedSkill = Join-Path $env:USERPROFILE 'AppData\Local\<APP>\User Data\Default\.<APP>\agent_mode\workspace\.user_skills\dsh-dispatch-maintain'

if (-not (Test-Path -LiteralPath $repoSkill)) { [Console]::Error.WriteLine("缺正本：$repoSkill"); exit 2 }
if (-not (Test-Path -LiteralPath $loadedSkill)) { [Console]::Error.WriteLine("缺可加载副本目录：$loadedSkill"); exit 2 }

Write-Output "正本：$repoSkill"
Write-Output "副本：$loadedSkill"
Write-Output "模式：$(if ($Apply) { '执行' } else { '预演（不写盘）' })"

function Get-TreeFiles {
  param([string]$Root)
  Get-ChildItem -LiteralPath $Root -Recurse -File -Force |
    Where-Object { $_.Name -notlike '*.bak*' -and $_.FullName -notmatch '\\\.git\\' } |
    ForEach-Object { [pscustomobject]@{ Rel = $_.FullName.Substring($Root.Length).TrimStart('\'); Item = $_ } }
}

$srcFiles = Get-TreeFiles -Root $repoSkill
$dstFiles = Get-TreeFiles -Root $loadedSkill
$dstMap = @{}
foreach ($f in $dstFiles) { $dstMap[$f.Rel] = $f.Item }

$plan = @()
foreach ($f in $srcFiles) {
  $target = Join-Path $loadedSkill $f.Rel
  $state = 'new'
  if (Test-Path -LiteralPath $target) {
    $sameHash = (Get-FileHash -LiteralPath $f.Item.FullName -Algorithm SHA256).Hash -eq (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash
    if ($sameHash) { $state = 'noop' }
    else {
      $newer = (Get-Item -LiteralPath $target).LastWriteTime -gt $f.Item.LastWriteTime.AddSeconds(5)
      $state = if ($newer) { 'copy-newer' } else { 'update' }
    }
  }
  $plan += [pscustomobject]@{ Rel = $f.Rel; Source = $f.Item.FullName; Target = $target; State = $state }
}

foreach ($p in $plan) { Write-Output ("  {0,-12} {1}" -f $p.State, $p.Rel) }

$stale = @($plan | Where-Object State -eq 'copy-newer')
if ($stale.Count -gt 0 -and -not $Force) {
  Write-Output ''
  Write-Output "拒绝：可加载副本里有 $($stale.Count) 个文件比正本新 —— 说明有人直接改了 user_skills 那份。"
  Write-Output '先把改动挪回正本，确认要丢弃副本版的改动再加 -Force（会先落 .bak-<时间戳>）。'
  exit 1
}

$todo = @($plan | Where-Object { $_.State -in @('new', 'update') -or ($_.State -eq 'copy-newer' -and $Force) })
if ($todo.Count -eq 0) { Write-Output ''; Write-Output '无需同步：两边一致。'; exit 0 }

if (-not $Apply) {
  Write-Output ''
  Write-Output ("预演结束：$($todo.Count) 个文件待同步（含新增）。确认后加 -Apply。")
  exit 0
}

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$failed = 0
foreach ($t in $todo) {
  try {
    $dir = Split-Path $t.Target -Parent
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    if (Test-Path -LiteralPath $t.Target) { Copy-Item -LiteralPath $t.Target -Destination "$($t.Target).bak-$stamp" -Force }
    Copy-Item -LiteralPath $t.Source -Destination $t.Target -Force
    Write-Output ("已同步：{0}" -f $t.Rel)
  } catch {
    [Console]::Error.WriteLine("失败：$($t.Rel) —— $($_.Exception.Message)")
    $failed++
  }
}

# 正本里已删除的文件，副本不该留着（只报，不自动删：删要人点头）
$srcRels = @($srcFiles | ForEach-Object Rel)
$extra = @($dstFiles | Where-Object { $_.Rel -notin $srcRels } | ForEach-Object Rel)
if ($extra.Count -gt 0) {
  Write-Output ''
  Write-Output "副本里多出 $($extra.Count) 个正本没有的文件（未删，需人确认）："
  $extra | ForEach-Object { Write-Output "  $_" }
}

if ($failed -gt 0) { exit 1 }
Write-Output ''
Write-Output '完成。'
exit 0