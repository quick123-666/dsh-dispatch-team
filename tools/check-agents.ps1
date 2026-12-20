param(
    [string]$Root = (Split-Path -Parent $PSScriptRoot),
    [ValidateSet('current', 'v2')]
    [string]$Profile = 'current',
    [switch]$DryRun,
    [switch]$AsJson
)
$ErrorActionPreference = 'Stop'
$enc = New-Object System.Text.UTF8Encoding($false)

function Emit([string]$tag, [bool]$ok, [string]$why) {
    [pscustomobject]@{ tag = $tag; ok = $ok; why = $why }
}

$agents = Join-Path $Root 'AGENTS.md'
$specPath = Join-Path $Root 'control\agents.spec.json'
if (-not (Test-Path -LiteralPath $agents)) { Write-Output "找不到 AGENTS.md：$agents"; exit 3 }
if (-not (Test-Path -LiteralPath $specPath)) { Write-Output "找不到 spec：$specPath"; exit 2 }

$spec = (Get-Content -LiteralPath $specPath -Raw -Encoding UTF8 | ConvertFrom-Json).profiles.$Profile
if (-not $spec) { Write-Output "spec 里没有 profile：$Profile"; exit 2 }

# 新参数缺省值：老 spec 缺这些键时按「不判」处理，不炸
$minSent = if ($null -ne $spec.min_sentence_len) { [int]$spec.min_sentence_len } else { 0 }
$actions = if ($spec.action_words) { @($spec.action_words) } else { @() }
$ptrMinLines = if ($null -ne $spec.pointers_min_lines) { [int]$spec.pointers_min_lines } else { 0 }
$ptrMaxTodo = if ($null -ne $spec.pointers_max_todo) { [int]$spec.pointers_max_todo } else { 999 }
$staleDays = if ($null -ne $spec.stale_days) { [int]$spec.stale_days } else { 0 }

$raw = [IO.File]::ReadAllText($agents, [Text.Encoding]::UTF8)
$lines = $raw -split "`r?`n"
$results = @()
$warns = @()

# H12-1 体积
$lineCount = ($lines | Measure-Object).Count
$byteCount = (Get-Item -LiteralPath $agents).Length
$ok1 = ($lineCount -le [int]$spec.max_lines) -and ($byteCount -le [int]$spec.max_bytes)
$results += Emit 'H12-1' $ok1 ("{0} 行 / {1} B（上限 {2} / {3}）" -f $lineCount, $byteCount, $spec.max_lines, $spec.max_bytes)

# H12-2 四块成对且顺序固定
$pos = @()
$blockOk = $true
$blockWhy = @()
foreach ($b in $spec.blocks) {
    $bLine = 0; $eLine = 0
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match "BEGIN $([regex]::Escape($b))") { if ($bLine -eq 0) { $bLine = $i + 1 } }
        if ($lines[$i] -match "END $([regex]::Escape($b))") { $eLine = $i + 1 }
    }
    if ($bLine -eq 0 -or $eLine -eq 0) { $blockOk = $false; $blockWhy += "缺 $b 块标记"; continue }
    if ($eLine -le $bLine) { $blockOk = $false; $blockWhy += "$b 块 END 在 BEGIN 之前" }
    $pos += [pscustomobject]@{ name = $b; at = $bLine }
}
for ($k = 1; $k -lt $pos.Count; $k++) {
    if ($pos[$k].at -le $pos[$k - 1].at) { $blockOk = $false; $blockWhy += ("$($pos[$k].name) 应在 $($pos[$k - 1].name) 之后") }
}
$why2 = if ($blockWhy.Count -gt 0) { $blockWhy -join '；' } else { '顺序 gate→hats→memory-core→handoff' }
$results += Emit 'H12-2' $blockOk $why2

# H12-3 命令表：第 2 列非空；命令能 resolve 到真实脚本；指针以 docs\ 开头
$tblStart = -1; $tblEnd = $lines.Count
for ($i = 0; $i -lt $lines.Count; $i++) {
    if ($tblStart -lt 0 -and $lines[$i] -match '^##\s*命令') { $tblStart = $i; continue }
    if ($tblStart -ge 0 -and $i -gt $tblStart -and $lines[$i] -match '^##\s') { $tblEnd = $i; break }
}
$cmdOk = $true
$cmdWhy = @()
$parsed = @()
$rows = @()
if ($tblStart -lt 0) { $cmdOk = $false; $cmdWhy += '找不到「## 命令」节' }
else {
    for ($i = $tblStart + 1; $i -lt $tblEnd; $i++) {
        $line = $lines[$i]
        if ($line -notmatch '^\s*\|') { continue }
        $cells = $line.Split('|')
        if ($cells.Count -lt 3) { continue }
        $purpose = $cells[1].Trim()
        $cell = $cells[2].Trim()
        if ($purpose -match '^-+$' -or $cell -match '^-+$') { continue }
        if ($purpose -eq '目的') { continue }
        if (-not $cell) { $cmdOk = $false; $cmdWhy += "第 $($i + 1) 行第 2 列为空"; continue }
        $scriptHits = @([regex]::Matches($cell, '(?i)([A-Za-z0-9_\\\.\-]+\.ps1)') | ForEach-Object { $_.Groups[1].Value })
        $uniq = @($scriptHits | Select-Object -Unique)
        $parsed += ("L{0}  {1}  →  {2}" -f ($i + 1), $purpose, ($uniq -join ', '))
        $rows += [pscustomobject]@{ line = ($i + 1); purpose = $purpose; cell = $cell; scripts = $uniq }
        if ($uniq.Count -eq 0) {
            if ($cell -notmatch 'docs\\') { $cmdOk = $false; $cmdWhy += "第 $($i + 1) 行既没有脚本也没有 docs 指针" }
            continue
        }
        foreach ($s in $uniq) {
            $rel = $s -replace '/', '\'
            if ($rel -match '^docs\\') { continue }
            if (@($spec.external_ok) -contains (Split-Path -Leaf $rel)) { continue }
            $abs = Join-Path $Root $rel
            if (-not (Test-Path -LiteralPath $abs)) { $cmdOk = $false; $cmdWhy += ("第 {0} 行 resolve 不到 {1}" -f ($i + 1), $rel) }
        }
    }
}
$why3 = if ($cmdWhy.Count -gt 0) { $cmdWhy -join '；' } else { "命令表 $($parsed.Count) 行均可解析" }
$results += Emit 'H12-3' $cmdOk $why3

if ($DryRun) {
    Write-Output "命令表解析（$Profile）：$($parsed.Count) 行"
    $parsed | ForEach-Object { Write-Output "  $_" }
    $results | ForEach-Object { Write-Output ("  [{0}] {1} {2}" -f $($_.tag), $(if($_.ok){'ok'}else{'红'}), $_.why) }
    exit 0
}

# 句子切分（H12-6 与 H12-7 共用）
$sentences = @($raw -split '[。！？；\r\n]+' | ForEach-Object { $_.Trim() } | Where-Object { $_ })

# H12-4 必含词（原判据：出现在全文即可）
$tokOk = $true; $tokWhy = @()
foreach ($t in @($spec.required_tokens)) {
    if ($t -and $raw -notmatch [regex]::Escape($t)) { $tokOk = $false; $tokWhy += "缺「$t」" }
}
$why4 = if ($tokWhy.Count -gt 0) { $tokWhy -join '；' } else { '必含词齐全' }
$results += Emit 'H12-4' $tokOk $why4

# H12-5 指针文件：存在 + 行数够 + TODO 不超
$pOk = $true; $pWhy = @()
foreach ($p in @($spec.pointers)) {
    $abs = Join-Path $Root $p
    if (-not (Test-Path -LiteralPath $abs)) { $pOk = $false; $pWhy += "缺 $p"; continue }
    $pl = @([IO.File]::ReadAllLines($abs, [Text.Encoding]::UTF8))
    if ($ptrMinLines -gt 0 -and $pl.Count -lt $ptrMinLines) { $pOk = $false; $pWhy += ("{0} 只有 {1} 行（下限 {2}）" -f $p, $pl.Count, $ptrMinLines) }
    $todo = @($pl | Where-Object { $_ -match 'TODO|TBD|待填|占位' }).Count
    if ($todo -gt $ptrMaxTodo) { $pOk = $false; $pWhy += ("{0} 有 {1} 处 TODO/待填（上限 {2}）" -f $p, $todo, $ptrMaxTodo) }
}
$why5 = if ($pWhy.Count -gt 0) { $pWhy -join '；' } else { '指针文件齐全、行数够、无空壳' }
$results += Emit 'H12-5' $pOk $why5

# H12-6 必含词必须出现在「有动作词且够长」的句子里
$s6Ok = $true; $s6Why = @()
foreach ($t in @($spec.required_tokens)) {
    if (-not $t) { continue }
    $hit = @($sentences | Where-Object { $_.Contains($t) })
    if ($hit.Count -eq 0) { continue }   # 缺词已由 H12-4 判红，这里不重复
    $good = @($hit | Where-Object {
            $s = $_
            ($s.Length -ge $minSent) -and (@($actions | Where-Object { $s.Contains($_) }).Count -gt 0)
        })
    if ($good.Count -eq 0) {
        $s6Ok = $false
        $minLen = (@($hit | ForEach-Object { $_.Length } | Measure-Object -Minimum).Minimum)
        $s6Why += ("「{0}」只出现在 {1} 句短句/无动作句里（最短 {2} 字，要求 ≥{3} 字且含动作词）" -f $t, $hit.Count, $minLen, $minSent)
    }
}
$why6 = if ($s6Why.Count -gt 0) { $s6Why -join '；' } else { '必含词均落在有效句里' }
$results += Emit 'H12-6' $s6Ok $why6

# H12-7 命令表引用的脚本，行里出现的 -参数 至少一个在该脚本 param 里
$p7Ok = $true; $p7Why = @()
foreach ($r in $rows) {
    $pm = @([regex]::Matches($r.cell, '(?<![\w-])-([A-Za-z][A-Za-z0-9]*)') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
    if ($pm.Count -eq 0) { continue }
    $scriptParams = @()
    $checked = 0
    foreach ($s in $r.scripts) {
        $rel = $s -replace '/', '\'
        if ($rel -match '^docs\\') { continue }
        if (@($spec.external_ok) -contains (Split-Path -Leaf $rel)) { continue }
        $abs = Join-Path $Root $rel
        if (-not (Test-Path -LiteralPath $abs)) { continue }
        $checked++
        $txt = [IO.File]::ReadAllText($abs, [Text.Encoding]::UTF8)
        $scriptParams += @([regex]::Matches($txt, '(?<![\w-])-([A-Za-z][A-Za-z0-9]*)') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
    }
    if ($checked -eq 0) { continue }   # 全是仓外脚本（sync/push/status），不判
    $inter = @($pm | Where-Object { $scriptParams -contains $_ })
    if ($inter.Count -eq 0) {
        $p7Ok = $false
        $p7Why += ("第 {0} 行（{1}）写的参数 {2} 在其脚本里一个都找不到" -f $r.line, $r.purpose, (($pm | ForEach-Object { '-' + $_ }) -join ' '))
    }
}
$why7 = if ($p7Why.Count -gt 0) { $p7Why -join '；' } else { '命令表参数与脚本 param 对得上' }
$results += Emit 'H12-7' $p7Ok $why7

# H12-8 陈旧告警（只警告）：脚本 mtime 比 AGENTS.md 最后一次提交晚 stale_days 天以上
# 有 .git 用提交时间；副本没有 .git 时退 AGENTS.md 的 mtime（否则副本上这条永远不触发）
if ($staleDays -gt 0) {
    $docTime = $null
    if (Test-Path -LiteralPath (Join-Path $Root '.git')) {
        try {
            $epoch = (& git -C $Root log -1 --format=%ct -- AGENTS.md 2>$null | Select-Object -First 1)
            if ($epoch -match '^\d+$') { $docTime = [DateTimeOffset]::FromUnixTimeSeconds([long]$epoch).LocalDateTime }
        } catch { $docTime = $null }
    }
    if (-not $docTime) { $docTime = (Get-Item -LiteralPath $agents).LastWriteTime }
    if ($docTime) {
        $deadline = $docTime.AddDays($staleDays)
        foreach ($r in $rows) {
            foreach ($s in $r.scripts) {
                $rel = $s -replace '/', '\'
                if ($rel -match '^docs\\') { continue }
                $abs = Join-Path $Root $rel
                if (-not (Test-Path -LiteralPath $abs)) { continue }
                $mt = (Get-Item -LiteralPath $abs).LastWriteTime
                if ($mt -gt $deadline) { $warns += ("第 {0} 行引用的 {1} 在 {2:MM-dd HH:mm} 改过，比 AGENTS.md 提交晚 {3:N0} 天" -f $r.line, $rel, $mt, ($mt - $docTime).TotalDays) }
            }
        }
    }
}
$why8 = if ($warns.Count -gt 0) { ($warns | Select-Object -Unique) -join '；' } else { '无陈旧引用' }

$bad = @($results | Where-Object { -not $_.ok })
if ($AsJson) {
    $out = [ordered]@{
        profile = $Profile; ok = ($bad.Count -eq 0)
        fails = @($bad | ForEach-Object { $_.tag + ' ' + $_.why })
        warns = @($warns | Select-Object -Unique)
    }
    Write-Output ($out | ConvertTo-Json -Depth 4)
} else {
    foreach ($r in $results) { Write-Output ("[{0}] {1} {2}" -f $(if ($r.ok) { 'ok' } else { '红' }), $r.tag, $r.why) }
    if ($warns.Count -gt 0) { Write-Output ("[警] H12-8 " + $why8) } else { Write-Output "[ok] H12-8 $why8" }
}
if ($bad.Count -gt 0) { exit 1 }
exit 0
