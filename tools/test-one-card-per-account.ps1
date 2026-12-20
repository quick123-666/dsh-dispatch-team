# test-one-card-per-account.ps1 —— 判据：一人一卡，两个账号各写各的，不撞车
#
# 用法：pwsh -NoProfile -File .\tools\test-one-card-per-account.ps1
# 退出码：0 全过 / 1 有用例不过
#
# 为什么要有这条：2026-12-12 定了「多账号不撞车」的两条腿——
#   ① 写入侧带账号键（test-account-isolation.ps1 管）
#   ② 一人一卡：每个账号一份 card_dir + 一个端口（这条管）
# 撞车的真因是 SQLite WAL 单写者：两个进程写同一个 card.db 就 database is locked。
# 一人一卡把「同库并发写」变成「两库各写各的」，从根上消除撞车。
#
# 这里不碰生产库：造两份临时副本卡，各起一个服务，验证
#   · 两个服务同时在跑、都能写
#   · 各写各的库（互不看见对方的记忆）
#   · 租约互相独立（各自 holder_id 不同）
param(
    [string]$CardRoot = '',
    [string]$Python = '',
    [int]$PortA = 8851,
    [int]$PortB = 8852
)

$ErrorActionPreference = 'Stop'
$fail = 0
function Check($name, $ok, $detail) {
    if ($ok) { Write-Output ("  [PASS] {0} —— {1}" -f $name, $detail) }
    else { Write-Output ("  [FAIL] {0} —— {1}" -f $name, $detail); $script:fail++ }
}

# 解释器怎么找（不硬编码本机路径 —— 硬编码会让脱敏副本残留绝对路径，换机器也失效）。
# 优先级：-Python 传入 > PATH 里的 python。
if (-not $Python) {
    $pyCmd = Get-Command python -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($pyCmd) { $Python = $pyCmd.Source }
    else {
        Write-Output '  [FAIL] 找不到 python：请用 -Python 指定解释器，或把 python 加进 PATH'
        exit 1
    }
}

# 卡仓库位置怎么找（不硬编码本机路径 —— 硬编码会让脱敏副本残留绝对路径，
# 而且换机器就失效）。优先级：环境变量 WHALE_CARD_DIR > 常见位置探测。
function Resolve-CardRoot {
    if ($env:WHALE_CARD_DIR -and (Test-Path (Join-Path $env:WHALE_CARD_DIR 'card.db'))) { return $env:WHALE_CARD_DIR }
    $cands = @(
        '<CARD_REPO>'
    )
    foreach ($c in $cands) { if (Test-Path (Join-Path $c 'card.db')) { return (Resolve-Path $c).Path } }
    return $null
}

if (-not $CardRoot) {
    $CardRoot = Resolve-CardRoot
    if (-not $CardRoot) { Write-Output '  [FAIL] 找不到卡仓库（设 WHALE_CARD_DIR）'; exit 1 }
}
Write-Output '=== 一人一卡判据（临时副本，不碰生产库）==='

if (-not (Test-Path $Python)) { Write-Output "  [FAIL] 找不到 python：$Python"; exit 1 }
if (-not (Test-Path (Join-Path $CardRoot 'card.db'))) { Write-Output "  [FAIL] 生产库不在 $CardRoot"; exit 1 }

# ---- 造两份临时卡 ----
$tmpRoot = Join-Path $env:TEMP ("oncard_" + [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())
New-Item -ItemType Directory -Path $tmpRoot -Force | Out-Null
$py = @"
import os, sys, shutil, json
root = sys.argv[1]
tmp = sys.argv[2]
sys.path.insert(0, os.path.join(root, 'tests'))
from _cardcopy import copy_card_db
out = []
for name in ('acctA', 'acctB'):
    d = os.path.join(tmp, name)
    os.makedirs(d, exist_ok=True)
    db = os.path.join(d, 'card.db')
    copy_card_db(os.path.join(root, 'card.db'), db)
    # 每张卡自己的身份文件（锚/租约由服务自己建，不带过来）
    for f in ('identity.json', 'anchor.key', 'anchor.json'):
        s = os.path.join(root, f)
        if os.path.exists(s):
            shutil.copy2(s, os.path.join(d, f))
    # 租约文件**不能拷**：真卡的 WRITER-LEASE.json 会被副本继承，
    # 副本启动时 lease_held → 直接只读，两张卡都写不了。
    # 这正是「一人一卡」的接法要点：卡目录要干净，租约由服务自己建。
    # token 也要自己的（副本卡的 qq_state/api_token.txt）
    os.makedirs(os.path.join(d, 'qq_state'), exist_ok=True)
    shutil.copy2(os.path.join(root, 'qq_state', 'api_token.txt'),
                 os.path.join(d, 'qq_state', 'api_token.txt'))
    out.append(d)
print(json.dumps(out))
"@
$pyFile = Join-Path $tmpRoot 'mk.py'
Set-Content -LiteralPath $pyFile -Value $py -Encoding UTF8
$dirs = (& $Python $pyFile $CardRoot $tmpRoot) | ConvertFrom-Json
$dirA = $dirs[0]; $dirB = $dirs[1]
Write-Output "  卡A: $dirA"
Write-Output "  卡B: $dirB"

$procs = @()
try {
    # ---- 起两个服务 ----
    foreach ($pair in @(@($dirA, $PortA), @($dirB, $PortB))) {
        $d = $pair[0]; $port = $pair[1]
        $p = Start-Process -FilePath $Python -ArgumentList '-X', 'utf8', 'mind_server.py', '--port', "$port", '--db', (Join-Path $d 'card.db') `
            -WorkingDirectory $CardRoot -WindowStyle Hidden -PassThru
        $procs += $p
    }
    Start-Sleep -Seconds 12

    # ---- 两个服务都活着、各自拿到自己的库 ----
    $hA = $null; $hB = $null
    try { $hA = Invoke-RestMethod "http://127.0.0.1:$PortA/health" -TimeoutSec 15 } catch { }
    try { $hB = Invoke-RestMethod "http://127.0.0.1:$PortB/health" -TimeoutSec 15 } catch { }

    Check '卡A服务活着' ($hA -ne $null -and $hA.ok) ("port $PortA ok=" + $hA.ok)
    Check '卡B服务活着' ($hB -ne $null -and $hB.ok) ("port $PortB ok=" + $hB.ok)

    if ($hA -and $hB) {
        Check '卡A不是只读' (-not $hA.readonly) ("readonly=" + $hA.readonly + " reason=" + $hA.readonly_reason)
        Check '卡B不是只读' (-not $hB.readonly) ("readonly=" + $hB.readonly + " reason=" + $hB.readonly_reason)
        Check '两卡各写各的库' ($hA.db -ne $hB.db) ("A=" + $hA.db + " B=" + $hB.db)
        Check '租约互相独立' ($hA.lease.holder_id -ne $hB.lease.holder_id) ("A=" + $hA.lease.holder_id + " B=" + $hB.lease.holder_id)
        Check '两卡都能写（write_gate=writer）' ($hA.write_gate.mode -eq 'writer' -and $hB.write_gate.mode -eq 'writer') ("A=" + $hA.write_gate.mode + " B=" + $hB.write_gate.mode)
    }

    # ---- 两张卡各写一条，验证互不看见 ----
    # token 从各自卡目录取（副本卡有自己的 qq_state/api_token.txt）
    $tokenA = (Get-Content (Join-Path $dirA 'qq_state\api_token.txt') -Raw).Trim()
    $tokenB = (Get-Content (Join-Path $dirB 'qq_state\api_token.txt') -Raw).Trim()
    $stamp = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    $textA = "一人一卡判据A $stamp"
    $textB = "一人一卡判据B $stamp"

    $rA = Invoke-RestMethod -Method Post -Uri "http://127.0.0.1:$PortA/remember" `
        -Headers @{ 'X-Whale-Token' = $tokenA } -ContentType 'application/json' `
        -Body (@{ text = $textA; source = 'probe-oncard' } | ConvertTo-Json) -TimeoutSec 20
    $rB = Invoke-RestMethod -Method Post -Uri "http://127.0.0.1:$PortB/remember" `
        -Headers @{ 'X-Whale-Token' = $tokenB } -ContentType 'application/json' `
        -Body (@{ text = $textB; source = 'probe-oncard' } | ConvertTo-Json) -TimeoutSec 20

    Check '卡A写入成功' ($rA.ok -eq $true -and $rA.mem_id) ("mem_id=" + $rA.mem_id)
    Check '卡B写入成功' ($rB.ok -eq $true -and $rB.mem_id) ("mem_id=" + $rB.mem_id)

    # A 卡里不该有 B 的那条（/recall 是 POST，要 token）
    $foundB = $false
    try {
        $recA = Invoke-RestMethod -Method Post -Uri "http://127.0.0.1:$PortA/recall" `
            -Headers @{ 'X-Whale-Token' = $tokenA } -ContentType 'application/json' `
            -Body (@{ query = $textB; top_k = 10 } | ConvertTo-Json) -TimeoutSec 20
        foreach ($it in @($recA.hits)) {
            if ($it.text -and $it.text -like "*$textB*") { $foundB = $true }
        }
    } catch { Write-Output ("  (recall 探针出错：{0})" -f $_.Exception.Message) }
    Check '卡A看不见卡B写的记忆' (-not $foundB) ("B样本出现在A的召回里=" + $foundB)

    # 并发写：两个服务同时打，各 5 次，看有没有 database is locked
    $lockErr = 0
    $jobs = @()
    foreach ($i in 1..5) {
        $jobs += Start-Job -ScriptBlock {
            param($url, $token, $text)
            try {
                $r = Invoke-RestMethod -Method Post -Uri $url -Headers @{ 'X-Whale-Token' = $token } `
                    -ContentType 'application/json' -Body (@{ text = $text; source = 'probe-concurrent' } | ConvertTo-Json) -TimeoutSec 25
                if (-not $r.ok) { "FAIL: $($r.error)" } else { "ok" }
            } catch { "FAIL: $($_.Exception.Message)" }
        } -ArgumentList "http://127.0.0.1:$PortA/remember", $tokenA, "并发A-$i-$stamp"
    }
    foreach ($i in 1..5) {
        $jobs += Start-Job -ScriptBlock {
            param($url, $token, $text)
            try {
                $r = Invoke-RestMethod -Method Post -Uri $url -Headers @{ 'X-Whale-Token' = $token } `
                    -ContentType 'application/json' -Body (@{ text = $text; source = 'probe-concurrent' } | ConvertTo-Json) -TimeoutSec 25
                if (-not $r.ok) { "FAIL: $($r.error)" } else { "ok" }
            } catch { "FAIL: $($_.Exception.Message)" }
        } -ArgumentList "http://127.0.0.1:$PortB/remember", $tokenB, "并发B-$i-$stamp"
    }
    $results = @($jobs | Wait-Job | Receive-Job)
    $jobs | Remove-Job -Force
    $bad = @($results | Where-Object { $_ -ne 'ok' })
    Check '两卡并发各写5次全部成功（无 locked）' ($bad.Count -eq 0) ("失败 $($bad.Count) 条：" + ($bad -join ' | '))
}
finally {
    foreach ($p in $procs) { try { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue } catch { } }
    Start-Sleep -Seconds 2
    try { Remove-Item $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue } catch { }
}

if ($fail -gt 0) {
    Write-Output ''
    Write-Output "结论：FAIL（$fail 项不过）"
    exit 1
}
Write-Output ''
Write-Output '结论：OK'
exit 0
