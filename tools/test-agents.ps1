param(
    [string]$Root = (Split-Path -Parent $PSScriptRoot),
    [switch]$SelfTest
)
$ErrorActionPreference = 'Stop'

# 负例台：造坏 AGENTS，验证 check-agents 真会红，且只红在预期那一条。
# 用法：tools\test-agents.ps1 -SelfTest         全部七例
#       tools\test-agents.ps1                  同 -SelfTest（默认）

$checker = Join-Path $PSScriptRoot 'check-agents.ps1'
$srcAgents = Join-Path $Root 'AGENTS.md'
$srcSpec = Join-Path $Root 'control\agents.spec.json'
foreach ($f in @($checker, $srcAgents, $srcSpec)) {
    if (-not (Test-Path -LiteralPath $f)) { Write-Output "缺 $f"; exit 4 }
}

$baseLines = [IO.File]::ReadAllLines($srcAgents, [Text.Encoding]::UTF8)
$baseSpec = [IO.File]::ReadAllText($srcSpec, [Text.Encoding]::UTF8)
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$work = Join-Path $env:TEMP "agents-neg-$stamp"
New-Item -ItemType Directory -Path $work -Force | Out-Null

function New-Case([string]$name, [string[]]$lines, [string]$spec) {
    $dir = Join-Path $work $name
    New-Item -ItemType Directory -Path (Join-Path $dir 'control') -Force | Out-Null
    [IO.File]::WriteAllLines((Join-Path $dir 'AGENTS.md'), $lines, (New-Object System.Text.UTF8Encoding($false)))
    [IO.File]::WriteAllText((Join-Path $dir 'control\agents.spec.json'), $spec, (New-Object System.Text.UTF8Encoding($false)))
    # 指针文件按 spec 路径复制过去，免得 H12-5 抢戏
    $sp = $spec | ConvertFrom-Json
    foreach ($p in @($sp.profiles.current.pointers)) {
        $target = Join-Path $dir $p
        New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force | Out-Null
        $real = Join-Path $Root $p
        if (Test-Path -LiteralPath $real) { Copy-Item -LiteralPath $real -Destination $target -Force }
    }
    # 命令表引用的仓内脚本一并复制（tools 整层 + 根目录 *.ps1 + memory\*.ps1）
    $toolsDir = Join-Path $dir 'tools'
    Copy-Item -LiteralPath (Join-Path $Root 'tools') -Destination $toolsDir -Recurse -Force
    foreach ($f in @(Get-ChildItem -LiteralPath $Root -File -Filter *.ps1)) {
        Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $dir $f.Name) -Force
    }
    $memDir = Join-Path $dir 'memory'
    New-Item -ItemType Directory -Path $memDir -Force | Out-Null
    foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $Root 'memory') -File -Filter *.ps1 -ErrorAction SilentlyContinue)) {
        Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $memDir $f.Name) -Force
    }
    $guardSrc = Join-Path $Root 'control\guard'
    if (Test-Path -LiteralPath $guardSrc) { Copy-Item -LiteralPath $guardSrc -Destination (Join-Path $dir 'control\guard') -Recurse -Force }
    return $dir
}

$cases = @()

# N1 体积：塞到 300 行
$n1 = @($baseLines) + @(1..92 | ForEach-Object { "多余的一行 $_" })
$cases += [pscustomobject]@{ name = 'N1-体积'; dir = (New-Case 'n1' $n1 $baseSpec); expect = 'H12-1' }

# N2 顺序：把 hats 块挪到 gate 前
$gi = 0; $hi = 0
for ($i = 0; $i -lt $baseLines.Count; $i++) {
    if ($baseLines[$i] -match 'BEGIN gate') { $gi = $i }
    if ($baseLines[$i] -match 'BEGIN hats') { $hi = $i }
}
$n2 = @()
$n2 += $baseLines[0..($gi - 1)]
$n2 += $baseLines[$hi..($hi + 30)]
$n2 += $baseLines[$gi..($hi - 1)]
$n2 += $baseLines[($hi + 31)..($baseLines.Count - 1)]
$cases += [pscustomobject]@{ name = 'N2-顺序'; dir = (New-Case 'n2' $n2 $baseSpec); expect = 'H12-2' }

# N3 缺 END：删掉 gate 的 END 标记
$n3 = @($baseLines | Where-Object { $_ -notmatch 'END gate' })
$cases += [pscustomobject]@{ name = 'N3-缺END'; dir = (New-Case 'n3' $n3 $baseSpec); expect = 'H12-2' }

# N4 命令写不存在脚本
$n4 = @($baseLines | ForEach-Object { if ($_ -match '^\|\s*体检') { '| 体检（动手前必跑） | `.\tools\不存在.ps1` |' } else { $_ } })
$cases += [pscustomobject]@{ name = 'N4-假脚本'; dir = (New-Case 'n4' $n4 $baseSpec); expect = 'H12-3' }

# N5 指针行写成纯说明：既没脚本也没 docs 指针
$n5 = @($baseLines | ForEach-Object { if ($_ -match '^\|\s*派单') { '| 派单 | 见说明 |' } else { $_ } })
$cases += [pscustomobject]@{ name = 'N5-假指针'; dir = (New-Case 'n5' $n5 $baseSpec); expect = 'H12-3' }

# N6 必含词：current 档加两条 v2 才有的必含词，考现文
$n6spec = $baseSpec.Replace('"required_tokens": [ "默认三根", "3-Debug", "0-Inbox" ]', '"required_tokens": [ "默认三根", "3-Debug", "0-Inbox", "库里没有这几个字" ]')
$cases += [pscustomobject]@{ name = 'N6-缺必含词'; dir = (New-Case 'n6' $baseLines $n6spec); expect = 'H12-4' }

# N7 指针文件缺：spec 指向一个不存在的文件
$n7spec = $baseSpec.Replace('docs\\控制电脑流程图.md', 'docs\\根本没有这份.md')
$cases += [pscustomobject]@{ name = 'N7-缺指针'; dir = (New-Case 'n7' $baseLines $n7spec); expect = 'H12-5' }

# N8 必含词塞废话：词在，但只出现在一句无动作词的话里
$n8spec = $baseSpec.Replace('"required_tokens": [ "默认三根", "3-Debug", "0-Inbox" ]', '"required_tokens": [ "锚点词" ]')
$n8lines = @($baseLines) + @('锚点词。')
$cases += [pscustomobject]@{ name = 'N8-废话必含词'; dir = (New-Case 'n8' $n8lines $n8spec); expect = 'H12-6' }

# N9 命令表参数全对不上：脚本名对、参数编的
$n9 = @($baseLines | ForEach-Object { if ($_ -match '^\|\s*体检') { '| 体检（动手前必跑） | `.\run.ps1 -Zzzz` |' } else { $_ } })
$cases += [pscustomobject]@{ name = 'N9-假参数'; dir = (New-Case 'n9' $n9 $baseSpec); expect = 'H12-7' }

# N10 指针空壳：文件在，但只有 2 行、还堆着 TODO
$d10 = New-Case 'n10' $baseLines $baseSpec
$cases += [pscustomobject]@{
    name = 'N10-指针空壳'; dir = $d10; expect = 'H12-5'
    prep = { param($dir) [IO.File]::WriteAllText((Join-Path $dir 'docs\命令-全表.md'), "# 命令全表`nTODO TODO TODO`n", (New-Object System.Text.UTF8Encoding($false))) }
}

# N11 陈旧告警：脚本 mtime 推到 8 天后，应只出 [警] H12-8、exit 0
$d11 = New-Case 'n11' $baseLines $baseSpec
$cases += [pscustomobject]@{
    name = 'N11-陈旧告警'; dir = $d11; expect = 'H12-8'; warnOnly = $true
    prep = { param($dir) foreach ($f in @('tools\run.ps1', 'tools\gate.ps1', 'tools\hats.ps1')) { $p = Join-Path $dir $f; if (Test-Path -LiteralPath $p) { (Get-Item -LiteralPath $p).LastWriteTime = (Get-Date).AddDays(8) } } }
}

# 基线：真本必须全绿
$baseOut = @(& pwsh -NoProfile -File $checker -Root $Root -Profile current 2>&1)
$baseCode = $LASTEXITCODE
$fails = @()
if ($baseCode -ne 0) { $fails += "基线不绿：$($baseOut -join ' / ')" }

foreach ($c in $cases) {
    if ($c.prep) { & $c.prep $c.dir }
    $prof = if ($c.profile) { $c.profile } else { 'current' }
    $out = @(& pwsh -NoProfile -File $checker -Root $c.dir -Profile $prof 2>&1)
    $code = $LASTEXITCODE
    $reds = @($out | Where-Object { "$_" -match '^\[红\]' }).Count
    if ($c.warnOnly) {
        $warnHit = @($out | Where-Object { "$_" -match "^\[警\]\s*$([regex]::Escape($c.expect))" }).Count
        if ($code -ne 0) { $fails += "$($c.name)：应 exit 0（警告不拦），实际 $code" }
        elseif ($warnHit -lt 1) { $fails += "$($c.name)：没出 [警] $($c.expect)（原文：$($out -join ' / ')）" }
        elseif ($reds -gt 0) { $fails += "$($c.name)：警告不该红，却红了 $reds 条" }
        Write-Output ("  {0} → {1}" -f $c.name, $(if ($code -eq 0 -and $warnHit -ge 1 -and $reds -eq 0) { "[警] $($c.expect) 且 exit 0 ✓" } else { "异常：exit=$code，警 $warnHit 条，红 $reds 条" }))
        continue
    }
    $hit = @($out | Where-Object { "$_" -match "^\[红\]\s*$([regex]::Escape($c.expect))" }).Count
    if ($code -ne 1) { $fails += "$($c.name)：应 exit 1，实际 $code" }
    elseif ($hit -lt 1) { $fails += "$($c.name)：没红在 $($c.expect)（原文：$($out -join ' / ')）" }
    elseif ($reds -gt 1) { $fails += "$($c.name)：红了 $reds 条，只该红 $($c.expect)" }
    Write-Output ("  {0} → {1}" -f $c.name, $(if ($hit -ge 1 -and $reds -eq 1) { "红在 $($c.expect) ✓" } else { "异常：exit=$code，红 $reds 条" }))
}

if ($fails.Count -gt 0) {
    $fails | ForEach-Object { Write-Output "[红] $_" }
    exit 1
}
Write-Output "[ok] 十一例负例全部按预期红/警、基线绿"
exit 0
