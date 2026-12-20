<#
.SYNOPSIS
  历史卡回填 kind / evidence_ids（2026-12-13，一次性工具，`manual`）。

.DESCRIPTION
  新规（memory\README.md）要求卡上有 kind ∈ {user,error,system} 与 evidence_ids，进核只认 user/error + 有证据。
  历史 94 张卡没有这两个字段，等于整批被当 system，核会长期停摆。本脚本按**可解释的判据**回填：

    - topic = 事故        → error
    - topic = 画像        → user（更懂你池：关于用户要什么）
    - 标题/一句话 命中错事词 → error
    - 标题/一句话 命中用户词 → user
    - 都不命中            → 不动（保持无 kind = system），进报告「判不出」

  证据一律取自卡自己的 `origin` 字段（哪份归档/哪次事件），不许凭空编。
  默认 -DryRun：只出报告不动卡；-Apply 才写回，并先整目录备份到 _snapshots。

.EXAMPLE
  pwsh tools\backfill-kind.ps1              # 干跑，看会怎么判
  pwsh tools\backfill-kind.ps1 -Apply       # 真写回（先备份）
#>
param(
  [switch]$DryRun,
  [switch]$Apply
)
$ErrorActionPreference = 'Stop'
if (-not $Apply) { $DryRun = $true }

$repo = Split-Path -Parent $PSScriptRoot
$cardsRoot = Join-Path $repo 'memory\cards'
$utf8 = New-Object System.Text.UTF8Encoding($false)
$stamp = Get-Date -Format 'yyyyMMdd-HHmm'

# ---------- 判据 ----------
# 强信号词（2026-12-13 干跑后收紧：去掉「错/不一致/绕/重复」这类泛词，它们会把系统事实卡误判成错）
$errWords = @('踩坑', '三坑', '连踩', '坑：', '失效', '崩', '报错', '静默', '骗', '误', '漏', '丢',
  '冲突', '越闸', '翻车', '踩雷', '对不上')
$userWords = @('用户', '原话', '你要', '按人说的', '纠正', '偏好', '更懂你', '画像',
  '人说', '先问人', '别自创', '按字面')

function Get-Field($head, $key) {
  $line = $head | Where-Object { $_ -match ('^' + [regex]::Escape($key) + ':\s*') } | Select-Object -First 1
  if (-not $line) { return '' }
  return ($line -replace ('^' + [regex]::Escape($key) + ':\s*'), '').Trim()
}

# ---------- 逐卡判定 ----------
$rows = @()
foreach ($f in (Get-ChildItem -LiteralPath $cardsRoot -Recurse -File -Filter '*.md' | Sort-Object FullName)) {
  $lines = [IO.File]::ReadAllLines($f.FullName, [Text.Encoding]::UTF8)
  $end = -1
  for ($i = 1; $i -lt $lines.Count; $i++) { if ($lines[$i] -eq '---') { $end = $i; break } }
  if ($end -lt 0) { continue }
  $head = $lines[0..$end]

  $id = Get-Field $head 'card_id'
  if (-not $id) { continue }
  $kindHave = Get-Field $head 'kind'
  $title = Get-Field $head 'title'
  $topic = Get-Field $head 'topic'
  $status = Get-Field $head 'status'
  $origin = Get-Field $head 'origin'

  $oneLine = ''
  for ($i = $end + 1; $i -lt $lines.Count; $i++) {
    if ($lines[$i] -match '^##\s*一句话') {
      for ($j = $i + 1; $j -lt $lines.Count; $j++) {
        if ($lines[$j].Trim()) { $oneLine = $lines[$j].Trim(); break }
      }
      break
    }
  }

  $kind = ''
  $why = ''
  $hay = "$title $oneLine"
  if ($kindHave) { $kind = $kindHave; $why = '已有 kind，跳过' }
  elseif ($topic -eq '事故') { $kind = 'error'; $why = 'topic=事故' }
  elseif ($topic -eq '画像') { $kind = 'user'; $why = 'topic=画像（更懂你池）' }
  else {
    $hitE = @($errWords | Where-Object { $hay -like "*$_*" })
    $hitU = @($userWords | Where-Object { $hay -like "*$_*" })
    if ($hitE.Count -and -not $hitU.Count) { $kind = 'error'; $why = "错事词：$($hitE -join '、')" }
    elseif ($hitU.Count -and -not $hitE.Count) { $kind = 'user'; $why = "用户词：$($hitU -join '、')" }
    elseif ($hitE.Count -and $hitU.Count) { $kind = 'error'; $why = "两类词都中（错事优先）：$($hitE -join '、') / $($hitU -join '、')" }
    else { $kind = ''; $why = '判不出（两类词都没中）' }
  }

  $rows += [pscustomobject]@{
    File = $f.FullName; Id = $id; Status = $status; Topic = $topic; Title = $title
    Origin = $origin; KindHave = $kindHave; Kind = $kind; Why = $why
  }
}

$toApply = @($rows | Where-Object { -not $_.KindHave -and $_.Kind })
$undecided = @($rows | Where-Object { -not $_.KindHave -and -not $_.Kind })

# ---------- 报告 ----------
$reportDir = Join-Path $repo 'work'
if (-not (Test-Path -LiteralPath $reportDir)) { New-Item -ItemType Directory -Path $reportDir -Force | Out-Null }
$report = Join-Path $reportDir ("kind-backfill-{0}.md" -f $stamp)
$md = New-Object System.Collections.Generic.List[string]
$md.Add("# 历史卡 kind 回填 $stamp" + $(if ($DryRun) { '（干跑，未写卡）' } else { '（已写卡）' }))
$md.Add('')
$md.Add("- 卡总数：$($rows.Count) / 已有 kind：$(@($rows | Where-Object KindHave).Count) / 本轮判定：$($toApply.Count) / 判不出：$($undecided.Count)")
$md.Add("- 判成 error：$(@($toApply | Where-Object Kind -eq 'error').Count) / 判成 user：$(@($toApply | Where-Object Kind -eq 'user').Count)")
$md.Add('')
$md.Add('## 判定明细')
$md.Add('')
foreach ($r in $toApply) { $md.Add(("- [{0}] **{1}** · {2} · {3}｜{4}" -f $r.Id, $r.Kind, $r.Status, $r.Title, $r.Why)) }
$md.Add('')
$md.Add('## 判不出（保持 system，不动）')
$md.Add('')
if ($undecided.Count) { foreach ($r in $undecided) { $md.Add(("- [{0}] {1}（{2}）" -f $r.Id, $r.Title, $r.Topic)) } } else { $md.Add('- 无') }
[IO.File]::WriteAllText($report, (($md -join "`n") + "`n"), $utf8)
"报告：$report"
"卡 $($rows.Count) / 判定 $($toApply.Count) / 判不出 $($undecided.Count)"

# ---------- 写回 ----------
if ($DryRun) {
  "（-DryRun：没有改任何卡；确认后再 -Apply）"
  exit 0
}

$snap = Join-Path (Split-Path $repo -Parent) ("_snapshots\kind-backfill-{0}" -f $stamp)
New-Item -ItemType Directory -Path $snap -Force | Out-Null
Copy-Item -LiteralPath $cardsRoot -Destination (Join-Path $snap 'cards') -Recurse -Force
"备份：$snap"

$changed = 0
foreach ($r in $toApply) {
  $path = $r.File
  $lines = [IO.File]::ReadAllLines($path, [Text.Encoding]::UTF8)
  $end = -1
  for ($i = 1; $i -lt $lines.Count; $i++) { if ($lines[$i] -eq '---') { $end = $i; break } }
  if ($end -lt 0) { continue }
  $ev = if ($r.Origin) { '[' + ($r.Origin -replace '\\', '/') + ']' } else { '[]' }
  $ins = @("kind: $($r.Kind)", "evidence_ids: $ev")
  $new = @()
  $new += $lines[0..($end - 1)]
  $new += $ins
  $new += $lines[$end..($lines.Count - 1)]
  [IO.File]::WriteAllText($path, (($new -join "`n") + "`n"), $utf8)
  $changed++
}
"已写回 $changed 张卡"
exit 0