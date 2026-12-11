# run.ps1 —— 一键入口：体检 + 打印今日目标
# 用法：pwsh -NoProfile -File .\run.ps1 [-Quiet]
#       pwsh -NoProfile -File .\run.ps1 -UpdateHash   # mustMatch 改完，重登记 control\hash-manifest.json
param(
    [switch]$Quiet,
    [switch]$UpdateHash,
    # 兜住多余/未知参数：参数绑定阶段不能用来判断合法性（S12），先收下再自己判
    [Parameter(ValueFromRemainingArguments = $true)]$Rest
)
if ($Rest) {
    [Console]::Error.WriteLine("未知参数：$($Rest -join ' ')（本脚本只认 -Quiet / -UpdateHash）")
    exit 1
}

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $root

$required = @(
    'dispatch.ps1',
    'control\routing.md',
    'control\roster.md',
    'control\how-we-work.md',
    'control\memory-model.md',
    'agents\planner.md',
    'agents\researcher.md',
    'agents\builder.md',
    'agents\reviewer.md',
    'agents\router.md',
    'control\write-scope.json',
    'RULES.md',
    'skills\research.md',
    'skills\writing.md',
    'skills\design.md',
    'playbooks\content.md',
    'playbooks\product.md',
    'playbooks\growth.md',
    'control\guard\hooks.json',
    'control\guard\session-start.ps1',
    'control\guard\pre-tool-use.ps1',
    'control\guard\post-tool-use.ps1',
    'control\guard\stop.ps1',
    'memory\MEMORY.md',
    'memory\README.md',
    'memory\lint-memory.ps1',
    'memory\search-memory.ps1',
    'memory\archive\INDEX.md',
    'AGENTS.md',
    'control\copies.json'
)

$missing = $required | Where-Object { -not (Test-Path (Join-Path $root $_)) }
if ($missing) {
    Write-Output "缺少 $($missing.Count) 个文件："
    $missing | ForEach-Object { Write-Output "  - $_" }
    exit 1
}

# 跨副本一致性：control\copies.json 里的 mustMatch 文件，各处副本哈希必须一致（S15）
$cfg = $null
try { $cfg = Get-Content (Join-Path $root 'control\copies.json') -Raw -Encoding UTF8 | ConvertFrom-Json } catch { $cfg = $null }

# 哈希清单重登记（S16）：mustMatch 各件的期望值写在 control\hash-manifest.json
if ($UpdateHash) {
    if (-not $cfg -or -not $cfg.mustMatch) { [Console]::Error.WriteLine('copies.json 读不出来或没有 mustMatch，无法重登记'); exit 1 }
    $map = [ordered]@{}
    foreach ($f in @($cfg.mustMatch)) {
        $p = Join-Path $root $f
        if (-not (Test-Path -LiteralPath $p)) { [Console]::Error.WriteLine("缺件，拒绝重登记：$f"); exit 1 }
        $map[$f] = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash
    }
    $man = [ordered]@{
        '$comment'    = 'mustMatch 各件的期望哈希（S16）。改完任一件：在最新那处跑 .\run.ps1 -UpdateHash 重登记 → sync → push。run.ps1 在每个副本都拿自己这 N 件的 SHA256 与这里比对，所以「几处一起改错」也拦得住。'
        algorithm     = 'SHA256'
        generatedAt   = (Get-Date).ToString('yyyy-MM-ddTHH:mm:sszzz')
        generatedFrom = $root
        files         = $map
    }
    $man | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $root 'control\hash-manifest.json') -Encoding UTF8
    Write-Output "已重登记哈希清单：control\hash-manifest.json（$($map.Count) 件，源 $root）"
    exit 0
}

$copyCheck = '（跳过：copies.json 无有效条目）'
try {
    if ($cfg) {
        $must = @($cfg.mustMatch)
        $paths = @($cfg.copies | ForEach-Object { $_.path } | Where-Object { $_ -and (Test-Path $_) })
        if ($must.Count -gt 0 -and $paths.Count -gt 1) {
            $bad = @()
            foreach ($f in $must) {
                $hs = @($paths | ForEach-Object {
                    $p = Join-Path $_ $f
                    if (Test-Path $p) { (Get-FileHash $p -Algorithm SHA256).Hash } else { 'MISSING' }
                } | Select-Object -Unique)
                if ($hs.Count -gt 1) { $bad += $f }
            }
            if ($bad) {
                Write-Output "副本不一致（S15）：$($bad -join ', ') —— 改了要各处同步后比对哈希"
                exit 1
            }
            $copyCheck = "副本一致（$($paths.Count) 处 × $($must.Count) 文件）"
        }
    }
} catch {
    $copyCheck = '（跳过：copies.json 解析失败）'
}

# 哈希清单核对（S16）：本副本这 N 件必须等于登记值——抓「几处一起改错」与「清单过期」
$manCheck = '（跳过：未读到 copies.json）'
if ($cfg -and $cfg.mustMatch) {
    $manPath = Join-Path $root 'control\hash-manifest.json'
    if (-not (Test-Path -LiteralPath $manPath)) {
        Write-Output '缺 control\hash-manifest.json（S16）：在最新那处跑 .\run.ps1 -UpdateHash 生成'
        exit 1
    }
    try {
        $man = Get-Content -LiteralPath $manPath -Raw -Encoding UTF8 | ConvertFrom-Json
        $badMan = @()
        foreach ($f in @($cfg.mustMatch)) {
            $p = Join-Path $root $f
            if (-not (Test-Path -LiteralPath $p)) { $badMan += "$f（缺件）"; continue }
            $reg = ($man.files.PSObject.Properties | Where-Object { $_.Name -eq $f } | Select-Object -First 1).Value
            if (-not $reg) { $badMan += "$f（清单没登记）"; continue }
            if ($reg -ne (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash) { $badMan += $f }
        }
        if ($badMan) {
            Write-Output "哈希清单不符（S16）：$($badMan -join ', ') —— 改完在这处跑 .\run.ps1 -UpdateHash 重登记，再 sync + push"
            exit 1
        }
        $manCheck = "相符（$(@($cfg.mustMatch).Count) 件）"
    } catch {
        Write-Output "哈希清单解析失败（S16）：$($_.Exception.Message)"
        exit 1
    }
}

# 记忆体检（M1）：核 / 卷 / 索引四条红线 + 块头字段 + 锚点可解析
$memCheck = '（跳过：无 memory\lint-memory.ps1）'
$memLint = Join-Path $root 'memory\lint-memory.ps1'
if (Test-Path -LiteralPath $memLint) {
    $memOut = & pwsh -NoProfile -File $memLint 2>&1
    if ($LASTEXITCODE -ne 0) {
        Write-Output ($memOut -join "`n")
        Write-Output '记忆体检不过（M1）：核超 3.5 KB 就降级进卷，卷超 12 KB 就按主题拆——口径见 memory\README.md'
        exit 1
    }
    $memCheck = '记忆体检通过（核/卷/索引四项红线）'
}

if (-not $Quiet) {
    Write-Output "=== 体检通过（$($required.Count) 项齐全）==="
    Write-Output "副本校验：$copyCheck"
    Write-Output "哈希清单：$manCheck"
    Write-Output "记忆体检：$memCheck"
    foreach ($d in 'logs','memory\planner','memory\researcher','memory\builder','memory\reviewer','memory\router') {
        $p = Join-Path $root $d
        if (-not (Test-Path $p)) { New-Item -ItemType Directory -Path $p -Force | Out-Null }
    }
    & (Join-Path $root 'control\guard\session-start.ps1')
    Write-Output ""
    Write-Output "下一步：本次目标写 memory\<角色>\ 或 work\（核只放结论，不放待办），再按 control\routing.md 判车道。"
} else {
    Write-Output "ok"
}
exit 0
