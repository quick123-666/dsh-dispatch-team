#Requires -Version 7.0
<#
.SYNOPSIS
  记忆系统的负例测试台：在 %TEMP% 的镜像副本里把东西改坏，看红线是否真拦。

.DESCRIPTION
  为什么不在真仓里做：这些用例故意把核撑过 3.5 KB、删字段、改坏 run.ps1——
  在真相源上做等于自伤。镜像用 robocopy 复制（排除 .git），跑完删目录即回收。

  覆盖：
  - lint 四条红线：核超量（体积/条数）、卷缺字段
  - S16 哈希清单：改坏 mustMatch 一件必须报「哈希清单不符」
  - search 过滤：-Since / -Status / -Topic 三层一致、-CoreOnly、-Raw、-Max 0、词表外状态
  - 索引层：按条件收窄时必须排除（索引行无日期/状态/主题字段）
  - 排序：「已被取代」必须垫底
  - 派单闸：plan=false / 缺 gates / 缺 memory / 假锚点 / 无需配 release 必须 exit 2，合法回执必须推进

.PARAMETER Repo
  真相源仓库根，默认按脚本位置推断（..\repo）。

.PARAMETER Keep
  跑完保留镜像目录，便于手工查看。

.EXAMPLE
  pwsh tools\test-memory.ps1

.OUTPUTS
  退出码：0 全过；1 有用例不过；2 环境缺件。
#>
[CmdletBinding()]
param(
  [string]$Repo = '',
  [switch]$Keep
)

$ErrorActionPreference = 'Stop'
# 本脚本住在 <repo>\tools\，上一层就是仓库根
if (-not $Repo) { $Repo = Split-Path $PSScriptRoot -Parent }
if (-not (Test-Path -LiteralPath (Join-Path $Repo 'run.ps1'))) {
  [Console]::Error.WriteLine("找不到仓库：$Repo（用 -Repo 指定）")
  exit 2
}

$mir = Join-Path $env:TEMP 'dsh-memtest'
if (Test-Path -LiteralPath $mir) { Remove-Item -LiteralPath $mir -Recurse -Force }
robocopy $Repo $mir /E /XD .git /NFL /NDL /NJH /NJS /NP | Out-Null

$global:pass = 0; $global:fail = 0; $global:lastOut = ''
function T($name, $expectCode, $scriptblock) {
  try {
    $out = & $scriptblock 2>&1
    $code = $LASTEXITCODE
    if ($null -eq $code) { $code = 0 }
  } catch { $out = $_.Exception.Message; $code = 999 }
  $ok = ($code -eq $expectCode)
  if ($ok) { $global:pass++ } else { $global:fail++ }
  $global:lastOut = ($out | Out-String)
  [Console]::Out.WriteLine(("{0} {1,-30} 期望={2} 实际={3}" -f $(if ($ok) { 'PASS' } else { 'FAIL' }), $name, $expectCode, $code))
  if (-not $ok) { ($global:lastOut.Trim() -split "`n" | Select-Object -First 4) | ForEach-Object { [Console]::Out.WriteLine('      | ' + $_) } }
}
function Restore($rel) { Copy-Item -LiteralPath (Join-Path $Repo $rel) -Destination (Join-Path $mir $rel) -Force }
function Note($m) { [Console]::Out.WriteLine('      > ' + $m) }

$mMem = Join-Path $mir 'memory'
$core = Join-Path $mMem 'MEMORY.md'
$mLint = Join-Path $mMem 'lint-memory.ps1'
$mSearch = Join-Path $mMem 'search-memory.ps1'
$vol02 = Join-Path $mMem 'archive\2026-12\02-崩溃与事故.md'
$vol03 = Join-Path $mMem 'archive\2026-12\03-路由与闸门.md'

# ---- lint 红线 ----
Add-Content -LiteralPath $core -Value ('<!-- ' + ('填充' * 700) + ' -->') -Encoding UTF8
$null = T 'L1 核超3.5KB' 1 { pwsh -NoProfile -File $mLint }
if ($global:lastOut -match '核超限') { Note '命中「核超限」' }
Restore 'memory\MEMORY.md'

$lines = Get-Content -LiteralPath $vol02 -Encoding UTF8
$idx = ($lines | Select-String -Pattern '^- 结论：' | Select-Object -First 1).LineNumber
$nl = @(); for ($i = 0; $i -lt $lines.Count; $i++) { if ($i -ne ($idx - 1)) { $nl += $lines[$i] } }
Set-Content -LiteralPath $vol02 -Value $nl -Encoding UTF8
$null = T 'L2 卷缺结论字段' 1 { pwsh -NoProfile -File $mLint }
if ($global:lastOut -match '缺「结论：」') { Note '点名到具体条目' }
Restore 'memory\archive\2026-12\02-崩溃与事故.md'

$cl = Get-Content -LiteralPath $core -Encoding UTF8
$dup = ($cl | Where-Object { $_ -match '^-\s' } | Select-Object -First 1)
$firstEntry = -1; $lastEntry = -1
for ($k = 0; $k -lt $cl.Count; $k++) { if ($cl[$k] -match '^-\s') { if ($firstEntry -lt 0) { $firstEntry = $k }; $lastEntry = $k } }
# 不管核现在有几条，都补到 31 条：原先写死「+4 条」，核一瘦身就凑不到超限，用例会假过
# 2026-12-12 条数线 20→30 后，原来补到 22 条不再超限（L3 变成期望 1 / 实际 0 的假红），改为补到 31 条
$out = @()
$out += $cl[0..($firstEntry - 1)]
1..31 | ForEach-Object { $out += $dup }
if ($lastEntry + 1 -lt $cl.Count) { $out += $cl[($lastEntry + 1)..($cl.Count - 1)] }
Set-Content -LiteralPath $core -Value $out -Encoding UTF8
$null = T 'L3 核31条' 1 { pwsh -NoProfile -File $mLint }
if ($global:lastOut -match '条目超限') { Note '命中「条目超限」' }
Restore 'memory\MEMORY.md'

# ---- S16 ----
Add-Content -LiteralPath (Join-Path $mir 'run.ps1') -Value '#' -Encoding UTF8
$null = T 'S16 改坏run.ps1' 1 { pwsh -NoProfile -File (Join-Path $mir 'run.ps1') }
if ($global:lastOut -match '哈希清单不符（S16）') { Note '精确点名到件' }
Restore 'run.ps1'

# ---- search 参数 ----
$null = T 'Q1 -Since 未来→无命中' 1 { pwsh -NoProfile -File $mSearch -Query '哈希' -Since '2026-12-31' }
$null = T 'Q2 多词 AND 半命中→无' 1 { pwsh -NoProfile -File $mSearch -Query '中文路径 不存在的词' }
# 查询词从核里现取（核条目会变，写死「哈希」会随核瘦身失效）：取第一条核结论里的头两个字
$coreProbe = ($dup -replace '^-\s\d{4}-\d{2}-\d{2}\s\[\S+\]\s', '')
$coreProbe = [regex]::Match($coreProbe, '[\u4e00-\u9fa5]{2,4}').Value
$null = T 'Q3 -CoreOnly 只返核' 0 { pwsh -NoProfile -File $mSearch -Query $coreProbe -CoreOnly -Max 3 }
$bad = ($global:lastOut -split "`n" | Where-Object { $_ -match '^\[卷\]|^\[索引\]' }).Count
Note "-CoreOnly 卷/索引行数=$bad（应 0）"
$null = T 'Q4 -Max 0 拒绝' 2 { pwsh -NoProfile -File $mSearch -Query '哈希' -Max 0 }
$null = T 'Q5 -Raw 给原文块' 0 { pwsh -NoProfile -File $mSearch -Query 'e33' -Raw -Max 1 }
Note "-Raw 首条是块=$($global:lastOut -match '### e33')"
$null = T 'Q6 -Status 词表外拒绝' 2 { pwsh -NoProfile -File $mSearch -Query '记忆' -Status '有效' }
$null = T 'Q7 -Topic 对核也生效' 0 { pwsh -NoProfile -File $mSearch -Query '哈希' -Topic 副本 -Max 1 }
$null = T 'Q8 -Topic 不匹配→无命中' 1 { pwsh -NoProfile -File $mSearch -Query '哈希' -Topic 事故 }
$null = T 'Q9 空 Query 拒绝' 2 { pwsh -NoProfile -File $mSearch }

# ---- 已被取代：垫底 + 可筛 ----
Add-Content -LiteralPath $vol03 -Encoding UTF8 -Value @'

### e99 · 旧口径：闸只看放行闸（测试夹具）
- 日期：2026-12-11　状态：已被取代　主题：闸门
- 关键词：闸门/旧口径/夹具
- 结论：旧口径只看 release，现由 gates 四布尔取代
- 原文：测试夹具，非真实记录
'@
Add-Content -LiteralPath $core -Encoding UTF8 -Value '- 2026-12-11 [已被取代] 旧口径只看放行闸 → 03#e99'
$null = T 'Q10 已被取代垫底' 0 { pwsh -NoProfile -File $mSearch -Query '闸' -Max 3 }
$first = (($global:lastOut -split "`n") | Where-Object { $_ -match '^\[核\]|^\[卷\]' } | Select-Object -First 1)
Note "首条=$first（不应是 e99）"
$null = T 'Q11 -Status 已被取代 可筛' 0 { pwsh -NoProfile -File $mSearch -Query '闸' -Status '已被取代' -Max 5 }
Note "只回旧口径=$($global:lastOut -notmatch 'e26')"
Restore 'memory\MEMORY.md'
Copy-Item -LiteralPath (Join-Path $Repo 'memory\archive\2026-12\03-路由与闸门.md') -Destination $vol03 -Force

# ---- 派单闸 ----
$d = Join-Path $mir 'dispatch.ps1'
$null = T 'D1 dispatch new' 0 { pwsh -NoProfile -File $d new '负例测试：验证派单闸' }
$null = T 'D2 dispatch show' 0 { pwsh -NoProfile -File $d show }
$bad1 = Join-Path $mir '_neg_planfalse.json'
$bad2 = Join-Path $mir '_neg_nogates.json'
$good = Join-Path $mir '_neg_ok.json'
'{"status":"ok","output":"闸 没开","evidence_paths":[],"need_from":"","next":"","done":false,"gates":{"plan":false,"entry":true,"work":true,"release":false}}' | Set-Content -LiteralPath $bad1 -Encoding UTF8
'{"status":"ok","output":"闸 缺键","evidence_paths":[],"need_from":"","next":"","done":false}' | Set-Content -LiteralPath $bad2 -Encoding UTF8
'{"status":"ok","output":"闸 方案✔ 接手✔ 动工✔ 放行✔","evidence_paths":[],"need_from":"","next":"builder","done":false,"memory":"04#e41","gates":{"plan":true,"entry":true,"work":true,"release":false}}' | Set-Content -LiteralPath $good -Encoding UTF8
$null = T 'D3 plan=false→打回' 2 { pwsh -NoProfile -File $d submit latest $bad1 }
Note (($global:lastOut -split "`n") | Select-Object -First 1)
$null = T 'D4 缺 gates→打回' 2 { pwsh -NoProfile -File $d submit latest $bad2 }
Note (($global:lastOut -split "`n") | Select-Object -First 1)
$null = T 'D5 合法回执→推进' 0 { pwsh -NoProfile -File $d submit latest $good }
Note (($global:lastOut -split "`n") | Where-Object { $_ -match '已派单|下一步' } | Select-Object -First 1)

# ---- 记忆回写闸（2026-12-12）：回执必须交代 memory，release 只认真锚点 ----
$bad3 = Join-Path $mir '_neg_nomemory.json'
$bad4 = Join-Path $mir '_neg_fakeanchor.json'
$bad5 = Join-Path $mir '_neg_emptymemory.json'
$bad6 = Join-Path $mir '_neg_skiprelease.json'
$skip = Join-Path $mir '_neg_skipok.json'
$gAll = '"gates":{"plan":true,"entry":true,"work":true,"release":true}'
$gNoRel = '"gates":{"plan":true,"entry":true,"work":true,"release":false}'
'{"status":"ok","output":"闸 缺 memory","evidence_paths":[],"need_from":"","next":"","done":false,' + $gAll + '}' | Set-Content -LiteralPath $bad3 -Encoding UTF8
'{"status":"ok","output":"闸 假锚点","evidence_paths":[],"need_from":"","next":"","done":false,"memory":"04#e98",' + $gAll + '}' | Set-Content -LiteralPath $bad4 -Encoding UTF8
'{"status":"ok","output":"闸 空 memory","evidence_paths":[],"need_from":"","next":"","done":false,"memory":"",' + $gAll + '}' | Set-Content -LiteralPath $bad5 -Encoding UTF8
'{"status":"ok","output":"闸 无需+release","evidence_paths":[],"need_from":"","next":"","done":false,"memory":"无需：纯阅读核对没产生新结论",' + $gAll + '}' | Set-Content -LiteralPath $bad6 -Encoding UTF8
'{"status":"ok","output":"闸 无需不 release","evidence_paths":[],"need_from":"","next":"","done":false,"memory":"无需：纯阅读核对没产生新结论",' + $gNoRel + '}' | Set-Content -LiteralPath $skip -Encoding UTF8
$null = T 'D6 缺 memory→打回' 2 { pwsh -NoProfile -File $d submit latest $bad3 }
Note (($global:lastOut -split "`n") | Select-Object -First 1)
$null = T 'D7 假锚点→打回' 2 { pwsh -NoProfile -File $d submit latest $bad4 }
Note (($global:lastOut -split "`n") | Select-Object -First 1)
$null = T 'D8 空 memory→打回' 2 { pwsh -NoProfile -File $d submit latest $bad5 }
Note (($global:lastOut -split "`n") | Select-Object -First 1)
$null = T 'D9 无需+release→打回' 2 { pwsh -NoProfile -File $d submit latest $bad6 }
Note (($global:lastOut -split "`n") | Select-Object -First 1)
$null = T 'D10 无需不 release→推进' 0 { pwsh -NoProfile -File $d submit latest $skip }
Note (($global:lastOut -split "`n") | Where-Object { $_ -match '已派单|下一步' } | Select-Object -First 1)

[Console]::Out.WriteLine('')
[Console]::Out.WriteLine("PASS=$global:pass FAIL=$global:fail")
if (-not $Keep) { Remove-Item -LiteralPath $mir -Recurse -Force -ErrorAction SilentlyContinue }
if ($global:fail -eq 0) { exit 0 } else { exit 1 }