#Requires -Version 7.0
<#
.SYNOPSIS
  记忆系统的负例测试台：在 %TEMP% 的镜像副本里把东西改坏，看红线是否真拦。

.DESCRIPTION
  为什么不在真仓里做：这些用例故意把核撑过 3.5 KB、删卡里的段、造重复 alias——
  在真相源上做等于自伤。镜像用 robocopy 复制（排除 .git），跑完删目录即回收。

  覆盖（2026-12-12 记忆改「一卡一条」后重写）：
  - 核：体积 / 条数
  - 卡：单卡体积、缺 frontmatter 字段、缺内容段、alias 重复、本机路径形状、死链、superseded 缺 superseded_by
  - 索引：过期（-Check）
  - S16 哈希清单：改坏 mustMatch 一件必须报「哈希清单不符」
  - 错例闸（tools\tablegate.ps1）：未登记的表放行（2）/ 高危未确认（3）/ -Ack 放行（0）/ 自检（0）/ 判据清空必须红
  - search：-Since / -Status / -Topic / -CoreOnly / -Raw / -Max 0 / 空 Query / 已被取代标注
  - 派单闸：plan=false / 缺 gates / 缺 memory / 假锚点 / 空 memory / 无需配 release → exit 2；合法回执 → 推进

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
$homePath = Join-Path $mMem 'home.md'
$mLint = Join-Path $mMem 'lint-memory.ps1'
$mSearch = Join-Path $mMem 'search-memory.ps1'
$cardsDir = Join-Path $mMem 'cards\2026-12'
$firstCard = (Get-ChildItem -LiteralPath $cardsDir -File -Filter '*.md' | Where-Object { (Select-String -LiteralPath $_.FullName -Pattern '^card_id: e33$' -Quiet) } | Select-Object -First 1)
if (-not $firstCard) { [Console]::Error.WriteLine("镜像里找不到 e33 卡片：$cardsDir"); exit 2 }
# 相对路径自己拼（不能用 $env:TEMP 长度去切 FullName：TEMP 可能是 8.3 短路径，长度对不上）
$cardRel = 'memory\cards\' + $firstCard.Directory.Name + '\' + $firstCard.Name

# ---- lint：核 ----
Add-Content -LiteralPath $homePath -Value ('<!-- ' + ('填充' * 700) + ' -->') -Encoding UTF8
$null = T 'L1 核超3.5KB' 1 { pwsh -NoProfile -File $mLint }
if ($global:lastOut -match '核超限') { Note '命中「核超限」' }
Restore 'memory\home.md'

$cl = Get-Content -LiteralPath $homePath -Encoding UTF8
$dup = ($cl | Where-Object { $_ -match '^-\s' } | Select-Object -First 1)
$firstEntry = -1; $lastEntry = -1
for ($k = 0; $k -lt $cl.Count; $k++) { if ($cl[$k] -match '^-\s') { if ($firstEntry -lt 0) { $firstEntry = $k }; $lastEntry = $k } }
# 不管核现在几条，都补到 31 条（条数线 30，2026-12-12 起）
$out = @()
$out += $cl[0..($firstEntry - 1)]
1..31 | ForEach-Object { $out += $dup }
if ($lastEntry + 1 -lt $cl.Count) { $out += $cl[($lastEntry + 1)..($cl.Count - 1)] }
Set-Content -LiteralPath $homePath -Value $out -Encoding UTF8
$null = T 'L2 核31条' 1 { pwsh -NoProfile -File $mLint }
if ($global:lastOut -match '条目超限') { Note '命中「条目超限」' }
Restore 'memory\home.md'

# 核里同一锚点出现两次 → 该合并成一行（2026-12-12 全面测试抓到 e51 被两条核行指向）
$cl = Get-Content -LiteralPath $homePath -Encoding UTF8
$firstEntry = -1; $lastEntry = -1
for ($k = 0; $k -lt $cl.Count; $k++) { if ($cl[$k] -match '^-\s') { if ($firstEntry -lt 0) { $firstEntry = $k }; $lastEntry = $k } }
$out = @()
$out += $cl[0..$lastEntry]
$out += $cl[$firstEntry]
if ($lastEntry + 1 -lt $cl.Count) { $out += $cl[($lastEntry + 1)..($cl.Count - 1)] }
Set-Content -LiteralPath $homePath -Value $out -Encoding UTF8
$null = T 'L2b 核同锚点重复' 1 { pwsh -NoProfile -File $mLint }
if ($global:lastOut -match '同一锚点重复') { Note '点名到锚点' }
Restore 'memory\home.md'

# ---- lint：卡片 ----
Add-Content -LiteralPath $firstCard.FullName -Value ('<!-- ' + ('填充' * 1400) + ' -->') -Encoding UTF8
$null = T 'L3 单卡超4KB' 1 { pwsh -NoProfile -File $mLint }
if ($global:lastOut -match '单卡超限') { Note '命中「单卡超限」' }
Restore $cardRel

$ct = [IO.File]::ReadAllText($firstCard.FullName, [Text.Encoding]::UTF8)
[IO.File]::WriteAllText($firstCard.FullName, ($ct -replace '(?m)^topic: .*\r?\n', ''), (New-Object Text.UTF8Encoding $false))
$null = T 'L4 卡缺topic字段' 1 { pwsh -NoProfile -File $mLint }
if ($global:lastOut -match '卡缺字段 topic') { Note '点名到字段' }
Restore $cardRel

$ct = [IO.File]::ReadAllText($firstCard.FullName, [Text.Encoding]::UTF8)
[IO.File]::WriteAllText($firstCard.FullName, ($ct -replace '(?s)## 一句话\s*\r?\n.*?(?=## )', "## 一句话`r`n`r`n"), (New-Object Text.UTF8Encoding $false))
$null = T 'L5 卡缺「一句话」' 1 { pwsh -NoProfile -File $mLint }
if ($global:lastOut -match '缺内容段') { Note '命中「缺内容段」' }
Restore $cardRel

$fakeCard = Join-Path $cardsDir '_负例-重复alias.md'
@'
---
type: memory
status: 生效
created: 2026-12-12
updated: 2026-12-12
title: 夹具：重复 alias
project: dsh-dispatch-team
project_key: dsh-dispatch
topic: 事故
card_id: e991
tags: [memory/事故]
aliases: [e991, e33, 夹具]
keywords: [夹具]
origin: 负例
---

## 一句话

夹具

## 要点

- 夹具

## 行为锚点

- 2026-12-12 · e991
'@ | Set-Content -LiteralPath $fakeCard -Encoding UTF8
$null = T 'L6 alias 重复' 1 { pwsh -NoProfile -File $mLint }
if ($global:lastOut -match 'alias 重复') { Note '点名到冲突别名' }
Remove-Item -LiteralPath $fakeCard -Force

$pathCard = Join-Path $cardsDir '_负例-本机路径.md'
@'
---
type: memory
status: 生效
created: 2026-12-12
updated: 2026-12-12
title: 夹具：本机路径
project: dsh-dispatch-team
project_key: dsh-dispatch
topic: 工具
card_id: e992
tags: [memory/工具]
aliases: [e992, 夹具路径]
keywords: [夹具]
origin: 负例
---

## 一句话

夹具

## 要点

- 这行故意写本机路径：<DESKTOP>

## 行为锚点

- 2026-12-12 · e992
'@ | Set-Content -LiteralPath $pathCard -Encoding UTF8
$null = T 'L7 卡内本机路径' 1 { pwsh -NoProfile -File $mLint }
if ($global:lastOut -match '本机路径形状') { Note '命中「本机路径形状」' }
Remove-Item -LiteralPath $pathCard -Force

$supCard = Join-Path $cardsDir '_负例-superseded.md'
@'
---
type: memory
status: superseded
created: 2026-12-12
updated: 2026-12-12
title: 夹具：被取代但没写指向
project: dsh-dispatch-team
project_key: dsh-dispatch
topic: 闸门
card_id: e993
tags: [memory/闸门]
aliases: [e993, 夹具取代]
keywords: [夹具]
origin: 负例
---

## 一句话

夹具

## 要点

- 夹具

## 行为锚点

- 2026-12-12 · e993
'@ | Set-Content -LiteralPath $supCard -Encoding UTF8
$null = T 'L8 superseded缺指向' 1 { pwsh -NoProfile -File $mLint }
if ($global:lastOut -match 'superseded_by') { Note '命中「superseded_by」' }
Remove-Item -LiteralPath $supCard -Force

Add-Content -LiteralPath $firstCard.FullName -Value "`r`n- 死链夹具：[[根本不存在的卡]]" -Encoding UTF8
$null = T 'L9 死链' 1 { pwsh -NoProfile -File $mLint }
if ($global:lastOut -match '死链') { Note '点名到死链目标' }
Restore $cardRel

Add-Content -LiteralPath (Join-Path $mMem 'maps\MOC-事故与写法.md') -Value '夹具：手改地图' -Encoding UTF8
$null = T 'L10 索引过期' 1 { pwsh -NoProfile -File $mLint }
if ($global:lastOut -match '索引过期') { Note '命中「索引过期」' }
Copy-Item -LiteralPath (Join-Path $Repo 'memory\maps\MOC-事故与写法.md') -Destination (Join-Path $mMem 'maps\MOC-事故与写法.md') -Force

# ---- S16 ----
Add-Content -LiteralPath (Join-Path $mir 'run.ps1') -Value '#' -Encoding UTF8
$null = T 'S16 改坏run.ps1' 1 { pwsh -NoProfile -File (Join-Path $mir 'run.ps1') }
if ($global:lastOut -match '哈希清单不符（S16）') { Note '精确点名到件' }
Restore 'run.ps1'

# ---- 错例闸（2026-12-18）：按表召回旧错例，高危未确认必须拦 ----
$tg = Join-Path $mir 'tools\tablegate.ps1'
$null = T 'TG1 未登记的表→放行(2)' 2 { pwsh -NoProfile -File $tg -Target '不存在的表.ps1' }
$null = T 'TG2 高危未确认→3' 3 { pwsh -NoProfile -File $tg -Target 'run.ps1' }
$null = T 'TG3 -Ack 确认→0' 0 { pwsh -NoProfile -File $tg -Target 'run.ps1' -Ack '已读' }
$null = T 'TG4 清单自检→0' 0 { pwsh -NoProfile -File $tg -SelfTest }
$dpathP = Join-Path $mir 'control\table-pitfalls.json'
$origP = [IO.File]::ReadAllText($dpathP, [Text.Encoding]::UTF8)
[IO.File]::WriteAllText($dpathP, ($origP -replace '"check":\s*"[^"]*"', '"check": ""'), (New-Object Text.UTF8Encoding $false))
$null = T 'TG5 判据清空→自检红(1)' 1 { pwsh -NoProfile -File $tg -SelfTest }
[IO.File]::WriteAllText($dpathP, $origP, (New-Object Text.UTF8Encoding $false))

# ---- H9 自检留痕闸（2026-12-18）：留痕早于改动必须红 ----
$fakeLog = Join-Path ([IO.Path]::GetTempPath()) ('tg-h9-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.jsonl')
$oldRow = '{"at":"2026-12-18T16:00:00+08:00","stamp":"tg-20261218-160000-deadbeef","clean":true,"chars":10}'
[IO.File]::WriteAllText($fakeLog, $oldRow + "`n", (New-Object Text.UTF8Encoding $false))
$null = T 'TG6 留痕落后→H9 红(1)' 1 { pwsh -NoProfile -File (Join-Path $mir 'run.ps1') -ThinkLogPath $fakeLog -Quiet }
if ($global:lastOut -match '自检留痕落后（H9）') { Note 'H9 点名：留痕落后' }
Remove-Item -LiteralPath $fakeLog -Force -ErrorAction SilentlyContinue

# ---- 答复回执 / 仓库卫生 / 脚本写法 / 闸实跑（2026-12-18：H10、M10、H11、release -Cmd）----
# H9 先跑，所以每例都得先喂一份「当前时间」的假留痕，否则全被 H9 拦在前面
$freshLog = Join-Path $env:TEMP ('h10-fresh-' + [guid]::NewGuid().ToString('N').Substring(0, 6) + '.jsonl')
$atNow = (Get-Date).ToString('yyyy-MM-ddTHH:mm:sszzz')
[IO.File]::WriteAllText($freshLog, (@{ stamp = 'tg-test'; at = $atNow; clean = $true } | ConvertTo-Json -Compress) + "`n", (New-Object System.Text.UTF8Encoding($false)))
function ShaOf([string]$s) { ([BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($s.TrimEnd()))) -replace '-', '').ToLowerInvariant() }

# TG7：回执正文被改过 → H10 红
$tgDir = Join-Path $mir 'work\think-guard'
if (-not (Test-Path -LiteralPath $tgDir)) { New-Item -ItemType Directory -Path $tgDir -Force | Out-Null }
$tgFile = Join-Path $tgDir 'last.json'
[IO.File]::WriteAllText($tgFile, (@{ at = $atNow; stamp = 'tg-test'; sha256 = (ShaOf '另一段正文'); chars = 6; text = '这段正文' } | ConvertTo-Json -Compress) + "`n", (New-Object System.Text.UTF8Encoding($false)))
$null = T 'TG7 回执被改→H10 红(1)' 1 { pwsh -NoProfile -File (Join-Path $mir 'run.ps1') -ThinkLogPath $freshLog -Quiet }
if ($global:lastOut -match '答复回执被改过（H10）') { Note 'H10 点名：sha256 不符' }

# TG8：闸实跑验收 —— 实跑非 0 拒收(3)；实跑与填的码不符拒(2)；实跑 0 正常收(0)
$mGateRepo = Join-Path $env:TEMP 'dsh-gate-repo'
if (Test-Path -LiteralPath $mGateRepo) { Remove-Item -LiteralPath $mGateRepo -Recurse -Force }
New-Item -ItemType Directory -Path (Join-Path $mGateRepo 'tools') -Force | Out-Null
$mG = Join-Path $mGateRepo 'tools\gate.ps1'
Copy-Item -LiteralPath (Join-Path $mir 'tools\gate.ps1') -Destination $mG -Force
$mAg = Join-Path $mGateRepo 'AGENTS.md'
$gBegin = '<!-- BEGIN gate (generated from work\gate\current.json; do not edit) -->'
$gEnd = '<!-- END gate -->'
[IO.File]::WriteAllText($mAg, ("# 测试用`n`n$gBegin`n- 占位`n$gEnd`n"), (New-Object System.Text.UTF8Encoding($false)))
$mState = Join-Path $mGateRepo 'work\gate\current.json'
New-Item -ItemType Directory -Path (Split-Path $mState -Parent) -Force | Out-Null
[IO.File]::WriteAllText($mState, (@{ task = 'T'; change = 'c'; verify = 'v'; rollback = 'r'; approval = 'a'; target = ''; pitfallNote = ''; pitfallTop = @(); status = 'open'; openedAt = '2026-12-18 18:00'; releasedAt = ''; verifyExit = $null } | ConvertTo-Json -Depth 3), (New-Object System.Text.UTF8Encoding($false)))
$null = T 'TG8a 实跑非0→拒收(3)' 3 { pwsh -NoProfile -File $mG -Action release -Cmd 'exit 1' }
if ($global:lastOut -match '实跑 exit=1') { Note '点名「实跑 exit=1」' }
$null = T 'TG8b 码不符→拒(2)' 2 { pwsh -NoProfile -File $mG -Action release -Cmd 'exit 0' -ExitCode 1 }
$null = T 'TG8c 实跑0→收(0)' 0 { pwsh -NoProfile -File $mG -Action release -Cmd 'exit 0' }

# TG9：正本挂 remote → M10 红（临时 .git；H9 用假留痕、H10 用刚才的 TG7 回执先修好）
[IO.File]::WriteAllText($tgFile, (@{ at = $atNow; stamp = 'tg-test'; sha256 = (ShaOf '这段正文'); chars = 4; text = '这段正文' } | ConvertTo-Json -Compress) + "`n", (New-Object System.Text.UTF8Encoding($false)))
& git -C $mir init -q 2>&1 | Out-Null
& git -C $mir remote add origin http://<GITEA_HOST>/test/test.git 2>&1 | Out-Null
$null = T 'TG9 正本挂 remote→M10 红(1)' 1 { pwsh -NoProfile -File (Join-Path $mir 'run.ps1') -ThinkLogPath $freshLog -Quiet }
if ($global:lastOut -match '正本不该有 remote（M10）') { Note 'M10 点名：remote' }
& git -C $mir remote remove origin 2>&1 | Out-Null
Remove-Item -LiteralPath (Join-Path $mir '.git') -Recurse -Force -ErrorAction SilentlyContinue

# TG10：管道执行 → H11 红
$badPs1 = Join-Path $mir 'tools\_tg-bad.ps1'
[IO.File]::WriteAllText($badPs1, "`$x = 'Get-Date'`n" + 'Invoke-' + "Expression `$x`n", (New-Object System.Text.UTF8Encoding($false)))
$null = T 'TG10 管道执行→H11 红(1)' 1 { pwsh -NoProfile -File (Join-Path $mir 'tools\lint-ps1.ps1') }
if ($global:lastOut -match '管道执行') { Note 'H11 点名：管道执行' }
Remove-Item -LiteralPath $badPs1 -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $freshLog -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $mGateRepo -Recurse -Force -ErrorAction SilentlyContinue

# ---- search ----
$null = T 'Q1 -Since 未来→无命中' 1 { pwsh -NoProfile -File $mSearch -Query '哈希' -Since '2026-12-31' }
$null = T 'Q2 多词 AND 半命中→无' 1 { pwsh -NoProfile -File $mSearch -Query '中文路径 不存在的词' }
$null = T 'Q3 -Max 0 拒绝' 2 { pwsh -NoProfile -File $mSearch -Query '哈希' -Max 0 }
$null = T 'Q4 空 Query 拒绝' 2 { pwsh -NoProfile -File $mSearch }
$null = T 'Q5 -Status 词表外拒绝' 2 { pwsh -NoProfile -File $mSearch -Query '记忆' -Status '有效' }
$null = T 'Q6 -Raw 给整卡' 0 { pwsh -NoProfile -File $mSearch -Query 'e33' -Raw -Max 1 }
if ($global:lastOut -match 'card_id: e33') { Note '-Raw 打的是 e33 这张卡' }
$null = T 'Q7 -Topic 收窄命中' 0 { pwsh -NoProfile -File $mSearch -Query '哈希' -Topic 副本 -Max 1 }
$null = T 'Q8 -Topic 不匹配→无命中' 1 { pwsh -NoProfile -File $mSearch -Query '哈希' -Topic 事故 }
$null = T 'Q9 旧写法 05#e56 仍可直取' 0 { pwsh -NoProfile -File $mSearch -Query '05#e56' -Max 1 }
Note (($global:lastOut -split "`n") | Where-Object { $_ -match '^\[e56\]' } | Select-Object -First 1)
$null = T 'Q10 -CoreOnly 只回核' 0 { pwsh -NoProfile -File $mSearch -Query '哈希' -CoreOnly -Max 3 }
$bad = ($global:lastOut -split "`n" | Where-Object { $_ -match '^\[e\d+\]' }).Count
Note "-CoreOnly 卡片行数=$bad（应 0）"
$null = T 'Q11 已被取代可筛' 0 { pwsh -NoProfile -File $mSearch -Query '记忆' -Status '已被取代' -Max 5 }
Note "命中里是否含 e42=$($global:lastOut -match '\[e42\]')"

# ---- 派单闸 ----
$d = Join-Path $mir 'dispatch.ps1'
$null = T 'D1 dispatch new' 0 { pwsh -NoProfile -File $d new '负例测试：验证派单闸' }
$null = T 'D2 dispatch show' 0 { pwsh -NoProfile -File $d show }
$bad1 = Join-Path $mir '_neg_planfalse.json'
$bad2 = Join-Path $mir '_neg_nogates.json'
$good = Join-Path $mir '_neg_ok.json'
'{"status":"ok","output":"闸 没开","evidence_paths":[],"need_from":"","next":"","done":false,"gates":{"plan":false,"entry":true,"work":true,"release":false}}' | Set-Content -LiteralPath $bad1 -Encoding UTF8
'{"status":"ok","output":"闸 缺键","evidence_paths":[],"need_from":"","next":"","done":false}' | Set-Content -LiteralPath $bad2 -Encoding UTF8
'{"status":"ok","output":"闸 方案✔ 接手✔ 动工✔ 放行✔","evidence_paths":[],"need_from":"","next":"builder","done":false,"memory":"e41","gates":{"plan":true,"entry":true,"work":true,"release":false}}' | Set-Content -LiteralPath $good -Encoding UTF8
$null = T 'D3 plan=false→打回' 2 { pwsh -NoProfile -File $d submit latest $bad1 }
Note (($global:lastOut -split "`n") | Select-Object -First 1)
$null = T 'D4 缺 gates→打回' 2 { pwsh -NoProfile -File $d submit latest $bad2 }
Note (($global:lastOut -split "`n") | Select-Object -First 1)
$null = T 'D5 合法回执→推进' 0 { pwsh -NoProfile -File $d submit latest $good }
Note (($global:lastOut -split "`n") | Where-Object { $_ -match '已派单|下一步' } | Select-Object -First 1)

# ---- 记忆回写闸：回执必须交代 memory，release 只认真锚点 ----
$bad3 = Join-Path $mir '_neg_nomemory.json'
$bad4 = Join-Path $mir '_neg_fakeanchor.json'
$bad5 = Join-Path $mir '_neg_emptymemory.json'
$bad6 = Join-Path $mir '_neg_skiprelease.json'
$skip = Join-Path $mir '_neg_skipok.json'
$gAll = '"gates":{"plan":true,"entry":true,"work":true,"release":true}'
$gNoRel = '"gates":{"plan":true,"entry":true,"work":true,"release":false}'
'{"status":"ok","output":"闸 缺 memory","evidence_paths":[],"need_from":"","next":"","done":false,' + $gAll + '}' | Set-Content -LiteralPath $bad3 -Encoding UTF8
'{"status":"ok","output":"闸 假锚点","evidence_paths":[],"need_from":"","next":"","done":false,"memory":"e998",' + $gAll + '}' | Set-Content -LiteralPath $bad4 -Encoding UTF8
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