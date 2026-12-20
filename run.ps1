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
    # 思路护栏留痕(H9)：仅测试用，指定一份留痕文件替掉当天的 kb-logs\<日期>-think-guard.jsonl
    [string]$ThinkLogPath = '',
    # 兜住多余/未知参数：参数绑定阶段不能用来判断合法性（S12），先收下再自己判
    [Parameter(ValueFromRemainingArguments = $true)]$Rest
)
if ($Rest) {
    [Console]::Error.WriteLine("未知参数：$($Rest -join ' ')（本脚本只认 -Quiet / -UpdateHash / -Task / -Recall / -NoSnapshot / -ThinkLogPath）")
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
    'tools\check-agents.ps1',
    'tools\test-agents.ps1',
    'control\agents.spec.json',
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
# G3（2026-12-18）：变更面里有已登记的表，闸上却没有 -Target —— 开工前没查这张表的旧错例，拒绝。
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
    # 错例闸（G3，2026-12-18）：声明要动的表在清单里登记过错例、闸上却没有 -Target，
    # 等于开工前没查这张表历史上栽过什么。只认「变更面」里出现的已登记表名，不扫全树。
    if ($gateOpen -and -not [string]$gate.target) {
        $tp = Join-Path $root 'control\table-pitfalls.json'
        if (Test-Path -LiteralPath $tp) {
            $td = $null
            try { $td = Get-Content -LiteralPath $tp -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $td = $null }
            if ($td) {
                $hitList = @()
                $chg = [string]$gate.change
                foreach ($t in @($td.tables)) {
                    $names = @([string]$t.target)
                    foreach ($a in @($t.aliases)) { if ($a) { $names += [string]$a } }
                    foreach ($nm in $names) {
                        if ($nm -and $chg -like ('*' + $nm + '*')) { $hitList += [string]$t.target; break }
                    }
                }
                if ($hitList.Count) {
                    Write-Output "错例闸没跑（G3）：变更面里有已登记的表 $($hitList -join ', ')，但闸上没有 -Target"
                    Write-Output '→ 先 tools\tablegate.ps1 -Target <表> 看 TOP3，再 tools\gate.ps1 begin … -Target <表> -Ack "已读" 重新开闸'
                    exit 1
                }
            }
        }
    }
    if ($gateTask) { $gateCheck = "闸 $(if ($gateOpen) { 'open' } else { 'released' })：$gateTask" } else { $gateCheck = '（无闸记录）' }
}

# 六帽阶段机械检查（H1-H7，2026-12-13 由五帽扩为六帽）：角色卡只是文本，看得见、拦不住。
# 阶段顺序落在 work\workflow\current.json，注入到 AGENTS 的 hats 块，这里对记录做机械检查。
# H1 块与真源一致；H2 帽子与阶段匹配、历史无跳步；H3 建设期必须有 open 闸；
# H4 close 必须有 reviewer pass 且带「命令 + 退出码 0 + 能打开的路径」；H5 回环不超 3；
# H6 接线：wiring.json 齐全、登记脚本存在、tools 下无未登记脚本（红）；
# H7 空转：登记的产出落点太久没动 → 只报警告，不阻断（快线天然稀疏）。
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
        $hatMap = @{ 'triage' = 'triage'; 'plan' = 'planner'; 'build' = 'builder'; 'wire' = 'wire'; 'review' = 'reviewer'; 'tend' = 'slow'; 'close' = 'router' }
        $st = [string]$w.stage
        if (-not $hatMap.ContainsKey($st) -or $hatMap[$st] -ne [string]$w.hat) {
            Write-Output "帽子与阶段不匹配（H2）：stage=$($w.stage) hat=$($w.hat)"
            exit 1
        }
        $hatLegal = @{ 'triage' = @('plan'); 'plan' = @('build'); 'build' = @('wire'); 'wire' = @('review'); 'review' = @('build', 'tend'); 'tend' = @('close') }
        # 迁移：version < 2 的历史记录（五帽时代）允许 build → review 直通，不追溯改写历史
        if ([int]$w.version -lt 2) { $hatLegal['build'] = @('wire', 'review') }
        # 迁移：version < 3 的记录（六帽时代）允许 review → close 直通，不追溯改写历史（2026-12-13 加第七帽）
        if ([int]$w.version -lt 3) { $hatLegal['review'] = @('build', 'tend', 'close') }
        # H2 分诊（2026-12-19，第 0 帽）：version ≥ 4 的记录必须先过 triage，history 第一条必须是 → triage，且分诊依据非空。
        if ([int]$w.version -ge 4) {
            $tr = $w.triage
            if ($null -eq $tr -or [string]$tr.decision -ne 'seven' -or -not ([string]$tr.why).Trim()) {
                Write-Output '没分诊就进了七帽（H2）：state 缺 triage.decision=seven 或 triage.why，用 tools\hats.ps1 begin -Triage seven -Why "<依据>" 重起'
                exit 1
            }
            $h0 = @($w.history)
            $firstTo = if ($h0.Count -ge 1) { [string]$h0[0].to } else { '' }
            if ($firstTo -ne 'triage') {
                Write-Output "分诊不在最前（H2）：history 第一条应是 triage（现在是 '$firstTo'）"
                exit 1
            }
        }
        $hist = @($w.history)
        for ($i = 1; $i -lt $hist.Count; $i++) {
            $a = [string]$hist[$i - 1].to; $b = [string]$hist[$i].to
            if (-not $hatLegal.ContainsKey($a) -or -not (@($hatLegal[$a]) -contains $b)) {
                Write-Output "阶段跳步（H2）：记录里出现 $a → $b（只许 triage→plan→build→wire→review→tend→close，review 可回 build）"
                exit 1
            }
        }
        if ([int]$w.round -gt [int]$w.maxRounds) {
            Write-Output "回环超限（H5）：$($w.round)/$($w.maxRounds) —— 同一失败别再来第四次，升级给人"
            exit 3
        }
        if (@('build', 'wire', 'review') -contains $st -and -not [bool]$gateOpen) {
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
            # H8 第七帽（2026-12-13）：close 前必须有 tend pass —— 慢线养护没过就不许收口。
            # 老记录（六帽时代）没有 tendPass 字段，按 legacy 放行，不追溯。
            if ([int]$w.version -ge 3 -and ($w.PSObject.Properties.Name -contains 'tendPass') -and -not [bool]$w.tendPass) {
                Write-Output '第七帽没过就收口（H8）：tend 阶段要 pass（命令 + 退出码 0 + 证据路径），慢线养护没跑完不算收口'
                exit 3
            }
            # H8 第二道（2026-12-13）：tendPass 只是布尔，慢线的产物得真是今天的。
            # 只查 usage.json（memory\ 是 junction，四副本同一份）；周提案在 hats pass 里查，避免模板副本没同步时误红。
            if ([int]$w.version -ge 3) {
                $usageFile = Join-Path $root 'memory\slow\usage.json'
                if (-not (Test-Path -LiteralPath $usageFile)) { Write-Output '慢线日结算产物不存在（H8）：memory\slow\usage.json'; exit 3 }
                if ((Get-Item -LiteralPath $usageFile).LastWriteTime.Date -ne (Get-Date).Date) { Write-Output '慢线日结算不是今天跑的（H8）：先 tools\slow.ps1 daily -Apply'; exit 3 }
            }
        }
        $hatsCheck = "$st / $($w.hat)，回环 $($w.round)/$($w.maxRounds)，闸 $(if ($gateOpen) { 'open' } else { '未开' })"
    } else {
        $hatsCheck = '（无在跑任务）'
    }
}

# 接线与空转（H6 红 / H7 警告，2026-12-13 六帽）：五帽只查"做得对不对"，没人查"有没有人用、用了有没有产出"。
# H6：wiring.json 存在且每条 script 文件在、caller 非空、kind 合法、tools 下无未登记脚本；
#     kind=auto 还必须给 caller_files，且那些文件里真能搜到脚本名（调用边不能只在口头上）→ 不满足 exit 1。
# H7：三路信号，只打印警告不阻断（快线天然稀疏，天天报会变成噪音）：
#     ①落点 mtime 超过 max_age_days；②登记了 assert 但正则在落点内容里没命中；③落点内容超过 max_age_days 没变过。
$wireCheck = '（跳过：无 control\wiring.json）'
$wiringPath = Join-Path $root 'control\wiring.json'
if (Test-Path -LiteralPath $wiringPath) {
    $ws = $null
    try { $ws = Get-Content -LiteralPath $wiringPath -Raw -Encoding UTF8 | ConvertFrom-Json }
    catch { Write-Output "wiring.json 解析失败（H6）：$($_.Exception.Message)"; exit 1 }
    $entries = @($ws.entries)
    if (-not $entries.Count) { Write-Output 'wiring.json 没有条目（H6）：每个自建脚本都要登记接线'; exit 1 }
    $registered = @{}
    $bad = @()
    foreach ($e in $entries) {
        $sc = [string]$e.script
        if (-not $sc) { $bad += '有条目缺 script'; continue }
        if (-not (Test-Path -LiteralPath (Join-Path $root $sc))) { $bad += "登记了不存在的脚本：$sc"; continue }
        if (-not [string]$e.caller) { $bad += "没有 caller（谁调用它）：$sc" }
        if ([string]$e.kind -notin @('auto', 'manual', 'task')) { $bad += "kind 只能是 auto/manual/task（收到 '$($e.kind)'）：$sc" }
        # 调用边要真：kind=auto 必须给 caller_files，且那些文件里真能搜到脚本名（2026-12-13 加）
        if ([string]$e.kind -eq 'auto') {
            $cf = @($e.caller_files | Where-Object { $_ })
            $leaf = Split-Path $sc -Leaf
            if (-not $cf.Count) {
                $bad += "auto 条目必须给 caller_files（真的谁调它）：$sc"
            } else {
                foreach ($c in $cf) {
                    $cp = Join-Path $root ([string]$c)
                    if (-not (Test-Path -LiteralPath $cp)) { $bad += "caller_files 指向不存在的文件：$c（$sc）"; continue }
                    if ([IO.File]::ReadAllText($cp) -notmatch [regex]::Escape($leaf)) { $bad += "调用边是假的：$c 里搜不到 $leaf（$sc）" }
                }
            }
        }
        $registered[$sc.ToLower()] = $true
    }
    $toolDir = Join-Path $root 'tools'
    if (Test-Path -LiteralPath $toolDir) {
        foreach ($f in @(Get-ChildItem -LiteralPath $toolDir -Filter '*.ps1')) {
            $rel = "tools\$($f.Name)"
            if (-not $registered.ContainsKey($rel.ToLower())) { $bad += "tools 下有未登记脚本：$rel" }
        }
    }
    if ($bad.Count) {
        foreach ($b in $bad) { Write-Output "接线不全（H6）：$b" }
        Write-Output '→ 补 control\wiring.json（script/caller/kind/evidence/max_age_days），再跑一次'
        exit 1
    }
    $stale = @()
    # 内容级空转（2026-12-13）：光看 mtime 会漏"每分钟跑一次、每次写一样的东西"。
    # 记每个落点的内容哈希与"上次内容变化时间"，超过 max_age_days 内容没变 → 警告。
    $statePath = Join-Path $root 'work\wiring-state.json'
    $wstate = @{}
    if (Test-Path -LiteralPath $statePath) {
        try {
            $raw = Get-Content -LiteralPath $statePath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $raw.PSObject.Properties) { $wstate[$p.Name] = $p.Value }
        } catch { $wstate = @{} }
    }
    $nowIso = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    foreach ($e in $entries) {
        $sc = [string]$e.script
        $ev = [string]$e.evidence
        $days = 0; [void][int]::TryParse([string]$e.max_age_days, [ref]$days)
        if (-not $ev -or $days -le 0) { continue }
        $ef = Join-Path $root $ev
        # 落点所在目录都不存在 = 这个副本从没跑过这类流程（如 desktop/template 的 work\），不算空转
        if (-not (Test-Path -LiteralPath (Split-Path $ef -Parent))) { continue }
        if (-not (Test-Path -LiteralPath $ef)) { $stale += "$sc：产出落点不存在（$ev）"; continue }
        $item = Get-Item -LiteralPath $ef -Force
        if ($item.PSIsContainer) {
            # 目录型落点（如 memory\cards）：看最新一张卡的写入时间，不做断言与内容哈希
            $newest = @(Get-ChildItem -LiteralPath $ef -Recurse -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1)
            if ($newest.Count) {
                $dAge = ((Get-Date) - $newest[0].LastWriteTime).TotalDays
                if ($dAge -gt $days) { $stale += ("{0}：目录落点 {1:N1} 天没新文件（阈值 {2} 天，{3}）" -f $sc, $dAge, $days, $ev) }
            }
            continue
        }
        $age = ((Get-Date) - $item.LastWriteTime).TotalDays
        if ($age -gt $days) { $stale += ("{0}：{1:N1} 天没产出（阈值 {2} 天，落点 {3}）" -f $sc, $age, $days, $ev) }
        # 断言：登记了 assert（正则）就必须在落点内容里匹配得上
        $as = [string]$e.assert
        if ($as) {
            $txt = [IO.File]::ReadAllText($ef)
            if ($txt -notmatch $as) { $stale += "$sc：断言不匹配（/$as/ 在 $ev 里没命中）" }
        }
        # 内容是否变化
        $h = (Get-FileHash -LiteralPath $ef -Algorithm SHA256).Hash
        $prev = $wstate[$sc]
        if ($null -eq $prev -or [string]$prev.hash -ne $h) {
            $wstate[$sc] = [pscustomobject]@{ hash = $h; changedAt = $nowIso }
        } else {
            $chg = $null
            try { $chg = [datetime]::Parse([string]$prev.changedAt) } catch { $chg = $null }
            if ($chg) {
                $sameDays = ((Get-Date) - $chg).TotalDays
                if ($sameDays -gt $days) { $stale += ("{0}：内容 {1:N1} 天没变过（阈值 {2} 天，落点 {3}）——可能跑了但没产出新东西" -f $sc, $sameDays, $days, $ev) }
            } else { $wstate[$sc] = [pscustomobject]@{ hash = $h; changedAt = $nowIso } }
        }
    }
    $stateDir = Split-Path $statePath -Parent
    if (-not (Test-Path -LiteralPath $stateDir)) { New-Item -ItemType Directory -Path $stateDir -Force | Out-Null }
    [IO.File]::WriteAllText($statePath, (($wstate | ConvertTo-Json -Depth 4) + "`n"), (New-Object System.Text.UTF8Encoding($false)))
    foreach ($x in $stale) { Write-Output "疑似空转（H7 警告，不阻断）：$x" }
    $wireCheck = "接线登记 $($entries.Count) 条，空转警告 $($stale.Count) 条"
} else {
    Write-Output '缺 control\wiring.json（H6）：新增脚本必须登记"谁调用它"，否则没人调也没人发现'
    exit 1
}

# 回退闸（M7，2026-12-13）：机器只认结果倒退，不认"我没想退"。
# 关键件的内容哈希如果回到历史旧值、而 work\revert\ 没有对应的批准记录 → 红。
# 为什么不查命令：豆包桌面不跑 pre-tool-use 钩子，命令级规则那边是空的；查磁盘结果才盖得住。
$revertCheck = '（跳过：无 work\state）'
$monitor = @()
if ($cfg -and $cfg.mustMatch) { $monitor += @($cfg.mustMatch) }
$monitor += @('control\wiring.json', 'control\hash-manifest.json', 'control\copies.json', 'RULES.md')
$monitor = @($monitor | Where-Object { $_ } | Select-Object -Unique)
$histFile = Join-Path $root 'work\state\hash-history.json'
$hist = @{}
if (Test-Path -LiteralPath $histFile) {
    try {
        $hj = Get-Content -LiteralPath $histFile -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($p in $hj.PSObject.Properties) { $hist[$p.Name] = @($p.Value) }
    } catch { $hist = @{} }
}
# 台账：近 72 小时、approval 非空、target 匹配的回退算已批准
$approvedPatterns = @()
$ledgerDir = Join-Path $root 'work\revert'
if (Test-Path -LiteralPath $ledgerDir) {
    foreach ($lf in @(Get-ChildItem -LiteralPath $ledgerDir -Filter '*.json' -ErrorAction SilentlyContinue)) {
        try {
            $r = Get-Content -LiteralPath $lf.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
            if (-not $r) { continue }
            $ap = ([string]$r.approval).Trim()
            $tg = [string]$r.target
            if (-not $ap -or -not $tg) { continue }
            if (((Get-Date) - $lf.LastWriteTime).TotalHours -gt 72) { continue }
            $approvedPatterns += $tg
        } catch { }
    }
}
$reverts = @()
foreach ($m in $monitor) {
    $p = Join-Path $root $m
    if (-not (Test-Path -LiteralPath $p)) { continue }
    if ((Get-Item -LiteralPath $p).PSIsContainer) { continue }
    $h = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash
    $list = @($hist[$m])
    $lastHash = if ($list.Count) { [string]$list[-1].hash } else { $null }
    if ($lastHash -and $lastHash -ne $h) {
        $prior = @($list | Where-Object { [string]$_.hash -eq $h })
        if ($prior.Count) {
            $okApprove = $false
            foreach ($tg in $approvedPatterns) {
                if ($m -eq $tg -or $m -like $tg) { $okApprove = $true; break }
            }
            if (-not $okApprove) {
                $reverts += ("{0}：退回到 {1} 的版本（当前 {2}）" -f $m, [string](@($prior)[-1].at), $h.Substring(0, 12))
            }
        }
    }
    if (-not $lastHash -or $lastHash -ne $h) {
        $list = @($list) + [pscustomobject]@{ hash = $h; at = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') }
        if ($list.Count -gt 20) { $list = @($list | Select-Object -Last 20) }
        $hist[$m] = $list
    }
}
if ($reverts.Count) {
    foreach ($rv in $reverts) { Write-Output "检测到回退且无批准（M7）：$rv" }
    Write-Output '退回已有产物必须走 tools\revert.ps1 -Reason … -Approval "用户原话" -Apply；不许用快照/旧备份直接盖'
    exit 1
}
$stateDir = Join-Path $root 'work\state'
if (-not (Test-Path -LiteralPath $stateDir)) { New-Item -ItemType Directory -Path $stateDir -Force | Out-Null }
[IO.File]::WriteAllText($histFile, (($hist | ConvertTo-Json -Depth 6) + "`n"), (New-Object System.Text.UTF8Encoding($false)))
$revertCheck = "无未批准回退（$($monitor.Count) 件在盯）"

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
# 思路护栏留痕（H9，2026-12-18）：改了 mustMatch 件而当天没自检 → 红。
# 抓的是「一批改动过去了、留痕没跟上」；单句漏自检抓不到（audit 的草稿是不是这一轮的，机器无从判断）。
# 三路参照取最大：改过 mustMatch 件的提交（排除 chore: 收闸 / 记忆流水 / 同步 这类流程自动提交）、
# 哈希清单 generatedAt、工作树里那几件的 mtime（未提交的改动也算）。
# 只有正本（有 .git）判红：桌面/chat/template 三副本刚被 sync 覆盖，文件必新，判红等于天天误伤。
$thinkCheck = '（跳过：副本，无 .git）'
$thinkRed = $false
try {
    # -ThinkLogPath 只给负例台用：显式给了就按正本口径判（镜像副本没有 .git）
    $hasGit = (Test-Path -LiteralPath (Join-Path $root '.git')) -or [bool]$ThinkLogPath
    $logFile = $ThinkLogPath
    if (-not $logFile) {
        $logDir = if ($env:THINK_GUARD_LOG_DIR) { $env:THINK_GUARD_LOG_DIR } else { '<KNOWLEDGE_BASE>\kb-logs' }
        $logFile = Join-Path $logDir ((Get-Date).ToString('yyyy-MM-dd') + '-think-guard.jsonl')
    }
    $refs = @()
    if ($hasGit -and $cfg -and $cfg.mustMatch) {
        $rows = @(& git -C $root log -n 40 --format='%cI%x09%s' -- @($cfg.mustMatch) 2>&1)
        foreach ($r in $rows) {
            $parts = ([string]$r) -split "`t", 2
            if ($parts.Count -lt 2) { continue }
            if ($parts[1].Trim() -match '^chore: (收闸|记忆流水|同步)') { continue }
            try { $refs += [datetime]::Parse($parts[0]) } catch {}
            break
        }
    }
    if ($cfg -and $cfg.mustMatch) {
        foreach ($f in @($cfg.mustMatch)) {
            $p = Join-Path $root $f
            if (Test-Path -LiteralPath $p) { $refs += (Get-Item -LiteralPath $p -Force).LastWriteTime }
        }
    }
    $manH9 = Join-Path $root 'control\hash-manifest.json'
    if (Test-Path -LiteralPath $manH9) {
        try {
            $mj = Get-Content -LiteralPath $manH9 -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($mj.generatedAt) { $refs += [datetime]::Parse([string]$mj.generatedAt) }
        } catch {}
    }
    $tRef = $refs | Sort-Object -Descending | Select-Object -First 1
    $tLog = $null
    if (Test-Path -LiteralPath $logFile) {
        $tLog = (Get-Item -LiteralPath $logFile -Force).LastWriteTime
        $lastRow = Get-Content -LiteralPath $logFile -Tail 1 -Encoding UTF8 -ErrorAction SilentlyContinue
        if ($lastRow) { try { $tLog = [datetime]::Parse([string](($lastRow | ConvertFrom-Json).at)) } catch {} }
    }
    if (-not $tRef) {
        $thinkCheck = '（无参照：还没有提交与哈希清单）'
    } elseif (-not $tLog) {
        if ($hasGit) { $thinkRed = $true; Write-Output "自检留痕缺失（H9）：$logFile 不存在，而 $($tRef.ToString('MM-dd HH:mm')) 之后有改动" }
        else { $thinkCheck = '（副本：无当天留痕，只警告）' }
    } elseif ($tLog -lt $tRef.AddSeconds(-60)) {
        $msg = "自检留痕落后（H9）：留痕 {0:MM-dd HH:mm} / 最近改动 {1:MM-dd HH:mm}（差 {2:N0} 分）——先跑 think-guard（audit.py --text …），留痕刷到改动之后" -f $tLog, $tRef, ($tRef - $tLog).TotalMinutes
        if ($hasGit) { $thinkRed = $true; Write-Output $msg } else { $thinkCheck = "（副本警告）$msg" }
    } else {
        $thinkCheck = ("留痕 {0:MM-dd HH:mm}，较参照晚 {1:N0} 分" -f $tLog, ($tLog - $tRef).TotalMinutes)
    }
} catch { $thinkCheck = "（H9 自身出错：$($_.Exception.Message)）" }
if ($thinkRed) { Write-Output '按 H9 处理：这一步不能靠解释跳过，先补自检再谈通过'; exit 1 }

# 仓库卫生（M10，2026-12-18）：正本 remote 为空、.git\hooks 无执行钩子。
# 为什么：正本只提交、推送走 push.ps1 的脱敏副本；remote 一旦挂上就是裸推入口，
# 本地钩子一旦可执行就能在提交时偷改文件。这两条此前一条都没查。
$hygieneCheck = '（跳过：副本，无 .git）'
$hygieneRed = $false
try {
    if ($hasGit) {
        $remoteOut = (@(& git -C $root remote -v 2>&1) -join ' ').Trim()
        $hookBad = @(Get-ChildItem -LiteralPath (Join-Path $root '.git\hooks') -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -notlike '*.sample' })
        if ($remoteOut) {
            $hygieneRed = $true
            Write-Output "正本不该有 remote（M10）：$remoteOut —— 正本只提交不推送，推送走 push.ps1 的脱敏副本"
        }
        if ($hookBad.Count -gt 0) {
            $hygieneRed = $true
            Write-Output ("正本 .git\hooks 有非 sample 钩子（M10）：" + ($hookBad.Name -join ', ') + ' —— 删掉或改名成 .sample')
        }
        if (-not $hygieneRed) { $hygieneCheck = 'remote 为空、钩子 0 个（非 sample）' }
    }
} catch { $hygieneCheck = "（M10 自身出错：$($_.Exception.Message)）" }
if ($hygieneRed) { Write-Output '按 M10 处理：正本保持无 remote、无本地钩子'; exit 1 }

# 脚本写法（H11，2026-12-18）：静态扫「管道执行 / -Value 拼接 / 未显式编码」。
# 红项直接红（管道执行是边界里的「永不」）；未显式编码只进警告计数。
$ps1Check = '（缺 tools\lint-ps1.ps1）'
$lintScript = Join-Path $root 'tools\lint-ps1.ps1'
if (Test-Path -LiteralPath $lintScript) {
    $lintOut = @(& pwsh -NoProfile -File $lintScript 2>&1)
    $lintCode = $LASTEXITCODE
    if ($lintCode -eq 1) {
        @($lintOut | Where-Object { "$_" -match '^✗' } | Select-Object -First 6) | ForEach-Object { Write-Output "$_" }
        Write-Output '脚本写法（H11）：有红项，先改脚本再谈通过'
        exit 1
    }
    $warnCount = @($lintOut | Where-Object { "$_" -match '^⚠' }).Count
    $ps1Check = if ($warnCount -gt 0) { "无红项，警告 $warnCount 条" } else { '无红项' }
}

# 文档结构（H12，2026-12-20）：AGENTS.md 的体量、注入块顺序、命令表可解析、必含词、指针文件。
# 真源 control\agents.spec.json；断言在 tools\check-agents.ps1（有负例台 tools\test-agents.ps1）。
$agentsCheck = '（缺 tools\check-agents.ps1，跳过）'
$agentsScript = Join-Path $root 'tools\check-agents.ps1'
$agentsSpec = Join-Path $root 'control\agents.spec.json'
if ((Test-Path -LiteralPath $agentsScript) -and (Test-Path -LiteralPath $agentsSpec)) {
    $agOut = @(& pwsh -NoProfile -File $agentsScript -Root $root -Profile current 2>&1)
    $agCode = $LASTEXITCODE
    if ($agCode -eq 1) {
        @($agOut | Where-Object { "$_" -match '^\[红\]' } | Select-Object -First 6) | ForEach-Object { Write-Output "$_" }
        Write-Output '文档结构（H12）：有红项，先改 AGENTS.md 或 agents.spec.json 再谈通过'
        exit 1
    }
    if ($agCode -ne 0) {
        Write-Output ("文档结构（H12）：校验器自身出错 exit=$agCode —— " + ($agOut -join ' / '))
        exit 1
    }
    $agentsCheck = (@($agOut | Where-Object { "$_" -match '^\[ok\] H12-1' }) -replace '^\[ok\]\s*', '')
    if (-not $agentsCheck) { $agentsCheck = '五项全绿' }
}

# 答复回执（H10，2026-12-18）：这一批改动之后出过答复、且答复没被改过。
# 与 H9 同一套参照点（$tRef）；回执由 tools\reply.ps1 写，正文哈希自洽。
$replyCheck = '（跳过：副本，无 .git）'
$replyRed = $false
try {
    if ($hasGit) {
        $rpPath = Join-Path $root 'work\think-guard\last.json'
        if (-not (Test-Path -LiteralPath $rpPath)) {
            if ($tRef) {
                $replyRed = $true
                Write-Output "答复回执缺失（H10）：$rpPath 不存在，而 $($tRef.ToString('MM-dd HH:mm')) 之后有改动 —— 答复先过 tools\reply.ps1 渲染"
            } else { $replyCheck = '（无参照：还没有提交与哈希清单）' }
        } else {
            $rj = Get-Content -LiteralPath $rpPath -Raw -Encoding UTF8 | ConvertFrom-Json
            $tRep = [datetime]::Parse([string]$rj.at)
            $rbody = [string]$rj.text
            $rsha = ([BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($rbody.TrimEnd()))) -replace '-', '').ToLowerInvariant()
            if ($rj.sha256 -and $rsha -ne [string]$rj.sha256) {
                $replyRed = $true
                Write-Output '答复回执被改过（H10）：sha256 与存下的正文不符'
            } elseif ($tRef -and $tRep -lt $tRef.AddSeconds(-60)) {
                $replyRed = $true
                Write-Output ("答复回执落后（H10）：回执 {0:MM-dd HH:mm} / 最近改动 {1:MM-dd HH:mm}（差 {2:N0} 分）—— 用 tools\reply.ps1 重出答复" -f $tRep, $tRef, ($tRef - $tRep).TotalMinutes)
            } else {
                $replyCheck = ("回执 {0:MM-dd HH:mm}，{1} 字" -f $tRep, $rbody.Length)
            }
        }
    }
} catch { $replyCheck = "（H10 自身出错：$($_.Exception.Message)）" }
if ($replyRed) { Write-Output '按 H10 处理：答复由 tools\reply.ps1 渲染，别手写跳过'; exit 1 }

if (-not $Quiet) {
    Write-Output "=== 体检通过（$($required.Count) 项齐全）==="
    Write-Output "副本校验：$copyCheck"
    Write-Output "哈希清单：$manCheck"
    Write-Output "记忆体检：$memCheck"
    Write-Output "注入块：$injectCheck"
    Write-Output "闸门：$gateCheck"
    Write-Output "七帽：$hatsCheck"
    Write-Output "接线：$wireCheck"
    Write-Output "回退闸：$revertCheck"
    Write-Output "记忆检索：$searchCheck"
    Write-Output "自检留痕：$thinkCheck"
    Write-Output "答复回执：$replyCheck"
    Write-Output "仓库卫生：$hygieneCheck"
    Write-Output "脚本写法：$ps1Check"
    Write-Output "文档结构：$agentsCheck"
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
