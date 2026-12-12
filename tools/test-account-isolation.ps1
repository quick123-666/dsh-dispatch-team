# test-account-isolation.ps1 —— 判据：多账号模式下不同账号的写入落到不同 about_uid
#
# 用法：pwsh -NoProfile -File .\tools\test-account-isolation.ps1
# 退出码：0 全过 / 1 有用例不过
#
# 为什么要有这条：2026-12-12 加了账号键（body.account / X-Whale-Account 头）。
# 「代码里写了 account 参数」不等于「写进库了」——必须实测落库的 about_uid 值。
# 判别力自检：把账号键去掉，这三条必须变红。
param(
    [string]$CardUrl = 'http://127.0.0.1:8848',
    [string]$DbPath = ''
)

$ErrorActionPreference = 'Stop'
$fail = 0
function Say($m) { Write-Output $m }
function Check($name, $ok, $detail) {
    if ($ok) { Write-Output ("  [PASS] {0} —— {1}" -f $name, $detail) }
    else { Write-Output ("  [FAIL] {0} —— {1}" -f $name, $detail); $script:fail++ }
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

Say '=== 多账号写入隔离判据 ==='


# --- 前置：服务在跑 ---
try {
    $h = Invoke-RestMethod "$CardUrl/health" -TimeoutSec 10
} catch {
    Say "  [FAIL] 服务不可达：$($_.Exception.Message)"
    exit 1
}
if ($h.readonly) {
    Say "  [FAIL] 卡只读（$($h.readonly_reason)）—— 写不进去，测不了"
    exit 1
}
Say ("  服务 ok：memories={0} lease.mine={1}" -f $h.memories, $h.lease.mine)

# --- 取 token（写入口要鉴权） ---
$cardRoot = Resolve-CardRoot
if (-not $cardRoot) { Say '  [FAIL] 找不到卡仓库（设 WHALE_CARD_DIR 指向含 card.db 的目录）'; exit 1 }
if (-not $DbPath) { $DbPath = Join-Path $cardRoot 'card.db' }
$token = ''
$tokenFile = Join-Path $cardRoot 'qq_state\api_token.txt'
if (Test-Path $tokenFile) { $token = (Get-Content $tokenFile -Raw).Trim() }
if (-not $token) {
    Say '  [FAIL] 取不到 api_token，跳过（写入会被 401 拒）'
    exit 1
}

$stamp = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
$rnd = Get-Random -Minimum 100000 -Maximum 999999
$acctA = "acct-A-$stamp-$rnd"
$acctB = "acct-B-$stamp-$rnd"
# 文本必须每轮都不一样：卡有语义去重，重复文本会命中旧行并返回旧 mem_id
# （第一版就栽在这：探针标 dead 后去重照样命中，判据变红但代码没坏）
$textA = "账号隔离判据样本A $stamp $rnd xqz"
$textB = "账号隔离判据样本B $stamp $rnd ypw"

# --- 写入：两个不同账号 ---
$hdrA = @{ 'X-Whale-Token' = $token; 'X-Whale-Account' = $acctA }
$hdrB = @{ 'X-Whale-Token' = $token; 'X-Whale-Account' = $acctB }

$rA = Invoke-RestMethod -Method Post -Uri "$CardUrl/remember" -Headers $hdrA `
    -ContentType 'application/json' -Body (@{ text = $textA; source = 'probe-account' } | ConvertTo-Json) -TimeoutSec 15
$rB = Invoke-RestMethod -Method Post -Uri "$CardUrl/remember" -Headers $hdrB `
    -ContentType 'application/json' -Body (@{ text = $textB; source = 'probe-account' } | ConvertTo-Json) -TimeoutSec 15

Check '账号A写入成功' ($rA.ok -eq $true -and $rA.mem_id) ("mem_id=" + $rA.mem_id)
Check '账号B写入成功' ($rB.ok -eq $true -and $rB.mem_id) ("mem_id=" + $rB.mem_id)

# --- 读库核对 about_uid ---
$py = "$env:USERPROFILE\.minimax\workspace\wcvenv\Scripts\python.exe"
if (-not (Test-Path $py)) { $py = 'python' }
$code = @"
import sqlite3, sys, json
db = sys.argv[1]
ids = [int(sys.argv[2]), int(sys.argv[3])]
con = sqlite3.connect('file:' + db.replace('\\\\','/') + '?mode=ro', uri=True)
out = []
for i in ids:
    r = con.execute('SELECT id, about_uid, speaker, source FROM mem WHERE id=?', (i,)).fetchone()
    out.append(list(r) if r else None)
print(json.dumps(out, ensure_ascii=False))
"@
$tmp = Join-Path $env:TEMP 'acct_probe.py'
Set-Content -LiteralPath $tmp -Value $code -Encoding UTF8
$raw = & $py $tmp $DbPath $rA.mem_id $rB.mem_id
$rows = $raw | ConvertFrom-Json

Check '账号A落库 about_uid 等于所带账号' ($rows[0] -and $rows[0][1] -eq $acctA) ("about_uid=" + $rows[0][1])
Check '账号B落库 about_uid 等于所带账号' ($rows[1] -and $rows[1][1] -eq $acctB) ("about_uid=" + $rows[1][1])
Check '两个账号 about_uid 不相同' ($rows[0] -and $rows[1] -and $rows[0][1] -ne $rows[1][1]) ("A=" + $rows[0][1] + " B=" + $rows[1][1])

# --- 清理：把探针样本删掉，别污染卡 ---
$del = @"
import sqlite3, sys
db = sys.argv[1]
ids = [int(sys.argv[2]), int(sys.argv[3])]
con = sqlite3.connect(db)
for i in ids:
    con.execute('DELETE FROM mem WHERE id=?', (i,))
con.commit()
print('cleaned')
"@
$tmp2 = Join-Path $env:TEMP 'acct_clean.py'
Set-Content -LiteralPath $tmp2 -Value $del -Encoding UTF8
& $py $tmp2 $DbPath $rA.mem_id $rB.mem_id | Out-Null
Say "  已清理探针：mem_id $($rA.mem_id) / $($rB.mem_id)（真删（去重会命中标 dead 的旧行））"

if ($fail -gt 0) {
    Write-Output ""
    Write-Output "结论：FAIL（$fail 项不过）"
    exit 1
}
Write-Output ""
Write-Output '结论：OK'
exit 0
