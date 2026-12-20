# tools\lint-ps1.ps1 —— 脚本写法静态检查（run.ps1 的 H11 调它；四副本都能独立跑）
# 为什么：C 系列（guard）拦的是「写法级崩溃」，但它只在 DSH 侧接线生效，豆包桌面这条执行路径一层都不跑。
# 这里把同样的几条常识搬到任何机器都能跑的静态检查，让「写脚本别踩的坑」不再只靠记忆。
# 用法：pwsh -NoProfile -File tools\lint-ps1.ps1 [-Root <仓库根>] [-Quiet]
# 退出码：0 = 无红项（可能有警告）/ 1 = 有红项 / 2 = 输入不合格
param(
    [string]$Root = '',
    [switch]$Quiet
)

$ErrorActionPreference = 'Stop'
if (-not $Root) { $Root = Split-Path -Parent $PSScriptRoot }
if (-not (Test-Path -LiteralPath $Root)) { [Console]::Error.WriteLine("仓库根不存在：$Root"); exit 2 }

$files = @()
$toolsDir = Join-Path $Root 'tools'
if (Test-Path -LiteralPath $toolsDir) { $files += @(Get-ChildItem -LiteralPath $toolsDir -Filter '*.ps1' -File) }
$files += @(Get-ChildItem -LiteralPath $Root -Filter '*.ps1' -File)

$red = 0
$warn = 0
foreach ($f in $files) {
    # 跳过自己：本文件里的正则就含 Invoke-Expression 字样，扫自己必假红
    if ($f.Name -eq 'lint-ps1.ps1') { continue }
    $lines = @(Get-Content -LiteralPath $f.FullName -Encoding utf8)
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $ln = [string]$lines[$i]
        $no = $i + 1
        $t = $ln.Trim()
        if (-not $t -or $t.StartsWith('#')) { continue }
        # 红 1：管道执行（AGENTS 边界里的「永不」）
        if ($ln -match 'Invoke-Expression' -or $ln -match '\|\s*iex\b') {
            $red++
            Write-Output ("✗ {0}:{1} 管道执行/Invoke-Expression：{2}" -f $f.Name, $no, $t)
        }
        # 红 2：-Value 后面接 + 拼接 —— 会被当位置参数报错（2026-12-12 真踩，改用 [IO.File]::WriteAllText）
        if ($ln -match '(Set|Add)-Content' -and $ln -match "-Value\s+(?:\`$\w+|\w+|'[^']*'|`"[^`"]*`")\s*\+") {
            $red++
            Write-Output ("✗ {0}:{1} Set/Add-Content 的 -Value 用了 + 拼接：{2}" -f $f.Name, $no, $t)
        }
        # 黄：写文件没显式 -Encoding（中文默认编码不确定）
        if ($ln -match '(Set|Add)-Content|Out-File' -and $ln -notmatch '\-Encoding' -and $ln -notmatch 'UTF8') {
            $warn++
            Write-Output ("⚠ {0}:{1} 写文件未显式 -Encoding：{2}" -f $f.Name, $no, $t)
        }
    }
}

if (-not $Quiet) {
    Write-Output ("写法检查：{0} 个脚本，红 {1}，警告 {2}" -f $files.Count, $red, $warn)
}
exit $(if ($red -gt 0) { 1 } else { 0 })
