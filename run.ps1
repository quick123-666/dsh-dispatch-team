# run.ps1 —— 一键入口：体检 + 记忆检索 + 打印今日目标
# 用法：pwsh -NoProfile -File .\run.ps1 [-Quiet] [-Task "这次要做什么"]
#       pwsh -NoProfile -File .\run.ps1 -UpdateHash   # mustMatch 改完，重登记 control\hash-manifest.json
#       pwsh -NoProfile -File .\run.ps1 -Recall   # 记忆召回回归：跑 memory\questions.md 全表(30 条)
# 2026-12-12 起每次跑都留痕：往 logs\sessions.jsonl 落一行（含 conv_id / host），同一会话 2 分钟内重复只记一行
# 2026-12-11 起体检多一项：记忆检索必须可用，且给了 -Task 就当场把命中结论打出来
#   （核瘦身成指针后，结论都在卡里；不在这里拦一道，「忘了查」就没人兜）
param(
    [switch]$Quiet,
    [switch]$UpdateHash,
    [string]$Task = '',
    [switch]$Recall,
    # 动工闸跳过开关（G1）：确实不需要快照时显式加，输出里会留痕
    [switch]$NoSnapshot,
    # 留痕去重窗口（秒）：同一 conv_id 内重复跑只记一行，防 sync 连跑四副本刷屏；0 = 每跑必记
    [int]$TraceIntervalSeconds = 120,
    # 兜住多余/未知参数：参数绑定阶段不能用来判断合法性（S12），先收下再自己判
    [Parameter(ValueFromRemainingArguments = $true)]$Rest
)
if ($Rest) {
    [Console]::Error.WriteLine("未知参数：$($Rest -join ' ')（本脚本只认 -Quiet / -UpdateHash / -Task / -Recall）")
    exit 1
}

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $root

# ---------- 至少留痕：每跑一次落一行 ----------
# 为什么在这里：豆包桌面的工具 shell 是 pwsh -NoProfile 一次性进程，profile 的 Exiting 钩子永不触发，
# 宿主也没有可注册的会话结束事件。能机械保证的只有「跑过 run.ps1 就留一行」。
function Write-RunTrace {
    param([string]$Note = 'run.ps1')
    try {
        $logDir = Join-Path $root 'logs'
        if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
        $log = Join-Path $logDir 'sessions.jsonl'
        $conv = [string]$env:MCP_VM_CONVERSATION_ID
        if ($TraceIntervalSeconds -gt 0 -and (Test-Path $log)) {
            $last = Get-Content $log -Tail 1 -ErrorAction SilentlyContinue
            if ($last) {
                try {
                    $o = $last | ConvertFrom-Json
                    $sameConv = ([string]$o.conv_id) -eq $conv
                    $gap = ((Get-Date) - [datetime]$o.ts).TotalSeconds
                    if ($sameConv -and $gap -lt $TraceIntervalSeconds) { return }
                } catch { }
            }
        }
        $memFile = Join-Path $root 'memory\home.md'
        $memAge = -1
        if (Test-Path $memFile) { $memAge = [int]((Get-Date) - (Get-Item $memFile).LastWriteTime).TotalMinutes }
        $newest = ''
        $arch = Join-Path $root 'memory\cards'
        if (Test-Path $arch) {
            $f = Get-ChildItem $arch -Recurse -File -Filter *.md | Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if ($f) { $newest = $f.LastWriteTime.ToString('yyyy-MM-dd HH:mm') }
        }
        $rec = [ordered]@{
            ts           = (Get-Date -Format o);
            trigger      = 'run.ps1';
            conv_id      = $conv;
            host         = 'doubao-desktop';
            memory_age_m = $memAge;
            vol_newest   = $newest;
            note         = $Note
        }
        Add-Content -LiteralPath $log -Value ($rec | ConvertTo-Json -Compress) -Encoding UTF8
    } catch { }
}
Write-RunTrace -Note 'run.ps1'
$required = @(
    'dispatch.ps1',
    'control\routing.md',
    'control\roster.md',
    'control\how-we-work.md',
    'control\memory-model.md',
    'agents\planner.md',
    'agents\researcher.md',
    'agents\builder.md',
    'agents\reviewer.md',
    'agents\router.md',
    'control\write-scope.json',
    'RULES.md',
    'skills\research.md',
    'skills\writing.md',
    'skills\design.md',
    'playbooks\content.md',
    'playbooks\product.md',
    'playbooks\growth.md',
    'control\guard\hooks.json',
    'control\guard\session-start.ps1',
    'control\guard\pre-tool-use.ps1',
    'control\guard\post-tool-use.ps1',
    'control\guard\stop.ps1',
    'memory\home.md',
    'memory\README.md',
    'memory\lint-memory.ps1',
    'memory\search-memory.ps1',
    'memory\_index.md',
    'AGENTS.md',
    'tools\build-agents-core.ps1',
    'tools\gate.ps1',
    'tools\hats.ps1',
    'control\copies.json'
)

$missing = $required | Where-Object { -not (Test-Path (Join-Path $root $_)) }
if ($missing) {
    Write-Output "缺少 $($missing.Count) 个文件："
    $missing | ForEach-Object { Write-Output "  - $_" }
    exit 1
}

# 跨副本一致性：control\copies.json 里的 mustMatch 文件，各处副本哈希必须一致（S15）
$cfg = $null
try { $cfg = Get-Content (Join-Path $root 'control\copies.json') -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $cfg = $null }

# 哈希清单重登记（S16）：mustMatch 各件的期望值写在 control\hash-manifest.json
if ($UpdateHash) {
    if (-not $cfg -or -not $cfg.mustMatch) { [Console]::Error.WriteLine('copies.json 读不出来或没有 mustMatch，无法重登记'); exit 1 }
    $map = [ordered]@{}
    foreach ($f in @($cfg.mustMatch)) {
        $p = Join-Path $root $f
        if (-not (Test-Path -LiteralPath $p)) { [Console]::Error.WriteLine("缺件，拒绝重登记：$f"); exit 1 }
        $map[$f] = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash
    }
    # 动工闸（G1，2026-12-12）：改 mustMatch 前必须先有快照，否则拒绝重登记。
    # 判据：git 里已改动/新增的 mustMatch 文件，在 _snapshots\ 下要有同名副本，且「副本 mtime」或
    # 「所在快照目录创建时间」有其一不早于上次提交。
    # 为什么要加目录创建时间：Copy-Item 会保留源文件 mtime，刚落的快照会被判成旧快照而假拒绝
    # （2026-12-12 实测：16:12 落的快照源文件 mtime 是 16:04，早于 16:05 的提交）。
    # 弱一点没关系：它拦的是「一次都没留底」这种最常见的事故，不是证明快照内容一定正确。
    if (-not $NoSnapshot -and $cfg.mustMatch -and (Test-Path (Join-Path $root '.git'))) {
        $lastCommit = 0
        try { $lastCommit = [int](& git -C $root log -1 --format=%ct 2>$null) } catch { $lastCommit = 0 }
        $changed = @()
        foreach ($l in @(& git -C $root status --porcelain 2>$null)) {
            if ($l.Length -lt 4) { continue }
            $p = $l.Substring(3).Trim('"').Trim()
            if ($p -match ' -> ') { $p = ($p -split ' -> ')[-1] }
            $p = $p -replace '/', '\'
            if (@($cfg.mustMatch) -contains $p) { $changed += $p }
        }
        if ($changed) {
            $snapRoot = Join-Path (Split-Path $root -Parent) '_snapshots'
            $bad = @()
            foreach ($f in $changed) {
                $leaf = Split-Path $f -Leaf
                $cands = @()
                if (Test-Path -LiteralPath $snapRoot) {
                    $cands = @(Get-ChildItem -LiteralPath $snapRoot -Recurse -File -ErrorAction SilentlyContinue |
                        Where-Object {
                            if ($_.Name -ne $leaf) { return $false }
                            $stampFile = ([DateTimeOffset]$_.LastWriteTimeUtc).ToUnixTimeSeconds()
                            $stampDir = ([DateTimeOffset]$_.Directory.CreationTimeUtc).ToUnixTimeSeconds()
                            return ([Math]::Max($stampFile, $stampDir) -ge $lastCommit)
                        })
                }
                if (-not $cands) { $bad += $f }
            }
            if ($bad) {
                [Console]::Error.WriteLine("拒绝重登记（动工闸 G1）：这些保护文件改了却没有本轮的 _snapshots 副本：$($bad -join ', ')")
                [Console]::Error.WriteLine('先落快照（改前版本复制进 _snapshots\<任务>-<时间>\）再 -UpdateHash；确无必要时加 -NoSnapshot 显式跳过')
                exit 1
            }
        }
    }
    $man = [ordered]@{
        '$comment'    = 'mustMatch 各件的期望哈希（S16）。改完任一件：在最新那处跑 .\run.ps1 -UpdateHash 重登记 → sync → push。run.ps1 在每个副本都拿自己这 N 件的 SHA256 与这里比对，所以「几处一起改错」也拦得住。'
        algorithm     = 'SHA256'
        generatedAt   = (Get-Date).ToString('yyyy-MM-ddTHH:mm:sszzz')
        generatedFrom = $root
        files         = $map
    }
    # 行尾必须 LF：Set-Content 在 Windows 上写 CRLF，会把整个文件变成 CRLF，
    # 提交时 git diff --check 全是 trailing whitespace（2026-12-12 实测）。
    # 用 .NET 写字节强制 LF，不依赖 Set-Content。
    $manPath = Join-Path $root 'control\hash-manifest.json'
    $manJson = ($man | ConvertTo-Json -Depth 5) -replace "`r`n", "`n"
    [System.IO.File]::WriteAllText($manPath, $manJson + "`n", (New-Object System.Text.UTF8Encoding($false)))
    Write-Output "已重登记哈希清单：control\hash-manifest.json（$($map.Count) 件，源 $root）"
    exit 0
}

$copyCheck = '（跳过：copies.json 无有效条目）'
try {
    if ($cfg) {
        $must = @($cfg.mustMatch)
        $paths = @($cfg.copies | ForEach-Object { $_.path } | Where-Object { $_ -and (Test-Path $_) })
        if ($must.Count -gt 0 -and $paths.Count -gt 1) {
            $bad = @()
            foreach ($f in $must) {
                $hs = @($paths | ForEach-Object {
                    $p = Join-Path $_ $f
                    if (Test-Path $p) { (Get-FileHash $p -Algorithm SHA256).Hash } else { 'MISSING' }
                } | Select-Object -Unique)
                if ($hs.Count -gt 1) { $bad += $f }
            }
            if ($bad) {
                Write-Output "副本不一致（S15）：$($bad -join ', ') —— 改了要各处同步后比对哈希"
                exit 1
            }
            $copyCheck = "副本一致（$($paths.Count) 处 × $($must.Count) 文件）"
        }
    }
} catch {
    $copyCheck = '（跳过：copies.json 解析失败）'
}

# 哈希清单核对（S16）：本副本这 N 件必须等于登记值——抓「几处一起改错」与「清单过期」
$manCheck = '（跳过：未读到 copies.json）'
if ($cfg -and $cfg.mustMatch) {
    $manPath = Join-Path $root 'control\hash-manifest.json'
    if (-not (Test-Path -LiteralPath $manPath)) {
        Write-Output '缺 control\hash-manifest.json（S16）：在最新那处跑 .\run.ps1 -UpdateHash 生成'
        exit 1
    }
    try {
        $man = Get-Content -LiteralPath $manPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $badMan = @()
        foreach ($f in @($cfg.mustMatch)) {
            $p = Join-Path $root $f
            if (-not (Test-Path -LiteralPath $p)) { $badMan += "$f（缺件）"; continue }
            $reg = ($man.files.PSObject.Properties | Where-Object { $_.Name -eq $f } | Select-Object -First 1).Value
            if (-not $reg) { $badMan += "$f（清单没登记）"; continue }
            if ($reg -ne (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash) { $badMan += $f }
        }
        if ($badMan) {
            Write-Output "哈希清单不符（S16）：$($badMan -join ', ') —— 改完在这处跑 .\run.ps1 -UpdateHash 重登记，再 sync + push"
            exit 1
        }
        $manCheck = "相符（$(@($cfg.mustMatch).Count) 件）"
    } catch {
        Write-Output "哈希清单解析失败（S16）：$($_.Exception.Message)"
        exit 1
    }
}

# 闸门机械检查（G2，2026-12-12）：先闸后做不再只靠自觉。
# M4：AGENTS 里注入的闸块必须与真源 work\gate\current.json 一致（不一致＝注入的是旧状态）。
# M5：git 里有 mustMatch 改动，却没有 open 闸 —— 说明跳过了方案闸/动工闸，直接拒绝。
$gateCheck = '（跳过：无 tools\gate.ps1）'
$gatePath = Join-Path $root 'tools\gate.ps1'
if (Test-Path -LiteralPath $gatePath) {
    $statePath = Join-Path $root 'work\gate\current.json'
    $gateOpen = $false; $gateTask = ''; $gate = $null
    if (Test-Path -LiteralPath $statePath) {
        try { $gate = Get-Content -LiteralPath $statePath -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $gate = $null }
        if ($gate) { $gateOpen = ($gate.status -eq 'open'); $gateTask = [string]$gate.task }
    }
    $gout = @(& pwsh -NoProfile -File $gatePath check 2>&1)
    if ($LASTEXITCODE -ne 0) {
        Write-Output ($gout -join "`n")
        Write-Output '闸块过期（M4）：跑 tools\gate.ps1 begin / release 重新生成'
        exit 1
    }
    if ((Test-Path (Join-Path $root '.git')) -and -not $gateOpen -and $cfg -and $cfg.mustMatch) {
        $dirty = @()
        foreach ($l in @(& git -C $root status --porcelain 2>$null)) {
            if ($l.Length -lt 4) { continue }
            $p = $l.Substring(3).Trim('"').Trim()
            if ($p -match ' -> ') { $p = ($p -split ' -> ')[-1] }
            $p = $p -replace '/', '\'
            if (@($cfg.mustMatch) -contains $p) { $dirty += $p }
        }
        if ($dirty) {
            Write-Output "未开闸却改了保护文件（G2/M5）：$($dirty -join ', ')"
            Write-Output '先 .\tools\gate.ps1 begin -Task … -Change … -Verify … -Rollback … -Approval "用户原话"，改完再 release'
            exit 1
        }
    }
    if ($gateTask) { $gateCheck = "闸 $(if ($gateOpen) { 'open' } else { 'released' })：$gateTask" } else { $gateCheck = '（无闸记录）' }
}

# 五帽阶段机械检查（H1-H5，2026-12-12）：角色卡只是文本，看得见、拦不住。
# 阶段顺序落在 work\workflow\current.json，注入到 AGENTS 的 hats 块，这里对记录做机械检查。
# H1 块与真源一致；H2 帽子与阶段匹配、历史无跳步；H3 建设期必须有 open 闸；
# H4 close 必须有 reviewer pass 且带「命令 + 退出码 0 + 能打开的路径」；H5 回环不超 3。
$hatsCheck = '（跳过：无 tools\hats.ps1）'
$hatsPath = Join-Path $root 'tools\hats.ps1'
if (Test-Path -LiteralPath $hatsPath) {
    $wPath = Join-Path $root 'work\workflow\current.json'
    $w = $null
    if (Test-Path -LiteralPath $wPath) {
        try { $w = Get-Content -LiteralPath $wPath -Raw -Encoding UTF8 | ConvertFrom-Json }
        catch { Write-Output "workflow 记录解析失败（H1）：$($_.Exception.Message)"; exit 1 }
    }
    $hout = @(& pwsh -NoProfile -File $hatsPath check 2>&1)
    if ($LASTEXITCODE -ne 0) {
        Write-Output ($hout -join "`n")
        Write-Output 'hats 块与真源不一致（H1）：跑 tools\hats.ps1 stage -To <当前阶段> 重新生成，别手改 AGENTS'
        exit 1
    }
    if ($w) {
        $hatMap = @{ 'plan' = 'planner'; 'build' = 'builder'; 'review' = 'reviewer'; 'close' = 'router' }
        $st = [string]$w.stage
        if (-not $hatMap.ContainsKey($st) -or $hatMap[$st] -ne [string]$w.hat) {
            Write-Output "帽子与阶段不匹配（H2）：stage=$($w.stage) hat=$($w.hat)"
            exit 1
        }
        $hatLegal = @{ 'plan' = @('build'); 'build' = @('review'); 'review' = @('build', 'close') }
        $hist = @($w.history)
        for ($i = 1; $i -lt $hist.Count; $i++) {
            $a = [string]$hist[$i - 1].to; $b = [string]$hist[$i].to
            if (-not $hatLegal.ContainsKey($a) -or -not (@($hatLegal[$a]) -contains $b)) {
                Write-Output "阶段跳步（H2）：记录里出现 $a → $b（只许 plan→build→review→close，review 可回 build）"
                exit 1
            }
        }
        if ([int]$w.round -gt [int]$w.maxRounds) {
            Write-Output "回环超限（H5）：$($w.round)/$($w.maxRounds) —— 同一失败别再来第四次，升级给人"
            exit 3
        }
        if (@('build', 'review') -contains $st -and -not [bool]$gateOpen) {
            Write-Output "在建阶段却没有 open 闸（H3）：$st 阶段必须先 tools\gate.ps1 begin，改完再 release"
            exit 1
        }
        if ($st -eq 'close') {
            if (-not $w.reviewPass) { Write-Output '没有 reviewer pass 就收口（H4）：不许自己给自己盖章，交给人看'; exit 3 }
            if ($null -eq $w.evidence -or [int]$w.evidence.exit -ne 0) { Write-Output "验收退出码不是 0 却收口（H4）：$($w.evidence.exit)"; exit 3 }
            $ep = [string]$w.evidence.path
            if (-not $ep) { Write-Output '收口没带证据路径（H4）'; exit 3 }
            $efull = if ([IO.Path]::IsPathRooted($ep)) { $ep } else { Join-Path $root $ep }
            if (-not (Test-Path -LiteralPath $efull)) { Write-Output "证据路径打不开（H4）：$ep"; exit 3 }
        }
        $hatsCheck = "$st / $($w.hat)，回环 $($w.round)/$($w.maxRounds)，闸 $(if ($gateOpen) { 'open' } else { '未开' })"
    } else {
        $hatsCheck = '（无在跑任务）'
    }
}

# 记忆体检（M1）：核 / 卡 / 索引 / 地图红线 + 块头字段 + 锚点可解析
$memCheck = '（跳过：无 memory\lint-memory.ps1）'
$memLint = Join-Path $root 'memory\lint-memory.ps1'
if (Test-Path -LiteralPath $memLint) {
    $memOut = & pwsh -NoProfile -File $memLint 2>&1
    if ($LASTEXITCODE -ne 0) {
        Write-Output ($memOut -join "`n")
        Write-Output '记忆体检不过（M1）：核超 3.5 KB 就把结论挪进卡，单卡超 4 KB 就按主题拆卡——口径见 memory\README.md'
        exit 1
    }
    $memCheck = '记忆体检通过（核/卡/索引红线）'
}

# 注入块新鲜度（M3，2026-12-12）：宿主只认 AGENTS.md 一个注入面，且不解析 @import；
# 核的结论靠 tools\build-agents-core.ps1 复制进 AGENTS 的 generated 块，每轮随本文件注入。
# 改了核没重新生成 = 自动注入的还是旧结论，静默失败，必须在这里拦。
$injectCheck = '（跳过：无 tools\build-agents-core.ps1）'
$injectGen = Join-Path $root 'tools\build-agents-core.ps1'
if (Test-Path -LiteralPath $injectGen) {
    $inj = @(& pwsh -NoProfile -File $injectGen -Check 2>&1)
    if ($LASTEXITCODE -ne 0) {
        Write-Output ($inj -join "`n")
        Write-Output '注入块过期（M3）：跑 .\tools\build-agents-core.ps1 → .\run.ps1 -UpdateHash → sync -Apply（注入块在 AGENTS.md 里，AGENTS 在 mustMatch）'
        exit 1
    }
    $injectCheck = '注入块与核一致（随每轮上下文注入）'
}

# 记忆检索可用性（M2，2026-12-11）：核只剩指针，检索就是取用记忆的唯一通道。
# 这里只验「通道通不通」（-Digest 恒 exit 0）；给了 -Task 再当场把命中结论打出来。
$searchCheck = '（跳过：无 memory\search-memory.ps1）'
$memHint = ''
$search = Join-Path $root 'memory\search-memory.ps1'
if (Test-Path -LiteralPath $search) {
    $probe = @(& pwsh -NoProfile -File $search -Query '闸门 副本' -Max 1 -Digest 2>&1)
    if ($LASTEXITCODE -ne 0 -or -not ($probe -join '').Trim()) {
        Write-Output ($probe -join "`n")
        Write-Output '记忆检索不可用（M2）：dispatch.ps1 new 会因此拒绝派单——先修 memory\search-memory.ps1'
        exit 1
    }
    $searchCheck = '记忆检索可用（派单时自动带进提示词）'
    if ($Task) {
        $memHint = (@(& pwsh -NoProfile -File $search -Query $Task -Max 3 -Digest 2>&1) -join "`n").Trim()
        if (-not $Quiet) {
            $hintFile = Join-Path $root 'work\_memory-hint.md'
            $hintDir = Split-Path -Parent $hintFile
            if (-not (Test-Path $hintDir)) { New-Item -ItemType Directory -Path $hintDir -Force | Out-Null }
            Set-Content -LiteralPath $hintFile -Encoding UTF8 -Value ("# 记忆提示（$((Get-Date).ToString('yyyy-MM-dd HH:mm'))）`n`n任务：$Task`n`n$memHint")
        }
    }
}

# 记忆召回回归（2026-12-12）：改了 search-memory.ps1 的分词/打分/门槛，或给卡改了关键词，就跑这一条。
# 为什么放这里：漏检是静默失败（查了、没报错、但没命中），不进体检入口就没人跑。
if ($Recall) {
    $recallScript = Join-Path $root 'memory\test-recall.ps1'
    if (-not (Test-Path -LiteralPath $recallScript)) { Write-Output '缺 memory\test-recall.ps1'; exit 1 }
    & pwsh -NoProfile -File $recallScript
    exit $LASTEXITCODE
}
if (-not $Quiet) {
    Write-Output "=== 体检通过（$($required.Count) 项齐全）==="
    Write-Output "副本校验：$copyCheck"
    Write-Output "哈希清单：$manCheck"
    Write-Output "记忆体检：$memCheck"
    Write-Output "注入块：$injectCheck"
    Write-Output "闸门：$gateCheck"
    Write-Output "五帽：$hatsCheck"
    Write-Output "记忆检索：$searchCheck"
    if ($memHint) {
        Write-Output ""
        Write-Output "=== 记忆提示（本次任务）==="
        Write-Output $memHint
    }
    foreach ($d in 'logs','memory\planner','memory\researcher','memory\builder','memory\reviewer','memory\router') {
        $p = Join-Path $root $d
        if (-not (Test-Path $p)) { New-Item -ItemType Directory -Path $p -Force | Out-Null }
    }
    & (Join-Path $root 'control\guard\session-start.ps1')
    Write-Output ""
    Write-Output "下一步：本次目标写 memory\<角色>\ 或 work\（核只放结论，不放待办），再按 control\routing.md 判车道。"
} else {
    Write-Output "ok"
}
exit 0
