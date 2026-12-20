# post-tool-use.ps1 —— 调用后记账 + 粗检
$ErrorActionPreference = 'Stop'
# 注：pwsh -File 下管道输入不会被 [Console]::In 读到，必须用 $input
$raw = ($input | Out-String).Trim()
# 只认 $input（pwsh -File 下管道数据从这里来）。不要用 [Console]::In.ReadToEnd() 兜底：
# 父进程把 stdin 开着且不写数据时它会永远等下去（2026-12-10 实测把脚本挂死两次）。
$logDir = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'logs'
if (-not (Test-Path $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
$log = Join-Path $logDir 'tool-log.jsonl'

try { $e = $raw | ConvertFrom-Json } catch {
    Add-Content -Path $log -Encoding UTF8 -Value ('{"ts":"' + (Get-Date -Format o) + '","event":"unparsed"}')
    exit 0
}

$rec = [ordered]@{
    ts      = (Get-Date -Format o)
    tool    = [string]$e.tool_name
    ok      = -not ($e.tool_response.PSObject.Properties.Name -contains 'is_error' -and $e.tool_response.is_error)
    brief   = ''
}
if ($e.tool_input) {
    $b = ($e.tool_input | ConvertTo-Json -Compress -Depth 4)
    if ($b.Length -gt 300) { $b = $b.Substring(0, 300) }
    $rec.brief = $b
}
Add-Content -Path $log -Encoding UTF8 -Value ($rec | ConvertTo-Json -Compress)

# 粗检：工具报错时提示一次，不阻断（阻断由 pre 钩子和 reviewer 负责）
if ($rec.ok -eq $false) {
    [Console]::Error.WriteLine("[post-tool-use] 上次调用返回错误；同一动作第二次失败后请改方案或标 blocked，不要盲重试第三次。")
}

exit 0
