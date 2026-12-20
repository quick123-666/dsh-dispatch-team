#Requires -Version 7.0
<#
.SYNOPSIS
  清理过期临时文件：快照目录、散落 .bak 备份、工作牌。一次把过期的全清，不是只清当前这一批。

.DESCRIPTION
  为什么这样设计（2026-12-18 定，同日改两步）：
    - 白名单硬编码三类，别处一律不碰：仓外 _snapshots 目录、仓内 *.bak 备份、work\cards 工作牌
    - logs / memory / work\gate / work\workflow / .git 永不进白名单（只追加台账与可回退证据）
    - 保底份数：_snapshots 无论多旧都留最新 N 个（-KeepSnapshotDirs，默认 10），防一次清空
    - 移动分两步（用户 2026-12-18 定）：
        ① 当天清的 → 仓外 _trash\<今天>\（保持原相对结构）；
        ② _trash 里早于今天的日期目录 → 整目录送 Windows 回收站（可还原，不真删）
    - 默认 dry-run：不加 -Apply 只列清单，一个文件都不动
    - 幂等：没有过期项就 exit 0 并报「无可清理」
    - 每次跑都写一份 work\cleanup\<时间戳>.json，供核对

  用法：
    pwsh tools\cleanup-temp.ps1                       # 预演（30 天 / 快照保 10 份 / trash 只留当天）
    pwsh tools\cleanup-temp.ps1 -Apply                # 真清
    pwsh tools\cleanup-temp.ps1 -Days 14 -Apply
    pwsh tools\cleanup-temp.ps1 -Days 7 -KeepSnapshotDirs 3 -TrashDays 7 -Apply

  退出码：0 成功（含无可清理）/ 1 用法错 / 2 参数不合格
#>
param(
    [int]$Days = 30,
    [int]$KeepSnapshotDirs = 10,
    [int]$TrashDays = 1,
    [switch]$Apply
)

$ErrorActionPreference = 'Stop'

$repo = Split-Path -Parent $PSScriptRoot
$parent = Split-Path -Parent $repo
$snapRoot = Join-Path $parent '_snapshots'
$trashRoot = Join-Path $parent '_trash'
$cardDir = Join-Path $repo 'work\cards'
$logDir = Join-Path $repo 'work\cleanup'

if ($Days -lt 1) { [Console]::Error.WriteLine('-Days 必须 >= 1'); exit 2 }
if ($KeepSnapshotDirs -lt 1) { [Console]::Error.WriteLine('-KeepSnapshotDirs 必须 >= 1'); exit 2 }
if ($TrashDays -lt 1) { [Console]::Error.WriteLine('-TrashDays 必须 >= 1'); exit 2 }

$cut = (Get-Date).AddDays(-$Days)

# 白名单判定：命中三类之一，且不在排除区
function Test-Whitelisted([string]$full) {
    $hit = $false
    if ($full.StartsWith($snapRoot, [StringComparison]::OrdinalIgnoreCase)) { $hit = $true }
    elseif ($full.StartsWith($cardDir, [StringComparison]::OrdinalIgnoreCase)) { $hit = $true }
    elseif ($full.StartsWith($repo, [StringComparison]::OrdinalIgnoreCase) -and ($full -match '\.bak$|\.bak-')) { $hit = $true }
    if (-not $hit) { return $false }
    foreach ($bad in @('logs', 'memory', 'work\gate', 'work\workflow', '.git', '_trash')) {
        if ($full -match ('\\' + [regex]::Escape($bad) + '\\')) { return $false }
    }
    return $true
}

# 收集候选
$plan = [System.Collections.Generic.List[object]]::new()

# 1) 快照目录：超期且不在最新 N 份里 → 整目录
if (Test-Path -LiteralPath $snapRoot) {
    $dirs = @(Get-ChildItem -LiteralPath $snapRoot -Directory -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
    $keepNames = @($dirs | Select-Object -First $KeepSnapshotDirs | ForEach-Object { $_.FullName })
    foreach ($d in $dirs) {
        if ($keepNames -contains $d.FullName) { continue }
        if ($d.LastWriteTime -ge $cut) { continue }
        $bytes = ((Get-ChildItem -LiteralPath $d.FullName -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum)
        $plan.Add([pscustomobject]@{ Kind = 'snapshot-dir'; Path = $d.FullName; Age = $d.LastWriteTime; Bytes = [int64]$bytes })
    }
}

# 2) 仓内散落 .bak 备份（*.bak / *.bak-<后缀>）
foreach ($b in @(Get-ChildItem -LiteralPath $repo -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '\.bak$|\.bak-' })) {
    if ($b.LastWriteTime -lt $cut) { $plan.Add([pscustomobject]@{ Kind = 'bak-file'; Path = $b.FullName; Age = $b.LastWriteTime; Bytes = [int64]$b.Length }) }
}

# 3) 工作牌（work\cards\*.md）
if (Test-Path -LiteralPath $cardDir) {
    foreach ($c in @(Get-ChildItem -LiteralPath $cardDir -File -Filter '*.md' -ErrorAction SilentlyContinue)) {
        if ($c.LastWriteTime -lt $cut) { $plan.Add([pscustomobject]@{ Kind = 'workcard'; Path = $c.FullName; Age = $c.LastWriteTime; Bytes = [int64]$c.Length }) }
    }
}

# 白名单过滤（防手滑：不合规的一律只记 skipped，不动）
$safe = @(); $skipped = @()
foreach ($p in $plan) {
    if (Test-Whitelisted $p.Path) { $safe += $p } else { $skipped += $p.Path }
}

Write-Output ('清理计划（{0}）：阈值 {1} 天 / 快照保底 {2} 份 / trash 保留 {3} 天 —— {4}' -f `
    (Get-Date -Format 'yyyy-MM-dd HH:mm'), $Days, $KeepSnapshotDirs, $TrashDays, $(if ($Apply) { '实清' } else { '预演' }))
if ($safe.Count -eq 0) {
    Write-Output '  无可清理（没有超过阈值的临时文件）'
} else {
    foreach ($p in ($safe | Sort-Object Age)) {
        Write-Output ('  [{0}] {1}  {2}  {3} B' -f $p.Kind, $p.Path.Replace($parent + '\', ''), $p.Age.ToString('yyyy-MM-dd'), $p.Bytes)
    }
}
if ($skipped.Count -gt 0) {
    foreach ($s in $skipped) { Write-Output ('  [越界跳过] ' + $s) }
}

# 预演时把「trash 里早于今天的日期目录 → 回收站」也列出来，别让人以为只清一处
if ((-not $Apply) -and (Test-Path -LiteralPath $trashRoot)) {
    $todayStamp = Get-Date -Format 'yyyyMMdd'
    foreach ($t in @(Get-ChildItem -LiteralPath $trashRoot -Directory -ErrorAction SilentlyContinue)) {
        if ($t.Name -eq $todayStamp) { continue }
        $d = [datetime]::MinValue
        $okParse = [datetime]::TryParseExact($t.Name, 'yyyyMMdd', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$d)
        if (-not $okParse) { continue }
        if ($d -ge (Get-Date).Date.AddDays(-($TrashDays - 1))) { continue }
        Write-Output ('  [trash→回收站] ' + $t.Name)
    }
}

$moved = @(); $recycled = @(); $recycleFailed = @()

if ($Apply) {
    # 先移 _trash（保持相对结构，可整份找回）
    $stampDir = Join-Path $trashRoot (Get-Date -Format 'yyyyMMdd')
    foreach ($p in $safe) {
        if (-not (Test-Path -LiteralPath $p.Path)) { continue }
        $rel = if ($p.Path.StartsWith($parent, [StringComparison]::OrdinalIgnoreCase)) { $p.Path.Substring($parent.Length + 1) } else { 'external\' + (Split-Path -Leaf $p.Path) }
        $dest = Join-Path $stampDir $rel
        $destDir = Split-Path -Parent $dest
        if (-not (Test-Path -LiteralPath $destDir)) { New-Item -ItemType Directory -Path $destDir -Force | Out-Null }
        if (Test-Path -LiteralPath $dest) { $dest = $dest + '-dup-' + (Get-Date -Format 'HHmmssfff') }
        Move-Item -LiteralPath $p.Path -Destination $dest -Force
        $moved += [pscustomobject]@{ from = $p.Path; to = $dest }
        Write-Output ('  移入 trash：' + $rel)
    }

    # 第二步：trash 里早于今天的日期目录，整目录送 Windows 回收站（不真删，回收站里还能还原）
    if (Test-Path -LiteralPath $trashRoot) {
        $todayStamp = Get-Date -Format 'yyyyMMdd'
        foreach ($t in @(Get-ChildItem -LiteralPath $trashRoot -Directory -ErrorAction SilentlyContinue)) {
            if ($t.Name -eq $todayStamp) { continue }
            $d = [datetime]::MinValue
            $okParse = [datetime]::TryParseExact($t.Name, 'yyyyMMdd', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$d)
            if (-not $okParse) { $skipped += ('trash 目录名不是日期，跳过：' + $t.FullName); continue }
            if ($d -ge (Get-Date).Date.AddDays(-($TrashDays - 1))) { continue }
            try {
                Add-Type -AssemblyName Microsoft.VisualBasic -ErrorAction Stop
                [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory(
                    $t.FullName,
                    [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs,
                    [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin
                )
                $recycled += $t.FullName
                Write-Output ('  trash 送回收站：' + $t.Name)
            } catch {
                $recycleFailed += ($t.FullName + ' → ' + $_.Exception.Message)
                Write-Output ('  [送回收站失败] ' + $t.Name)
            }
        }
    }
}

$report = [ordered]@{
    at = (Get-Date -Format o)
    mode = $(if ($Apply) { 'apply' } else { 'dry-run' })
    days = $Days
    keepSnapshotDirs = $KeepSnapshotDirs
    trashDays = $TrashDays
    candidates = @($safe | ForEach-Object { [ordered]@{ kind = $_.Kind; path = $_.Path; age = $_.Age.ToString('o'); bytes = $_.Bytes } })
    moved = @($moved)
    recycled = @($recycled)
    recycleFailed = @($recycleFailed)
    skipped = @($skipped)
}
if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
$rp = Join-Path $logDir ((Get-Date -Format 'yyyyMMdd-HHmmss') + '.json')
[IO.File]::WriteAllText($rp, ($report | ConvertTo-Json -Depth 8), [Text.UTF8Encoding]::new($false))

$bytesTotal = (($safe | Measure-Object Bytes -Sum).Sum)
if ($Apply) {
    Write-Output ('实清完成：候选 {0} 项（{1:N2} MB），当天移入 trash {2} 项，之前日期目录送回收站 {3} 个（失败 {4}）' -f $safe.Count, ($bytesTotal / 1MB), $moved.Count, $recycled.Count, $recycleFailed.Count)
} else {
    Write-Output ('预演完成：候选 {0} 项（{1:N2} MB）。加 -Apply 才会真清' -f $safe.Count, ($bytesTotal / 1MB))
}
Write-Output ('报告：' + $rp)
exit 0
