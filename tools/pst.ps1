<#
.SYNOPSIS
  流程盘点（Process Stocktake）：状态表写入 + 哈希锁 + git 留痕。
.DESCRIPTION
  两份真源：<Root>\<项目>-盘点.md（人读：定位/逻辑/禁动/状态表）
            <Root>\_index.json  （机读：注入块从这里取 [f1] 定位 / [f2] 状态）
  _lock.json 记每个盘点文件的 sha256 —— 不是拦人改，是拦「改了没人知道」。
  每次 set 一次动作三件事：写 md → 更新 _index.json → 重算锁 → git commit（有 .git 时）。

  用法：
    pwsh tools\pst.ps1 init
    pwsh tools\pst.ps1 set -Project 创新平台商机雷达 -Stream 需求匹配 -State 进行中 -StopAt "…" -Next "…" [-Ask "…"] [-Locate "…"]
    pwsh tools\pst.ps1 verify
    pwsh tools\pst.ps1 read
    pwsh tools\pst.ps1 list

  淘汰机制（2026-12-17 加）：
    第六节「工作流程」与 git HEAD 不同 → set / init 退 2，除非当次带
      -Supersede "<被淘汰的做法>" -SupersededBy "<取代它的做法>" [-SupersedeReason "<理由>"]
        → 在盘点文件「## 九、已淘汰」表尾追加一行
      -Edit6 "<说明>"  → 只改错字，仅记进 _history.jsonl，不落淘汰段
    每次 set / init 都往 _history.jsonl 追加一行（时间/项目/流/旧状态→新状态/淘汰或错字说明/git）。

  退出码：0 成功 / 1 用法错 / 2 输入不合格或锁不一致 / 4 缺件
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][ValidateSet('init', 'set', 'verify', 'read', 'list', 'overview')][string]$Action,
    [string]$Project = '',
    [string]$Stream = '',
    [string]$State = '',
    [string]$StopAt = '',
    [string]$Next = '',
    [string]$Ask = '—',
    [string]$Locate = '',
    [string]$Root = '<KNOWLEDGE_BASE>\流程盘点',
    # 淘汰登记（改第六节口径时必须给其中一组，否则 set/init 退 2）
    [string]$Supersede = '',
    [string]$SupersededBy = '',
    [string]$SupersedeReason = '',
    [string]$Edit6 = ''
)

$ErrorActionPreference = 'Stop'
$utf8 = New-Object System.Text.UTF8Encoding($false)
$idxPath = Join-Path $Root '_index.json'
$lockPath = Join-Path $Root '_lock.json'
$BEGIN = '<!-- BEGIN state -->'
$END = '<!-- END state -->'
$STATES = @('进行中', '挂起', '封存')
$histPath = Join-Path $Root '_history.jsonl'

function Read-Text([string]$p) { [IO.File]::ReadAllText($p, [Text.Encoding]::UTF8) }
function Write-Text([string]$p, [string]$t) { [IO.File]::WriteAllText($p, $t, $utf8) }
function Get-Sha([string]$p) { (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLower() }
function Cut([string]$s, [int]$n) { if ($s.Length -le $n) { return $s } else { return $s.Substring(0, $n) + '…' } }

# ── 淘汰机制（2026-12-17 加）────────────────────────────────
# 第六节是「怎么干」，改它就是改口径。改可以，但必须登记"谁取代了谁"，
# 否则下一次开机读到的是新方法，没人知道旧方法曾经存在、为什么被推翻。
function Get-Section6([string]$t) {
    $mm = [regex]::Match($t, '(?s)##\s*六、.*?(?=\r?\n##\s)')
    if (-not $mm.Success) { return '' }
    return (($mm.Value -replace "`r", '').TrimEnd())
}

function Get-HeadSection6([string]$file) {
    if (-not (Test-Path -LiteralPath (Join-Path $Root '.git'))) { return $null }
    $out = & git -C $Root show ("HEAD:{0}" -f $file) 2>$null
    if ($LASTEXITCODE -ne 0) { return $null }
    return (Get-Section6 (($out | ForEach-Object { $_ }) -join "`n"))
}

function Test-Section6Guard([string]$file, [string]$nowTxt) {
    $head6 = Get-HeadSection6 $file
    if ($null -eq $head6) { return 'skip' }              # 无 git 或无基线：不拦
    if ((Get-Section6 $nowTxt) -eq $head6) { return 'ok' } # 第六节没动
    if ($Supersede -or $Edit6) { return 'declared' }       # 已声明
    return 'blocked'
}

function Add-SupersedeRow([string]$t) {
    if (-not $SupersededBy) { Write-Output '用法：-Supersede <被淘汰的做法> 必须同时给 -SupersededBy <取代它的做法> [-SupersedeReason <理由>]'; exit 1 }
    foreach ($v in @($Supersede, $SupersededBy, $SupersedeReason)) {
        if ($v -match '\|') { Write-Output '淘汰行字段里不能有竖线 |，会破表'; exit 2 }
    }
    $reason = if ($SupersedeReason) { $SupersedeReason } else { '—' }
    $row = "| {0} | {1} | {2} | {3} |" -f (Get-Date).ToString('yyyy-MM-dd'), $Supersede, $SupersededBy, $reason

    $mm = [regex]::Match($t, '(?s)(##\s*九、已淘汰[^\r\n]*\r?\n)')
    if (-not $mm.Success) { Write-Output '盘点文件里没有「## 九、已淘汰」段，先补段再用 -Supersede'; exit 2 }
    $segStart = $mm.Index + $mm.Length
    $rest = $t.Substring($segStart)
    $endMm = [regex]::Match($rest, '(?m)^##\s')
    $segLen = if ($endMm.Success) { $endMm.Index } else { $rest.Length }
    $seg = $rest.Substring(0, $segLen)
    $segLines = @($seg -split "`n")
    $lastPipe = -1
    for ($i = 0; $i -lt $segLines.Count; $i++) { if ($segLines[$i].TrimStart().StartsWith('|')) { $lastPipe = $i } }
    if ($lastPipe -lt 0) { Write-Output '「九、已淘汰」段里没有表格，先建表头'; exit 2 }
    $head = if ($lastPipe -ge 0) { @($segLines[0..$lastPipe]) } else { @() }
    $tail = if ($lastPipe + 1 -le $segLines.Count - 1) { @($segLines[($lastPipe + 1)..($segLines.Count - 1)]) } else { @() }
    $newSeg = (@($head) + $row + @($tail)) -join "`n"
    return ($t.Substring(0, $segStart) + $newSeg + $t.Substring($segStart + $segLen))
}

function Add-History($fields) {
    $obj = [ordered]@{ ts = (Get-Date).ToString('yyyy-MM-ddTHH:mm:sszzz'); action = $Action }
    foreach ($k in $fields.Keys) { $obj[$k] = $fields[$k] }
    $line = ([pscustomobject]$obj) | ConvertTo-Json -Compress
    [IO.File]::AppendAllText($histPath, $line + "`n", $utf8)
}

# ── 人读总览（2026-12-17 加）──────────────────────────────
# _index.json 只有机器读得懂。项目到两个以上时，人需要一页"手上有哪几个、各自停在哪"。
# 全部从机读真源与人读真源抽取，本文件是生成物 —— 别手改。
function Get-Locate1([string]$t) {
    $mm = [regex]::Match($t, '(?s)##\s*一、定位[^\r\n]*\r?\n+(.*?)(\r?\n##\s)')
    if (-not $mm.Success) { return '' }
    foreach ($ln in ($mm.Groups[1].Value -split "`n")) {
        $s = $ln.Trim()
        if (-not $s) { continue }
        if ($s.StartsWith('|') -or $s.StartsWith('>') -or $s.StartsWith('#') -or $s.StartsWith('-')) { continue }
        return $s
    }
    return ''
}

function Get-StateRow([string]$t, [string]$stream) {
    $mm = [regex]::Match($t, '(?s)' + [regex]::Escape($BEGIN) + '(.*?)' + [regex]::Escape($END))
    if (-not $mm.Success) { return $null }
    foreach ($ln in ($mm.Groups[1].Value -split "`n")) {
        $s = $ln.Trim()
        if ($s -match ('^\|\s*' + [regex]::Escape($stream) + '\s*\|')) {
            return @($s.Trim('|') -split '\|' | ForEach-Object { $_.Trim() })
        }
    }
    return $null
}

function Build-Overview {
    $sb = New-Object System.Text.StringBuilder
    $nl = { param($s) [void]$sb.AppendLine($s) }
    & $nl '# 流程盘点总览（生成物，别手改）'
    & $nl ''
    & $nl ('> 生成时间：{0} ｜ 生成者：{1}（`set` / `init` 会自动重建）' -f (Get-Date).ToString('yyyy-MM-dd HH:mm'), '`pwsh tools\pst.ps1 overview`')
    & $nl '> 要改内容请改 `_index.json`（机读真源）或对应 `<项目>-盘点.md`（人读真源），再跑一次生成。'
    & $nl ''
    $doing = @($idx.projects | Where-Object { $_.state -eq '进行中' }).Count
    & $nl ('**一句话**：{0} 个项目在场，{1} 个进行中。' -f $idx.projects.Count, $doing)
    & $nl ''
    & $nl '| 项目 | 活动流 | 状态 | 最近更新 | 盘点文件 |'
    & $nl '|---|---|---|---|---|'
    foreach ($p in $idx.projects) {
        $u = if ($p.updated) { ([datetime]$p.updated).ToString('yyyy-MM-dd HH:mm') } else { '—' }
        & $nl ('| {0} | {1} | {2} | {3} | [{4}]({4}) |' -f $p.key, $p.activeStream, $p.state, $u, $p.file)
    }
    & $nl ''
    & $nl '## 每个项目'
    & $nl ''
    foreach ($p in $idx.projects) {
        $fp = Join-Path $Root $p.file
        $t = if (Test-Path -LiteralPath $fp) { Read-Text $fp } else { '' }
        & $nl ('### {0}（{1} · {2}）' -f $p.key, $p.activeStream, $p.state)
        & $nl ''
        $loc = Get-Locate1 $t
        if ($loc) { & $nl ('- 定位：{0}' -f $loc) }
        $row = Get-StateRow $t $p.activeStream
        if ($row -and $row.Count -ge 4) {
            if ($row[2]) { & $nl ('- 停在哪：{0}' -f $row[2]) }
            if ($row[3]) { & $nl ('- 下一步：{0}' -f $row[3]) }
            if ($row.Count -ge 5 -and $row[4] -and $row[4] -ne '—') { & $nl ('- 等我拍：{0}' -f $row[4]) }
        }
        & $nl ('- 盘点文件：`{0}`' -f $p.file)
        & $nl ''
    }
    if (Test-Path -LiteralPath $histPath) {
        & $nl '## 最近变更（`_history.jsonl` 末 5 条）'
        & $nl ''
        $hrows = @(Get-Content -LiteralPath $histPath -Encoding UTF8 -Tail 5)
        for ($hi = $hrows.Count - 1; $hi -ge 0; $hi--) {
            $o = $null
            try { $o = $hrows[$hi] | ConvertFrom-Json } catch { }
            if (-not $o) { continue }
            $ts = if ($o.ts) { ([datetime]$o.ts).ToString('yyyy-MM-dd HH:mm') } else { '' }
            if ($o.action -eq 'set') {
                & $nl ('- {0} set {1} {2} → {3}' -f $ts, $o.project, $o.from, $o.to)
            }
            else {
                $tag = if ($o.supersede) { '淘汰登记' } elseif ($o.edit6) { '第六节小改' } else { '重算锁' }
                & $nl ('- {0} init {1}' -f $ts, $tag)
            }
        }
        & $nl ''
    }
    Write-Text (Join-Path $Root '_总览.md') ($sb.ToString())
}

if (-not (Test-Path -LiteralPath $Root)) { Write-Output "缺件：盘点目录不存在 $Root"; exit 4 }
if (-not (Test-Path -LiteralPath $idxPath)) { Write-Output "缺件：$idxPath"; exit 4 }

$idx = Get-Content -LiteralPath $idxPath -Raw -Encoding UTF8 | ConvertFrom-Json

function Get-Lock {
    if (-not (Test-Path -LiteralPath $lockPath)) { return [pscustomobject]@{ version = 1; files = [pscustomobject]@{} } }
    return (Get-Content -LiteralPath $lockPath -Raw -Encoding UTF8 | ConvertFrom-Json)
}

function Save-Lock {
    $files = [ordered]@{}
    foreach ($p in $idx.projects) {
        $fp = Join-Path $Root $p.file
        if (Test-Path -LiteralPath $fp) {
            $files[$p.file] = [ordered]@{
                sha256  = (Get-Sha $fp)
                updated = $p.updated
                by      = 'pst'
            }
        }
    }
    $obj = [ordered]@{ version = 1; eng = 'process-stocktake'; updated = (Get-Date).ToString('yyyy-MM-ddTHH:mm:sszzz'); files = $files }
    Write-Text $lockPath ($obj | ConvertTo-Json -Depth 6)
}

function Save-Index { Write-Text $idxPath ($idx | ConvertTo-Json -Depth 6) }

function Get-Project($key) {
    $p = $idx.projects | Where-Object { $_.key -eq $key }
    if (-not $p) { Write-Output "未登记项目：$key（先加进 _index.json 的 projects）"; exit 2 }
    return $p
}

function Git-Commit([string]$msg) {
    if (-not (Test-Path -LiteralPath (Join-Path $Root '.git'))) { return '（无 .git，跳过提交）' }
    & git -C $Root add -A 2>&1 | Out-Null
    $diff = & git -C $Root status --porcelain 2>&1
    if (-not ($diff -join '').Trim()) { return '（无变更，跳过提交）' }
    $out = & git -C $Root commit -m $msg 2>&1
    if ($LASTEXITCODE -ne 0) { Write-Output ($out -join "`n"); Write-Output 'git commit 失败'; exit 3 }
    return '（已提交 git）'
}

switch ($Action) {

    'init' {
        # 先过淘汰守卫：init 也是"记账"，不能拿它把手改的第六节洗白
        foreach ($p in $idx.projects) {
            $fp = Join-Path $Root $p.file
            if (-not (Test-Path -LiteralPath $fp)) { continue }
            $g = Test-Section6Guard $p.file (Read-Text $fp)
            if ($g -eq 'blocked') {
                Write-Output ("第六节（工作流程）被改过，但没登记谁取代了谁：{0}" -f $p.file)
                Write-Output '  改口径：init -Project <项目> -Supersede "<被淘汰的做法>" -SupersededBy "<取代它的做法>" [-SupersedeReason "<理由>"]'
                Write-Output '  只改错字：init -Edit6 "<一句话说明>"'
                exit 2
            }
        }
        if ($Supersede) {
            if (-not $Project) { Write-Output '-Supersede 需要同时给 -Project（要落到哪份盘点）'; exit 1 }
            $tp = Get-Project $Project
            $tfp = Join-Path $Root $tp.file
            Write-Text $tfp (Add-SupersedeRow (Read-Text $tfp))
            Write-Output ("已落淘汰行：{0}" -f $tp.file)
        }
        Save-Lock
        Add-History ([ordered]@{ project = $Project; supersede = $Supersede; edit6 = $Edit6; note = 'recalc lock'; git = '（随本次提交）' })
        Build-Overview
        $null = Git-Commit ("盘点: 重算锁{0}" -f $(if ($Supersede) { '（含淘汰登记）' } elseif ($Edit6) { '（第六节小改）' } else { '' }))
        Write-Output "已建锁：$lockPath（$($idx.projects.Count) 个盘点文件）"
        exit 0
    }

    'verify' {
        if (-not (Test-Path -LiteralPath $lockPath)) { Write-Output "缺件：$lockPath（先跑 pst.ps1 init）"; exit 4 }
        $lock = Get-Lock
        $bad = @()
        foreach ($p in $idx.projects) {
            $fp = Join-Path $Root $p.file
            if (-not (Test-Path -LiteralPath $fp)) { $bad += "缺文件：$($p.file)"; continue }
            $rec = $lock.files.PSObject.Properties[$p.file]
            if (-not $rec) { $bad += "未记账：$($p.file)"; continue }
            $now = Get-Sha $fp
            if ($now -ne $rec.Value.sha256) { $bad += "手改未记账：$($p.file)" }
        }
        if ($bad.Count -gt 0) {
            $bad | ForEach-Object { Write-Output $_ }
            Write-Output '锁不一致（exit 2）：跑 pst.ps1 set 把改动记进账，或 pst.ps1 init 重算锁'
            exit 2
        }
        Write-Output "锁一致：$($idx.projects.Count) 个盘点文件"
        exit 0
    }

    'overview' {
        Build-Overview
        $ov = Join-Path $Root '_总览.md'
        Write-Output ("已生成：{0}" -f $ov)
        Write-Output (Git-Commit '盘点: 重建总览')
        exit 0
    }

    'read' {
        Write-Output "- [f1] $($idx.inject.locate)"
        Write-Output "- [f2] $($idx.inject.status) → $($idx.inject.pointer)"
        exit 0
    }

    'list' {
        foreach ($p in $idx.projects) {
            $mark = if ($p.key -eq $idx.inject.project) { '*' } else { ' ' }
            Write-Output ("{0} {1}  [{2}]  {3}  → {4}" -f $mark, $p.key, $p.state, $p.activeStream, $p.file)
        }
        exit 0
    }

    'set' {
        if (-not $Project -or -not $Stream -or -not $State -or -not $StopAt -or -not $Next) {
            Write-Output '用法：pst.ps1 set -Project <项目> -Stream <子流程> -State <进行中|挂起|封存> -StopAt <停在哪> -Next <下一步> [-Ask <等我拍>]'
            exit 1
        }
        if ($STATES -notcontains $State) { Write-Output "State 只能是：$($STATES -join ' / ')"; exit 2 }
        foreach ($v in @($StopAt, $Next, $Ask)) { if ($v -match '\|') { Write-Output '字段里不能有竖线 |，会破表'; exit 2 } }

        $proj = Get-Project $Project
        $oldState = $proj.state
        $oldStream = $proj.activeStream
        $mdPath = Join-Path $Root $proj.file
        if (-not (Test-Path -LiteralPath $mdPath)) { Write-Output "缺件：$mdPath"; exit 4 }

        $txt = Read-Text $mdPath

        # 淘汰守卫：第六节与上一版不同 → 必须说明谁取代了谁
        $guard = Test-Section6Guard $proj.file $txt
        if ($guard -eq 'blocked') {
            Write-Output ("第六节（工作流程）与上一版不同，但没登记淘汰：{0}" -f $proj.file)
            Write-Output '  改口径：-Supersede "<被淘汰的做法>" -SupersededBy "<取代它的做法>" [-SupersedeReason "<理由>"]'
            Write-Output '  只改错字：-Edit6 "<一句话说明>"（只进 _history.jsonl，不进淘汰段）'
            exit 2
        }
        if ($Supersede) { $txt = Add-SupersedeRow $txt }

        $m = [regex]::Match($txt, '(?s)' + [regex]::Escape($BEGIN) + '(.*?)' + [regex]::Escape($END))
        if (-not $m.Success) { Write-Output "盘点文件里没有 state 块标记：$BEGIN"; exit 2 }

        $inner = $m.Groups[1].Value
        $lines = @($inner -split "`r?`n" | Where-Object { $_.Trim().StartsWith('|') })
        if ($lines.Count -lt 2) { Write-Output 'state 块里没有表头'; exit 2 }
        $head = $lines[0]; $sep = $lines[1]
        $body = if ($lines.Count -gt 2) { @($lines[2..($lines.Count - 1)]) } else { @() }

        $today = (Get-Date).ToString('MM-dd')
        $newRow = "| $Stream | $State | $StopAt | $Next | $Ask | $today |"
        $hit = $false
        $body = @($body | ForEach-Object {
                if ($_ -match ('^\|\s*' + [regex]::Escape($Stream) + '\s*\|')) { $hit = $true; $newRow } else { $_ }
            })
        if (-not $hit) { $body += $newRow }

        $newInner = (@($head, $sep) + $body) -join "`n"
        $newBlock = $BEGIN + "`n" + $newInner + "`n" + $END
        $txt = $txt.Substring(0, $m.Index) + $newBlock + $txt.Substring($m.Index + $m.Length)
        Write-Text $mdPath $txt

        # 机读真源：注入用两行
        if ($Locate) { $idx.inject.locate = $Locate }
        $idx.inject.project = $Project
        $idx.inject.status = ("{0}{1}：{2}" -f $Stream, $State, (Cut $Next 40))
        $idx.inject.pointer = ("流程盘点\{0}" -f $proj.file)
        $idx.updated = (Get-Date).ToString('yyyy-MM-ddTHH:mm:sszzz')
        foreach ($p in $idx.projects) {
            if ($p.key -eq $Project) {
                $p.activeStream = $Stream
                $p.state = $State
                $p.updated = $idx.updated
            }
        }
        Save-Index
        Save-Lock
        Add-History ([ordered]@{
                project = $Project; stream = $Stream
                from = ("{0}/{1}" -f $oldStream, $oldState); to = $State
                stopAt = $StopAt; next = $Next
                supersede = $Supersede; supersededBy = $SupersededBy; reason = $SupersedeReason
                edit6     = $Edit6; git = '（随本次提交）'
            })
        Build-Overview
        $gitMsg = Git-Commit ("盘点: {0}/{1} {2}" -f $Project, $Stream, $State)
        Write-Output "已写：$mdPath"
        Write-Output ("注入行：[f1] {0}" -f $idx.inject.locate)
        Write-Output ("        [f2] {0} → {1}" -f $idx.inject.status, $idx.inject.pointer)
        Write-Output "锁已重算 $gitMsg"
        exit 0
    }
}
