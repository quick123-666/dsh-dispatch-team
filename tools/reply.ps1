# tools\reply.ps1 —— 答复渲染：先过思路护栏，再出答复；自检号由脚本写入，不靠人记着补。
# 为什么：本地没有「每轮必跑」的钩子，单句漏自检机器抓不到。把答复正文交给这个脚本拼，
# 自检号就是脚本产出的，答复里没有号 = 没走脚本；同时留 work\think-guard\last.json 给 run.ps1 的 H10 核。
# 用法：pwsh -NoProfile -File tools\reply.ps1 -Text "<答复正文>"
#       pwsh -NoProfile -File tools\reply.ps1 -File <草稿.md>
# 退出码：0 = 自检通过并出答复 / 1 = 自检未过（不出发答复）/ 2 = 输入不合格 / 4 = 缺件
param(
    [string]$Text = '',
    [string]$File = '',
    [switch]$Quiet
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
if (-not (Test-Path -LiteralPath (Join-Path $repo 'AGENTS.md'))) { [Console]::Error.WriteLine("找不到仓库：$repo"); exit 2 }

if ($File) {
    if (-not (Test-Path -LiteralPath $File)) { [Console]::Error.WriteLine("草稿文件不存在：$File"); exit 2 }
    $Text = [IO.File]::ReadAllText($File, [Text.Encoding]::UTF8)
}
if (-not $Text.Trim()) { [Console]::Error.WriteLine('缺答复正文：用 -Text "…" 或 -File <md>'); exit 2 }

$audit = $env:THINK_GUARD_AUDIT
if (-not $audit) {
    $audit = Join-Path $env:USERPROFILE 'AppData\Local\<APP>\User Data\Default\.<APP>\agent_mode\workspace\.user_skills\think-guard\audit.py'
}
if (-not (Test-Path -LiteralPath $audit)) { [Console]::Error.WriteLine("找不到 audit.py：$audit（可用 THINK_GUARD_AUDIT 指定）"); exit 4 }

# 正文落临时文件再 --file 传：避开命令行引号、换行与中文转义
$tmp = Join-Path $env:TEMP ('reply-' + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.md')
$utf8 = New-Object System.Text.UTF8Encoding($false)
[IO.File]::WriteAllText($tmp, $Text, $utf8)
$raw = (@(& py -3 $audit --file $tmp 2>&1) -join "`n").Trim()
$code = $LASTEXITCODE
Remove-Item -LiteralPath $tmp -ErrorAction SilentlyContinue

$res = $null
try { $res = $raw | ConvertFrom-Json } catch { $res = $null }
if (-not $res) { [Console]::Error.WriteLine("自检没返回可解析结果（exit=$code）：$raw"); exit 4 }

if ($code -ne 0 -or -not $res.clean) {
    [Console]::Error.WriteLine('自检未过，答复先不发（按 correct 定点改后重跑）：')
    foreach ($h in @($res.hits)) {
        [Console]::Error.WriteLine(("  {0} {1}：{2} → {3}" -f $h.id, $h.name, $h.snippet, $h.correct))
    }
    exit 1
}

$body = $Text.TrimEnd()
$stamp = [string]$res.stamp
$final = $body + "`n`n自检号：$stamp"

# 答复回执：给 run.ps1 的 H10 核「这一批改动之后出过答复、且答复没被改过」
$sha = ([BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($body))) -replace '-', '').ToLowerInvariant()
$stateDir = Join-Path $repo 'work\think-guard'
if (-not (Test-Path -LiteralPath $stateDir)) { New-Item -ItemType Directory -Path $stateDir -Force | Out-Null }
$stateFile = Join-Path $stateDir 'last.json'
$obj = [ordered]@{
    at      = (Get-Date).ToString('yyyy-MM-ddTHH:mm:ssK')
    stamp   = $stamp
    sha256  = $sha
    chars   = $body.Length
    checked = $res.checked
    text    = $body
}
[IO.File]::WriteAllText($stateFile, (($obj | ConvertTo-Json -Depth 3) + "`n"), $utf8)

if (-not $Quiet) { Write-Output $final }
exit 0
