<#
.SYNOPSIS
  七帽阶段机（triage→plan→build→wire→review→tend→close）：现在戴哪顶帽、下一步必须做什么，机械记录 + 每轮注入。
  第 0 帽 triage（分诊）判「这活该不该走七帽」：用户明确要求就走，否则按判据判；判直接做就 begin -Triage direct，不建状态。
.DESCRIPTION
  真源：work\workflow\current.json（一个任务一份，覆盖式）。
  注入：AGENTS.md 的 <!-- BEGIN hats --> 块，每轮随 AGENTS 进上下文。
  为什么要有它：角色卡只是文本，看得见、拦不住。阶段顺序不落成记录，
  「跳过 planner 直接改」「没评审就收口」都只能靠自觉。这里把顺序做成不可跳的状态机，
  run.ps1 的 H1-H8 再对记录做机械检查。
  用法：
    pwsh tools\hats.ps1 begin -Task "…" -Triage seven -Why "<依据/用户原话>" -Lane builder -Product "run.ps1" -Verify ".\run.ps1 exit 0"
    pwsh tools\hats.ps1 begin -Task "…" -Triage direct -Why "<依据>"   # 分诊：直接做，不进七帽，不写状态
    pwsh tools\hats.ps1 stage -To plan           # 第 0 帽（分诊）过了才进 plan
    pwsh tools\hats.ps1 stage -To build          # 进 build 必须先开闸
    pwsh tools\hats.ps1 stage -To wire           # 接线帽：登记 wiring.json + 给一次真实产出
    pwsh tools\hats.ps1 stage -To review
    pwsh tools\hats.ps1 pass -Cmd ".\run.ps1" -Exit 0 -Path "run.ps1"
    pwsh tools\hats.ps1 fail -Note "缺证据"
    pwsh tools\hats.ps1 close                    # 没 pass 或证据不全 → exit 3
    pwsh tools\hats.ps1 sync                      # 只按真源重写块，不改阶段
    pwsh tools\hats.ps1 check                     # 块与真源不一致 → exit 1（run.ps1 H1 调它）
    pwsh tools\hats.ps1 show
  退出码：0 成功 / 1 用法错 / 2 输入不合格 / 3 需人接手
#>
param(
    [string]$Action = '',
    [string]$Task = '',
    [string]$Lane = '',
    [string]$Product = '',
    [string]$Verify = '',
    [string]$To = '',
    [string]$Cmd = '',
    [int]$Exit = 0,
    [string]$Path = '',
    [string]$Note = '',
    [string]$Triage = '',
    [string]$Why = ''
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$statePath = Join-Path $repo 'work\workflow\current.json'
$gatePath = Join-Path $repo 'work\gate\current.json'
$agentsPath = Join-Path $repo 'AGENTS.md'
$begin = '<!-- BEGIN hats (generated from work\workflow\current.json; do not edit) -->'
$end = '<!-- END hats -->'
$utf8 = New-Object System.Text.UTF8Encoding($false)

function Fail([int]$c, [string]$msg) { [Console]::Error.WriteLine($msg); exit $c }

function Write-Text([string]$p, [string]$t) {
    $d = Split-Path $p -Parent
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    [IO.File]::WriteAllText($p, $t, $utf8)
}

function Get-State {
    if (-not (Test-Path -LiteralPath $statePath)) { return $null }
    return (Get-Content -LiteralPath $statePath -Raw -Encoding UTF8 | ConvertFrom-Json)
}

function Save-State($s) { Write-Text $statePath (($s | ConvertTo-Json -Depth 8) + "`n") }

function Get-Hat([string]$stage) {
    switch ($stage) {
        'triage' { 'triage' }
        'plan' { 'planner' }
        'build' { 'builder' }
        'wire' { 'wire' }
        'review' { 'reviewer' }
        'tend' { 'slow' }
        'close' { 'router' }
        default { '?' }
    }
}

function Test-GateOpen {
    if (-not (Test-Path -LiteralPath $gatePath)) { return $false }
    try { $g = Get-Content -LiteralPath $gatePath -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return $false }
    return ($g.status -eq 'open')
}

function Get-Next($s) {
    switch ($s.stage) {
        'triage' { '第 0 帽判完：走七帽就 stage -To plan（-Note 写分诊结论）；判直接做就不该 begin' }
        'plan' { '出方案，人放行后开闸，再 stage -To build' }
        'build' { '落产物 + 跑验收命令，然后 stage -To wire（接线与产出）' }
        'wire' { '登记 wiring.json + 给一次真实产出，然后 stage -To review' }
        'review' { 'reviewer 判：pass（带命令与退出码）或 fail（回环 +1）' }
        'tend' { '慢线养护：daily 落证据 → weekly 出提案 → 注入自检（检索读 use_score / 仅历史不召回 / review_flags 可见），然后 close' }
        'close' { '已收口：dispatch submit 回执 → gate release → 提交' }
        default { '未见阶段，先 begin' }
    }
}

function Get-GateLine {
    if (-not (Test-Path -LiteralPath $gatePath)) { return '（无闸记录）' }
    try { $g = Get-Content -LiteralPath $gatePath -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return '（闸记录读不出）' }
    return "$($g.status)：$($g.task)"
}

function Format-Block($s) {
    if (-not $s) {
        return ($(@($begin, '- 阶段：（无在跑任务）', '- 下一步：tools\hats.ps1 begin -Task … 起一个', $end)) -join "`r`n")
    }
    $lines = @(
        $begin
        "- 阶段：$($s.stage) · 帽子：$($s.hat) · 车道：$($s.lane) · 回环：$($s.round)/$($s.maxRounds)"
        "- 分诊：$(if ($s.triage) { "$($s.triage.decision)（$($s.triage.why)）" } else { '（旧记录，未分诊）' })"
        "- 任务：$($s.task)"
        "- 产物：$(if ($s.product) { $s.product } else { ('（待落）') })"
        "- 验收：$(if ($s.verify) { $s.verify } else { ('（待定）') })"
        "- 评审：$(if ($s.reviewPass) { ('pass（' + $s.evidence.cmd + ' exit=' + $s.evidence.exit + '）') } else { '未 pass' })"
        "- 下一步：$(Get-Next $s)"
        $end
    )
    return ($lines -join "`r`n")
}

function Sync-Block($s) {
    $block = Format-Block $s
    $text = [IO.File]::ReadAllText($agentsPath, [Text.Encoding]::UTF8)
    $pattern = '(?s)' + [regex]::Escape($begin) + '.*?' + [regex]::Escape($end)
    if ($text -notmatch $pattern) { Fail 2 "AGENTS.md 缺 hats 块标记，先补：$begin" }
    $updated = [regex]::Replace($text, $pattern, $block.Replace('$', '$$'))
    Write-Text $agentsPath $updated
}

function Move-Stage($s, [string]$to, [string]$why) {
    $from = $s.stage
    $legal = @{
        'triage' = @('plan')
        'plan'   = @('build')
        'build'  = @('wire')
        'wire'   = @('review')
        'review' = @('build', 'tend')
        'tend'   = @('close')
    }
    if (-not $legal.ContainsKey($from)) { Fail 2 "当前阶段 $from 是终态，不能再转" }
    if (-not (@($legal[$from]) -contains $to)) {
        Fail 2 "非法阶段跳转：$from → $to（允许：$from → $($legal[$from] -join ' / ')）"
    }
    if ($to -in @('build', 'wire')) {
        if (-not (Test-GateOpen)) { Fail 2 'H3：进 build/wire 前必须开闸（tools\gate.ps1 begin 五项齐全）' }
    }
    if ($to -eq 'review') {
        # H6 入口：接线登记表必须存在，缺了不许进 review
        $wiring = Join-Path $repo 'control\wiring.json'
        if (-not (Test-Path -LiteralPath $wiring)) { Fail 3 'H6：没有 control\wiring.json，接线没登记，不许进 review' }
        $ws = try { Get-Content -LiteralPath $wiring -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $null }
        if ($null -eq $ws -or -not @($ws.entries).Count) { Fail 3 'H6：wiring.json 读不出或没有条目，不许进 review' }
    }
    if ($to -eq 'build') {
        if (-not (Test-GateOpen)) { Fail 2 'H3：进 build 前必须开闸（tools\gate.ps1 begin 五项齐全）' }
        if ($from -eq 'review') {
            $s.round = [int]$s.round + 1
            $s.reviewPass = $false
            if ([int]$s.round -gt [int]$s.maxRounds) {
                Fail 3 "回环超限（$($s.round)/$($s.maxRounds)）：同一失败别再来第四次，升级给人（H5）"
            }
        }
    }
    if ($to -eq 'close') {
        if (-not $s.reviewPass) { Fail 3 'H4：没有 reviewer pass，不许 close（交给人看）' }
        $p = [string]$s.evidence.path
        if (-not $p) { Fail 3 'H4：pass 没带证据路径，不许 close' }
        if ([int]$s.evidence.exit -ne 0) { Fail 3 "H4：验收退出码 $($s.evidence.exit) ≠ 0，不许 close" }
        $full = if ([IO.Path]::IsPathRooted($p)) { $p } else { Join-Path $repo $p }
        if (-not (Test-Path -LiteralPath $full)) { Fail 3 "H4：证据路径打不开：$p" }
        $s.closedAt = (Get-Date -Format 'yyyy-MM-dd HH:mm')
    }
    $s.stage = $to
    $s.hat = (Get-Hat $to)
    $h = @($s.history)
    $h += [pscustomobject][ordered]@{ at = (Get-Date -Format 'yyyy-MM-dd HH:mm'); from = $from; to = $to; note = $why }
    $s.history = $h
    Save-State $s
    Sync-Block $s
}

switch ($Action) {
    'begin' {
        if (-not $Task.Trim()) { Fail 2 'begin 缺 -Task（一句话说明这次做什么）' }
        # 第 0 帽（2026-12-19）：先分诊再进七帽。用户明确要求七帽就 seven；否则按 skill 判据判，判不准问一句。
        $dec = $Triage.Trim().ToLower()
        if (-not $dec) { Fail 2 '第 0 帽没过：begin 必须带 -Triage seven|direct -Why "<依据>"（用户明确要求七帽 → seven；否则按判据判，判不准就问一句）' }
        if (@('seven', 'direct') -notcontains $dec) { Fail 2 "-Triage 只认 seven | direct（收到 '$Triage'）" }
        if (-not $Why.Trim()) { Fail 2 '分诊要留依据：-Why 必填（用户原话，或命中的判据项）' }
        $now = Get-Date -Format 'yyyy-MM-dd HH:mm'
        if ($dec -eq 'direct') {
            $dp = Join-Path $repo 'work\workflow\direct.jsonl'
            $dd = Split-Path $dp -Parent
            if (-not (Test-Path -LiteralPath $dd)) { New-Item -ItemType Directory -Path $dd -Force | Out-Null }
            $line = ([pscustomobject][ordered]@{ at = $now; task = $Task.Trim(); decision = 'direct'; why = $Why.Trim() } | ConvertTo-Json -Compress)
            [IO.File]::AppendAllText($dp, $line + "`n", $utf8)
            Write-Output "分诊：direct —— 直接做，不进七帽（依据 $($Why.Trim())）；已记 work\workflow\direct.jsonl"
            Write-Output '直接做不等于不用闸：改 mustMatch / 护栏 / 闸仍要 tools\gate.ps1 begin，交付仍要「路径 + 命令 + 退出码」。'
            exit 0
        }
        $s = [ordered]@{
            task = $Task.Trim(); lane = $(if ($Lane) { $Lane } else { 'planner' }); stage = 'triage'; hat = 'triage'
            version = 4
            triage = [ordered]@{ decision = 'seven'; why = $Why.Trim(); at = $now }
            round = 0; maxRounds = 3; product = $Product; verify = $Verify
            reviewPass = $false; tendPass = $false; evidence = [ordered]@{ cmd = ''; exit = $null; path = '' }
            openedAt = $now; closedAt = ''
            history = @([pscustomobject][ordered]@{ at = $now; from = ''; to = 'triage'; note = "分诊：$($Why.Trim())" })
        }
        Save-State ([pscustomobject]$s)
        Sync-Block ([pscustomobject]$s)
        Write-Output "已分诊 seven → 进七帽：$($s.task)（阶段 triage / 分诊帽）；下一步 stage -To plan"
        exit 0
    }
    'stage' {
        $s = Get-State
        if (-not $s) { Fail 2 '没有 workflow 记录，先 begin' }
        if (-not $To) { Fail 1 'stage 需要 -To（plan / build / wire / review / tend / close）' }
        Move-Stage $s $To $Note
        Write-Output "阶段 → $To（帽子 $(Get-Hat $To)，回环 $($s.round)/$($s.maxRounds)）"
        exit 0
    }
    'pass' {
        $s = Get-State
        if (-not $s) { Fail 2 '没有 workflow 记录，先 begin' }
        if ($s.stage -notin @('review', 'tend')) { Fail 2 "只有 review / tend 阶段能记 pass（现在是 $($s.stage)）" }
        if (-not $Cmd) { Fail 2 'pass 缺 -Cmd（跑了什么验收命令）' }
        if (-not $Path) { Fail 2 'pass 缺 -Path（证据路径）' }
        if ($Exit -ne 0) { Fail 2 "退出码 $Exit ≠ 0 不是 pass，用 fail" }
        $full = if ([IO.Path]::IsPathRooted($Path)) { $Path } else { Join-Path $repo $Path }
        if (-not (Test-Path -LiteralPath $full)) { Fail 2 "证据路径打不开：$Path" }
        # 第七帽自检（2026-12-13）：tend 的 pass 不能只凭一句"跑过了"，两件产物必须是今天的
        if ($s.stage -eq 'tend') {
          $usageFile = Join-Path $repo 'memory\slow\usage.json'
          $weekFile = Join-Path $repo ("work\slow-proposals\{0}-weekly.md" -f (Get-Date -Format 'yyyy-MM-dd'))
          if (-not (Test-Path -LiteralPath $usageFile)) { Fail 3 'tend 自检：没有 memory\slow\usage.json，先跑 tools\slow.ps1 daily -Apply' }
          if ((Get-Item -LiteralPath $usageFile).LastWriteTime.Date -ne (Get-Date).Date) { Fail 3 'tend 自检：usage.json 不是今天写的，慢线日结算没跑' }
          if (-not (Test-Path -LiteralPath $weekFile)) { Fail 3 'tend 自检：今天没有周提案，先跑 tools\slow.ps1 weekly' }
          $cardDir = Join-Path $repo 'work\cards'
          $todayCard = if (Test-Path -LiteralPath $cardDir) { @(Get-ChildItem -LiteralPath $cardDir -Filter '*.md' | Where-Object { $_.LastWriteTime.Date -eq (Get-Date).Date -and $_.Name -like ((Get-Date -Format 'yyyyMMdd') + '-*') }) } else { @() }
          if (-not $todayCard.Count) { Fail 3 'tend 自检：今天没有工作牌（work\cards），派单没留注入证据' }
        }
        if ($s.stage -eq 'tend') { $s.tendPass = $true } else { $s.reviewPass = $true }
        $s.evidence = [pscustomobject][ordered]@{ cmd = $Cmd; exit = $Exit; path = $Path }
        Save-State $s
        Sync-Block $s
        $msg = if ($s.stage -eq 'tend') { "tend pass：$Cmd exit=0，证据 $Path" } else { "review pass：$Cmd exit=0，证据 $Path" }
        Write-Output $msg
        exit 0
    }
    'fail' {
        $s = Get-State
        if (-not $s) { Fail 2 '没有 workflow 记录，先 begin' }
        if ($s.stage -ne 'review') { Fail 2 "只有 review 阶段能记 fail（现在是 $($s.stage)）" }
        Move-Stage $s 'build' $(if ($Note) { "打回：$Note" } else { '打回' })
        Write-Output "已打回 build（回环 $($s.round)/$($s.maxRounds)）"
        exit 0
    }
    'close' {
        $s = Get-State
        if (-not $s) { Fail 2 '没有 workflow 记录，先 begin' }
        if ($s.stage -ne 'tend') { Fail 3 "第七帽没过：先 stage -To tend，跑完慢线养护再 close（现在是 $($s.stage)）" }
        if (-not $s.tendPass) { Fail 3 'tend 没有 pass（缺命令/退出码 0/证据路径），不许收口' }
        Move-Stage $s 'close' $(if ($Note) { $Note } else { '收口' })
        Write-Output "已收口：$($s.task)"
        exit 0
    }
    'sync' {
        $s = Get-State
        if (-not $s) { Fail 2 '没有 workflow 记录，先 begin' }
        Sync-Block $s
        Write-Output "hats 块已按真源重写：$($s.stage) / $($s.hat)"
        exit 0
    }
    'check' {
        if (-not (Test-Path -LiteralPath $statePath)) { Write-Output '没有 workflow 记录（本副本未起过任务），跳过'; exit 0 }
        $s = Get-State
        $expected = Format-Block $s
        $text = [IO.File]::ReadAllText($agentsPath, [Text.Encoding]::UTF8)
        $pattern = '(?s)' + [regex]::Escape($begin) + '.*?' + [regex]::Escape($end)
        if ($text -notmatch $pattern) { Write-Output 'AGENTS.md 缺 hats 块：跑 tools\hats.ps1 begin/stage 重新生成'; exit 1 }
        $actual = [regex]::Match($text, $pattern).Value
        if (($actual -replace "`r`n", "`n") -ne ($expected -replace "`r`n", "`n")) {
            Write-Output 'AGENTS 里的 hats 块与 current.json 不一致（跑 tools\hats.ps1 stage 重新生成，别手改）'
            exit 1
        }
        Write-Output "hats 块与真源一致（$(if ($s) { "$($s.stage) / $($s.hat)" } else { '无在跑任务' })）"
        exit 0
    }
    'show' {
        $s = Get-State
        Format-Block $s
        exit 0
    }
    default {
        Fail 1 "未知动作：'$Action'（只认 begin / stage / pass / fail / close / sync / check / show）"
    }
}