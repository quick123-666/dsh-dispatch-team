# sync.ps1 —— 按白名单把骨架从一处同步到其余副本（幂等，改前备份）
# 用法：
#   pwsh -NoProfile -File scripts\sync.ps1                     # 预演：只报计划
#   pwsh -NoProfile -File scripts\sync.ps1 -Apply              # 真同步
#   pwsh -NoProfile -File scripts\sync.ps1 -From desktop -Set code -Apply
#   pwsh -NoProfile -File scripts\sync.ps1 -From chat -Apply -Force   # 明知目标更新仍覆盖
# 参数：-From repo|desktop|chat|template（默认 repo）；-Set code|docs|all（默认 all）；-Force 越过「目标更新」闸
# 退出码：0 = 已同步或无需同步；1 = 有失败 / 有「目标比源新」被拒
param(
  [string]$From = 'repo',
  [string]$Set = 'all',
  [switch]$Apply,
  [switch]$Force,
  [Parameter(ValueFromRemainingArguments = $true)]$Rest
)
if ($Rest) { [Console]::Error.WriteLine("未知参数：$($Rest -join ' ')（只认 -From / -Set / -Apply / -Force）"); exit 1 }
if ($From -notin @('repo', 'desktop', 'chat', 'template')) { [Console]::Error.WriteLine("无此来源：$From（可用 repo / desktop / chat / template）"); exit 1 }
if ($Set -notin @('code', 'docs', 'all')) { [Console]::Error.WriteLine("无此集合：$Set（可用 code / docs / all）"); exit 1 }

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$cfg = Get-Content -LiteralPath (Join-Path (Split-Path $here -Parent) 'config\project.json') -Raw -Encoding UTF8 | ConvertFrom-Json

$copies = @($cfg.copies)
$src = $copies | Where-Object { $_.name -eq $From } | Select-Object -First 1
if (-not $src -or -not (Test-Path -LiteralPath $src.path)) { [Console]::Error.WriteLine("来源不存在：$From"); exit 1 }

$files = @()
if ($Set -in @('code', 'all')) { $files += @($cfg.mustMatch) }
if ($Set -in @('docs', 'all')) { $files += @($cfg.docs) }
# 状态镜像（work\gate\current.json 等）：必搬，且不受目标更新闸约束——它们是机器生成的状态，正本说了算
# 2026-12-13 加目录镜像：mirror 里既可以给文件，也可以给目录；目录按「源里现有的文件」逐个展开成相对路径。
# 口径是「只增改、不删除」——目标里多出来的文件不碰（删文件是不可逆动作，等人工清）。
$mirror = @($cfg.mirror)
$mirrorFiles = @()
$mirrorMissing = @()
foreach ($m in $mirror) {
  $mp = Join-Path $src.path $m
  if (Test-Path -LiteralPath $mp -PathType Container) {
    $base = (Resolve-Path -LiteralPath $mp).Path.TrimEnd('\')
    foreach ($one in (Get-ChildItem -LiteralPath $base -Recurse -File -Force)) {
      if ($one.Name -like '*.bak-*') { continue }
      $rel = $one.FullName.Substring($base.Length).TrimStart('\')
      $mirrorFiles += ($m.TrimEnd('\') + '\' + $rel)
    }
  } elseif (Test-Path -LiteralPath $mp -PathType Leaf) {
    $mirrorFiles += $m
  } else {
    $mirrorMissing += "镜像源缺件：$m"
  }
}
$files += $mirrorFiles
$files = @($files | Select-Object -Unique)

# 保护：白名单之外一律不碰；neverTouch 命中直接拒（镜像两个精确路径是唯一例外）
$never = @($cfg.neverTouch)
foreach ($f in $files) {
  if ($mirrorFiles -contains $f) { continue }
  foreach ($n in $never) {
    if ($n.EndsWith('\') -and $f.StartsWith($n)) { [Console]::Error.WriteLine("拒绝同步必须不碰的目录：$f"); exit 1 }
    if ($f -like $n) { [Console]::Error.WriteLine("拒绝同步必须不碰的路径：$f"); exit 1 }
  }
}

$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$plan = @(); $failed = @($mirrorMissing); $applied = 0; $noop = 0; $newer = @()
foreach ($c in $copies) {
  if ($c.name -eq $From) { continue }
  if (-not (Test-Path -LiteralPath $c.path)) { $failed += "$($c.name) 目录不存在：$($c.path)"; continue }
  foreach ($f in $files) {
    $sp = Join-Path $src.path $f
    $tp = Join-Path $c.path $f
    if (-not (Test-Path -LiteralPath $sp)) { $failed += "源缺件：$From/$f"; continue }
    $sh = (Get-FileHash -LiteralPath $sp -Algorithm SHA256).Hash
    if (Test-Path -LiteralPath $tp) {
      $th = (Get-FileHash -LiteralPath $tp -Algorithm SHA256).Hash
      if ($th -eq $sh) { $noop++; $plan += [pscustomobject]@{ target = $c.name; file = $f; action = 'noop' }; continue }
      # 「目标更新」闸：目标比源新 ⇒ 拒覆盖（否则会把手改过的那份静默回退，2026-12-11 实际发生过一次 AGENTS.md）
      # 容差 5 秒：拷贝/网络盘的写入时间抖动不该触发误判；确要覆盖用 -Force
      $tm = (Get-Item -LiteralPath $tp).LastWriteTimeUtc
      $sm = (Get-Item -LiteralPath $sp).LastWriteTimeUtc
      if (-not $Force -and -not ($mirrorFiles -contains $f) -and $tm -gt $sm.AddSeconds(5)) {
        $newer += "$($c.name)/$f（目标 $($tm.ToLocalTime().ToString('MM-dd HH:mm:ss')) 晚于源 $($sm.ToLocalTime().ToString('MM-dd HH:mm:ss'))）"
        $plan += [pscustomobject]@{ target = $c.name; file = $f; action = 'newer-skip' }
        continue
      }
      $plan += [pscustomobject]@{ target = $c.name; file = $f; action = 'replace' }
    } else {
      $plan += [pscustomobject]@{ target = $c.name; file = $f; action = 'create' }
    }
    if ($Apply) {
      try {
        if (Test-Path -LiteralPath $tp) {
          Copy-Item -LiteralPath $tp -Destination "$tp.bak-$stamp" -Force
        } else {
          $dir = Split-Path $tp -Parent
          if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        }
        Copy-Item -LiteralPath $sp -Destination $tp -Force
        $applied++
      } catch { $failed += "$($c.name)/$f：$($_.Exception.Message)" }
    }
  }
}

if (-not $Apply) { '预演（未写盘）：' } else { '同步结果：' }
foreach ($p in $plan) { '{0,-9} {1,-6} {2}' -f $p.target, $p.action, $p.file }
"应用 $applied 处，无需改动 $noop 处，目标更新被拒 $($newer.Count) 处，失败 $($failed.Count) 处"
if ($newer.Count) {
  '  目标比源新，已拒覆盖（先看谁改的；确要覆盖加 -Force）：'
  $newer | ForEach-Object { "  ! $_" }
}
if ($failed.Count) { $failed | ForEach-Object { "  ! $_" } }

# 同步后核对：各处 run.ps1 退出码
if ($Apply) {
  ''
  '副本自检：'
  foreach ($c in $copies) {
    $rp = Join-Path $c.path 'run.ps1'
    if (-not (Test-Path -LiteralPath $rp)) { "  {0,-9} 无 run.ps1，跳过" -f $c.name; continue }
    Push-Location $c.path
    $out = & pwsh -NoProfile -File $rp 2>&1
    $code = $LASTEXITCODE
    Pop-Location
    $line = ($out | Where-Object { $_ -like '*副本一致*' } | Select-Object -First 1)
    "  {0,-9} exit={1}  {2}" -f $c.name, $code, $line
    if ($code -ne 0) { $failed += "$($c.name) run.ps1 exit=$code" }
  }
}

if ($failed.Count -eq 0 -and $newer.Count -eq 0) { exit 0 } else { exit 1 }
