# push.ps1 —— 从推送源提交并推送，带重试与远端核对
# 用法：pwsh -NoProfile -File scripts\push.ps1 -Message "文档：..." [-Apply] [-Remote gitea|github] [-Sanitize]
#
# ★ 两条线都推**脱敏副本**，不推原仓（原仓含本机绝对路径与用户名，2026-12-11 因为裸推过一次，
#   公开仓里挂着本机路径，只好删仓重建）。脱敏器是 dsh-plugin\sanitize.mjs，它自带残留检查与
#   副本自检，退出码非 0 就停——不推。
#
#   -Remote gitea   推到本机 Gitea（admin/dsh-dispatch-team），推手是 gitea-local-push 的 push.mjs
#                   （自带推送前闸与远端 sha 回读）；这条线**保留旧行为**：不带 -Apply 也真推。
#   -Remote github  推到 GitHub 公开仓（默认），推手是 git push（重试 6 次）+ gh api 回读远端 sha。
#   -Sanitize       -Remote gitea 的旧叫法，保留兼容。
#
# 兄弟线的差异只有两处：远端 URL 与推手。其余（脱敏、建副本仓库、拿远端 tip 当 parent、
# 保留历史且是 fast-forward）完全共用——两条线不该有两套逻辑。
#
# 幂等：副本 tree 与远端 tree 相同时直接「无需推送」exit 0，不再报缺 -Message 那种假故障。
#
# 退出码：0 = 已推送或无需推送；1 = 无改动可提交（仅预演）；2 = 用法错；3 = 推送失败或远端不一致
param(
  [string]$Message = '',
  [switch]$Apply,
  [switch]$Sanitize,
  [ValidateSet('gitea', 'github')][string]$Remote = '',
  [Parameter(ValueFromRemainingArguments = $true)]$Rest
)
if ($Rest) { [Console]::Error.WriteLine("未知参数：$($Rest -join ' ')（只认 -Message / -Apply / -Remote / -Sanitize）"); exit 2 }

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$skillRoot = Split-Path $here -Parent
$cfg = Get-Content -LiteralPath (Join-Path $skillRoot 'config\project.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$repo = @($cfg.copies) | Where-Object { $_.role -eq 'truth+push' } | Select-Object -First 1
if (-not $repo -or -not (Test-Path -LiteralPath (Join-Path $repo.path '.git'))) { [Console]::Error.WriteLine("推送源不存在或无 .git：$($repo.path)"); exit 2 }

if ($Sanitize -and -not $Remote) { $Remote = 'gitea' }
if (-not $Remote) { $Remote = 'github' }

$gitBin  = 'C:\Program Files\Git\bin\git.exe'
$ghCli   = 'C:\Program Files\GitHub CLI\gh.exe'
$nodeExe = 'C:\Program Files\nodejs\node.exe'
if (-not (Test-Path -LiteralPath $nodeExe)) { $nodeExe = 'node' }
$commitName  = 'Claw Guide 633'
$commitEmail = 'quick123-666@users.noreply.github.com'

function New-SanitizedCopy {
  param([string]$RepoPath, [string]$Target)
  $workRoot = $cfg.gitea.workRoot
  if (-not $workRoot) { $workRoot = '<PUSH_WORK_ROOT>' }
  # 副本**不能放在 %TEMP%**（2026-12-11 实测踩坑）：%TEMP% 落在 AppData 下，而护栏 deny 规则里有
  # `**\AppData\**`，副本里的护栏脚本一跑就判「根内写」也拒，verify-guard 报 FAIL 7 组。
  $work = Join-Path $workRoot ("dsh-push-$Target-" + (Get-Date -Format 'yyyyMMdd-HHmmss'))
  $sanCopy = Join-Path $work 'sanitized'
  New-Item -ItemType Directory -Path $work -Force | Out-Null
  Push-Location $RepoPath
  try {
    "生成脱敏副本：$sanCopy"
    & $nodeExe (Join-Path $RepoPath 'dsh-plugin\sanitize.mjs') $RepoPath $sanCopy
    if ($LASTEXITCODE -ne 0) { [Console]::Error.WriteLine('脱敏没通过（残留或副本自检不过），不推'); exit 3 }
  } finally { Pop-Location }
  return [pscustomobject]@{ Work = $work; Copy = $sanCopy }
}

function Invoke-SanitizedPush {
  param([string]$Message, [string]$RepoPath, [string]$Target)

  if ($Target -eq 'gitea') {
    $url = $cfg.gitea.url
    $giteaSkill = $cfg.gitea.skill
    $giteaPush = Join-Path $giteaSkill 'scripts\gitea-push.mjs'
    if (-not (Test-Path -LiteralPath $giteaPush)) { [Console]::Error.WriteLine("找不到 gitea-local-push 的 push 脚本：$giteaPush"); exit 2 }
    if ($nodeExe -eq 'node' -or -not (Test-Path -LiteralPath $nodeExe)) { [Console]::Error.WriteLine('找不到 node（PATH 上的 node 是转发桩，不可用）'); exit 2 }
  } else {
    $url = "https://github.com/$($cfg.remote).git"
  }

  $made = New-SanitizedCopy -RepoPath $RepoPath -Target $Target
  $work = $made.Work
  $sanCopy = $made.Copy

  & $gitBin -C $sanCopy init -b main | Out-Null
  & $gitBin -C $sanCopy remote remove origin 2>$null | Out-Null
  & $gitBin -C $sanCopy remote add origin $url | Out-Null
  & $gitBin -C $sanCopy add -A

  $msgFile = Join-Path $work 'msg.txt'
  [IO.File]::WriteAllText($msgFile, $Message, (New-Object Text.UTF8Encoding $false))
  & $gitBin -C $sanCopy -c "user.name=$commitName" -c "user.email=$commitEmail" commit -F $msgFile | Out-Null
  if ($LASTEXITCODE -ne 0) { [Console]::Error.WriteLine('脱敏副本 commit 失败'); exit 3 }

  # 用远端 tip 当 parent：保留历史，且是 fast-forward，不会跟远端打架
  $tree = (& $gitBin -C $sanCopy write-tree).Trim()
  $remoteTip = $null
  & $gitBin -C $sanCopy fetch --quiet origin main 2>$null | Out-Null
  if ($LASTEXITCODE -eq 0) { $remoteTip = (& $gitBin -C $sanCopy rev-parse origin/main 2>$null) }
  if ($remoteTip) {
    $remoteTree = (& $gitBin -C $sanCopy rev-parse 'origin/main^{tree}' 2>$null)
    if ($remoteTree -and $remoteTree.Trim() -eq $tree) {
      "无需推送：副本内容与远端 tree 一致（$tree）"
      Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
      exit 0
    }
    $newCommit = (& $gitBin -C $sanCopy commit-tree $tree -p $remoteTip.Trim() -F $msgFile).Trim()
    & $gitBin -C $sanCopy update-ref refs/heads/main $newCommit
    & $gitBin -C $sanCopy reset --hard main | Out-Null
  }

  $code = 3
  if ($Target -eq 'gitea') {
    & $nodeExe $giteaPush push --repo $sanCopy --branch main
    $code = $LASTEXITCODE
  } else {
    $env:GIT_TERMINAL_PROMPT = '0'
    $head = (& $gitBin -C $sanCopy rev-parse --short HEAD)
    $ok = $false
    for ($i = 1; $i -le 6; $i++) {
      $out = & $gitBin -C $sanCopy push origin main 2>&1 | Select-Object -Last 1
      if ($LASTEXITCODE -eq 0) { "push 成功（第 $i 次）：$out"; $ok = $true; break }
      "push 第 $i 次失败：$out"
      Start-Sleep -Seconds 4
    }
    if (-not $ok) {
      # github.com:443 抖动时别重试到死（失败闸：同一失败两次就停），把现场留下供排查
      [Console]::Error.WriteLine("推送失败：github.com 连不上。副本保留在 $sanCopy，稍后用它重跑或走 API 通道")
      exit 3
    }
    $remoteSha = $null
    for ($i = 1; $i -le 4; $i++) {
      $remoteSha = (& $ghCli api "repos/$($cfg.remote)/commits/main" --jq '.sha[0:7]' 2>$null)
      if ($remoteSha) { break }
      Start-Sleep -Seconds 3
    }
    "本地 HEAD=$head  远端 main=$remoteSha"
    $code = if ($remoteSha -and $remoteSha.Trim() -eq $head) { 0 } else { 3 }
  }

  if ($code -eq 0) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
  exit $code
}

# ---- 分派 ----
if ($Remote -eq 'gitea') {
  $dirty = @(& $gitBin -C $repo.path status --porcelain)
  if ($dirty.Count -gt 0) {
    "推送源有 $($dirty.Count) 项未提交改动（脱敏副本取的是**工作区当前状态**，这些改动会一起进副本）"
    foreach ($d in $dirty) { "  $d" }
  }
  if ([string]::IsNullOrWhiteSpace($Message)) { [Console]::Error.WriteLine('提交需要 -Message'); exit 2 }
  Invoke-SanitizedPush -Message $Message -RepoPath $repo.path -Target 'gitea'
}

Push-Location $repo.path
try {
  $dirty = @(& $gitBin status --porcelain)
  "推送源：$($repo.path)"
  "远端：https://github.com/$($cfg.remote)（推脱敏副本）"
  "待提交改动：$($dirty.Count) 项"
  foreach ($d in $dirty) { "  $d" }

  if (-not $Apply) {
    '预演：加 -Apply -Message "..." 才会提交并推送（本机正本不推原仓，推的是脱敏副本）'
    exit 0
  }

  # 纯「哈希重登记」改动单独用固定信息提交（2026-12-11 踩坑：`run.ps1 -UpdateHash` 的改动被
  # 塞进调用者给的 -Message，于是出现「标题写脱敏、内容只有 hash-manifest.json」的错位提交）。
  # 判据是「脏文件只有 control/hash-manifest.json 一个」——若还有别的改动，说明清单是跟着那批
  # 改动生成的，必须合并提交，否则中间那条提交的清单是过期的（run.ps1 在它上面会报 S16）。
  $hashOnly = ($dirty.Count -eq 1) -and ($dirty[0] -match 'control/hash-manifest\.json\s*$')
  if ($hashOnly) {
    $hashMsg = '哈希：重登记 S16 清单'
    & $gitBin add -A | Out-Null
    & $gitBin -c "user.name=$commitName" -c "user.email=$commitEmail" commit -m $hashMsg | Out-Null
    if ($LASTEXITCODE -ne 0) { [Console]::Error.WriteLine('commit 失败（哈希重登记）'); exit 3 }
    "已单独提交：$hashMsg"
    if ([string]::IsNullOrWhiteSpace($Message)) { $Message = $hashMsg }
  } elseif ($dirty.Count -gt 0) {
    if ([string]::IsNullOrWhiteSpace($Message)) { [Console]::Error.WriteLine('提交需要 -Message'); exit 2 }
    & $gitBin add -A | Out-Null
    & $gitBin -c "user.name=$commitName" -c "user.email=$commitEmail" commit -m $Message | Out-Null
    if ($LASTEXITCODE -ne 0) { [Console]::Error.WriteLine('commit 失败'); exit 3 }
  } elseif ([string]::IsNullOrWhiteSpace($Message)) {
    # 工作区干净时允许不给 -Message：用 HEAD 的提交标题当副本提交信息
    $Message = (& $gitBin log -1 --pretty=%s).Trim()
  }
  Invoke-SanitizedPush -Message $Message -RepoPath $repo.path -Target 'github'
} finally { Pop-Location }