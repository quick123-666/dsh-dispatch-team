# stop.ps1 —— 收尾：留痕 + 提醒回写记忆
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$logDir = Join-Path $root 'logs'
if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }

$raw = ($input | Out-String).Trim()
# 只认 $input（pwsh -File 下管道数据从这里来）。不要用 [Console]::In.ReadToEnd() 兜底：
# 父进程把 stdin 开着且不写数据时它会永远等下去（2026-12-10 实测把脚本挂死两次）。

$done = 0
$tl = Join-Path $logDir 'tool-log.jsonl'
if (Test-Path $tl) {
    $done = (Get-Content $tl -Encoding UTF8 | Where-Object { $_ -match '"ts":' }).Count
}

$mem = Join-Path $root 'memory\MEMORY.md'
$memAge = 'n/a'
if (Test-Path $mem) {
    $memAge = [int]((Get-Date) - (Get-Item $mem).LastWriteTime).TotalMinutes.ToString()
}

$rec = [ordered]@{
    ts          = (Get-Date -Format o)
    tool_calls  = $done
    memory_age_m = $memAge
    note        = 'stop hook'
}
Add-Content -Path (Join-Path $logDir 'sessions.jsonl') -Encoding UTF8 -Value ($rec | ConvertTo-Json -Compress)

Write-Output "收尾：本次工具调用 $done 次；MEMORY.md 最后更新 ${memAge} 分钟前。"
Write-Output "检查三件：产物是否落盘、evidence 路径是否可打开、要不要把新决策写回 memory/MEMORY.md。"
exit 0
