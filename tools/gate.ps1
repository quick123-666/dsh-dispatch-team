<#
.SYNOPSIS
  先闸后做的机械记录：开闸 / 收尾 / 校验 / 打印。
.DESCRIPTION
  真源：work\gate\current.json（一个任务一份，覆盖式；不放 memory\，那不是结论）。
  注入：AGENTS.md 的 <!-- BEGIN gate --> 块，每轮随 AGENTS 进上下文，所以「当前任务 + 放行原话」
        每一轮都在眼前，不靠记性。
  用法：
    pwsh tools\gate.ps1 begin -Task "…" -Change "AGENTS.md;run.ps1" -Verify "run.ps1 退出码" -Rollback "…" -Approval "用户原话"
    pwsh tools\gate.ps1 release -ExitCode 0
    pwsh tools\gate.ps1 check      # AGENTS 块与 current.json 不一致 → exit 1（run.ps1 的 M4 调它）
    pwsh tools\gate.ps1 show
#>
param(
    [Parameter(Mandatory = $true)][ValidateSet('begin', 'release', 'check', 'show')][string]$Action,
    [string]$Task = '',
    [string]$Change = '',
    [string]$Verify = '',
    [string]$Rollback = '',
    [string]$Approval = '',
    [int]$ExitCode = 0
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
        "- 放行：「$($s.approval)」",
        $(if ($s.status -eq 'open') { '- 收尾：（未收尾，改完必须先 release 再提交）' } else { "- 收尾：$($s.releasedAt)，验收 exit=$($s.verifyExit)" }),
        $end
    )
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
        $s = [ordered]@{
            task = $Task; change = $Change; verify = $Verify; rollback = $Rollback; approval = $Approval;
            status = 'open'; openedAt = (Get-Date -Format 'yyyy-MM-dd HH:mm'); releasedAt = ''; verifyExit = $null
        }
        Write-Text $statePath (($s | ConvertTo-Json -Depth 3) + "`n")
        Sync-Block ([pscustomobject]$s)
        Write-Output "已开闸：$Task（变更面 $Change）"
        exit 0
    }
    'release' {
        $s = Get-State
        if (-not $s) { [Console]::Error.WriteLine('没有闸记录，先 begin'); exit 2 }
        if ($s.status -ne 'open') { [Console]::Error.WriteLine("当前闸不是 open（是 $($s.status)），不重复收尾"); exit 2 }
        $s.status = 'released'
        $s.releasedAt = (Get-Date -Format 'yyyy-MM-dd HH:mm')
        $s.verifyExit = $ExitCode
        Write-Text $statePath (($s | ConvertTo-Json -Depth 3) + "`n")
        Sync-Block $s
        Write-Output "已收尾：$($s.task)（验收 exit=$ExitCode）"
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