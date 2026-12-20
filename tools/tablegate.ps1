#Requires -Version 7.0
<#
.SYNOPSIS
  错例闸：动某张表/文件之前，先把这张表历史上最严重的错例摆到眼前。
.DESCRIPTION
  真源 control\table-pitfalls.json，按表分组登记真实错例；每条必须绑一条现在能跑的判据
  （只写「注意 XX」的条目进不了库，-SelfTest 会红）。
  与工作牌（tools\workcard.ps1）分工：工作牌管「这轮任务的同类错」，本闸管「这张表的结构性错」。
  用法：
    pwsh tools\tablegate.ps1 -Target run.ps1                # 取 TOP3；有高危未 -Ack → exit 3
    pwsh tools\tablegate.ps1 -Target AGENTS.md -Ack "已读"   # 核对完高危再放行
    pwsh tools\tablegate.ps1 -List                          # 列出已登记的表
    pwsh tools\tablegate.ps1 -SelfTest                      # 清单自检（含两条负例）
    pwsh tools\tablegate.ps1 -Target run.ps1 -Json          # 机读（gate.ps1 begin 用）
  退出码：0 干净或已确认 / 1 清单坏了或用法错 / 2 该表没登记（不阻断，只提示） / 3 有高危未确认
#>
param(
    [string]$Target = '',
    [string]$Ack = '',
    [switch]$List,
    [switch]$SelfTest,
    [switch]$Json,
    [string]$DataPath = ''
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
if (-not $DataPath) { $DataPath = Join-Path $repo 'control\table-pitfalls.json' }
$utf8 = New-Object System.Text.UTF8Encoding($false)
$sevRank = @{ '高' = 3; '中' = 2; '低' = 1 }

function Norm([string]$t) { return ($t.Trim().ToLowerInvariant().Replace('/', '\')) }

function Get-Data([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    return (Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json)
}

# 清单校验：结构与「判据必须能跑」两条硬规矩
function Test-Data([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return @{ ok = $false; msgs = @("缺清单文件：$path") } }
    $d = $null
    try { $d = Get-Data $path } catch { return @{ ok = $false; msgs = @("JSON 解析失败：$($_.Exception.Message)") } }
    if ($null -eq $d -or -not @($d.tables).Count) { return @{ ok = $false; msgs = @('清单里没有 tables 条目') } }
    $msgs = @()
    $ids = @{}
    $aliasSeen = @{}
    foreach ($t in @($d.tables)) {
        $tn = [string]$t.target
        if (-not $tn.Trim()) { $msgs += '有表缺 target'; continue }
        if (-not @($t.pitfalls).Count) { $msgs += "${tn}：没有错例（空表不许进清单）" }
        foreach ($a in @($t.aliases)) {
            if (-not $a) { continue }
            $ak = (Norm ([string]$a))
            if ($aliasSeen.ContainsKey($ak)) { $msgs += "alias 重复：$a（$tn 与 $($aliasSeen[$ak])）" } else { $aliasSeen[$ak] = $tn }
        }
        foreach ($p in @($t.pitfalls)) {
            $id = [string]$p.id
            foreach ($f in 'id', 'severity', 'error', 'check', 'evidence') {
                if (-not ([string]$p.$f).Trim()) { $msgs += "${tn}：错例缺 $f" }
            }
            if ($id) { if ($ids.ContainsKey($id)) { $msgs += "错例编号重复：$id" } else { $ids[$id] = $true } }
            if ([string]$p.severity -and -not $sevRank.ContainsKey([string]$p.severity)) { $msgs += "${id} 的 severity 只能是 高/中/低（收到 '$($p.severity)'）" }
            if ([string]$p.check -and ([string]$p.check -notmatch '(\.ps1|pwsh|powershell)')) { $msgs += "${id} 的 check 不是可执行判据（要含 .ps1 / pwsh）" }
        }
    }
    return @{ ok = ($msgs.Count -eq 0); msgs = $msgs }
}

function Find-Table($data, [string]$q) {
    foreach ($t in @($data.tables)) {
        if ((Norm ([string]$t.target)) -eq $q) { return $t }
        foreach ($a in @($t.aliases)) { if ($a -and (Norm ([string]$a)) -eq $q) { return $t } }
        $leaf = ((Norm ([string]$t.target)).Split('\')[-1])
        if ($q.Contains('\') -and $leaf -eq $q.Split('\')[-1]) { return $t }
    }
    return $null
}

function Write-RunState($table, [int]$total, [int]$high, [bool]$acked, [int]$code) {
    try {
        $dir = Join-Path $repo 'work\tablegate'
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $st = [ordered]@{
            target = [string]$table.target; total = $total; high = $high; acked = $acked
            at = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); exit = $code
        }
        [IO.File]::WriteAllText((Join-Path $dir '_last.json'), (($st | ConvertTo-Json -Depth 3) -replace "`r`n", "`n") + "`n", $utf8)
    } catch { [Console]::Error.WriteLine("写运行记录失败（不影响结论）：$($_.Exception.Message)") }
}

if ($SelfTest) {
    $ok = 0; $bad = 0
    $r = Test-Data $DataPath
    if ($r.ok) { $ok++; Write-Output 'PASS 清单结构（target/错例/编号/判据齐全）' }
    else { $bad++; Write-Output 'FAIL 清单结构'; $r.msgs | ForEach-Object { Write-Output ('      | ' + $_) } }

    # 正例：run.ps1 表必须留着「帽映射两份真源」那条（删了就等于把事故记忆抹了）
    $d = $null
    try { $d = Get-Data $DataPath } catch { $d = $null }
    $has = $false
    if ($d) {
        foreach ($t in @($d.tables)) {
            if ((Norm ([string]$t.target)) -eq 'run.ps1') {
                if (@($t.pitfalls | Where-Object { [string]$_.error -match '帽' }).Count) { $has = $true }
            }
        }
    }
    if ($has) { $ok++; Write-Output 'PASS run.ps1 表保留帽映射错例' }
    else { $bad++; Write-Output 'FAIL run.ps1 表缺帽映射错例（P-RUN-01 被删了？）' }

    $tmp = Join-Path $env:TEMP ('pitfalls-neg-' + [guid]::NewGuid().ToString('N') + '.json')
    try {
        $txt = [IO.File]::ReadAllText($DataPath, [Text.Encoding]::UTF8)
        # 负例 1：判据被清空（变成口号）→ 自检必须红
        [IO.File]::WriteAllText($tmp, ($txt -replace '"check":\s*"[^"]*"', '"check": ""'), $utf8)
        $r1 = Test-Data $tmp
        if (-not $r1.ok -and (($r1.msgs -join ' ') -match 'check')) { $ok++; Write-Output 'PASS 负例：判据清空 → 红' }
        else { $bad++; Write-Output 'FAIL 负例：判据清空却没报' }
        # 负例 2：编号重复 → 自检必须红
        [IO.File]::WriteAllText($tmp, ($txt -replace '"id":\s*"P-RUN-02"', '"id": "P-RUN-01"'), $utf8)
        $r2 = Test-Data $tmp
        if (-not $r2.ok -and (($r2.msgs -join ' ') -match '编号重复')) { $ok++; Write-Output 'PASS 负例：编号重复 → 红' }
        else { $bad++; Write-Output 'FAIL 负例：编号重复却没报' }
    } finally {
        if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force }
    }
    Write-Output ''
    Write-Output ("PASS=$ok FAIL=$bad")
    if ($bad -eq 0) { exit 0 } else { exit 1 }
}

if ($List) {
    try { $d = Get-Data $DataPath } catch { [Console]::Error.WriteLine("清单解析失败：$($_.Exception.Message)"); exit 1 }
    if (-not $d) { [Console]::Error.WriteLine("缺清单：$DataPath"); exit 1 }
    Write-Output "错例闸清单：$($DataPath)"
    foreach ($t in @($d.tables)) {
        $hi = @($t.pitfalls | Where-Object { [string]$_.severity -eq '高' }).Count
        Write-Output ("  {0,-28} {1} 条（高危 {2}）" -f [string]$t.target, @($t.pitfalls).Count, $hi)
    }
    exit 0
}

if (-not $Target.Trim()) {
    [Console]::Error.WriteLine('用法：tools\tablegate.ps1 -Target <表>（-List 看已登记的表；-SelfTest 自检清单）')
    exit 1
}

$data = $null
try { $data = Get-Data $DataPath } catch { [Console]::Error.WriteLine("清单解析失败：$($_.Exception.Message)"); exit 1 }
if (-not $data) { [Console]::Error.WriteLine("缺清单：$DataPath（先补 control\table-pitfalls.json）"); exit 1 }

$table = Find-Table $data (Norm $Target)
if (-not $table) {
    $known = (@($data.tables | ForEach-Object { [string]$_.target }) -join '、')
    if ($Json) {
        Write-Output ((@{ target = $Target; registered = $false; message = "该表没登记（已登记：$known）" } | ConvertTo-Json -Depth 3 -Compress))
    } else {
        Write-Output "错例闸：'$Target' 没登记（不阻断）——已登记的表：$known"
        Write-Output '→ 这张表以前没栽过（或者还没写进清单）；要纳入就给它加一条「错例 + 能跑的判据」'
    }
    exit 2
}

$total = @($table.pitfalls).Count
$sorted = @($table.pitfalls | Sort-Object -Property @{ Expression = { $sevRank[[string]$_.severity] }; Descending = $true }, @{ Expression = { [string]$_.id } })
$top = @($sorted | Select-Object -First 3)
$high = @($top | Where-Object { [string]$_.severity -eq '高' }).Count
$acked = [bool]$Ack.Trim()
$code = if ($high -gt 0 -and -not $acked) { 3 } else { 0 }

Write-RunState $table $total $high $acked $code

if ($Json) {
    $obj = [ordered]@{
        target = [string]$table.target; total = $total; high = $high; acked = $acked; exit = $code
        top    = @($top | ForEach-Object {
                [ordered]@{ id = [string]$_.id; severity = [string]$_.severity; error = [string]$_.error; check = [string]$_.check; evidence = [string]$_.evidence }
            })
    }
    Write-Output (($obj | ConvertTo-Json -Depth 5 -Compress))
    exit $code
}

Write-Output ("错例闸：{0} —— 登记 {1} 条，取 TOP{2}（高危 {3}）" -f [string]$table.target, $total, $top.Count, $high)
$i = 0
foreach ($p in $top) {
    $i++
    Write-Output ("  {0} [{1}] {2}" -f $i, [string]$p.severity, [string]$p.error)
    Write-Output ("     判据：{0}" -f [string]$p.check)
    Write-Output ("     证据：{0}" -f [string]$p.evidence)
}
if ($high -gt 0 -and -not $acked) {
    Write-Output ''
    Write-Output ("→ 有 {0} 条高危未确认：逐条核对判据，确认后加 -Ack `"已读`" 再跑（本闸在此停下，exit 3）" -f $high)
    exit 3
}
if ($high -gt 0) { Write-Output '' ; Write-Output ("→ 高危 {0} 条已确认（-Ack `"{1}`"），放行" -f $high, $Ack.Trim()) }
else { Write-Output '' ; Write-Output '→ 无高危，放行' }
exit 0
