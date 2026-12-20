# session-start.ps1 —— 开局加载目标与上次进度
# 本脚本的 stdout 会被宿主注入会话上下文，所以只打印必要内容。
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Set-Location $root

Write-Output "=== dsh-dispatch-team 开局加载 ==="

$roster = Join-Path $root 'control\roster.md'
if (Test-Path $roster) {
    $n = (Select-String -Path $roster -Pattern '^\|\s*(planner|researcher|builder|wire|reviewer|router|slow)\s*\|' -AllMatches).Count
    Write-Output "团队：$n 个角色（planner/researcher/builder/wire/reviewer/router/slow）"
}

$routing = Join-Path $root 'control\routing.md'
if (Test-Path $routing) {
    $rows = (Select-String -Path $routing -Pattern '^\|\s*[1-9]\s*\|').Count
    Write-Output "路由表：$rows 条车道；兜底=planner；回环上限=3"
}

$mem = Join-Path $root 'memory\home.md'
if (Test-Path $mem) {
    $text = Get-Content $mem -Raw -Encoding UTF8
    $m = [regex]::Match($text, '(?ms)^## 当前目标\s*(.*?)^## ')
    if ($m.Success -and $m.Groups[1].Value.Trim()) {
        Write-Output "当前目标：$($m.Groups[1].Value.Trim())"
    }
    $t = [regex]::Match($text, '(?ms)^## 待办\s*(.*)$')
    if ($t.Success -and $t.Groups[1].Value.Trim()) {
        Write-Output "待办：$($t.Groups[1].Value.Trim())"
    }
}

$last = Join-Path $root 'logs\sessions.jsonl'
if (Test-Path $last) {
    $line = Get-Content $last -Tail 1 -Encoding UTF8
    if ($line) { Write-Output "上次收尾：$line" }
}

Write-Output "纪律：路由只住 control\routing.md；判不出就问一个问题；done 需产物+reviewer pass+证据可打开。"

# 会话级快线（2026-12-14）：会话开始记一条事件，但距上一条 ≥6 小时才记——快线是流水不是心跳，
# 一小时开五次会话不该写五条。这条事件没有用户原话，fast-log 会显式标「原话缺口」。
# 用 $env:DSH_FAST_GAP_HOURS 可临时改阈值，$env:DSH_NO_SESSION_EVENT=1 可整条关掉（测试用）。
try {
    $fl = Join-Path $root 'tools\fast-log.ps1'
    $fastRoot = Join-Path $root 'memory\fast'
    if ((Test-Path $fl) -and (Test-Path $fastRoot) -and -not $env:DSH_NO_SESSION_EVENT) {
        $gap = if ($env:DSH_FAST_GAP_HOURS) { [double]$env:DSH_FAST_GAP_HOURS } else { 6 }
        $lastEv = Get-ChildItem -LiteralPath $fastRoot -Recurse -File -Filter 'f*.md' -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
        $hours = if ($lastEv) { ((Get-Date) - $lastEv.LastWriteTime).TotalHours } else { [double]::MaxValue }
        if ($hours -ge $gap) {
            $brief = "会话开始（距上条快线 $([math]::Round($hours, 1)) 小时）"
            & $fl -Add $brief -Topic 会话 -Source '会话开始' *> $null
        }
    }
} catch {
    [Console]::Error.WriteLine("会话快线登记失败（不影响开局）：$($_.Exception.Message)")
}

exit 0
