#Requires -Version 7.0
<#
.SYNOPSIS
  任务动作表（tasktable）：建表之前先把问题还原，再把「一句要求」裂成 N 行对象×程度，砍到一行主结论。

.DESCRIPTION
  为什么要它（2026-12-18 定）：
    「把那个 agent 关了」「关掉 TailRemote」这类话，字面是一个动作，
    底下至少有四种关法（禁用计划任务 / 停面板 / 停宿主 / 删防火墙），风险差三个量级。
    不先还原指代就动手，等于赌对象没搞错；不先列表就动手，等于赌关法没选错。
    所以纪律是两步：还原卡（第 0 步）→ 动作表（多维表）→ 才准碰系统状态。

  四格逻辑：
    - 行 = 对象 × 程度（不是任务，不是属性）
    - 列的入选资格只有一条：换值会换动作
    - 判据必须写到命令级（「关了」不能核）
    - 可逆性决定选哪行：能一步还原的那行才是主结论

  用法：
    pwsh tools\tasktable.ps1 need -Task "<原话>" -ChangesState yes|no -ObjectUnique yes|no|unknown -Reversible yes|no|unknown   # 判这活要不要建表
    pwsh tools\tasktable.ps1 new -Task "<原话逐字>"            # 落 tt-<时间戳>\ 两页模板
    pwsh tools\tasktable.ps1 new -Task "<原话>" -DryRun        # 只打印将建的路径，不落盘
    pwsh tools\tasktable.ps1 check [tt-<id>|<目录>|latest]     # 五条断言
    pwsh tools\tasktable.ps1 list                              # 全部表（表树节点 2 起）+ 逐张断言结论

  判定（need，三问定档 + 一条执行史，不改事实只落判定）：
    Q0 同一任务已跑偏 ≥2 次？              yes → 必跑（反复偏＝指代/判据没定死），与 Q1 无关，纯读也建
    Q1 改不改外部状态（进程/服务/计划任务/注册表/文件/端口/防火墙）？
        no → 不跑（纯读、纯写作，没有对象×程度）
    Q2 对象可能不止一个，或指法指不到唯一？  no→进 Q3；yes/unknown → 必跑
    Q3 能不能一步撤回？                     yes → 可选（只一种程度可直做）；no/unknown → 必跑
    unknown 一律按「必跑」兜底：指法不明还做决定就是在赌对象。
    -OffTrack 是人工记的次数（同一处被打回/改错算一次），脚本不替你猜。

  断言（check，全过退 0）：
    A1 还原卡五格无一 <待填>
    A2 主结论恰好 1 行（可做合计 ≤3 行 = 主 + 附带 ≤2），其余必须写「不做」
    A3 每行可做的：程度 / 指法 / 判据命令 / 可逆 四项非空，指法不许写「—」「未知」
    A4 有「什么都不动」的基线行
    A5 未知项：非空 → 退 3（表在等人）；写「无」必须带依据（`无（依据：…）`）

  退出码：0 成功 / 1 用法错 / 2 断言不过（表不合格）/ 3 未知项未决（需人确认）/ 4 环境缺件
#>
param(
    [Parameter(Position = 0)][string]$Command = '',
    [Parameter(Position = 1)][string]$Arg1,
    [string]$Task = '',
    [string]$Root = '',
    [string]$ChangesState = '',
    [string]$ObjectUnique = '',
    [string]$Reversible = '',
    [int]$OffTrack = 0,
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
# 默认表树＝repo\tasktable（本机目录联接，指向库内夹 3-Projects\任务动作表）；表只有一份物理文件。
$root = if ($Root) { $Root } else { Join-Path $repo 'tasktable' }
if (-not (Test-Path -LiteralPath $root)) {
    if ($Root) { New-Item -ItemType Directory -Path $root -Force | Out-Null }
    else {
        [Console]::Error.WriteLine("默认表树不存在：$root。应先建联接 cmd /c mklink /J `"$root`" `"<库内夹>`"，不要让它退化成普通目录")
        exit 4
    }
}

function Fail([int]$c, [string]$msg) { [Console]::Error.WriteLine($msg); exit $c }
function Write-Text([string]$p, [string]$t) { [IO.File]::WriteAllText($p, $t, [Text.UTF8Encoding]::new($false)) }

# ---- md 表解析 ---------------------------------------------------------------

# 动作表：| # | 动作 | 对象 | 程度 | 指法（唯一指到） | 现状态 | 影响面 | 可逆 | 判据命令 | 结果 |
function Get-Rows([string]$path) {
    $rows = @()
    if (-not (Test-Path -LiteralPath $path)) { return $rows }
    foreach ($ln in (Get-Content -LiteralPath $path -Encoding UTF8)) {
        if ($ln -notmatch '^\s*\|') { continue }
        $cells = @(($ln.Trim().Trim('|') -split '\|') | ForEach-Object { ($_ -replace '\*\*', '' -replace '`', '').Trim() })
        if ($cells.Count -lt 10) { continue }
        if ($cells[0] -eq '#' -or $cells[0] -match '^-{2,}') { continue }
        if (($cells -join '') -match '^[\s\-:]*$') { continue }
        $rows += [pscustomobject]@{
            N = $cells[0]; Action = $cells[1]; Object = $cells[2]; Degree = $cells[3]
            Handle = $cells[4]; Now = $cells[5]; Impact = $cells[6]; Reversible = $cells[7]
            Verify = $cells[8]; Result = $cells[9]
        }
    }
    return $rows
}

# 还原卡：| 格 | 内容 |
function Get-Restore([string]$path) {
    $map = [ordered]@{}
    if (-not (Test-Path -LiteralPath $path)) { return $map }
    $keys = [ordered]@{ '原话' = '原话'; '指代' = '指代'; '状态变化' = '状态变化'; '隐含约束' = '隐含约束'; '未知项' = '未知项' }
    foreach ($ln in (Get-Content -LiteralPath $path -Encoding UTF8)) {
        if ($ln -notmatch '^\s*\|') { continue }
        $c = @(($ln.Trim().Trim('|') -split '\|') | ForEach-Object { ($_ -replace '\*\*', '' -replace '`', '').Trim() })
        if ($c.Count -lt 2) { continue }
        foreach ($k in $keys.Keys) {
            if ($c[0] -like "$k*") { $map[$keys[$k]] = $c[1]; break }
        }
    }
    return $map
}

function Is-Blank([string]$v) { return (-not $v) -or ($v -match '^<待填>') -or ($v -match '^—$') -or ($v -match '^-$') }

function Test-Actionable($row) { return (($row.Result -match '可做|主') -and ($row.Result -notmatch '不做')) }

# ---- 断言 --------------------------------------------------------------------

function Invoke-Check([string]$dir) {
    $acPath = Join-Path $dir '动作表.md'
    $rcPath = Join-Path $dir '还原卡.md'
    $lines = @()
    $code = 0
    $rows = @(Get-Rows $acPath)
    $rest = Get-Restore $rcPath

    if (-not (Test-Path -LiteralPath $acPath) -or -not (Test-Path -LiteralPath $rcPath)) {
        $lines += 'A0 ✘ 缺页：还原卡.md 或 动作表.md 不存在'
        return [pscustomobject]@{ Code = 2; Lines = @($lines); Rows = $rows; Rest = $rest; Main = '' }
    }

    # A1 五格
    $need = '原话', '指代', '状态变化', '隐含约束', '未知项'
    $miss = @($need | Where-Object { Is-Blank $rest[$_] })
    if ($miss.Count -gt 0) {
        $lines += ('A1 ✘ 还原卡未填：' + ($miss -join '、')); $code = 2
    } else {
        $lines += 'A1 ✔ 还原卡五格已填'
    }

    # A2 主结论恰好 1 行
    $act = @($rows | Where-Object { Test-Actionable $_ })
    $main = @($act | Where-Object { $_.Result -match '主' })
    if ($main.Count -eq 1 -and $act.Count -le 3) {
        $lines += ('A2 ✔ 主结论 1 行（可做合计 ' + $act.Count + ' 行）')
    } else {
        $why = if ($main.Count -eq 0) { '没有标「主」的行' } elseif ($main.Count -gt 1) { '「主」标了 ' + $main.Count + ' 行' } else { '可做合计 ' + $act.Count + ' 行 > 3' }
        $lines += ('A2 ✘ ' + $why); $code = 2
    }

    # A3 可做行的四项
    $bad = @()
    foreach ($r in $act) {
        $f = @()
        if (Is-Blank $r.Degree) { $f += '程度' }
        if (Is-Blank $r.Handle -or $r.Handle -match '未知|待') { $f += '指法' }
        if (Is-Blank $r.Verify) { $f += '判据' }
        if (Is-Blank $r.Reversible) { $f += '可逆' }
        if ($f.Count -gt 0) { $bad += ('第' + $r.N + '行缺 ' + ($f -join '/')) }
    }
    # 每行结果必须分类，不许留空
    foreach ($r in $rows) { if (Is-Blank $r.Result) { $bad += ('第' + $r.N + '行结果空') } }
    if ($bad.Count -gt 0) { $lines += ('A3 ✘ ' + ($bad -join '；')); $code = 2 } else { $lines += 'A3 ✔ 可做行四项齐、结果都有分类' }

    # A4 基线
    $base = @($rows | Where-Object { $_.Result -match '不做' -and ($_.Action -match '基线|不动' -or $_.Object -match '^—$') })
    if ($base.Count -ge 1) { $lines += 'A4 ✔ 有基线行（什么都不动）' } else { $lines += 'A4 ✘ 缺「什么都不动」基线行'; $code = 2 }

    # A5 未知项
    $unk = $rest['未知项']
    if ($unk -match '<待填>') {
        $lines += 'A5 ◐ 未知项未填（见 A1）'
    } elseif ($unk -match '^(无|没有|none|None)' -and $unk -notmatch '依据') {
        $lines += 'A5 ✘ 未知项写「无」但没有依据（要写成 无（依据：核过什么））'; $code = 2
    } elseif ($unk -notmatch '^(无|没有|none|None)') {
        $lines += 'A5 ◐ 未知项非空 → 表在等人，不许拿去执行'
        if ($code -eq 0) { $code = 3 }
    } else {
        $lines += 'A5 ✔ 未知项=无 且带依据'
    }

    return [pscustomobject]@{ Code = $code; Lines = @($lines); Rows = $rows; Rest = $rest; Main = ($main | Select-Object -First 1).Action }
}

# ---- 升级建议：同类对象出现在 ≥3 张表 → 该升级成 .base 台账 -----------------

function Get-UpgradeHints {
    $types = '计划任务', '进程', '端口', '防火墙', '注册表', '服务', '文件', '设备', '脚本'
    $hits = @{}
    foreach ($d in (Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue)) {
        $ac = Join-Path $d.FullName '动作表.md'
        foreach ($r in @(Get-Rows $ac)) {
            foreach ($t in $types) { if ($r.Object -match $t) { if (-not $hits.ContainsKey($t)) { $hits[$t] = @() }; if ($hits[$t] -notcontains $d.Name) { $hits[$t] += $d.Name } } }
        }
    }
    $out = @()
    foreach ($t in $types) { if ($hits.ContainsKey($t) -and $hits[$t].Count -ge 3) { $out += ('建议：' + $t + ' 已在 ' + $hits[$t].Count + ' 张表出现 → 该升级成 .base 台账（同一对象类型 ≥3 次才升级，不自动建）') } }
    return $out
}

function Resolve-Dir([string]$key) {
    if (-not $key -or $key -eq 'latest') {
        $last = Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -First 1
        if (-not $last) { Fail 2 '还没有任何表，先 new -Task "<原话>"（根节点是 tasktable\模板-动作表.md，表从节点 2 起）' }
        return $last.FullName
    }
    if (Test-Path -LiteralPath $key) { return (Resolve-Path -LiteralPath $key).Path }
    $p = Join-Path $root $key
    if (Test-Path -LiteralPath $p) { return $p }
    Fail 2 "找不到表：$key"
}

# ---- 模板 --------------------------------------------------------------------

$rcTpl = @'
# 还原卡 __ID__

> 第 0 步：建表之前先还原问题。五格填满才算还原；填不出的进「未知项」，不猜。

| 格 | 内容 |
|---|---|
| 原话（逐字） | __TASK__ |
| 指代消解 | <待填> |
| 状态变化（X→Y） | <待填> |
| 隐含约束 | <待填> |
| 未知项 | <待填> |

## 还原句

> 让「<对象>」从 <A> 变成 <B>，用 <命令> 验证，不动 <W1/W2/…>。

## 还原怎么算过

写成上面这句就说明还原完成：对象唯一、状态变化明确、判据一条命令、不动的东西点到。
写不出来就说明指代没消解 —— 该问的进「未知项」，不要凭印象补。
'@

$acTpl = @'
<!-- 断言（pwsh tools\tasktable.ps1 check 自动跑；手工核对口径相同）
A1 还原卡五格任一 <待填>                    → 退 2
A2 主结论故意标「主」的行必须恰好 1 行；可做合计 ≤3 行（主 + 附带 ≤2） → 退 2
A3 每行可做的：程度 / 指法 / 判据命令 / 可逆 非空，指法不许「—」「未知」 → 退 2
A4 缺「什么都不动」基线行                    → 退 2
A5 未知项非空 → 退 3（表在等人）；写「无」必须带依据
-->
# 动作表 __ID__

任务：__TASK__
还原卡：`还原卡.md`

| # | 动作 | 对象 | 程度 | 指法（唯一指到） | 现状态 | 影响面 | 可逆 | 判据命令 | 结果 |
|---|---|---|---|---|---|---|---|---|---|
| 1 | 什么都不动（基线） | — | 不动 | — | 现状 | — | — | — | 不做（基线） |

## 结论

<待填：主结论恰好一行，之后写「附带（本条不做）」与「排除」。>
'@

# ---- 命令 --------------------------------------------------------------------

switch ($Command.ToLower()) {
    'need' {
        $text = if ($Task) { $Task } else { $Arg1 }
        if (-not $text) { Fail 1 '用法：tasktable.ps1 need -Task "<原话>" -ChangesState yes|no -ObjectUnique yes|no|unknown -Reversible yes|no|unknown [-OffTrack <次数>]' }
        if ($OffTrack -lt 0) { Fail 2 ('-OffTrack 只认 0 及以上的次数；现在读到 ' + $OffTrack) }
        $ok = 'yes', 'no', 'unknown'
        if ($ChangesState -notin $ok -or $ObjectUnique -notin $ok -or $Reversible -notin $ok) {
            Fail 2 ('三个开关各只认 yes/no/unknown；现在读到 ChangesState=' + $ChangesState + ' ObjectUnique=' + $ObjectUnique + ' Reversible=' + $Reversible)
        }
        "任务：$text"
        "输入：改外部状态=$ChangesState · 对象唯一=$ObjectUnique · 一步可撤回=$Reversible · 已跑偏=$OffTrack 次"
        $verdict = ''
        $why = ''
        if ($OffTrack -ge 2) {
            $verdict = '必跑'
            $why = 'Q0：同一任务已跑偏 ' + $OffTrack + ' 次（≥2）——反复偏说明指代或判据没定死；表第 4、8 列会逼你写死指法与判据'
            if ($ChangesState -eq 'no') { $why += '；纯读任务也一样建，主行写查证动作（对象 × 查法），只读不写' }
        } elseif ($ChangesState -eq 'no') {
            $verdict = '不跑'; $why = 'Q1=no：不改外部状态，没有「对象×程度」可拆'
        } elseif ($ObjectUnique -ne 'yes') {
            $verdict = '必跑'; $why = 'Q2=' + $ObjectUnique + '：对象可能不止一个 / 指法指不到唯一，表第 4 列会逼你把指法写死'
        } elseif ($Reversible -ne 'yes') {
            $verdict = '必跑'; $why = 'Q3=' + $Reversible + '：这一步撤不回来（或不知道能不能），表第 7 列会逼你写还原动作与判据'
        } else {
            $verdict = '可选'; $why = 'Q2=yes 且 Q3=yes：对象唯一且能一步还原；只一种程度可直做，出现 ≥2 种程度（停 / 禁 / 删）就建表'
        }
        "结论：$verdict"
        "依据：$why"
        if ($verdict -eq '必跑') {
            '下一步：pwsh tools\tasktable.ps1 new -Task "' + $text + '"'
        } elseif ($verdict -eq '可选') {
            '下一步：先落一句还原句；同一对象出现 ≥2 种程度，再 new 建表'
        } else {
            '下一步：不建表。多件活归 tools\docket.ps1 new；纯读直接做并给读数；纯写作直接交产物'
        }
        exit 0
    }
    'new' {
        $text = if ($Task) { $Task } else { $Arg1 }
        if (-not $text) { Fail 1 '用法：tasktable.ps1 new -Task "<原话逐字>"' }
        $id = 'tt-' + (Get-Date -Format 'yyyyMMdd-HHmm')
        $dir = Join-Path $root $id
        $n = 2
        while (Test-Path -LiteralPath $dir) { $dir = Join-Path $root ($id + '-' + $n); $n++ }
        $id = Split-Path -Leaf $dir
        if ($DryRun) {
            "DryRun 将建：$dir"
            "  还原卡.md（五格，原话已填）"
            "  动作表.md（10 列 + 基线行）"
            exit 0
        }
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $safe = $text -replace '|', '/'
        Write-Text (Join-Path $dir '还原卡.md') ($rcTpl.Replace('__ID__', $id).Replace('__TASK__', $safe))
        Write-Text (Join-Path $dir '动作表.md') ($acTpl.Replace('__ID__', $id).Replace('__TASK__', $safe))
        "已建：$dir"
        "下一步：① 填还原卡五格（指代/状态变化/隐含约束/未知项）② 按对象×程度写行 ③ pwsh tools\tasktable.ps1 check $id"
        exit 0
    }
    'check' {
        $dir = Resolve-Dir $Arg1
        $r = Invoke-Check $dir
        "== $dir =="
        $r.Lines | ForEach-Object { $_ }
        foreach ($h in (Get-UpgradeHints)) { $h }
        if ($r.Code -eq 0) { '结论：过 —— 可以执行主结论那一行'; exit 0 }
        if ($r.Code -eq 3) { '结论：表在等人 —— 未知项非空，先问清再执行'; exit 3 }
        '结论：不合格 —— 改表再 check'; exit 2
    }
    'list' {
        $dirs = @(Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending)
        if ($dirs.Count -eq 0) { '还没有表（根节点 模板-动作表.md，表从节点 2 起）'; exit 0 }
        foreach ($d in $dirs) {
            $r = Invoke-Check $d.FullName
            $tag = switch ($r.Code) { 0 { '过' } 2 { '不合格' } 3 { '等人' } default { '?' } }
            $task = $r.Rest['原话']
            if (-not $task) { $task = '(未读)' }
            if ($task.Length -gt 38) { $task = $task.Substring(0, 38) + '…' }
            ('{0}  [{1}]  行 {2}  主「{3}」  {4}' -f $d.Name, $tag, @($r.Rows).Count, $r.Main, $task)
        }
        foreach ($h in (Get-UpgradeHints)) { $h }
        exit 0
    }
    default {
        '用法：tasktable.ps1 need|new|check|list'
        '  need  -Task "<原话>" -ChangesState yes|no -ObjectUnique yes|no|unknown -Reversible yes|no|unknown [-OffTrack <次数>]'
        '  new   -Task "<原话逐字>" [-DryRun]'
        '  check [tt-<id>|<目录>|latest]'
        '  list'
        exit 1
    }
}
