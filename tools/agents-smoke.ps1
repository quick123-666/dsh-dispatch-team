param(
    [string]$Root = (Split-Path -Parent $PSScriptRoot),
    [switch]$Fixtures,
    [switch]$Live
)
# AGENTS.md 冒烟台：只做离线骨架（-Fixtures）。
# 判据：文档里必须按顺序出现这三组事实，缺一条或颠倒就算文档没答上来。
# -Live（真派模型去答）尚未实现，按用户口径先不做。
$ErrorActionPreference = 'Stop'

if ($Live) {
    Write-Output '[skip] -Live 未实现（本轮只做 -Fixtures 离线骨架）'
    exit 0
}
if (-not $Fixtures) {
    Write-Output '用法：agents-smoke.ps1 -Fixtures（离线验判据）'
    exit 1
}

$agents = Join-Path $Root 'AGENTS.md'
if (-not (Test-Path -LiteralPath $agents)) { Write-Output "找不到 AGENTS.md：$agents"; exit 3 }
$txt = [IO.File]::ReadAllText($agents, [Text.Encoding]::UTF8)

$checks = @(
    [pscustomobject]@{
        id = 'S1'; q = '改 mustMatch 之后三步的顺序是什么'
        must = @('-UpdateHash', 'sync.ps1 -Apply', 'push.ps1 -Apply')
        why = '三步顺序写错会先同步旧哈希'
    },
    [pscustomobject]@{
        id = 'S2'; q = '开闸五项是哪五项'
        must = @('任务', '变更面', '验收', '回退', '放行')
        anchor = '五项必须齐全'
        why = '少一项 gate.ps1 begin 就不该放行'
    },
    [pscustomobject]@{
        id = 'S3'; q = '判断类答复为什么要走 reply.ps1'
        must = @('think-guard', 'reply.ps1', 'H10')
        anchor = '出判断'
        why = '绕过脚本就没有自检号、H10 判红'
    }
)

$bad = 0
foreach ($f in $checks) {
    $at = -1; $ok = $true; $miss = @()
    # 有 anchor 时只在这一行里判顺序（全文首次出现会被别的段落带偏）
    $scope = $txt
    if ($f.PSObject.Properties.Name -contains 'anchor' -and $f.anchor) {
        $line = @($txt -split "`r?`n" | Where-Object { $_.Contains($f.anchor) } | Select-Object -First 1)
        if ($line.Count -eq 0) { $bad++; Write-Output ("[红] {0} {1} → 找不到锚句「{2}」" -f $f.id, $f.q, $f.anchor); continue }
        $scope = $line[0]
    }
    foreach ($token in $f.must) {
        $idx = $scope.IndexOf($token, [StringComparison]::Ordinal)
        if ($idx -lt 0) { $ok = $false; $miss += "缺「$token」"; continue }
        if ($idx -lt $at) { $ok = $false; $miss += "「$token」顺序颠倒了" }
        $at = $idx
    }
    if ($ok) { Write-Output "[ok] $($f.id) $($f.q) → 文档按顺序答得上来" }
    else { $bad++; Write-Output ("[红] {0} {1} → {2}（{3}）" -f $f.id, $f.q, ($miss -join '；'), $f.why) }
}

if ($bad -gt 0) { Write-Output "[红] $bad/$($checks.Count) 道固定题没答上来"; exit 1 }
Write-Output "[ok] $($checks.Count)/$($checks.Count) 道固定题按序命中（离线骨架，未派真模型）"
exit 0
