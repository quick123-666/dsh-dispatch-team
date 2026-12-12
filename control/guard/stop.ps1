# stop.ps1 —— 收尾：留痕 + 提醒回写记忆
#
# 两种调用方式：
#   1) 手动：pwsh -NoProfile -File .\control\guard\stop.ps1
#   2) 自动：PowerShell 退出时由 profile 触发（见 ~\Documents\PowerShell\profile.ps1 的挂接块）
#      每次 pwsh 退出都会来一次 —— 所以必须有去重，否则一次会话能写十几行。
#
# 2026-12-12 接线：原版只落 sessions.jsonl 但不提醒、也没人调它（logs\sessions.jsonl 长期不存在）。
# 现在补三件：默认落盘 + 去重 + 任何异常都吞掉（收尾脚本不许把别人的 shell 退出搞坏）。
[CmdletBinding()]
param(
    [int]$MinIntervalSeconds = 300,
    [switch]$Quiet,
    [switch]$Force,
    [string]$Trigger = 'manual'
)

$ErrorActionPreference = 'Stop'
try {
    $root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    $logDir = Join-Path $root 'logs'
    if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
    $sess = Join-Path $logDir 'sessions.jsonl'

    # 去重：一次会话里 pwsh 会起很多子进程，每个退出都来一次，只留第一条
    if (-not $Force -and (Test-Path -LiteralPath $sess)) {
        $last = Get-Content -LiteralPath $sess -Tail 1 -Encoding UTF8 -ErrorAction SilentlyContinue
        if ($last) {
            try {
                $t = [datetime]::Parse(($last | ConvertFrom-Json).ts)
                if (((Get-Date) - $t).TotalSeconds -lt $MinIntervalSeconds) { return }
            } catch { /* 坏行不挡事，继续写新记录 */ }
        }
    }

    # 2026-12-12：不再读 $input。父进程把 stdin 开着不关时，`$input | Out-String` 会一直等 EOF
    # —— 实测 pwsh -NoProfile -File stop.ps1 -Force 直接挂死（同一个坑 2026-12-10 在 Console::In 上踩过）。
    # 收尾只需要「有没有 payload」这件事本身，不需要字节数，索性不读。
    $hasPayload = $MyInvocation.ExpectingInput

    $calls = 0
    $tl = Join-Path $logDir 'tool-log.jsonl'
    if (Test-Path -LiteralPath $tl) {
        $calls = (Get-Content -LiteralPath $tl -Encoding UTF8 | Where-Object { $_ -match '"ts":' }).Count
    }

    $mem = Join-Path $root 'memory\home.md'
    $memAge = -1
    if (Test-Path -LiteralPath $mem) { $memAge = [int]((Get-Date) - (Get-Item -LiteralPath $mem).LastWriteTime).TotalMinutes }

    $volNewest = ''
    $arc = Join-Path $root 'memory\cards'
    if (Test-Path -LiteralPath $arc) {
        $v = Get-ChildItem -LiteralPath $arc -Recurse -File -Filter '*.md' -ErrorAction SilentlyContinue |
             Where-Object { $_.Name -ne 'INDEX.md' -and $_.Name -notlike '*.bak-*' } |
             Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($v) { $volNewest = $v.LastWriteTime.ToString('yyyy-MM-dd HH:mm') }
    }

    $rec = [ordered]@{
        ts           = (Get-Date -Format o);
        trigger      = $Trigger;
        conv_id      = [string]$env:MCP_VM_CONVERSATION_ID;
        host         = 'doubao-desktop';
        tool_calls   = $calls;
        memory_age_m = $memAge;
        vol_newest   = $volNewest;
        had_payload  = [bool]$hasPayload;
        note         = 'stop hook'
    }
    Add-Content -LiteralPath $sess -Value ($rec | ConvertTo-Json -Compress) -Encoding UTF8

    if (-not $Quiet) {
        Write-Output "收尾：工具调用 $calls 次；核 home.md 最后更新 $memAge 分钟前；最新卷改动 $volNewest。"
        Write-Output "检查三件：产物是否落盘、evidence 路径是否可打开、要不要把新决策写回 memory（一张新卡 + 核里一行指针）。"
        Write-Output "已记一笔：$sess"
    }
} catch {
    if (-not $Quiet) { Write-Output "收尾脚本内部出错（已忽略，不影响退出）：$($_.Exception.Message)" }
}
return
