<#
.SYNOPSIS
  控制电脑流程图：在 Obsidian 里边做边画，任务做完图就画好了。
.DESCRIPTION
  图落在 <库>\3-Projects\dsh-dispatch-team\控制电脑流程图\<yyyyMMdd-HHmm>-<短名>.md（Obsidian 直接渲染 mermaid）。
  台账写 repo\work\pc-flow\_index.json；同目录 _index.md 是给人看的索引表。
  用法：
    pwsh tools\pcflow.ps1 new -Task "…" [-Steps "动作1|动作2|…"] [-Name 短名]
    pwsh tools\pcflow.ps1 step -Node 2 -To done            # -To todo|doing|done|blocked；blocked 配 -Note
    pwsh tools\pcflow.ps1 close -Artifact "<产物路径>" -Exit 0
    pwsh tools\pcflow.ps1 check                            # 全绿且已收口 → 0
    pwsh tools\pcflow.ps1 list
    pwsh tools\pcflow.ps1 -SelfTest
  退出码：0 成功 / 1 用法错 / 2 输入不合格 / 3 需人接手（未全绿或未收口）
#>
param(
    [Parameter(Position = 0)][ValidateSet('new', 'step', 'close', 'check', 'list', 'look')][string]$Action = 'check',
    [string]$Task = '',
    [string]$Steps = '',
    [string]$Name = '',
    [string]$Node = '',
    [string]$To = '',
    [string]$Note = '',
    [string]$Artifact = '',
    [int]$ExitCode = -1,
    [string]$Id = '',
    [string]$VaultRoot = '',
    [switch]$SelfTest
)

$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding($false)
$repo = Split-Path -Parent $PSScriptRoot
$ledgerPath = Join-Path $repo 'work\pc-flow\_index.json'
$letters = @('A', 'B', 'C', 'D', 'E', 'F', 'G', 'H')
$script:rc = 0

function Get-Vault([string]$Root) {
    if ($Root) { return $Root }
    if ($env:DSH_VAULT_ROOT) { return $env:DSH_VAULT_ROOT }
    return '<KNOWLEDGE_BASE>'
}

function Get-FlowDir([string]$Root) {
    return (Join-Path (Get-Vault $Root) '3-Projects\dsh-dispatch-team\控制电脑流程图')
}

function Write-Text([string]$Path, [string]$Text) {
    $d = Split-Path -Path $Path -Parent
    if ($d -and -not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    [IO.File]::WriteAllText($Path, $Text, $utf8)
}

function Read-Text([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return '' }
    return [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8)
}

function Fail([string]$Msg) { [Console]::Error.WriteLine($Msg) }

function Clean-OneLine([string]$s) {
    if ($null -eq $s) { return '' }
    $t = $s -replace '[\r\n]+', ' '
    $t = $t -replace '"', '”'
    $t = $t -replace '\|', '／'
    return $t.Trim()
}

function Get-Ledger {
    $raw = Read-Text $ledgerPath
    if (-not $raw) { return [pscustomobject]@{ flows = @() } }
    try { return ($raw | ConvertFrom-Json) } catch { return [pscustomobject]@{ flows = @() } }
}

function Save-Ledger($obj) {
    $json = $obj | ConvertTo-Json -Depth 6
    Write-Text $ledgerPath ($json + "`n")
}

function Set-LedgerEntry([string]$FlowId, [string]$FilePath, [string]$TaskText, [hashtable]$Set) {
    $led = Get-Ledger
    $old = @($led.flows) | Where-Object { $_ -and $_.id -eq $FlowId } | Select-Object -First 1
    $entry = [ordered]@{
        id       = $FlowId
        file     = $FilePath
        task     = if ($TaskText) { $TaskText } elseif ($old) { [string]$old.task } else { '' }
        started  = if ($old) { [string]$old.started } else { '' }
        status   = if ($old) { [string]$old.status } else { 'open' }
        closed   = if ($old) { [string]$old.closed } else { '' }
        artifact = if ($old) { [string]$old.artifact } else { '' }
        exit     = if ($old) { [string]$old.exit } else { '' }
    }
    if ($Set) { foreach ($k in $Set.Keys) { $entry[$k] = $Set[$k] } }
    $list = @($entry)
    foreach ($e in @($led.flows)) { if ($e -and $e.id -ne $FlowId) { $list += $e } }
    Save-Ledger ([ordered]@{ flows = $list })
}

function Get-Flows([string]$Root) {
    $dir = Get-FlowDir $Root
    if (-not (Test-Path -LiteralPath $dir)) { return @() }
    return @(Get-ChildItem -LiteralPath $dir -File -Filter '*.md' | Where-Object { $_.Name -ne '_index.md' } | Sort-Object LastWriteTime -Descending)
}

function Resolve-Flow([string]$Root, [string]$Key) {
    $files = Get-Flows $Root
    if (-not $files -or $files.Count -eq 0) { return $null }
    if (-not $Key -or $Key -eq 'latest') { return $files[0].FullName }
    $hit = $files | Where-Object { $_.Name -like ('*' + $Key + '*') } | Select-Object -First 1
    if ($hit) { return $hit.FullName }
    return $null
}

function Get-MermaidBlock([string]$Text) {
    $start = $Text.IndexOf('```mermaid')
    if ($start -lt 0) { return $null }
    $bodyStart = $Text.IndexOf("`n", $start)
    if ($bodyStart -lt 0) { return $null }
    $end = $Text.IndexOf('```', $bodyStart + 1)
    if ($end -lt 0) { return $null }
    return [pscustomobject]@{ Start = $bodyStart + 1; End = $end; Body = $Text.Substring($bodyStart + 1, $end - $bodyStart - 1) }
}

function Get-GreenState([string]$Text) {
    $blk = Get-MermaidBlock $Text
    if (-not $blk) { return [pscustomobject]@{ Ok = $false; Why = '找不到 mermaid 块'; Pending = @() } }
    $pending = @()
    foreach ($ln in ($blk.Body -split "`r?`n")) {
        $m = [regex]::Match($ln, '\["([^"]*)"\]:::(\w+)')
        if (-not $m.Success) { continue }
        $cls = $m.Groups[2].Value
        if ($cls -in @('todo', 'doing')) { $pending += $m.Groups[1].Value }
    }
    $blocked = ($blk.Body -match ':::blocked') -or ($Text -match '卡在：')
    if ($blocked) { return [pscustomobject]@{ Ok = $false; Why = '有 blocked 节点（卡住）'; Pending = $pending } }
    if ($pending.Count -gt 0) { return [pscustomobject]@{ Ok = $false; Why = '还有未完成的节点'; Pending = $pending } }
    return [pscustomobject]@{ Ok = $true; Why = ''; Pending = @() }
}

function Get-FrontField([string]$Text, [string]$Key) {
    $m = [regex]::Match($Text, '(?m)^' + [regex]::Escape($Key) + ':([^\r\n]*)')
    if ($m.Success) { return $m.Groups[1].Value.Trim() }
    return ''
}

function Set-FrontField([string]$Text, [string]$Key, [string]$Value) {
    $pattern = '(?m)^' + [regex]::Escape($Key) + ':[^\r\n]*'
    if ([regex]::IsMatch($Text, $pattern)) { return [regex]::Replace($Text, $pattern, ($Key + ': ' + $Value), 1) }
    return $Text
}

function New-Flow([string]$Root, [string]$TaskText, [string]$StepsText, [string]$ShortName) {
    $script:rc = 0
    $t = Clean-OneLine $TaskText
    if (-not $t) { Fail 'new 需要 -Task "<本轮任务>"'; $script:rc = 1; return }
    $items = @()
    if ($StepsText) { foreach ($s in ($StepsText -split '[|,，、;；]')) { if ($s.Trim()) { $items += (Clean-OneLine $s) } } }
    if ($items.Count -lt 2) { $items = @('开做：落图 + 快照', '执行动作', '校验', '收口：出图') }
    if ($items.Count -gt $letters.Count) { Fail ("步骤最多 " + $letters.Count + " 个"); $script:rc = 2; return }
    $slug = if ($ShortName) { Clean-OneLine $ShortName } else { ($t -replace '[\\/:*?<>| ]', '') }
    if ($slug.Length -gt 12) { $slug = $slug.Substring(0, 12) }
    if (-not $slug) { $slug = '电脑任务' }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmm'
    $flowId = "$stamp-$slug"
    $dir = Get-FlowDir $Root
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $path = Join-Path $dir ($flowId + '.md')
    $now = Get-Date -Format 'yyyy-MM-dd HH:mm'

    $lines = @()
    $lines += '---'
    $lines += 'type: pc-flow'
    $lines += ('task: "' + $t + '"')
    $lines += ('started: ' + $now)
    $lines += 'closed:'
    $lines += 'result:'
    $lines += 'artifact:'
    $lines += 'exit:'
    $lines += '---'
    $lines += ''
    $lines += ('# ' + $t + ' · 控制电脑流程图')
    $lines += ''
    $lines += '状态：`todo` 灰 / `doing` 橙 / `done` 绿 / `blocked` 红。每完成一步只改一个节点的 `:::类名`。'
    $lines += ''
    $lines += '```mermaid'
    $lines += 'flowchart LR'
    $prev = ''
    for ($i = 0; $i -lt $items.Count; $i++) {
        $id = $letters[$i]
        $cls = if ($i -eq 0) { 'doing' } else { 'todo' }
        $node = $id + '["' + ($i + 1) + ' ' + $items[$i] + '"]:::' + $cls
        if (-not $prev) { $lines += ('  ' + $node) } else { $lines += ('  ' + $prev + ' --> ' + $node) }
        $prev = $id
    }
    $lines += ''
    $lines += '  classDef todo fill:#adb5bd,stroke:#868e96,color:#ffffff'
    $lines += '  classDef doing fill:#f08c00,stroke:#e8590c,color:#ffffff'
    $lines += '  classDef done fill:#2f9e44,stroke:#2b8a3e,color:#ffffff'
    $lines += '  classDef blocked fill:#e03131,stroke:#c92a2a,color:#ffffff'
    $lines += '```'
    $lines += ''
    $lines += '卡住时：`step -Node <N> -To blocked -Note "<报错原话摘要>"`，图就停在红节点；`close` 会退 3 拒收。'
    $lines += ''
    $lines += '收口：`close -Artifact "<产物路径>" -Exit <验收退出码>`，全绿才记账。'
    $lines += ''
    Write-Text $path ($lines -join "`n")
    Set-LedgerEntry $flowId $path $t @{ started = $now; status = 'open' }
    Write-Output ('图：' + $path)
    Write-Output ('收口：pwsh tools\pcflow.ps1 close -Id ' + $flowId + ' -Artifact "<产物路径>" -Exit <验收退出码>')
}

function Set-Step([string]$Root, [string]$Key, [string]$NodeKey, [string]$ToClass, [string]$NoteText) {
    $script:rc = 0
    if ($ToClass -notin @('todo', 'doing', 'done', 'blocked')) { Fail '-To 只能是 todo / doing / done / blocked'; $script:rc = 1; return }
    $path = Resolve-Flow $Root $Key
    if (-not $path) { Fail '找不到流程图（控制电脑任务第一步先跑 new）'; $script:rc = 2; return }
    $text = Read-Text $path
    $blk = Get-MermaidBlock $text
    if (-not $blk) { Fail '文件里没有 mermaid 块'; $script:rc = 2; return }
    $n = Clean-OneLine $NodeKey
    if (-not $n) { Fail 'step 需要 -Node <序号或字母>'; $script:rc = 1; return }
    $id = ''
    if ($n -match '^\d+$') {
        $i = [int]$n - 1
        if ($i -lt 0 -or $i -ge $letters.Count) { Fail '节点序号越界'; $script:rc = 2; return }
        $id = $letters[$i]
    } elseif ($n -match '^[A-Ha-h]$') {
        $id = $n.ToUpper()
    } else {
        Fail '-Node 用序号（1/2/3）或字母（A/B/C）'; $script:rc = 2; return
    }
    $body = $blk.Body
    $pattern = '(?m)(' + $id + '\[")([^"]*)("\]):::\w+'
    $hit = [regex]::Match($body, $pattern)
    if (-not $hit.Success) { Fail ('mermaid 里没有节点 ' + $id + '（图被手改坏了？）'); $script:rc = 2; return }
    $label = $hit.Groups[2].Value
    $label = $label -replace ' · 卡在：.*$', ''
    if ($ToClass -eq 'blocked' -and $NoteText) { $label = $label + ' · 卡在：' + (Clean-OneLine $NoteText) }
    $new = $hit.Groups[1].Value + $label + $hit.Groups[3].Value + ':::' + $ToClass
    $body2 = $body.Remove($hit.Index, $hit.Length).Insert($hit.Index, $new)
    $text2 = $text.Substring(0, $blk.Start) + $body2 + $text.Substring($blk.End)
    Write-Text $path $text2
    $flowId = [IO.Path]::GetFileNameWithoutExtension($path)
    $status = if ($ToClass -eq 'blocked') { 'blocked' } else { 'open' }
    Set-LedgerEntry $flowId $path '' @{ status = $status }
    Write-Output ('节点 ' + $id + ' → ' + $ToClass)
}

function Close-Flow([string]$Root, [string]$Key, [string]$ArtifactPath, [int]$Code) {
    $script:rc = 0
    $path = Resolve-Flow $Root $Key
    if (-not $path) { Fail '找不到流程图'; $script:rc = 2; return }
    $text = Read-Text $path
    $closedField = Get-FrontField $text 'closed'
    if ($closedField) { Write-Output ('已收口过（' + $closedField + '）：' + $path); return }
    if ($Code -lt 0) { Fail 'close 需要 -ExitCode <验收退出码>（0 才算通过）'; $script:rc = 1; return }
    if (-not $ArtifactPath) { Fail 'close 需要 -Artifact "<产物路径>"'; $script:rc = 1; return }
    if (-not (Test-Path -LiteralPath $ArtifactPath)) { Fail ('产物路径打不开：' + $ArtifactPath); $script:rc = 2; return }
    if ($Code -ne 0) { Write-Output ('验收退 ' + $Code + '：不算收口，先修再收（图上标 blocked 更清楚）'); $script:rc = 3; return }
    $state = Get-GreenState $text
    if (-not $state.Ok) {
        Write-Output ('未收口：' + $state.Why + '；未完成节点：' + ($state.Pending -join ' / '))
        $script:rc = 3; return
    }
    $now = Get-Date -Format 'yyyy-MM-dd HH:mm'
    $artifactClean = Clean-OneLine $ArtifactPath
    $t2 = Set-FrontField $text 'closed' $now
    $t2 = Set-FrontField $t2 'result' 'done'
    $t2 = Set-FrontField $t2 'artifact' $artifactClean
    $t2 = Set-FrontField $t2 'exit' ([string]$Code)
    Write-Text $path $t2

    $flowId = [IO.Path]::GetFileNameWithoutExtension($path)
    $taskText = (Get-FrontField $t2 'task').Trim('"')
    Set-LedgerEntry $flowId $path $taskText @{ status = 'closed'; closed = $now; artifact = $artifactClean; exit = [string]$Code }

    $indexPath = Join-Path (Get-FlowDir $Root) '_index.md'
    $idx = Read-Text $indexPath
    if (-not $idx) {
        $idx = "# 控制电脑流程图 · 索引`n`n| 收口时间 | 任务 | 产物 | 图 |`n|---|---|---|---|`n"
    }
    $row = '| ' + $now + ' | ' + $taskText + ' | ' + $artifactClean + ' | [[' + $flowId + ']] |'
    if ($idx -notmatch [regex]::Escape('[[' + $flowId + ']]')) {
        $idx = $idx.TrimEnd() + "`n" + $row + "`n"
        Write-Text $indexPath $idx
    }
    Write-Output ('已收口：' + $path)
    Write-Output ('索引：' + $indexPath)
}

function Test-Flow([string]$Root, [string]$Key) {
    $script:rc = 0
    $path = Resolve-Flow $Root $Key
    if (-not $path) { Fail '找不到流程图'; $script:rc = 2; return }
    $text = Read-Text $path
    $state = Get-GreenState $text
    if (-not $state.Ok) {
        Write-Output ('未收口：' + $state.Why + '；未完成节点：' + ($state.Pending -join ' / '))
        $script:rc = 3; return
    }
    $closed = Get-FrontField $text 'closed'
    if (-not $closed) { Write-Output '全绿但未 close（缺收口时间/产物/退出码）：先跑 close'; $script:rc = 3; return }
    Write-Output ('全绿已收口：' + $path + '（' + $closed + '）')
}

function Show-List([string]$Root) {
    $led = Get-Ledger
    $rows = @($led.flows)
    if ($rows.Count -eq 0) {
        $files = Get-Flows $Root
        if ($files.Count -eq 0) { Write-Output '还没有控制电脑流程图'; return }
        foreach ($f in $files) { Write-Output ($f.BaseName + '  ' + $f.FullName) }
        return
    }
    foreach ($r in $rows) { Write-Output (([string]$r.id).PadRight(30) + ' ' + $r.status + '  ' + $r.task) }
}

# ---------- 开做前先看图 ----------
function Show-Look([string]$Root, [string]$Key) {
    $script:rc = 0
    $path = Resolve-Flow $Root $Key
    if (-not $path) {
        Write-Output '还没有控制电脑流程图（本机还没跑过桌面任务）：直接 new 开第一张'
        return
    }
    $text = Read-Text $path
    $task = (Get-FrontField $text 'task').Trim('"')
    $started = Get-FrontField $text 'started'
    $closed = Get-FrontField $text 'closed'
    $artifact = Get-FrontField $text 'artifact'
    $cur = ''
    $blockedLabel = ''
    $blk = Get-MermaidBlock $text
    if ($blk) {
        foreach ($ln in ($blk.Body -split "`r?`n")) {
            $m = [regex]::Match($ln, '\["([^"]*)"\]:::(\w+)')
            if (-not $m.Success) { continue }
            $lbl = $m.Groups[1].Value
            $cls = $m.Groups[2].Value
            if ($cls -eq 'blocked' -and -not $blockedLabel) { $blockedLabel = $lbl }
            if ($cls -in @('doing', 'todo') -and -not $cur) { $cur = $lbl }
        }
    }
    Write-Output ('图：' + [IO.Path]::GetFileName($path))
    Write-Output ('任务：' + $task)
    if ($closed) { Write-Output ('开始：' + $started + '　收口：' + $closed + '　产物：' + $artifact) }
    else { Write-Output ('开始：' + $started + '　收口：未收口') }
    if ($blockedLabel) {
        Write-Output ('卡在：' + $blockedLabel)
        Write-Output '→ 上一张还卡着：先按图处理这个红节点（续做 / 改判据 / 缩范围），再开新图'
        $script:rc = 3
        return
    }
    if (-not $closed) {
        $where = if ($cur) { $cur } else { '全绿但没 close' }
        Write-Output ('断点：' + $where)
        Write-Output '→ 上一张没收口：先续做完并 close 记账，再开新图'
        $script:rc = 3
        return
    }
    Write-Output '→ 上一张已收口，可以 new 开新图'
}

# ---------- 自检 ----------
if ($SelfTest) {
    $fail = 0
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('pcflow-selftest-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $tmp -Force | Out-Null
    try {
        New-Flow $tmp '自检：演示一次收口' '落图|打开软件|校验|收口' '自检'
        if ($script:rc -ne 0) { Fail ('自检 1 失败：new 退 ' + $script:rc); $fail++ }
        $files = Get-Flows $tmp
        if ($files.Count -ne 1) { Fail ('自检 2 失败：应落 1 张图，实为 ' + $files.Count); $fail++ }
        $flowFile = if ($files.Count -gt 0) { $files[0].FullName } else { '' }
        if ($flowFile -and -not ((Read-Text $flowFile) -match 'flowchart LR')) { Fail '自检 3 失败：没有 mermaid flowchart'; $fail++ }
        Set-Step $tmp 'latest' '2' 'done' ''
        if ($script:rc -ne 0) { Fail ('自检 4 失败：step 退 ' + $script:rc); $fail++ }
        if ($flowFile -and -not ((Read-Text $flowFile) -match 'B\["2 打开软件"\]:::done')) { Fail '自检 5 失败：节点 B 没改成 done'; $fail++ }
        Close-Flow $tmp 'latest' $flowFile 0
        if ($script:rc -ne 3) { Fail ('自检 6 失败：未全绿时 close 应退 3，实为 ' + $script:rc); $fail++ }
        Set-Step $tmp 'latest' '1' 'done' ''
        Set-Step $tmp 'latest' '3' 'done' ''
        Set-Step $tmp 'latest' '4' 'done' ''
        Close-Flow $tmp 'latest' $flowFile 0
        if ($script:rc -ne 0) { Fail ('自检 7 失败：全绿时 close 应退 0，实为 ' + $script:rc); $fail++ }
        $idx = Read-Text (Join-Path (Get-FlowDir $tmp) '_index.md')
        if ($idx -notmatch '\[\[') { Fail '自检 8 失败：_index.md 没写索引行'; $fail++ }
        Test-Flow $tmp 'latest'
        if ($script:rc -ne 0) { Fail ('自检 9 失败：check 应退 0，实为 ' + $script:rc); $fail++ }
        Show-Look $tmp 'latest'
        if ($script:rc -ne 0) { Fail ('自检 12 失败：已收口时 look 应退 0，实为 ' + $script:rc); $fail++ }
        New-Flow $tmp '自检：卡住一次' '落图|执行|收口' '自检卡住'
        Set-Step $tmp '自检卡住' '2' 'blocked' '演示报错原话'
        Show-Look $tmp '自检卡住'
        if ($script:rc -ne 3) { Fail ('自检 13 失败：卡住时 look 应退 3，实为 ' + $script:rc); $fail++ }
        $p2 = Resolve-Flow $tmp '自检卡住'
        Close-Flow $tmp '自检卡住' $p2 0
        if ($script:rc -ne 3) { Fail ('自检 10 失败：blocked 时 close 应退 3，实为 ' + $script:rc); $fail++ }
        if (-not ((Read-Text $p2) -match '卡在：演示报错原话')) { Fail '自检 11 失败：红节点没写「卡在：」'; $fail++ }
        if ($fail -eq 0) { Write-Output '自检通过：13/13' } else { Write-Output ('自检失败：' + $fail + ' 项') }
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
    if ($fail -eq 0) { exit 0 } else { exit 1 }
}

$root = Get-Vault $VaultRoot
switch ($Action) {
    'new' { New-Flow $root $Task $Steps $Name }
    'step' { Set-Step $root $Id $Node $To $Note }
    'close' { Close-Flow $root $Id $Artifact $ExitCode }
    'check' { Test-Flow $root $Id }
    'list' { Show-List $root }
    'look' { Show-Look $root $Id }
}
exit $script:rc
