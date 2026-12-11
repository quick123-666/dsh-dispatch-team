# push.ps1 —— 从推送源提交并推送，带重试与远端核对
# 用法：pwsh -NoProfile -File scripts\push.ps1 -Message "文档：..." [-Apply] [-Remote gitea|github] [-Sanitize]
#   不带 -Apply 只做预演（列改动，不提交）
#   -Remote gitea  推到本机 Gitea（admin/dsh-dispatch-team），推送源先跑脱敏
#   -Remote github  推到 GitHub 公开仓（默认，保持旧行为）
#   -Sanitize      显式要求推脱敏副本（与 -Remote gitea 同义，保留旧叫法）
# 退出码：0 = 已推送且远端与本地一致；1 = 无改动可提交；2 = 用法错；3 = 推送失败或远端不一致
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

# 远端选择：-Sanitize 是 -Remote gitea 的旧叫法（保留兼容）
if ($Sanitize -and -not $Remote) { $Remote = 'gitea' }
if (-not $Remote) { $Remote = 'github' }

# Gitea 那条线推的是**脱敏副本**，不是原仓 —— 原仓里有本机绝对路径与用户名。
# 走 gitea-local-push skill 的 push.mjs：它自带推送前闸（密钥 / 绝对路径 / 大文件）与远端 sha 回读。
$giteaSkill = $cfg.gitea.skill
$giteaPush  = Join-Path $giteaSkill 'scripts\gitea-push.mjs'
$giteaNode  = 'C:\Program Files\nodejs\node.exe'

function Invoke-GiteaPush {
  param([string]$Message, [string]$RepoPath)

  if (-not (Test-Path -LiteralPath $giteaPush)) { [Console]::Error.WriteLine("找不到 gitea-local-push 的 push 脚本：$giteaPush"); exit 2 }
  if (-not (Test-Path -LiteralPath $giteaNode)) { [Console]::Error.WriteLine("找不到 node：$giteaNode（PATH 上的 node 是转发桩，不可用）"); exit 2 }

  # 脱敏副本：先跑本仓自带的脱敏生成器（残留检查 + 副本自检都在里面，退出码非 0 就是没脱干净）
  #
  # ★ 副本**不能放在 %TEMP%**（2026-12-11 实测踩坑）：
  #   %TEMP% 落在 AppData 下，而护栏自己的 deny 规则里有 `**\AppData\**`
  #   —— 副本里的护栏脚本一跑就判「根内写」也拒，
  #   verify-guard 报 FAIL 7 组（全是「本该放行却拒写」）。
  #   ⇒ 副本必须放在**不在 AppData 下**的地方（这里用 D 盘临时目录）。
  #   （注释里也别写绝对用户路径：脱敏副本会原样带过去，推送前闸会当
  #     「绝对用户路径」报 warning，闸虽然只拦 error，但读数会变脏。）
  $workRoot = $cfg.gitea.workRoot
  if (-not $workRoot) { $workRoot = '<PUSH_WORK_ROOT>' }
  $work = Join-Path $workRoot ("dsh-push-gitea-" + (Get-Date -Format 'yyyyMMdd-HHmmss'))
  $sanCopy = Join-Path $work 'sanitized'
  New-Item -ItemType Directory -Path $work -Force | Out-Null
  Push-Location $repo.path
  try {
    "生成脱敏副本：$sanCopy"
    & $giteaNode (Join-Path $repo.path 'dsh-plugin\sanitize.mjs') $repo.path $sanCopy
    if ($LASTEXITCODE -ne 0) { [Console]::Error.WriteLine("脱敏没通过（残留或副本自检不过），不推"); exit 3 }
  } finally { Pop-Location }

  # 脱敏副本里建仓、指向 Gitea
  & 'C:\Program Files\Git\bin\git.exe' -C $sanCopy init -b main | Out-Null
  & 'C:\Program Files\Git\bin\git.exe' -C $sanCopy remote remove origin 2>$null | Out-Null
  & 'C:\Program Files\Git\bin\git.exe' -C $sanCopy remote add origin $cfg.gitea.url | Out-Null
  & 'C:\Program Files\Git\bin\git.exe' -C $sanCopy add -A

  $msgFile = Join-Path $work 'msg.txt'
  [IO.File]::WriteAllText($msgFile, $Message, (New-Object Text.UTF8Encoding $false))
  & 'C:\Program Files\Git\bin\git.exe' -C $sanCopy -c user.name='Claw Guide 633' -c user.email='quick123-666@users.noreply.github.com' commit -F $msgFile | Out-Null
  if ($LASTEXITCODE -ne 0) { [Console]::Error.WriteLine("脱敏副本 commit 失败"); exit 3 }

  # 用远端 tip 当 parent（保留历史，且是 fast-forward，不会跟远端打架）
  & 'C:\Program Files\Git\bin\git.exe' -C $sanCopy fetch origin main | Out-Null
  $remoteTip = (& 'C:\Program Files\Git\bin\git.exe' -C $sanCopy rev-parse origin/main 2>$null)
  if ($remoteTip) {
    $tree = (& 'C:\Program Files\Git\bin\git.exe' -C $sanCopy write-tree).Trim()
    $newCommit = (& 'C:\Program Files\Git\bin\git.exe' -C $sanCopy commit-tree $tree -p $remoteTip.Trim() -F $msgFile).Trim()
    & 'C:\Program Files\Git\bin\git.exe' -C $sanCopy update-ref refs/heads/main $newCommit
    & 'C:\Program Files\Git\bin\git.exe' -C $sanCopy reset --hard main | Out-Null
  }

  # 推（脚本自带推送前闸与远端 sha 回读）
  & $giteaNode $giteaPush push --repo $sanCopy --branch main
  $code = $LASTEXITCODE
  Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
  exit $code
}

if ($Remote -eq 'gitea') {
  if ($dirty = @(git -C $repo.path status --porcelain)) {
    "推送源有 $($dirty.Count) 项未提交改动（脱敏副本取的是**工作区当前状态**，这些改动会一起进副本）"
    foreach ($d in $dirty) { "  $d" }
  }
  if ([string]::IsNullOrWhiteSpace($Message)) { [Console]::Error.WriteLine("提交需要 -Message"); exit 2 }
  Invoke-GiteaPush -Message $Message -RepoPath $repo.path
}

Push-Location $repo.path
try {
  $dirty = @(git status --porcelain)
  "推送源：$($repo.path)"
  "待提交改动：$($dirty.Count) 项"
  foreach ($d in $dirty) { "  $d" }
  if ($dirty.Count -eq 0 -and -not $Apply) { '没有改动（预演结束）'; exit 1 }

  if (-not $Apply) {
    '预演：加 -Apply -Message "..." 才会提交并推送'
    exit 0
  }

  # 幂等：没有改动就不该报「提交需要 -Message」——那看着像故障，实际是「已经推完了」
  if ($dirty.Count -eq 0) {
    $headClean = (git rev-parse --short HEAD)
    $behind = @(git rev-list 'origin/main..HEAD' 2>$null).Count
    "本地 HEAD=$headClean  待推提交=$behind"
    if ($behind -eq 0) { '无需推送：工作区干净且远端已包含本地全部提交'; exit 0 }
    '工作区干净但本地领先远端，继续推送…'
  }

  if ([string]::IsNullOrWhiteSpace($Message) -and $dirty.Count -gt 0) { [Console]::Error.WriteLine("提交需要 -Message"); exit 2 }
  if ($dirty.Count -gt 0) {
    git add -A | Out-Null
    git -c user.name='Claw Guide 633' -c user.email='quick123-666@users.noreply.github.com' commit -m $Message | Out-Null
    if ($LASTEXITCODE -ne 0) { [Console]::Error.WriteLine("commit 失败"); exit 3 }
  }
  $head = (git rev-parse --short HEAD)

  $env:GIT_TERMINAL_PROMPT = '0'
  $ok = $false
  for ($i = 1; $i -le 8; $i++) {
    $out = git push origin main 2>&1 | Select-Object -Last 1
    if ($LASTEXITCODE -eq 0) { "push 成功（第 $i 次）：$out"; $ok = $true; break }
    "push 第 $i 次失败：$out"
    Start-Sleep -Seconds 4
  }
  if (-not $ok) { '推送失败：github.com:443 抖动，稍后重跑本脚本即可（本地提交已在）'; exit 3 }

  $gh = 'C:\Program Files\GitHub CLI\gh.exe'
  $remote = 'unknown'
  if (Test-Path -LiteralPath $gh) {
    for ($i = 1; $i -le 4; $i++) {
      $remote = (& $gh api "repos/$($cfg.remote)/commits/main" --jq '.sha[0:7]' 2>$null)
      if ($remote) { break }
      Start-Sleep -Seconds 3
    }
  }
  "本地 HEAD=$head  远端 main=$remote"
  if ($remote -eq $head) { '远端与本地一致'; exit 0 } else { '远端与本地不一致，稍后重试核对'; exit 3 }
} finally { Pop-Location }
