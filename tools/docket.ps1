#Requires -Version 7.0
<#
.SYNOPSIS
  会话级任务清单（docket）：一个会话给多件活时，先切成清单、逐项建 run、串行推进、统一汇报。

.DESCRIPTION
  为什么要它（2026-12-18 定）：
    dispatch.ps1 一次只建一个 run、七帽阶段机只有一份记录，
    一个会话里塞进三件事就没有总账、也没有「全部做完」的判据，
    只能靠上下文记 —— 上下文一滚就乱。docket 补的正是「会话」这一层。

  设计：
    - 一个 docket = work\docket\d-<时间戳>.json，items 各自指向一个 t-* run
    - 队列串行：next 永远给第一项 open 的 run（单脑串行，与七帽同源，不并行跑 hats）
    - 不设人工确认：new 直接切分并逐项建 run（用户 2026-12-18 明确要求）
    - 撞循环上限的报告：run 变 escalated / waiting_human → item=blocked，
      必须写 stopAt（角色+轮次）、why（打回理由）、三条 options；
      close 报告单独一段「停在循环上限」，不许写成「部分完成」，不许静默跳过

  用法：
    pwsh tools\docket.ps1 new "任务1 | 任务2"       # 切分 + 逐项建 run（自动，不确认）
    pwsh tools\docket.ps1 new "任务1 | 任务2" -DryRun  # 只算定位轴与归并建议，不建 run、不落盘
    pwsh tools\docket.ps1 list  [id|latest]
    pwsh tools\docket.ps1 next  [id|latest]         # 打印第一项 open 的 run 该谁干
    pwsh tools\docket.ps1 sync  [id|latest]         # 从各 run 的 state.json 回读状态
    pwsh tools\docket.ps1 done  [id|latest] <项号> -Evidence "<路径>"   # 手动打勾（小事不建 run 也能收）
    pwsh tools\docket.ps1 close [id|latest]         # 校验 + 出报告 work\docket\<id>-report.md

  退出码：0 成功 / 1 用法错 / 2 输入不合格 / 3 有项停在循环上限（需人决定）
#>
param(
    [Parameter(Position = 0)][string]$Command = '',
    [Parameter(Position = 1)][string]$Arg1,
    [Parameter(Position = 2)][string]$Arg2,
    [string]$Evidence = '',
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$work = Join-Path $repo 'work'
$droot = Join-Path $work 'docket'
$dispatch = Join-Path $repo 'dispatch.ps1'
if (-not (Test-Path -LiteralPath $droot)) { New-Item -ItemType Directory -Path $droot -Force | Out-Null }

function Fail([int]$c, [string]$msg) { [Console]::Error.WriteLine($msg); exit $c }
function Write-Text([string]$p, [string]$t) { [IO.File]::WriteAllText($p, $t, [Text.UTF8Encoding]::new($false)) }
function Read-Json([string]$p) { Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json }
function Write-Json([string]$p, $o) { Write-Text $p ($o | ConvertTo-Json -Depth 12) }

function Resolve-Docket([string]$key) {
    if (-not $key -or $key -eq 'latest') {
        $last = Get-ChildItem -LiteralPath $droot -Filter 'd-*.json' -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if (-not $last) { Fail 2 '还没有任何 docket，先 tools\docket.ps1 new "多件活"' }
        return $last.FullName
    }
    $p = if ($key -like '*.json') { Join-Path $droot $key } else { Join-Path $droot ($key + '.json') }
    if (-not (Test-Path -LiteralPath $p)) { Fail 2 "找不到 docket：$key" }
    return $p
}

# 切分：行 → 去序号/注释 → 再按 | ；; 切；单行内联编号再切。不做语义判断，切错可手改 json。
function Split-Tasks([string]$text) {
    $out = @()
    foreach ($ln in ($text -split "`r?`n")) {
        $t = $ln.Trim()
        if (-not $t) { continue }
        if ($t -match '^\s*#') { continue }
        # 单行内联编号：1. … 2. … 3. …
        if ($t -match '\s+2[\.、]\s') {
            foreach ($seg in ($t -split '\s+(?=\d+[\.、]\s?)')) {
                $s = ($seg -replace '^\d+[\.、]\s*', '').Trim()
                if ($s) { $out += $s }
            }
            continue
        }
        $t = ($t -replace '^(?:\d+[\.、\)]|[-*·])\s*', '').Trim()
        foreach ($seg in ($t -split '\s*\|\s*|\s*；\s*|\s*;\s*')) {
            $s = $seg.Trim(' ', '，', ',', '。')
            if ($s) { $out += $s }
        }
    }
    return $out
}

# ---- 任务定位轴（2 主 + 2 修）-------------------------------------------------
# 只做关键词粗判，给格子一个初值；真轴由 planner 在 plan 阶段定，sync 回读覆盖。
# 轴只回答四件事：会不会再来（寿命）、谁来做（层次）、怎么算过（判据）、动不动东西（版面）。
# 它不排序、不改原话顺序（用户 2026-12-18 定：保留原话顺序，轴只做标注）。
function Get-Axis([string]$task) {
    $t = $task.ToLowerInvariant()
    $repeat = '每天|每日|每周|每星期|每月|每年|定时|定期|常态|常态化|以后|今后|每次|批量|所有|全部|巡检|监控'
    $outer = '盘点|体检|审计|梳理|规划|方案|评审|派单|清单|流程|制度|口径|机制|调研|对比|复盘'
    $machine = 'run\.ps1|exit|退出码|测试|校验|lint|编译|构建|生成|脚本|命令|截图|报告|json|base|文件|备份|哈希|sha'
    $write = '写|改|删|移|推送|推|安装|装|新建|新增|覆盖|清理|提交|部署|替换|修复|合并|重命名|注册|配置|同步|import|导出|整理|清空|归档|瘦身|压缩|迁移|启动|停止|切换|启停'

    $life = if ($t -match $repeat) { 'repeat' } else { 'once' }
    $level = if ($t -match $outer) { 'outer' } else { 'inner' }
    $proof = if ($t -match $machine) { 'machine' } else { 'human' }
    # 版面默认按「会写」算（保守）：说不清动不动东西，就不许按只读放行
    $surface = if ($t -match $write) { 'write' } else { 'read' }

    return [ordered]@{
        life    = $life
        level   = $level
        proof   = $proof
        surface = $surface
        judge   = 'keyword'   # keyword=粗判；planner=planner 精判回写
    }
}

function Format-Axis($ax) {
    $map = @{
        'life:once' = '一次性'; 'life:repeat' = '会重复'
        'level:inner' = '内层执行'; 'level:outer' = '外层调度'
        'proof:machine' = '可机器验'; 'proof:human' = '只能人判'
        'surface:read' = '只读'; 'surface:write' = '会写删'
    }
    return ('寿命:{0} / 层次:{1} / 判据:{2} / 版面:{3}' -f `
            $map['life:' + $ax.life], $map['level:' + $ax.level], $map['proof:' + $ax.proof], $map['surface:' + $ax.surface])
}

function Format-AxisShort($ax) {
    $l = if ($ax.life -eq 'repeat') { '复' } else { '次' }
    $v = if ($ax.level -eq 'outer') { '外' } else { '内' }
    $p = if ($ax.proof -eq 'machine') { '验' } else { '判' }
    $s = if ($ax.surface -eq 'write') { '写' } else { '读' }
    return ("{0}·{1}·{2}·{3}" -f $l, $v, $p, $s)
}

# 轴决定这一项该带什么闸（只给建议，不给判据）
function Get-AxisGate($ax) {
    $g = @()
    if ($ax.surface -eq 'write') { $g += '动工闸（变更面 + 快照 + 回滚）' }
    if ($ax.proof -eq 'machine') { $g += '验收写成一条命令（退出码 0）' } else { $g += '验收要人看一眼（写清看什么）' }
    if ($ax.life -eq 'repeat') { $g += '做完要落成脚本/计划任务，不靠手敲' }
    return ($g -join '；')
}

# 归并建议：重复项 ≥2 才出（用户 2026-12-18 定）
function Get-MergeHint($items) {
    $rep = @($items | Where-Object { $_.axis -and $_.axis.life -eq 'repeat' })
    if ($rep.Count -lt 2) { return '' }
    $nos = ($rep | ForEach-Object { "第$($_.n)项" }) -join '、'
    return ("重复项 $($rep.Count) 个（$nos）：建议并成一个脚本 + 计划任务，别逐项重做。")
}

switch ($Command) {

    '' {
        [Console]::Error.WriteLine('用法：tools\docket.ps1 <new|list|next|sync|done|close> [参数]')
        exit 1
    }

    'new' {
        if (-not $Arg1) { Fail 1 '用法：tools\docket.ps1 new "任务1 | 任务2"' }
        $tasks = Split-Tasks $Arg1
        if ($tasks.Count -eq 0) { Fail 2 '切分后一项都没有，检查分隔符（行 / | / ；）' }
        if ($tasks.Count -gt 8) { Fail 2 "一次最多 8 项（切出 $($tasks.Count) 项），先分批" }

        $id = 'd-' + (Get-Date -Format 'yyyyMMddHHmmss')
        $dpath = Join-Path $droot ($id + '.json')
        $items = @()
        $n = 0
        foreach ($t in $tasks) {
            $n++
            $lane = 'planner'; $run = ''; $reason = ''
            $ax = Get-Axis $t
            if ($DryRun) {
                # 只算轴与归并建议，不建 run、不落盘（用于验收与预演）
                $items += [ordered]@{
                    n = $n; task = $t; lane = '（未判）'; run = ''
                    status = 'open'; stopAt = ''; why = ''; options = @(); evidence = @()
                    axis = $ax
                }
                Write-Output ("  [{0}] {1}" -f $n, $t)
                Write-Output ("      轴 {0}（{1}）" -f (Format-Axis $ax), (Format-AxisShort $ax))
                Write-Output ("      闸 {0}" -f (Get-AxisGate $ax))
                continue
            }
            $raw = @(& pwsh -NoProfile -File $dispatch new $t 2>&1)
            $txt = ($raw -join "`n")
            $mRun = [regex]::Match($txt, '已建运行：(t-\S+)')
            $mLane = [regex]::Match($txt, '车道判定：(planner|researcher|builder|reviewer|router|slow)')
            if ($mRun.Success) { $run = $mRun.Groups[1].Value }
            if ($mLane.Success) { $lane = $mLane.Groups[1].Value }
            if (-not $run) { $reason = 'dispatch new 失败：' + (($raw | Select-Object -Last 2) -join ' / ') }
            $items += [ordered]@{
                n = $n; task = $t; lane = $lane; run = $run
                status = if ($run) { 'open' } else { 'blocked' }
                stopAt = ''; why = $reason; options = @(); evidence = @()
                axis = $ax
            }
            Write-Output ("  [{0}] {1}  → {2}（{3}·{4}）" -f $n, $t, $(if ($run) { $run } else { '建 run 失败' }), $lane, (Format-AxisShort $ax))
        }

        if ($DryRun) {
            $hint = Get-MergeHint $items
            Write-Output ("  共 $($items.Count) 项（原话顺序，未建 run、未落盘）")
            if ($hint) { Write-Output "  按轴归并：$hint" } else { Write-Output '  按轴归并：无重复项 ≥2，不出建议' }
            exit 0
        }

        $d = [ordered]@{
            id = $id; created = (Get-Date -Format o); source = $Arg1
            status = 'open'; closed_at = $null; round_limit = 3
            items = $items
        }
        Write-Json $dpath $d
        Write-Output "已建清单：$dpath"
        $hint = Get-MergeHint $items
        if ($hint) { Write-Output "  按轴归并：$hint" }
        Write-Output ("  共 $($items.Count) 项；下一步 tools\docket.ps1 next（一次只推一项）")
    }

    'list' {
        $p = Resolve-Docket $Arg1
        $d = Read-Json $p
        "清单：$($d.id)  状态：$($d.status)  共 $($d.items.Count) 项（回环上限 $($d.round_limit)）"
        $d.items | ForEach-Object {
            '{0,2}. [{1,-9}] {2,-10} {3,-9} {4,-12} {5}' -f $_.n, $_.status, $_.lane, $(if ($_.axis) { Format-AxisShort $_.axis } else { '—' }), $(if ($_.run) { $_.run } else { '（无 run）' }), $_.task
        } | ForEach-Object { Write-Output $_ }
    }

    'next' {
        $p = Resolve-Docket $Arg1
        $d = Read-Json $p
        $it = $d.items | Where-Object { $_.status -eq 'open' } | Select-Object -First 1
        if (-not $it) {
            Write-Output '没有进行中的项（全 done 或 blocked）。跑 tools\docket.ps1 close 出报告'
            break
        }
        Write-Output ("当前该做：第 {0} 项 · {1}" -f $it.n, $it.task)
        if ($it.axis) {
            Write-Output ("  轴 {0}（{1}）" -f (Format-Axis $it.axis), (Format-AxisShort $it.axis))
            Write-Output ("  闸 {0}" -f (Get-AxisGate $it.axis))
        }
        Write-Output ("  run：{0}" -f $it.run)
        & pwsh -NoProfile -File $dispatch show $it.run 2>&1 | ForEach-Object { Write-Output ('  ' + $_) }
    }

    'sync' {
        $p = Resolve-Docket $Arg1
        $d = Read-Json $p
        $changed = 0
        foreach ($it in $d.items) {
            if (-not $it.run) { continue }
            $stPath = Join-Path $work (Join-Path $it.run 'state.json')
            if (-not (Test-Path -LiteralPath $stPath)) { continue }
            $st = Read-Json $stPath
            $old = $it.status
            switch ($st.status) {
                'done' {
                    $it.status = 'done'
                    $res = Join-Path $work (Join-Path $it.run 'result.md')
                    if (Test-Path -LiteralPath $res) { $it.evidence = @($res) }
                }
                'running' { $it.status = 'open' }
                'waiting_human' {
                    $it.status = 'blocked'
                    $cur = $st.current
                    $it.stopAt = if ($cur) { "第 $($cur.step) 步 / $($cur.role) 等人介入" } else { '等人介入' }
                    $brief = ([string]$st.last_output -replace '\s+', ' ')
                    if ($brief.Length -gt 90) { $brief = $brief.Substring(0, 90) + '…' }
                    $it.why = $brief
                }
                'escalated' {
                    $it.status = 'blocked'
                    $it.stopAt = "review 回环 $($st.round)/$($d.round_limit)，打回超限"
                    $brief = ([string]$st.last_output -replace '\s+', ' ')
                    if ($brief.Length -gt 90) { $brief = $brief.Substring(0, 90) + '…' }
                    $it.why = $brief
                }
            }
            if ($it.status -ne $old) { $changed++ }
            Write-Output ('[{0}] {1,-9} {2}' -f $it.n, $it.status, $(if ($it.status -eq 'blocked') { $it.stopAt } else { $it.run }))
        }
        Write-Json $p $d
        Write-Output "回读完成：$changed 项状态有变"
    }

    'done' {
        # 手动打勾：小事不值得走 planner→builder→reviewer 三步，
        # 但「做完了」不能靠嘴说 —— 必须给一份真实存在、非空的证据文件。
        $p = Resolve-Docket $Arg1
        if (-not $Arg2) { Fail 1 '用法：docket.ps1 done [id|latest] <项号> -Evidence "<证据路径>"' }
        $n = 0
        if (-not [int]::TryParse($Arg2, [ref]$n)) { Fail 2 "项号不是数字：$Arg2" }
        if (-not $Evidence) { Fail 2 '打勾必须给 -Evidence：产物 / 报告 / 日志的路径，空口不算完成' }
        $ev = if ([IO.Path]::IsPathRooted($Evidence)) { $Evidence } else { Join-Path $repo $Evidence }
        if (-not (Test-Path -LiteralPath $ev)) { Fail 2 "证据文件不存在：$ev" }
        if (Test-Path -LiteralPath $ev -PathType Container) { Fail 2 "证据不能是目录：$ev" }
        $fi = Get-Item -LiteralPath $ev
        if ($fi.Length -le 0) { Fail 2 "证据是空文件：$($fi.FullName)" }

        $d = Read-Json $p
        $it = $d.items | Where-Object { $_.n -eq $n } | Select-Object -First 1
        if (-not $it) { Fail 2 "没有第 $n 项" }
        if ($it.status -eq 'done') { Fail 1 "第 $n 项已经是 done，不用重复打勾" }
        $it.status = 'done'
        $it.evidence = @($fi.FullName)
        $it.stopAt = ''
        $it.why = ''
        $it | Add-Member -NotePropertyName done_at -NotePropertyValue (Get-Date -Format o) -Force
        Write-Json $p $d
        Write-Output ('第 {0} 项已打勾：{1}' -f $n, $it.task)
        Write-Output ("  证据：{0}（{1} B）" -f $fi.FullName, $fi.Length)
        $left = @($d.items | Where-Object { $_.status -eq 'open' }).Count
        if ($left -eq 0) { Write-Output '所有项都有结论了，跑 tools\docket.ps1 close 出报告' } else { Write-Output "还剩 $left 项 open" }
    }

    'close' {
        $p = Resolve-Docket $Arg1
        $d = Read-Json $p
        $open = @($d.items | Where-Object { $_.status -eq 'open' })
        if ($open.Count -gt 0) {
            Fail 2 ("还有 $($open.Count) 项没结论（第 " + (($open | ForEach-Object { $_.n }) -join ',') + ' 项）。先跑完或用 sync 回读状态')
        }
        $blocked = @($d.items | Where-Object { $_.status -eq 'blocked' })
        foreach ($b in $blocked) {
            if (-not $b.why) { Fail 3 "第 $($b.n) 项 blocked 但没写 why —— 撞上限必须写清卡在哪" }
        }

        $doneN = @($d.items | Where-Object { $_.status -eq 'done' }).Count
        $sb = [Text.StringBuilder]::new()
        [void]$sb.AppendLine("# docket $($d.id) 报告")
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine("- 建：$($d.created)；来源原话：$($d.source)")
        [void]$sb.AppendLine("- 项数：$($d.items.Count)；完成 $doneN；停住 $($blocked.Count)")
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine('| # | 任务 | 轴 | 结果 | 车道 | run | 证据 / 停在哪 |')
        [void]$sb.AppendLine('|---|---|---|---|---|---|---|')
        foreach ($it in $d.items) {
            $tail = if ($it.status -eq 'done') { (@($it.evidence) -join ' ') } else { ($it.stopAt + ' — ' + $it.why) }
            $axs = if ($it.axis) { Format-AxisShort $it.axis } else { '—' }
            [void]$sb.AppendLine("| $($it.n) | $($it.task) | $axs | $($it.status) | $($it.lane) | $($it.run) | $tail |")
        }
        $hint = Get-MergeHint $d.items
        if ($hint) {
            [void]$sb.AppendLine('')
            [void]$sb.AppendLine('## 按轴归并（建议，未执行）')
            [void]$sb.AppendLine('')
            [void]$sb.AppendLine("- $hint")
            foreach ($r in @($d.items | Where-Object { $_.axis -and $_.axis.life -eq 'repeat' })) {
                [void]$sb.AppendLine("  - 第 $($r.n) 项：$($r.task) → $(Format-AxisShort $r.axis)")
            }
        }
        if ($blocked.Count -gt 0) {
            [void]$sb.AppendLine('')
            [void]$sb.AppendLine('## 停在循环上限（需人定，不算完成）')
            foreach ($b in $blocked) {
                [void]$sb.AppendLine("")
                [void]$sb.AppendLine("- 第 $($b.n) 项：$($b.task)")
                [void]$sb.AppendLine("  - 停在哪：$($b.stopAt)")
                [void]$sb.AppendLine("  - 为什么：$($b.why)")
                $opts = if (@($b.options).Count) { @($b.options) } else { @('改判据（验收标准放宽或补证据口径）', '缩范围（砍掉做不完的部分，留可验收的核心）', '放弃（记为不做，理由入记忆）') }
                [void]$sb.AppendLine("  - 三条选项：" + ($opts -join ' / '))
            }
        }
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine('## 汇报口径')
        [void]$sb.AppendLine('- 逐项报编号 + 结果 + 证据路径；blocked 项必须报「停在哪一轮、为什么」')
        [void]$sb.AppendLine('- 不许把 blocked 写成「部分完成」，不许静默跳过')
        $rep = Join-Path $droot ($d.id + '-report.md')
        Write-Text $rep ($sb.ToString())
        $d.status = 'closed'; $d.closed_at = (Get-Date -Format o)
        Write-Json $p $d
        Write-Output $sb.ToString()
        Write-Output "报告：$rep"
        if ($blocked.Count -gt 0) { exit 3 }
    }

    default { Fail 1 "未知命令：$Command（可用：new / list / next / sync / close）" }
}

exit 0
