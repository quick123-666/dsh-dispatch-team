<#
.SYNOPSIS
  先闸后做的机械记录：开闸 / 收尾 / 校验 / 打印。
.DESCRIPTION
  真源：work\gate\current.json（一个任务一份，覆盖式；不放 memory\，那不是结论）。
  注入：AGENTS.md 的 <!-- BEGIN gate --> 块，每轮随 AGENTS 进上下文，所以「当前任务 + 放行原话」
        每一轮都在眼前，不靠记性。
  用法：
    pwsh tools\gate.ps1 begin -Task "…" -Change "AGENTS.md;run.ps1" -Verify "run.ps1 退出码" -Rollback "…" -Approval "用户原话" -Target run.ps1
    pwsh tools\gate.ps1 release -Cmd "pwsh -NoProfile -File .\run.ps1"   # 脚本自己跑，退出码以实跑为准
    pwsh tools\gate.ps1 release -ExitCode 0        # 不跑命令的「手动声明」，闸块会标「手动声明」
    pwsh tools\gate.ps1 check      # AGENTS 块与 current.json 不一致 → exit 1（run.ps1 的 M4 调它）
    pwsh tools\gate.ps1 show
  错例闸（2026-12-18）：begin 带 -Target 会调 tools\tablegate.ps1，把这张表历史上最严重的
  3 条错例写进闸块；有高危错例而未 -Ack "已读" → 开不了闸（exit 3）。
#>
param(
    [Parameter(Mandatory = $true)][ValidateSet('begin', 'release', 'check', 'show')][string]$Action,
    [string]$Task = '',
    [string]$Change = '',
    [string]$Verify = '',
    [string]$Rollback = '',
    [string]$Approval = '',
    [string]$Target = '',
    [string]$Ack = '',
    # 验收实跑（2026-12-18）：-Cmd 由脚本自己执行，退出码以实跑为准。
    # -ExitCode 默认 -1 = 没给：既没 -Cmd 又没显式 -ExitCode → 拒绝收尾（不许默认 0 蒙过去）。
    [string]$Cmd = '',
    [int]$ExitCode = -1
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$statePath = Join-Path $repo 'work\gate\current.json'
$agentsPath = Join-Path $repo 'AGENTS.md'
$begin = '<!-- BEGIN gate (generated from work\gate\current.json; do not edit) -->'
$end = '<!-- END gate -->'
$utf8 = New-Object System.Text.UTF8Encoding($false)

function Write-Text([string]$p, [string]$t) {
    $d = Split-Path $p -Parent
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    [IO.File]::WriteAllText($p, $t, $utf8)
}

function Get-State {
    if (-not (Test-Path -LiteralPath $statePath)) { return $null }
    return (Get-Content -LiteralPath $statePath -Raw -Encoding UTF8 | ConvertFrom-Json)
}

function Format-Block($s) {
    $lines = @(
        $begin,
        "- 状态：$($s.status)（$($s.openedAt) 开闸）",
        "- 任务：$($s.task)",
        "- 变更面：$($s.change)",
        "- 验收：$($s.verify)",
        "- 回退：$($s.rollback)",
        "- 放行：「$($s.approval)」"
    )
    if ([string]$s.pitfallNote) {
        $lines += "- 错例闸：$($s.pitfallNote)"
        foreach ($p in @($s.pitfallTop)) { if ($p) { $lines += "  - $p" } }
    } else {
        $lines += '- 错例闸：（未指定 -Target，这张表的旧错没查）'
    }
    if ($s.status -eq 'open') { $lines += '- 收尾：（未收尾，改完必须先 release 再提交）' }
    else {
        $vm = if ([string]$s.verifyMode) { [string]$s.verifyMode } else { '（旧记录未标）' }
        $lines += "- 收尾：$($s.releasedAt)，验收 exit=$($s.verifyExit)（$vm）"
    }
    $lines += $end
    return ($lines -join "`r`n")
}

function Sync-Block($s) {
    $block = Format-Block $s
    $text = [IO.File]::ReadAllText($agentsPath, [Text.Encoding]::UTF8)
    $pattern = '(?s)' + [regex]::Escape($begin) + '.*?' + [regex]::Escape($end)
    if ($text -notmatch $pattern) { [Console]::Error.WriteLine("AGENTS.md 缺 gate 块标记，先补：$begin"); exit 2 }
    $updated = [regex]::Replace($text, $pattern, $block.Replace('$', '$$'))
    Write-Text $agentsPath $updated
}

switch ($Action) {
    'begin' {
        foreach ($p in @(
                @{ n = 'Task'; v = $Task }, @{ n = 'Change'; v = $Change }, @{ n = 'Verify'; v = $Verify },
                @{ n = 'Rollback'; v = $Rollback }, @{ n = 'Approval'; v = $Approval })) {
            if (-not $p.v.Trim()) { [Console]::Error.WriteLine("开闸缺字段：$($p.n)（方案闸要求 任务/变更面/验收/回退/放行原话 五项齐全）"); exit 2 }
        }
        # 错例闸（2026-12-18）：动这张表之前，先把这张表历史上最严重的错例写进闸块。
        $ptTarget = $Target.Trim()
        $pit = $null
        $pitNote = ''
        $pitTop = @()
        if ($ptTarget) {
            $tg = Join-Path $PSScriptRoot 'tablegate.ps1'
            if (-not (Test-Path -LiteralPath $tg)) { [Console]::Error.WriteLine('错例闸缺失：tools\tablegate.ps1 不在，先补再开闸'); exit 2 }
            $tgArgs = @('-NoProfile', '-File', $tg, '-Target', $ptTarget, '-Json')
            if ($Ack.Trim()) { $tgArgs += @('-Ack', $Ack.Trim()) }
            $raw = (@(& pwsh @tgArgs 2>&1) -join "`n").Trim()
            $code = $LASTEXITCODE
            if ($code -eq 1) { [Console]::Error.WriteLine("错例闸清单坏了（exit 1）：$raw"); exit 2 }
            if ($code -eq 3) {
                [Console]::Error.WriteLine("错例闸：$ptTarget 有高危错例未确认。先 pwsh tools\tablegate.ps1 -Target $ptTarget 看 TOP3，逐条核对再加 -Ack `"已读`" 开闸")
                exit 3
            }
            if ($code -eq 2) { Write-Output "错例闸：$ptTarget 没登记（不阻断，继续开闸）"; $pitNote = "$ptTarget（清单里没登记，未查）" }
            else {
                try { $pit = $raw | ConvertFrom-Json } catch { $pit = $null }
            }
        }
        if ($pit) {
            $pitNote = "$($pit.target)（登记 $($pit.total) 条，取 TOP$(@($pit.top).Count)，高危 $($pit.high)）"
            foreach ($p in @($pit.top)) {
                $err = [string]$p.error
                if ($err.Length -gt 36) { $err = $err.Substring(0, 36) + '…' }
                $pitTop += ("[{0}] {1} {2} → 判据：{3}" -f [string]$p.severity, [string]$p.id, $err, [string]$p.check)
            }
            Write-Output "错例闸：$pitNote 已写进闸块"
        }
        $s = [ordered]@{
            task = $Task; change = $Change; verify = $Verify; rollback = $Rollback; approval = $Approval;
            target = $ptTarget; pitfallNote = $pitNote; pitfallTop = $pitTop;
            status = 'open'; openedAt = (Get-Date -Format 'yyyy-MM-dd HH:mm'); releasedAt = ''; verifyExit = $null
        }
        Write-Text $statePath (($s | ConvertTo-Json -Depth 3) + "`n")
        # 放行原话留档（2026-12-13）：current.json 覆盖式，只留一份；history.jsonl 追加，给「意图盘点」当素材。
        try {
            $hist = Join-Path (Split-Path $PSScriptRoot -Parent) 'work\gate\history.jsonl'
            $line = [pscustomobject]@{ ts = (Get-Date -Format 'yyyy-MM-dd HH:mm'); task = $Task; approval = $Approval; change = $Change } | ConvertTo-Json -Compress
            [IO.File]::AppendAllText($hist, ($line + "`n"), (New-Object System.Text.UTF8Encoding($false)))
        } catch { [Console]::Error.WriteLine("审批留档失败（不影响开闸）：$($_.Exception.Message)") }
        Sync-Block ([pscustomobject]$s)
        Write-Output "已开闸：$Task（变更面 $Change）"
        exit 0
    }
    'release' {
        $s = Get-State
        if (-not $s) { [Console]::Error.WriteLine('没有闸记录，先 begin'); exit 2 }
        if ($s.status -ne 'open') { [Console]::Error.WriteLine("当前闸不是 open（是 $($s.status)），不重复收尾"); exit 2 }
        # 验收实跑（2026-12-18）：放行闸要的是「验收命令真的退出 0」，不是人填一个 0。
        # -Cmd 给了就自己跑，取实跑码；实跑非 0 直接拒收；与我填的 -ExitCode 不符也拒。
        # 不给 -Cmd 只给 -ExitCode = 手动声明，照旧能收，但闸块与 current.json 会标「手动声明」，留痕可查。
        $realExit = $null
        $verifyMode = ''
        $verifyCmd = ''
        if ($Cmd.Trim()) {
            $verifyCmd = $Cmd.Trim()
            $full = $verifyCmd + '; exit $LASTEXITCODE'
            $out = @(& pwsh -NoProfile -Command $full 2>&1)
            $realExit = $LASTEXITCODE
            if ($null -eq $realExit) { $realExit = 1 }
            $tail = (@($out) | Where-Object { $_ } | Select-Object -Last 3) -join ' / '
            Write-Output ("验收实跑：{0} → exit={1}{2}" -f $verifyCmd, $realExit, $(if ($tail) { "（末行：$tail）" } else { '' }))
            if ($ExitCode -ge 0 -and $ExitCode -ne $realExit) {
                [Console]::Error.WriteLine("拒绝收尾：你给的 -ExitCode=$ExitCode，实跑是 $realExit。退出码以实跑为准，先核对验收命令")
                exit 2
            }
            if ($realExit -ne 0) {
                [Console]::Error.WriteLine("拒绝收尾：验收命令实跑 exit=$realExit（放行闸要求 0）。先修到绿再来收闸")
                exit 3
            }
            $verifyMode = '实跑'
        } elseif ($ExitCode -ge 0) {
            $realExit = $ExitCode
            $verifyMode = '手动声明'
            Write-Output "验收未实跑：按手动声明记 exit=$ExitCode（闸块与 current.json 会标「手动声明」）"
        } else {
            [Console]::Error.WriteLine('拒绝收尾：要么 -Cmd "验收命令" 让脚本自己跑，要么显式 -ExitCode N 声明手动码（不默认 0）')
            exit 2
        }
        $s.status = 'released'
        $s.releasedAt = (Get-Date -Format 'yyyy-MM-dd HH:mm')
        $s.verifyExit = $realExit
        $s | Add-Member -NotePropertyName verifyMode -NotePropertyValue $verifyMode -Force
        $s | Add-Member -NotePropertyName verifyCmd -NotePropertyValue $verifyCmd -Force
        Write-Text $statePath (($s | ConvertTo-Json -Depth 3) + "`n")
        Sync-Block $s
        Write-Output "已收尾：$($s.task)（验收 exit=$realExit，$verifyMode）"
        # 快线：收闸即一条真实事件（GAM EPG 采集点之一，2026-12-13 接）。失败不影响收闸。
        try {
            $fl = Join-Path (Split-Path $PSScriptRoot -Parent) 'tools\fast-log.ps1'
            if (Test-Path $fl) {
                $msg = "闸收尾：$($s.task)（验收 exit=$realExit，$verifyMode；变更面 $(([string]$s.change -split ';')[0])）"
                $words = if ($s.approval) { [string]$s.approval } else { '' }
                & $fl -Add $msg -Note $msg -UserWords $words -Topic 闸门 -Keywords '收尾','退出码' -Source '系统·闸收尾' *> $null
            }
        } catch { [Console]::Error.WriteLine("快线登记失败（不影响收闸）：$($_.Exception.Message)") }
        # 蒸馏前置：搬完快线事件就地压成卡；失败只告警（lint 不过会自己回滚、不推进游标）
        try {
            $co = Join-Path (Split-Path $PSScriptRoot -Parent) 'tools\consolidate.ps1'
            if (Test-Path $co) { & $co -Apply *> $null }
        } catch { [Console]::Error.WriteLine("快线巩固失败（不影响收闸）：$($_.Exception.Message)") }
        # 蒸馏日结算：按 20 小时时间闸跑一次，写回卡面使用证据（直接生效）
        try {
            $sl = Join-Path (Split-Path $PSScriptRoot -Parent) 'tools\slow.ps1'
            $stPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'memory\slow\_state.json'
            if (Test-Path $sl) {
                $due = $true
                if (Test-Path $stPath) {
                    try {
                        $ld = [string](Get-Content -LiteralPath $stPath -Raw -Encoding UTF8 | ConvertFrom-Json).lastDaily
                        if ($ld) { $due = (((Get-Date) - [datetime]::Parse($ld)).TotalHours -ge 20) }
                    } catch { $due = $true }
                }
                if ($due) { & $sl -Action daily -Apply *> $null }
            }
        } catch { [Console]::Error.WriteLine("蒸馏日结算失败（不影响收闸）：$($_.Exception.Message)") }
        # 蒸馏周治理：收闸只跑 -DryRun 出提案——收闸动作不该顺手改核（会引发哈希级联）；要生效另跑 tools\slow.ps1 weekly
        try {
            $slw = Join-Path (Split-Path $PSScriptRoot -Parent) 'tools\slow.ps1'
            if (Test-Path $slw) { & $slw -Action weekly -DryRun *> $null }
        } catch { [Console]::Error.WriteLine("蒸馏周治理提案失败（不影响收闸）：$($_.Exception.Message)") }
        # 收闸自愈（2026-12-16）：收尾刚改写 AGENTS 的 gate 块，它是 mustMatch 件；
        # 不重登记哈希 + 不提交，run.ps1 的 M5 会在每次收闸后假红一次（闸已 released 而 AGENTS 仍 dirty），
        # 而重新 begin 修它又会再改一次 AGENTS，形成「收闸→红→开闸→红」的循环。
        # 这里只收口三件（AGENTS / 哈希清单 / 闸记录），不碰其他 dirty 文件；失败只告警，不影响收闸结论。
        try {
            $runPs1 = Join-Path $repo 'run.ps1'
            if (Test-Path -LiteralPath $runPs1) {
                & pwsh -NoProfile -File $runPs1 -UpdateHash -NoSnapshot *> $null
                if ($LASTEXITCODE -ne 0) { [Console]::Error.WriteLine("收闸自愈：哈希重登记未通过（exit=$LASTEXITCODE），收闸后需手动跑 run.ps1 -UpdateHash") }
            }
            $gitBin = 'C:\Program Files\Git\bin\git.exe'
            if ((Test-Path -LiteralPath (Join-Path $repo '.git')) -and (Test-Path -LiteralPath $gitBin)) {
                & $gitBin -C $repo add -- AGENTS.md control/hash-manifest.json work/gate/current.json *> $null
                $cout = @(& $gitBin -C $repo -c user.name=Claw -c user.email=claw@local commit -m "chore: 收闸记录（$($s.task)）" 2>&1)
                if ($LASTEXITCODE -eq 0) { Write-Output '  → 已自动提交收闸三件（AGENTS / 哈希清单 / 闸记录）' }
                else { [Console]::Error.WriteLine("收闸自愈：自动提交未成功（$($cout | Select-Object -Last 1)）；提交后 M5 才会转绿") }
            }
        } catch { [Console]::Error.WriteLine("收闸自愈失败（不影响收闸）：$($_.Exception.Message)") }
        exit 0
    }
    'check' {
        $s = Get-State
        if (-not $s) { Write-Output '没有闸记录（work\gate\current.json 不存在），跳过'; exit 0 }
        $expected = Format-Block $s
        $text = [IO.File]::ReadAllText($agentsPath, [Text.Encoding]::UTF8)
        $pattern = '(?s)' + [regex]::Escape($begin) + '.*?' + [regex]::Escape($end)
        if ($text -notmatch $pattern) { Write-Output "AGENTS.md 缺 gate 块：跑 tools\gate.ps1 begin/release 重新生成"; exit 1 }
        $actual = [regex]::Match($text, $pattern).Value
        if (($actual -replace "`r`n", "`n") -ne ($expected -replace "`r`n", "`n")) { Write-Output "AGENTS 里的闸块与 current.json 不一致（跑 tools\gate.ps1 begin/release 重新生成）"; exit 1 }
        Write-Output "闸块与真源一致（$($s.status)）"
        exit 0
    }
    'show' {
        $s = Get-State
        if (-not $s) { Write-Output '没有闸记录'; exit 0 }
        Format-Block $s
        exit 0
    }
}