param(
  [Parameter(Mandatory)][ValidateSet('behavior', 'decision', 'memory', 'idea')][string]$Part,
  [Parameter(Mandatory)][string]$Claim,
  [Parameter(Mandatory)][string]$Predict,
  [Parameter(Mandatory)][string]$Delta,
  [string]$Scope = '全部任务',
  [string]$Project = '全局',
  [string]$ProjectKey = 'global',
  [string[]]$Evidence = @(),
  [switch]$DryRun
)

# 更懂你池（借自自生长知识库 10-Mind/Understanding 的 claim 契约）：
# 一条 claim = 一句话结论 + 能被证伪的预测 + 行为改变量 + 适用范围。
# 写进 memory\cards\<年>-<月>\，topic=画像；检索时按「画像意图」加权（见 search-memory.ps1）。
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$cards = Join-Path $root 'memory\cards'
$month = Get-Date -Format 'yyyy-MM'
$dir = Join-Path $cards $month
New-Item -ItemType Directory -Force -Path $dir | Out-Null

# 下一个 card_id：取全库最大 eNN + 1
$max = 0
Get-ChildItem -LiteralPath $cards -Recurse -Filter '*.md' -File | ForEach-Object {
  $t = [IO.File]::ReadAllText($_.FullName, [Text.Encoding]::UTF8)
  if ($t -match '(?m)^card_id:\s*e(\d+)') { if ([int]$Matches[1] -gt $max) { $max = [int]$Matches[1] } }
}
$id = 'e' + ($max + 1)

$short = ($Claim -replace '[^\u4e00-\u9fa5A-Za-z0-9]', '')
if ($short.Length -gt 14) { $short = $short.Substring(0, 14) }
$title = "更懂你-$Part-$short"
$file = Join-Path $dir "$title.md"
if (Test-Path -LiteralPath $file) { throw "同名 claim 已存在：$file" }

$ev = if ($Evidence.Count -gt 0) { $Evidence } else { @('（无外部证据，来自行为观察）') }
$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine('---')
[void]$sb.AppendLine('type: mind')
[void]$sb.AppendLine('status: 生效')
[void]$sb.AppendLine("created: $(Get-Date -Format 'yyyy-MM-dd')")
[void]$sb.AppendLine("updated: $(Get-Date -Format 'yyyy-MM-dd')")
[void]$sb.AppendLine("title: $title")
[void]$sb.AppendLine("project: $Project")
[void]$sb.AppendLine("project_key: $ProjectKey")
[void]$sb.AppendLine('topic: 画像')
[void]$sb.AppendLine("part: $Part")
[void]$sb.AppendLine("card_id: $id")
[void]$sb.AppendLine('tags: [mind/画像, mind/2026-12]')
[void]$sb.AppendLine("aliases: [$id, $title]")
[void]$sb.AppendLine("keywords: [更懂你, 画像, $Part, 偏好, 习惯, 风格, 派活, 放行]")
[void]$sb.AppendLine("origin: tools/mind.ps1 -Part $Part")
[void]$sb.AppendLine('---')
[void]$sb.AppendLine('')
[void]$sb.AppendLine("## 一句话")
[void]$sb.AppendLine('')
[void]$sb.AppendLine($Claim)
[void]$sb.AppendLine('')
[void]$sb.AppendLine('## 要点')
[void]$sb.AppendLine('')
[void]$sb.AppendLine("- 适用范围：$Scope")
[void]$sb.AppendLine("- 镜子：$Part（behavior 行为 / decision 决策 / memory 记忆 / idea 灵感）")
foreach ($e in $ev) { [void]$sb.AppendLine("- 证据：$e") }
[void]$sb.AppendLine('')
[void]$sb.AppendLine('## 判据')
[void]$sb.AppendLine('')
[void]$sb.AppendLine("- 预测：$Predict")
[void]$sb.AppendLine('- 证伪：下一次出现该场景时，若上述预测不成立，就把这张卡改成 作废 并写明实际情况')
[void]$sb.AppendLine('')
[void]$sb.AppendLine('## 行为锚点')
[void]$sb.AppendLine('')
[void]$sb.AppendLine("- $(Get-Date -Format 'yyyy-MM-dd') · $id · $Delta")
[void]$sb.AppendLine('')

if ($DryRun) {
  [ordered]@{ ok = $true; dry_run = $true; id = $id; file = $file; title = $title } | ConvertTo-Json -Compress
  exit 0
}
[IO.File]::WriteAllText($file, $sb.ToString(), (New-Object System.Text.UTF8Encoding($false)))
[ordered]@{ ok = $true; id = $id; file = $file; title = $title } | ConvertTo-Json -Compress