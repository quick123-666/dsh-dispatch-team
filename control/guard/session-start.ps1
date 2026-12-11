# session-start.ps1 —— 开局加载目标与上次进度
# 本脚本的 stdout 会被宿主注入会话上下文，所以只打印必要内容。
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Set-Location $root

Write-Output "=== dsh-dispatch-team 开局加载 ==="

$roster = Join-Path $root 'control\roster.md'
if (Test-Path $roster) {
    $n = (Select-String -Path $roster -Pattern '^\|\s*(planner|researcher|builder|reviewer|router)\s*\|' -AllMatches).Count
    Write-Output "团队：$n 个角色（planner/researcher/builder/reviewer/router）"
}

$routing = Join-Path $root 'control\routing.md'
if (Test-Path $routing) {
    $rows = (Select-String -Path $routing -Pattern '^\|\s*[1-5]\s*\|').Count
    Write-Output "路由表：$rows 条车道；兜底=planner；回环上限=3"
}

$mem = Join-Path $root 'memory\MEMORY.md'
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

exit 0
