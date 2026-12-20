# dispatch.ps1 —— 不依赖 Claude Code 的派单器（我当执行体）
# 用法：
#   .\dispatch.ps1 new "任务描述"                 建一次运行，判车道，生成第一步 prompt 包
#   .\dispatch.ps1 show   [id|latest]             看现在该谁干、该写哪个文件
#   .\dispatch.ps1 submit [id|latest] <回执.json>  交回执，校验契约，推进下一步
#   .\dispatch.ps1 status                         列出全部运行
#
# 设计要点：
#   - 车道表从 control\routing.md 现读，不在脚本里另写一份（S1 路由只住一处）
#   - 派单必经记忆检索（2026-12-11）：先跑 memory\search-memory.ps1 -Digest，命中结论
#     直接写进提示词包。检索不可用就 Fail 4——不查就发不出单，堵住「忘了查」
#   - 每次只把上游"结论 + 证据路径"交给下游，不传完整历史
#   - 回执必须是统一 JSON；reviewer 判 fail 回 builder，round>3 升级给人
#   - 每次派单/交接写 logs\routing.jsonl 与 logs\handoff.jsonl
#
# 注意（2026-12-10 19:26 踩过）：命令名校验必须放在脚本体里，不能用 param 上的
#   [ValidateSet] / [Parameter(Mandatory)]——那两条在**参数绑定阶段**就抛错，退出码由
#   PowerShell 决定（实测 1 或 2，随宿主与 -NonInteractive 变化），本脚本的 Fail 根本没机会执行；
#   无参数时 Mandatory 还会转成交互式提问，把自动化和计划任务卡死。
param(
    [Parameter(Position = 0)][string]$Command = '',
    [Parameter(Position = 1)][string]$Arg1,
    [Parameter(Position = 2)][string]$Arg2
)

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$work = Join-Path $root 'work'
$logs = Join-Path $root 'logs'
foreach ($d in @($work, $logs)) { if (-not (Test-Path $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null } }

# ---------- 退出码（给调用方判成败用） ----------
# 0 成功 / 1 用法错 / 2 输入不合格（找不到运行、回执缺字段、status 非法）
# 3 任务没走完（waiting_human 或 escalated，需人接手）/ 4 环境缺件（routing.md 缺失等）
$code = 0
function Fail([int]$c, [string]$msg) {
    [Console]::Error.WriteLine($msg)
    exit $c
}

function Write-Json($path, $obj) { $obj | ConvertTo-Json -Depth 12 | Set-Content -Path $path -Encoding UTF8 }
function Read-Json($path) { Get-Content $path -Raw -Encoding UTF8 | ConvertFrom-Json }
function Add-Log($name, $obj) { Add-Content -Path (Join-Path $logs $name) -Encoding UTF8 -Value ($obj | ConvertTo-Json -Compress -Depth 8) }
function Resolve-Run([string]$key) {
    if (-not $key -or $key -eq 'latest') {
        # 只认运行目录（new 建的是 t-<时间戳>-<slug>）；work 下还有 gate/slow-proposals 等非运行目录
        $last = Get-ChildItem $work -Directory -Filter 't-*' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if (-not $last) { Fail 2 '还没有任何运行，先 dispatch.ps1 new "任务"' }
        return $last.FullName
    }
    $dir = Join-Path $work $key
    if (-not (Test-Path $dir)) { Fail 2 "找不到运行：$key" }
    return $dir
}

# ---------- 读车道表（唯一来源：control\routing.md） ----------
function Get-Lanes {
    $f = Join-Path $root 'control\routing.md'
    if (-not (Test-Path $f)) { Fail 4 '缺少 control\routing.md（环境缺件）' }
    $rows = @()
    foreach ($line in Get-Content $f -Encoding UTF8) {
        if ($line -match '^\|\s*(\d+)\s*\|\s*([^|]+?)\s*\|\s*(planner|researcher|builder|reviewer|router)\s*\|') {
            $rows += [pscustomobject]@{
                row      = [int]$Matches[1]
                features = ($Matches[2] -split '[、/]' | ForEach-Object { ($_ -replace '[「」“”"]', '').Trim() } | Where-Object { $_ })
                lane     = $Matches[3]
            }
        }
    }
    if ($rows.Count -eq 0) { Fail 4 'routing.md 没解析出车道行（表格式变了吗？）' }
    return $rows
}

function Get-Lane([string]$text) {
    $lanes = Get-Lanes
    foreach ($l in ($lanes | Sort-Object row)) {
        foreach ($f in $l.features) {
            # 特征列写作"命中特征"，去掉解释性括注再匹配
            $kw = ($f -replace '（.*?）', '').Trim()
            if ($kw -and $text -like "*$kw*") {
                return [pscustomobject]@{ lane = $l.lane; row = $l.row; fallback = $false; reason = "命中第 $($l.row) 行关键词「$kw」" }
            }
        }
    }
    return [pscustomobject]@{ lane = 'planner'; row = 0; fallback = $true; reason = '无车道命中，按兜底交 planner 拆解' }
}

# ---------- 记忆检索（2026-12-11）：派单的必经前置 ----------
# 为什么放在这里：核瘦身成指针后（0.4 KB / 2 条），结论都在卷里，
# 靠「记得去查」等于没查。所以把它挂到唯一必经路径上：查不到就没有提示词包。
function Get-MemoryDigest([string]$text) {
    $script = Join-Path $root 'memory\search-memory.ps1'
    if (-not (Test-Path -LiteralPath $script)) {
        Fail 4 '缺 memory\search-memory.ps1 —— 记忆检索没接线，不查不许派单'
    }
    $out = @(& pwsh -NoProfile -File $script -Query $text -Max 3 -Digest 2>&1)
    if ($LASTEXITCODE -ne 0) {
        Fail 4 "记忆检索不可用（exit $LASTEXITCODE）：$(($out -join ' ').Trim())"
    }
    $block = ($out -join "`n").Trim()
    if (-not $block) { Fail 4 '记忆检索没返回任何内容（脚本被改坏了吗？）' }
    return $block
}

function New-Prompt($runDir, $state, $role, $note) {
    $step = ($state.steps.Count + 1)
    $agent = Get-Content (Join-Path $root "agents\$role.md") -Raw -Encoding UTF8
    $agent = ($agent -split "(?m)^---\s*$" | Select-Object -Skip 2) -join ''
    $prevText = if ($state.last_output) { $state.last_output } else { '（无，这是第一步）' }
    # 记忆提示：new 时已检索并存进 state；老运行没有这个字段就现查一次（仍走强制通道）
    $memHint = if ($state.mem_hint) { $state.mem_hint } else { Get-MemoryDigest $state.task }
    # 工作牌（2026-12-13）：按本轮任务挑「用户原话 + 同类错」，写进 work\cards 并嵌进提示词；缺工具不阻断派单
    $workCard = ''
    $wcScript = Join-Path $root 'tools\workcard.ps1'
    if (Test-Path -LiteralPath $wcScript) {
        try { $workCard = (@(& pwsh -NoProfile -File $wcScript $state.task -Role $role -AsText 2>&1) -join "`n").Trim() } catch { $workCard = '' }
    }
    $id = $state.id
    $file = '{0:D2}-{1}.result.json' -f $step, $role
    # 代码围栏用变量拼：可插值 here-string 里反引号是转义符，
    # 直接写 ```json 会被吃掉反引号（渲染出来是裸的 json，围栏破掉）。
    # [char]96 = 一个反引号，`` 是 PowerShell here-string 里的字面反引号。
    $fence = ([string][char]96) * 3
    $prompt = @"
# 派单 #$step · 角色：$role

## 任务
$($state.task)

## 工作牌（2026-12-13 起派单强制带：用户原话 + 同类错，选过的都留了依据）
$workCard

- 这页是按「本轮任务」挑的，不是全量；没挑中的去 reason 在文件末尾，想追问去 `work\cards\` 找同名文件
- 第一档是你的原话，命中必须照做，不许拿旧结论盖过去

## 记忆提示（自动检索，2026-12-11 起派单强制带）
$memHint

- 上面是机器检索出来的相关结论，不用你再去翻记忆；要原文用 `memory\search-memory.ps1 -Query "关键词" -Raw`，只回命中那一张卡，别整目录读
- 无命中也要在回执 output 里写一句「查过记忆、无命中」，别把「没查」写成「没有先例」

## 你的角色说明
$($agent.Trim())

## 上游交接（只有结论与证据路径，没有完整历史）
$prevText

## 交付
把回执写成 JSON（路径里的反斜杠在 Windows 上照抄即可）：$runDir/$file
$fence`json
{"status":"ok","output":"闸 方案✔ 接手✔ 动工✔ 放行✔","evidence_paths":[],"need_from":"","next":"","done":false,"memory":"e56","gates":{"plan":true,"entry":true,"work":true,"release":true}}
$fence
- status 只能是 ok / need_input / blocked / fail
- reviewer 额外带 "verdict":"pass|fail" 与 "score":0-100
- memory 必填（2026-12-12）：真写了记忆就给卡片 id `eN`（如 "e56"；旧卷号写法 "05#e56" 仍然认，submit 会去 memory\cards 核这张卡真实存在，编造的会被打回）；判定这次不必写就写 "无需：理由"（理由 ≥6 字），但那只能配 release=false——**release=true 或 done=true 只认真锚点**
- gates 四布尔必填：plan（方案闸，人放行过方案才 true）/ entry（接手闸）/ work（动工闸）/ release（放行闸）
- plan 是所有人的前置：方案没放行，任何角色都不许交 status=ok
- status=ok 时本角色该开的闸必须 true：planner/researcher/router 要 plan+entry，builder 要 plan+entry+work，reviewer 判 pass 要四个全 true
- 闸没开就交 ok，submit 会以退出码 2 打回（见 AGENTS.md「先闸后做」）
- 写完执行：.\dispatch.ps1 submit $id $file

$note
"@
    $pFile = Join-Path $runDir ('{0:D2}-{1}.prompt.md' -f $step, $role)
    Set-Content -Path $pFile -Value $prompt -Encoding UTF8

    $state.current = [ordered]@{ step = $step; role = $role; prompt = (Split-Path $pFile -Leaf); result = $file }
    $state.steps += [ordered]@{ step = $step; role = $role; at = (Get-Date -Format o); status = 'dispatched' }
    Write-Json (Join-Path $runDir 'state.json') $state
    $isFirst = ($step -eq 1)
    # 两个账分开写（2026-12-10 23:2x）：
    #   routing.jsonl  —— 只记路由判定（每个运行一条，带 matched_row / fallback_used）；
    #   dispatch.jsonl —— 只记派单事件（每步一条，带 step / lane / reason）。
    # 为什么拆：原来两类混在 routing.jsonl 里，「路由判了几次」和「派了几次单」分不开，
    # 统计真判定条数时每次派单都把账加长，判别力自检的数字永远在动。
    if ($isFirst) {
        Add-Log 'routing.jsonl' ([ordered]@{
                ts = (Get-Date -Format o); task_id = $id
                kind = 'route'; step = 1; lane = $role
                matched_row   = $state.matched_row
                fallback_used = $state.fallback_used
                reason        = $state.route_reason
            })
    } else {
        Add-Log 'dispatch.jsonl' ([ordered]@{
                ts = (Get-Date -Format o); task_id = $id
                kind = 'dispatch'; step = $step; lane = $role
                reason = "按回执转派：$note"
            })
    }
    Write-Output "→ 已派单：第 $step 步 / $role"
    Write-Output "  提包：$pFile"
    Write-Output "  回执：$file"
}

function Get-Slug([string]$t) {
    $s = ($t -replace '[\\/:*?"<>|\s]+', '-')
    if ($s.Length -gt 24) { $s = $s.Substring(0, 24) }
    return $s.Trim('-')
}

switch ($Command) {

    '' {
        [Console]::Error.WriteLine('用法：dispatch.ps1 <new|show|submit|status|help> [参数]')
        [Console]::Error.WriteLine('  new "任务描述" / show [id|latest] / submit [id|latest] <回执.json> / status / help')
        exit 1
    }

    'help' {
        Get-Content $PSCommandPath -TotalCount 12 | ForEach-Object { $_ -replace '^#\s?', '' }
    }

    'new' {
        if (-not $Arg1) { Fail 1 '用法：dispatch.ps1 new "任务描述"' }
        # 先查记忆再判车道：查不出来就直接退出（连运行目录都不建），
        # 这样「忘了查记忆」在脚本层就发不出单，而不是靠人自觉
        $memHint = Get-MemoryDigest $Arg1
        $route = Get-Lane $Arg1
        $id = 't-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + (Get-Slug $Arg1)
        $runDir = Join-Path $work $id
        New-Item -ItemType Directory -Path $runDir -Force | Out-Null

        $state = [ordered]@{
            id           = $id
            task         = $Arg1
            mem_hint     = $memHint
            created      = (Get-Date -Format o)
            status       = 'running'
            lane         = $route.lane
            matched_row  = $route.row
            fallback_used = $route.fallback
            route_reason = $route.reason
            round        = 0
            steps        = @()
            last_output  = ''
            current      = $null
        }
        Set-Content (Join-Path $runDir 'task.md') -Encoding UTF8 -Value ("# $id`n`n$($Arg1)`n`n- 车道：$($route.lane)`n- 依据：$($route.reason)`n- 建：$($state.created)`n`n## 记忆提示（自动检索）`n`n$memHint")
        Write-Json (Join-Path $runDir 'state.json') $state
        Write-Output "已建运行：$id"
        Write-Output "车道判定：$($route.lane)（$($route.reason)）"
        Write-Output "记忆检索：$(($memHint -split "`n")[0])"
        $state = Read-Json (Join-Path $runDir 'state.json')
        New-Prompt $runDir $state $route.lane ''
    }

    'show' {
        $runDir = Resolve-Run $Arg1
        $s = Read-Json (Join-Path $runDir 'state.json')
        "运行：$($s.id)"
        "任务：$($s.task)"
        "状态：$($s.status)  车道：$($s.lane)（第 $($s.matched_row) 行，fallback=$($s.fallback_used)）"
        "重建轮次：$($s.round)"
        if ($s.current) {
            "当前该谁：第 $($s.current.step) 步 / $($s.current.role)"
            "提包：$(Join-Path $runDir $s.current.prompt)"
            "回执：$($s.current.result)"
        } else { '当前无人持有任务（已完成或等待人工）' }
        '--- 历史'
        $s.steps | ForEach-Object { "  #$($_.step) $($_.role)  $($_.status)  $($_.at)" }
    }

    'status' {
        # 同上：只列运行目录，别把 gate/slow-proposals 等当运行
        $runs = Get-ChildItem $work -Directory -Filter 't-*' -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending
        if (-not $runs) { '还没有任何运行'; break }
        $runs | ForEach-Object {
            $s = Read-Json (Join-Path $_.FullName 'state.json')
            '{0,-46} {1,-10} {2,-10} round={3}  {4}' -f $s.id, $s.status, $s.lane, $s.round, $s.task
        }
    }

    'submit' {
        if (-not $Arg1 -or -not $Arg2) { Fail 1 '用法：dispatch.ps1 submit [id|latest] <回执.json>' }
        $runDir = Resolve-Run $Arg1
        $s = Read-Json (Join-Path $runDir 'state.json')
        if (-not $s.current) { Fail 2 '当前没有待交的任务（已完成或等待人工）' }

        $rPath = if (Test-Path $Arg2) { $Arg2 } else { Join-Path $runDir $Arg2 }
        if (-not (Test-Path $rPath)) { Fail 2 "找不到回执：$rPath" }
        $r = Read-Json $rPath

        # 契约校验
        $need = @('status', 'output', 'evidence_paths', 'need_from', 'next', 'done')
        $miss = $need | Where-Object { -not ($r.PSObject.Properties.Name -contains $_) }
        if ($miss) { Fail 2 "回执缺字段：$($miss -join ', ')（见 control\routing.md 第五节）" }
        if ($r.status -notin @('ok', 'need_input', 'blocked', 'fail')) { Fail 2 "status 非法：$($r.status)" }
        # reviewer 必须自报 verdict/score：提示词里写了但没人校验，缺了会被当成通过（S18，2026-12-10 21:46 实踩）
        if ($s.current.role -eq 'reviewer' -and $r.status -eq 'ok') {
            if ($r.verdict -notin @('pass', 'fail')) { Fail 2 "reviewer 回执缺 verdict（pass|fail）——缺了不许当通过（S18）" }
            if ($null -eq $r.score) { Fail 2 'reviewer 回执缺 score（0-100）' }
            if ([int]$r.score -lt 0 -or [int]$r.score -gt 100) { Fail 2 "reviewer 回执 score 越界：$($r.score)" }
        }

        # 闸校验（2026-12-11）：先闸后做落到脚本层，闸没开不许继续
        # 2026-12-11 补 plan：方案闸原本只在回执首行留痕，脚本不卡 = 等于没闸
        $g = $r.gates
        $gk = @('plan', 'entry', 'work', 'release')
        if ($null -eq $g) { Fail 2 '回执缺 gates（plan/entry/work/release 四个布尔）——见 AGENTS.md「先闸后做」' }
        $gm = $gk | Where-Object { -not ($g.PSObject.Properties.Name -contains $_) }
        if ($gm) { Fail 2 "gates 缺键：$($gm -join ', ')" }
        foreach ($k in $gk) { if ($g.$k -isnot [bool]) { Fail 2 "gates.$k 必须是布尔（收到 $($g.$k)）" } }
        if ($r.status -eq 'ok') {
            $needGates = switch ($s.current.role) {
                'builder'  { @('plan', 'entry', 'work') }
                'reviewer' { if ($r.verdict -eq 'pass') { @('plan', 'entry', 'work', 'release') } else { @('plan', 'entry') } }
                default    { @('plan', 'entry') }
            }
            foreach ($k in $needGates) {
                if ($g.$k -ne $true) { Fail 2 "闸没开：$k（角色 $($s.current.role) 交 status=ok）——闸不开不动手，见 AGENTS.md" }
            }
        }
        # 记忆回写闸（2026-12-12）：回执必须交代记忆，没写不许开 release
        # 三种合法写法：'eN'（卡片 id）/ 'NN#eN'（旧卷号写法，2026-12-12 起只是 alias）/ '无需：理由'（理由 ≥6 字）
        # 为什么要这条：记忆的写入口原先只靠自觉——走派单的会写，绕开派单直接跑脚本的一条不写，
        # 2026-12-12 当天就是这样：改名查仓、补推远端、设环境变量，全都没落记忆。
        # 2026-12-12 记忆改「一卡一条」：存在性检查从「卷里有没有 ### eN」改成「卡片目录里有没有这张卡」。
        if (-not ($r.PSObject.Properties.Name -contains 'memory')) { Fail 2 '回执缺 memory 字段（写 "eN" 或 "无需：理由"）——见 AGENTS.md「回执契约」' }
        $mem = if ($null -eq $r.memory) { '' } else { ([string]$r.memory).Trim() }
        if (-not $mem) { Fail 2 'memory 不能为空：写了给卡片 id（如 e56）；判定不必写就写「无需：理由」' }
        $mA = [regex]::Match($mem, '^(?:(\d{2})#)?(e\d+)$')
        $isAnchor = $mA.Success
        $isSkip = [regex]::IsMatch($mem, '^无需[:：](.{6,})$')
        if (-not $isAnchor -and -not $isSkip) { Fail 2 "memory 只认两种写法：'eN'（或旧写法 'NN#eN'）或 '无需：理由（≥6 字）'（收到 $mem）" }
        if ($isAnchor) {
            $entryId = $mA.Groups[2].Value
            $cardsRoot = Join-Path $root 'memory\cards'
            $cardFile = if (Test-Path -LiteralPath $cardsRoot) {
                Get-ChildItem -LiteralPath $cardsRoot -Recurse -File -Filter '*.md' -ErrorAction SilentlyContinue |
                    Where-Object { (Select-String -LiteralPath $_.FullName -Pattern "^card_id: $entryId$" -Quiet) } |
                    Select-Object -First 1
            }
            if (-not $cardFile) { Fail 2 "memory 锚点不存在：$mem（memory\cards 里没有 card_id 为 $entryId 的卡）" }
        }
        if (($r.done -eq $true -or $g.release -eq $true) -and -not $isAnchor) {
            Fail 2 "release/done 只认真锚点：先回写记忆再放行（收到 $mem）"
        }
        if ($r.done -eq $true -and $g.release -ne $true) { Fail 2 'done=true 但放行闸没开（release 必须 true）' }

        $role = $s.current.role
        $step = $s.current.step
        Add-Log 'handoff.jsonl' ([ordered]@{ ts = (Get-Date -Format o); task_id = $s.id; step = $step; from = $role; status = $r.status; need_from = $r.need_from; done = $r.done; gates = "$($g.plan)/$($g.entry)/$($g.work)/$($g.release)"; memory = $mem })

        # 记录本步结果
        $s.steps[-1].status = $r.status
        $s.last_output = "【$role 结论】$($r.output)`n【证据】$((@($r.evidence_paths)) -join ' , ')"

        # 快线：每交一次回执记一条真实事件（GAM EPG 采集点之一，2026-12-13 接）。失败不阻断派单。
        try {
            $fl = Join-Path $root 'tools\fast-log.ps1'
            if (Test-Path $fl) {
                $brief = ([string]$r.output -replace '\s+', ' ')
                if ($brief.Length -gt 60) { $brief = $brief.Substring(0, 60) + '…' }
                & $fl -Add "派单 $($s.id) $role 交付 $($r.status)：$brief" -Topic 派单 -Keywords '回执',"$role" -Source '系统·派单提交' *> $null
            }
        } catch { }
        # 慢线固化：交一次回执就地压一次（事件不够一段时 consolidate 自己不动游标）
        try {
            $co = Join-Path $root 'tools\consolidate.ps1'
            if (Test-Path $co) { & $co -Apply *> $null }
        } catch { }

        # 判定下一步
        $nextRole = $null; $finalStatus = 'running'; $note = ''
        switch ($r.status) {
            { $_ -in @('need_input', 'blocked') } {
                $finalStatus = 'waiting_human'
                $note = "需要人介入：$($r.need_from)"
            }
            'fail' {
                if ($role -eq 'builder' -and $s.round -lt 3) {
                    $s.round++; $nextRole = 'builder'; $note = "builder 失败，重建第 $($s.round) 轮"
                } else {
                    $finalStatus = 'escalated'; $note = '连续失败或非 builder 失败，升级给人'
                }
            }
            'ok' {
                switch ($role) {
                    'planner' { $nextRole = if ($r.next -eq 'researcher') { 'researcher' } else { 'builder' } }
                    'researcher' { $nextRole = 'builder' }
                    'builder' { $nextRole = 'reviewer' }
                    'reviewer' {
                        if ($r.verdict -eq 'fail') {
                            if ($s.round -lt 3) { $s.round++; $nextRole = 'builder'; $note = "reviewer 打回（分数 $($r.score)），第 $($s.round) 轮回 builder" }
                            else { $finalStatus = 'escalated'; $note = '打回 3 轮仍未过，升级给人' }
                        } else {
                            $nextRole = 'done'
                        }
                    }
                    'router' { $nextRole = 'planner' }
                }
            }
        }

        $s.current = $null
        if ($nextRole -eq 'done') {
            $s.status = 'done'
            Set-Content (Join-Path $runDir 'result.md') -Encoding UTF8 -Value ("# 完成`n`n$($s.task)`n`n## 最终结论`n$($r.output)`n`n## 证据`n$((@($r.evidence_paths)) -join "`n")`n`n## 轮次`n重建 $($s.round) 次")
            Write-Json (Join-Path $runDir 'state.json') $s
            Write-Output "✔ 收口：$($s.id)（重建 $($s.round) 轮）"
            Write-Output "  结果：$(Join-Path $runDir 'result.md')"
            break
        }
        if ($finalStatus -ne 'running') {
            $s.status = $finalStatus
            Write-Json (Join-Path $runDir 'state.json') $s
            Write-Output "■ 停在这里：$finalStatus —— $note"
            $code = 3
            break
        }
        Write-Json (Join-Path $runDir 'state.json') $s
        $s = Read-Json (Join-Path $runDir 'state.json')
        New-Prompt $runDir $s $nextRole $note
    }

    default {
        Fail 1 "未知命令：$Command（可用：new / show / submit / status / help）"
    }
}

exit $code
