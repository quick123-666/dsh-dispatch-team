<#
  intent.ps1 —— 用户意图盘点（慢线的「越来越懂用户要做什么」输入口，2026-12-13）

  干什么：把四处已经存在的痕迹机械汇总成一份人看的清单，回答「这个人最近到底要什么、我哪里还不懂」。
    1) 闸的放行原话（work\gate\history.jsonl + current.json）——他自己开口要的东西
    2) 高频命中卡（memory\slow\usage.json 的 top）——被反复当成依据的判断
    3) 已取代卡（status: superseded）——曾经的判断，别再当依据用
    4) 检索零命中（memory\_gaps.jsonl 的 q）——问过我但没答上的

  不是什么：不做结论、不自动改卡、不自动进核。它只给素材；哪条算「懂了」得人判。
  用法：
    pwsh tools\intent.ps1              # 出 memory\router\意图盘点-<日期>.md
    pwsh tools\intent.ps1 -Top 12      # 每段多列几条
#>
param(
    [int]$Top = 8
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot -Parent
$utf8 = New-Object System.Text.UTF8Encoding($false)
$today = Get-Date -Format 'yyyy-MM-dd'
$outDir = Join-Path $repo 'memory\router'
if (-not (Test-Path -LiteralPath $outDir)) { New-Item -ItemType Directory -Path $outDir -Force | Out-Null }
$outPath = Join-Path $outDir ("意图盘点-{0}.md" -f $today)

$md = @()
$md += "# 意图盘点 $today"
$md += ''
$md += '四段素材，全是机械汇总。判读在人：哪条算「真懂了」，哪条要补卡、哪条要进核。'
$md += ''

# ── 1. 他自己开口要的（闸的放行原话）
$md += '## 1. 他开口要的（闸的放行原话，近 30 天）'
$approvals = @()
$histPath = Join-Path $repo 'work\gate\history.jsonl'
if (Test-Path -LiteralPath $histPath) {
    foreach ($line in (Get-Content -LiteralPath $histPath -Encoding UTF8)) {
        if (-not $line.Trim()) { continue }
        try { $o = $line | ConvertFrom-Json } catch { continue }
        if (-not $o.approval) { continue }
        $approvals += [pscustomobject]@{ Ts = $o.ts; Task = $o.task; Approval = [string]$o.approval }
    }
}
$curPath = Join-Path $repo 'work\gate\current.json'
if (Test-Path -LiteralPath $curPath) {
    $c = Get-Content -LiteralPath $curPath -Encoding UTF8 -Raw | ConvertFrom-Json
    if ($c.approval -and -not ($approvals | Where-Object { $_.Approval -eq $c.approval })) {
        $approvals += [pscustomobject]@{ Ts = $c.openedAt; Task = $c.task; Approval = [string]$c.approval }
    }
}
$approvals = @($approvals | Sort-Object Ts -Descending | Select-Object -First $Top)
if ($approvals.Count) {
    foreach ($a in $approvals) { $md += ("- {0} · 「{1}」· 任务：{2}" -f $a.Ts, $a.Approval, $a.Task) }
    $md += '- 判读：同一句话反复出现＝他一直在催这件事，别每次当新需求重新方案。'
} else {
    $md += '- 无（还没开过闸，或历史留档从本轮才开始）'
}
$md += ''

# ── 2. 反复被当成依据的判断（高频命中卡）
$md += '## 2. 被反复当成依据的判断（use_score top）'
$usagePath = Join-Path $repo 'memory\slow\usage.json'
$topCards = @()
if (Test-Path -LiteralPath $usagePath) {
    $u = Get-Content -LiteralPath $usagePath -Encoding UTF8 -Raw | ConvertFrom-Json
    $topCards = @($u.top | Sort-Object Score -Descending | Select-Object -First $Top)
}
if ($topCards.Count) {
    foreach ($t in $topCards) { $md += ("- [{0}] 分 {1} · 命中 {2} · 卡间引用 {3} · {4}" -f $t.Id, $t.Score, $t.Hits, $t.Cite, $t.Title) }
    $md += '- 判读：分高说明这条判断在支撑他的工作；如果它跟第 1 段的原话对不上，说明我懂的还偏了。'
} else {
    $md += '- 无（先跑 tools\slow.ps1 daily -Apply）'
}
$md += ''

# ── 3. 已被取代的判断
$md += '## 3. 已被取代的判断（别再拿它当依据）'
$superseded = @()
$cardRoot = Join-Path $repo 'memory\cards'
if (Test-Path -LiteralPath $cardRoot) {
    foreach ($f in (Get-ChildItem -LiteralPath $cardRoot -Recurse -Filter *.md -File)) {
        $txt = [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8)
        if ($txt -match '(?m)^status:\s*superseded') {
            $by = ''
            if ($txt -match '(?m)^superseded_by:\s*(.+)$') { $by = $Matches[1].Trim() }
            $title = $f.BaseName
            if ($txt -match '(?m)^title:\s*(.+)$') { $title = $Matches[1].Trim() }
            $superseded += [pscustomobject]@{ File = $f.BaseName; Title = $title; By = $by }
        }
    }
}
$superseded = @($superseded | Select-Object -First $Top)
if ($superseded.Count) {
    foreach ($s in $superseded) { $md += ("- {0} · 被 {1} 取代" -f $s.Title, ($(if ($s.By) { $s.By } else { '（未写 superseded_by）' }))) }
    $md += '- 判读：这些是「以前这么想、后来改了」的痕迹，正好是「他真正要什么」的变化轨迹。'
} else {
    $md += '- 无'
}
$md += ''

# ── 4. 问过但没答上的（零命中缺口）
$md += '## 4. 问过但没答上的（零命中，含查询摘要）'
$gapRows = @()
$gapPath = Join-Path $repo 'memory\_gaps.jsonl'
if (Test-Path -LiteralPath $gapPath) {
    foreach ($line in (Get-Content -LiteralPath $gapPath -Encoding UTF8)) {
        if (-not $line.Trim()) { continue }
        try { $g = $line | ConvertFrom-Json } catch { continue }
        $gapRows += $g
    }
}
$gq = @($gapRows | Group-Object { if ($_.q) { $_.q } else { $_.qh } } | Sort-Object Count -Descending | Select-Object -First $Top)
if ($gq.Count) {
    foreach ($g in $gq) { $md += ("- 「{0}」× {1}" -f $g.Name, $g.Count) }
    $md += '- 判读：反复问同一个词还没有卡，就是要建的那张卡；待办清单在 memory\router\待补卡-<日期>.md。'
} else {
    $md += '- 无'
}
$md += ''
$md += '---'
$md += ''
$md += '生成：`tools\intent.ps1`（机械汇总，不含结论）。下一步只有两种：补卡走 `memory\router\待补卡-*`，进核走 `tools\slow.ps1 weekly -ApplyCore` 且必须人批。'

[IO.File]::WriteAllText($outPath, (($md -join "`n") + "`n"), $utf8)
Write-Output ("意图盘点：{0}" -f ($outPath.Substring($repo.Length + 1)))
Write-Output ("  审批原话 {0} 条 / 高频卡 {1} 条 / 已取代 {2} 张 / 缺口 {3} 类" -f $approvals.Count, $topCards.Count, $superseded.Count, $gq.Count)
exit 0