# pre-tool-use.ps1 —— 每次工具调用前拦一道
#
# 约定：exit 0 放行；exit 2 阻断，stderr 内容会回喂给模型作为拒绝原因。
#
# 规则本体在项目根的 RULES.md（唯一真相源）。本脚本只做执行器：
#   读 RULES.md 的机读区 → 按规则判定 → 命中就 exit 2。
# **不要在这里硬编码规则** —— 改规则改 RULES.md，否则会制造第二份真相。
#
# 第 1 层：危险动作规则（R1–R6，规则在 RULES.md）
# 第 4 层：写入白名单（R8 保护路径 / R9 项目外拒写），路径配置在 control\write-scope.json
$ErrorActionPreference = 'Stop'

# ★ stderr 必须按 UTF-8 写出（2026-12-11 修）：
#   被 node / 宿主用管道接走时，[Console]::OutputEncoding 会退回 OEM 代码页（本机 GBK），
#   中文拒绝原因编成 GBK 字节、对端按 UTF-8 解 → 用户看到「[R8-protected] д·」这种乱码。
#   stderr 是回喂给模型的拒绝理由，乱码等于「拦了但说不清为什么」。
#   注：这里只改输出编码，不改任何判定逻辑。
try {
    [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
    $OutputEncoding = [System.Text.UTF8Encoding]::new($false)
} catch { }

# 注：pwsh -File 下管道输入不会被 [Console]::In 读到，必须用 $input
#
# ★ 输入必须按 UTF-8 读（2026-12-11 实测踩坑，两层坑）：
#   ① $input / [Console]::In 按控制台代码页（本机 GBK）解码 —— 路径里有中文
#      （例：<KNOWLEDGE_BASE>\9-Templates\Agent团队脚手架）会被解成乱码，
#      双字节解码还会**吃掉一个反斜杠**：`\\memory` 变成 `\memory` →
#      JSON 报「Bad JSON escape sequence: \m」→ 载荷解析失败。
#   ② 载荷解析失败如果 exit 0，就是**整条护栏静默放假**（中文路径全失效）。
#   ⇒ 修法：绕开 $input，直接从标准输入流读原始字节，自己按 UTF-8 解码；
#      读超时（父进程开着 stdin 不写数据）按 5 秒封顶，超时按「没载荷」处理。

function Read-Payload([int]$timeoutMs = 5000) {
    try {
        $ms = [Console]::OpenStandardInput()
        if (-not $ms) { return '' }
        $sr = New-Object System.IO.StreamReader($ms, [System.Text.UTF8Encoding]::new($false))
        $t = $sr.ReadToEndAsync()
        if (-not $t.Wait($timeoutMs)) { return '' }
        return $t.Result
    } catch {
        return ''
    }
}

$raw = (Read-Payload).Trim()
# 只认 $input（pwsh -File 下管道数据从这里来）。不要用 [Console]::In.ReadToEnd() 兜底：
# 父进程把 stdin 开着且不写数据时它会永远等下去（2026-12-10 实测把脚本挂死两次）。
if (-not $raw) { exit 0 }

# 解析 payload。解不出来**不能静默放行**：写类调用一律拒（fail-closed），
# 否则「载荷乱码 / 格式变了」就等于「护栏全体放假」。
try {
    $e = $raw | ConvertFrom-Json
} catch {
    if ($raw -match '"tool_name"\s*:\s*"(Write|Edit|MultiEdit|NotebookEdit)"') {
        [Console]::Error.WriteLine("[R0-bad-payload] 工具载荷解析不了（多半是编码不对），写入已挡下：$($_.Exception.Message)")
        exit 2
    }
    exit 0
}

$tool = [string]$e.tool_name
$in   = $e.tool_input
$blob = ''
if ($in) { $blob = ($in | ConvertTo-Json -Compress -Depth 8) }

$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)

# ---------- 读规则本体 ----------
# 规则住在 RULES.md 的机读区：两行 HTML 注释（rules:begin / rules:end）之间的
# ```json 围栏。按行首精确匹配——正文里混进一模一样的字符串会抓错位置
# （2026-12-11 实测：抓到说明段里的那句，长度 5 字符，解析出 0 条规则）。
function Read-RuleSet([string]$rootPath) {
    $file = Join-Path $rootPath 'RULES.md'
    if (-not (Test-Path $file)) {
        return @{ ok = $false; error = "找不到规则文件：$file" }
    }
    try {
        $text = Get-Content $file -Raw -Encoding UTF8
    } catch {
        return @{ ok = $false; error = "读不了规则文件 $file ：$($_.Exception.Message)" }
    }

    $begin = [regex]::Match($text, '(?m)^<!--\s*rules:begin\s*-->\s*$')
    $end   = [regex]::Match($text, '(?m)^<!--\s*rules:end\s*-->\s*$')
    if (-not $begin.Success) {
        return @{ ok = $false; error = "$file 里找不到机读区起始标记（行首必须有 rules:begin 注释行）" }
    }
    if (-not $end.Success) { $end = $begin }
    if ($end.Index -le $begin.Index) {
        return @{ ok = $false; error = "$file 里机读区的结束标记在起始标记之前" }
    }

    $inner = $text.Substring($begin.Index + $begin.Length, $end.Index - ($begin.Index + $begin.Length))
    # 围栏可有可无：有就取围栏内的 JSON，没有就把整段当 JSON。
    $fence = [regex]::Match($inner, '(?s)```json\s*(.*?)```')
    $json  = if ($fence.Success) { $fence.Groups[1].Value } else { $inner }

    try {
        $cfg = $json | ConvertFrom-Json
    } catch {
        return @{ ok = $false; error = "$file 的机读区不是合法 JSON ：$($_.Exception.Message)" }
    }
    if (-not $cfg -or -not $cfg.rules -or @($cfg.rules).Count -eq 0) {
        return @{ ok = $false; error = "$file 的机读区里没有 rules 数组（或 rules 为空）" }
    }
    return @{ ok = $true; rules = @($cfg.rules); version = $cfg.version }
}

$ruleSet = Read-RuleSet $root

# 规则读不出来 → 写类调用一律拒（fail-closed）：宁可挡住，也不能因为
# 规则文件被改坏就静默放行。只读工具不受影响。
if (-not $ruleSet.ok) {
    $writeTools = @('Write', 'Edit', 'MultiEdit', 'NotebookEdit')
    if ($tool -in $writeTools) {
        [Console]::Error.WriteLine("[R0-rules-unreadable] 规则本体读不出来，写入已挡下：$($ruleSet.error)。先修好 RULES.md 再写。")
        exit 2
    }
}

# ---------- 第 1 层：危险动作 ----------
if ($ruleSet.ok) {
    foreach ($r in $ruleSet.rules) {
        # kind=content 的规则查的是文件内容，由第 2 层管；这里只跑命令级规则。
        if ([string]$r.kind -eq 'content') { continue }
        $scope = [string]$r.appliesTo
        if ($scope -eq 'write') {
            if ($tool -notin @('Write', 'Edit', 'MultiEdit', 'NotebookEdit')) { continue }
        }
        if ([string]::IsNullOrWhiteSpace([string]$r.pattern)) { continue }
        try {
            if ($blob -match [string]$r.pattern) {
                [Console]::Error.WriteLine("[$($r.id)] 已拦截：$($r.why)。如确需执行，先向用户说明影响并取得明确同意。")
                exit 2
            }
        } catch {
            # 正则本身写坏了（非法表达式）——不能让护栏崩在这里，静默跳过这一条。
            [Console]::Error.WriteLine("[R0-bad-pattern] 规则 $($r.id) 的正则非法，已跳过该条：$($_.Exception.Message)")
        }
    }
}

# ---------- 第 2 层：代码级规则（kind=content）----------
# 这些不是「命令危险」，是「这么写会崩」——每条对应一次真实事故（见 RULES.md 的 C 系列）。
# 查的是**被写入文件的内容**，只对 fileMatch 命中的文件类型生效。
#
# ★ 匹配前先剥注释（2026-12-11 实测踩坑）：
#   规则要禁的东西，往往**恰好写在解释它的注释里** —— 比如「不要用
#   [Console]::In.ReadToEnd() 兜底」这行注释本身就会命中 C1 的正则，
#   结果连正确的实现文件都写不下去（护栏脚本自己就改不动了）。
#   所以规则只对**代码**生效：整行都是注释的先去掉。
#   只做保守的行级剥离，不做完整语法分析——宁可漏判，不误伤。
function Remove-CodeComments([string]$text) {
    if ([string]::IsNullOrEmpty($text)) { return $text }
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($line in ($text -split "`r?`n")) {
        $t = $line.TrimStart()
        if ($t.StartsWith('#') -or $t.StartsWith('//') -or $t.StartsWith('*') -or $t.StartsWith('/*')) {
            continue
        }
        $out.Add($line)
    }
    return ($out -join "`n")
}

if ($ruleSet.ok) {
    $writeTools2 = @('Write', 'Edit', 'MultiEdit', 'NotebookEdit')
    $targetPath = [string]$in.file_path
    if (-not $targetPath) { $targetPath = [string]$in.notebook_path }
    $content = $null
    if ($tool -in $writeTools2) {
        # 内容可能在 content / new_string / text / body 等字段；取最长那个当正文。
        foreach ($k in @('content', 'new_string', 'new_str', 'text', 'body', 'replacement')) {
            $v = $in.$k
            if ($v -is [string] -and $v.Length -gt 0) {
                if ($null -eq $content -or $v.Length -gt $content.Length) { $content = $v }
            }
        }
    }

    foreach ($r in $ruleSet.rules) {
        if ([string]$r.kind -ne 'content') { continue }
        if ($null -eq $content) { continue }
        $scope = [string]$r.appliesTo
        if ($scope -eq 'write' -and $tool -notin $writeTools2) { continue }

        # fileMatch：文件名匹配才查（glob → 正则）
        $fm = [string]$r.fileMatch
        if ($fm) {
            if (-not $targetPath) { continue }
            $leaf = [IO.Path]::GetFileName($targetPath)
            $fmRe = '^' + [regex]::Escape($fm).Replace('\*', '[^\\]*') + '$'
            if ($leaf -notmatch $fmRe) { continue }
        }

        if ([string]::IsNullOrWhiteSpace([string]$r.pattern)) { continue }
        try {
            if ((Remove-CodeComments $content) -match [string]$r.pattern) {
                [Console]::Error.WriteLine("[$($r.id)] 已拦截：$($r.why)。要这么写，先想清楚它会不会崩；确实必须写，说清理由再改。")
                exit 2
            }
        } catch {
            [Console]::Error.WriteLine("[R0-bad-pattern] 规则 $($r.id) 的正则非法，已跳过该条：$($_.Exception.Message)")
        }
    }
}

# ---------- 第 4 层：写入白名单 ----------
$writeTools = @('Write', 'Edit', 'MultiEdit', 'NotebookEdit')
if ($tool -in $writeTools) {
    $path = [string]$in.file_path
    if (-not $path) { $path = [string]$in.notebook_path }
    if ($path) {
        $scopeFile = Join-Path $root 'control\write-scope.json'
        $scope = $null
        if (Test-Path $scopeFile) { try { $scope = Get-Content $scopeFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { } }

        try {
            $pFull = [IO.Path]::GetFullPath($path)
            if (-not [IO.Path]::IsPathRooted($path)) { $pFull = [IO.Path]::GetFullPath((Join-Path $root $path)) }
        } catch {
            [Console]::Error.WriteLine("[R9-badpath] 路径无法解析：$path")
            exit 2
        }

        # glob → 正则
        function Convert-Glob([string]$glob) {
            $s = [regex]::Escape($glob)
            $s = $s.Replace('\*\*', '.*')
            $s = $s.Replace('\*', '[^\\]*')
            return ('^' + $s + '$')
        }

        # R8 豁免：agent 自己的工作区（AppData 下的 User Data）不受 deny 限制
        # 理由：workspace / 技能目录 / 豆包配置都在 AppData 下，不豁免等于接线后改自己的技能文件也被拒（2026-12-11 部署前修）
        $denyExempt = $false
        if ($scope -and $scope.allowUnderDeny) {
            foreach ($x in $scope.allowUnderDeny) {
                if ($pFull -match (Convert-Glob $x)) { $denyExempt = $true; break }
            }
        }

        # R8：保护路径优先（denyExempt 除外）
        if (-not $denyExempt -and $scope -and $scope.deny) {
            foreach ($d in $scope.deny) {
                if ($pFull -match (Convert-Glob $d)) {
                    [Console]::Error.WriteLine("[R8-protected] 拒写保护路径：$pFull（规则 $d）。要改这类文件必须由用户手动执行。")
                    exit 2
                }
            }
        }

        # R9：项目根外拒写（白名单放行）
        $allowed = @()
        $rootFull = [IO.Path]::GetFullPath($root).TrimEnd('\') + '\'
        $allowed += $rootFull
        if ($scope -and $scope.allowAbsolute) {
            foreach ($a in $scope.allowAbsolute) {
                $allowed += ([IO.Path]::GetFullPath($a).TrimEnd('\') + '\')
            }
        }
        # 豁免项一律视为已授权，R9 直接放行（2026-12-11 修）：
        # allowUnderDeny 本身就是显式白名单，但它可能写成 ** 泛化 glob（分发模板用这种写法，
        # 因为模板要给不同机器用，不能写死绝对路径）。旧写法把 glob 前缀丢进 [IO.Path]::GetFullPath
        # 会按当前目录解析成 <project>\**\User Data，对真实路径永远不匹配 → R8 放行了又被 R9 拦下。
        $ok = $denyExempt
        foreach ($a in $allowed) {
            if ($pFull.StartsWith($a, [StringComparison]::OrdinalIgnoreCase)) { $ok = $true; break }
        }
        if (-not $ok) {
            [Console]::Error.WriteLine("[R9-outside] 拒写项目外路径：$pFull。要写这里，先把目录加进 control\write-scope.json 的 allowAbsolute，并说明理由。")
            exit 2
        }
    }
}

exit 0
