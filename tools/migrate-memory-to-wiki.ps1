# migrate-memory-to-wiki.ps1 —— 把 memory\archive 的「卷 + 条目」迁成「一卡一条」的 wiki 形态
#
# 用法：
#   pwsh -NoProfile -File tools\migrate-memory-to-wiki.ps1            # 预演（只打印要做的事）
#   pwsh -NoProfile -File tools\migrate-memory-to-wiki.ps1 -Apply      # 真写 cards\
#
# 设计要点（改了要同步改 memory\README.md 与本文件头）：
#   · 一条 eN → 一张卡：memory\cards\<年-月>\<eN>-<短标题>.md
#   · 卡片格式对齐库内 LLM Wiki 约定：frontmatter + 一句话/要点/判据/行为锚点/关联
#   · 原文一字不改：卷里「块头五行」之后的所有行，原样搬进 `## 要点`
#   · 编号永久：eN 作文件名前缀，同时进 aliases（`eN`、`<卷号>#eN`、标题），旧锚点不断
#   · 关联由「同主题 + 手工指定」生成，只写 [[wikilink]]，不写本机路径
param(
    [switch]$Apply
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$mem = Join-Path $repo 'memory'
$archRoot = Join-Path $mem 'archive'
$cardsRoot = Join-Path $mem 'cards'

# 手工指定的边（同主题自动边之外再加这些）
$curated = @{
    'e21' = @('e49', 'e50')
    'e26' = @('e39', 'e41')
    'e30' = @('e33')
    'e33' = @('e30', 'e49')
    'e38' = @('e47')
    'e39' = @('e26')
    'e41' = @('e26', 'e44')
    'e42' = @('e51')
    'e44' = @('e56', 'e41')
    'e47' = @('e38', 'e51')
    'e49' = @('e21', 'e50')
    'e50' = @('e21', 'e49')
    'e51' = @('e42', 'e52', 'e53', 'e54', 'e55')
    'e52' = @('e51', 'e53')
    'e53' = @('e51', 'e52')
    'e54' = @('e51', 'e56', 'e57')
    'e55' = @('e51', 'e47')
    'e56' = @('e44', 'e54', 'e57')
    'e57' = @('e54', 'e56')
}

function Get-Slug([string]$title) {
    $s = $title -replace '[：:；;／/\\|、，,。．·\?？!！"“”\'’（）()\[\]【】]', '-'
    $s = $s -replace '[<>:"/\\|?*\x00-\x1F]', '-'   # Windows 文件名非法字符：< > : " / \ | ? * 与控制符
    $s = $s -replace '\s+', '-'
    $s = $s -replace '-{2,}', '-'
    $s = $s.Trim('-', '.')
    if ($s.Length -gt 30) {
        $s = $s.Substring(0, 30)
        # 截断别切在半句里：回退到最后一个词边界
        $cut = $s.LastIndexOf('-')
        if ($cut -ge 12) { $s = $s.Substring(0, $cut) }
        $s = $s.TrimEnd('-', '.')
    }
    if (-not $s) { $s = 'card' }
    return $s
}

$volFiles = Get-ChildItem -LiteralPath $archRoot -Recurse -File -Filter '*.md' | Where-Object { $_.Name -match '^\d{2}-' }
$cards = @()

foreach ($vf in $volFiles) {
    $volNo = ($vf.Name -split '-')[0]
    $lines = Get-Content -LiteralPath $vf.FullName -Encoding UTF8
    $cur = $null
    foreach ($ln in $lines) {
        if ($ln -match '^###\s+(e\d+)\s+·\s+(.+?)\s*$') {
            if ($cur) { $cards += [pscustomobject]$cur }
            $cur = @{
                id = $Matches[1]; title = $Matches[2].Trim(); vol = $volNo
                date = ''; status = '生效'; topic = ''; keywords = ''; conclusion = ''
                body = (New-Object System.Collections.Generic.List[string])
            }
            continue
        }
        if (-not $cur) { continue }
        if ($ln -match '^-\s*日期：(.+?)[　\s]*状态：(.+?)[　\s]*主题：(.+?)\s*$') {
            $cur.date = $Matches[1].Trim(); $cur.status = $Matches[2].Trim(); $cur.topic = $Matches[3].Trim(); continue
        }
        if ($ln -match '^-\s*关键词：(.+?)\s*$') { $cur.keywords = $Matches[1].Trim(); continue }
        if ($ln -match '^-\s*结论：(.+?)\s*$') { $cur.conclusion = $Matches[1].Trim(); continue }
        $cur.body.Add($ln)
    }
    if ($cur) { $cards += [pscustomobject]$cur }
}

"卷文件：$($volFiles.Count) 份；解析出条目：$($cards.Count) 条"
$ids = $cards | ForEach-Object { $_.id }
$dups = $ids | Group-Object | Where-Object { $_.Count -gt 1 }
if ($dups) { "！重复编号：$(($dups | ForEach-Object { $_.Name }) -join ',')"; exit 2 }
$nums = $cards | ForEach-Object { [int]($_.id -replace '^e', '') } | Sort-Object
$missing = 1..($nums[-1]) | Where-Object { $_ -notin $nums }
if ($missing) { "！编号断档：$(($missing | ForEach-Object { "e$_" }) -join ',')"; exit 2 }

# 同主题分组（用于自动边）
$byTopic = @{}
foreach ($c in $cards) {
    if (-not $byTopic.ContainsKey($c.topic)) { $byTopic[$c.topic] = @() }
    $byTopic[$c.topic] += $c.id
}

$plan = @()

# 先算全部文件名：语义名（无编号前缀）走 C 方案，重名时追加 -eN 消歧
$slugById = @{}
$used = @{}
foreach ($c in $cards) {
    $s = Get-Slug $c.title
    if ($used.ContainsKey($s)) { $s = "$s-$($c.id)" }
    if ($used.ContainsKey($s)) { $s = "$s-2" }
    $used[$s] = 1
    $slugById[$c.id] = $s
}

foreach ($c in $cards) {
    $datePart = ($c.date -split '\s+')[0]
    $month = $datePart.Substring(0, 7)
    $slug = $slugById[$c.id]
    $fileName = "$slug.md"
    $dir = Join-Path (Join-Path $cardsRoot $month) ''
    $path = Join-Path $dir $fileName

    # 正文原样，去掉首尾空行
    $bodyLines = @($c.body | Where-Object { $_ -ne $null })
    while ($bodyLines.Count -gt 0 -and $bodyLines[0].Trim() -eq '') { $bodyLines = @($bodyLines | Select-Object -Skip 1) }
    while ($bodyLines.Count -gt 0 -and $bodyLines[-1].Trim() -eq '') { $bodyLines = @($bodyLines | Select-Object -Skip 0 | Select-Object -SkipLast 1) }

    # 判据：正文里提到「验收」的那一句，只摘「验收」之后的片段，不重复整段
    $crit = @()
    $critSrc = $bodyLines | Where-Object { $_ -match '验收' } | Select-Object -First 1
    if ($critSrc) {
        $i = $critSrc.IndexOf('验收')
        if ($i -ge 0) { $crit = @('- ' + $critSrc.Substring($i)) }
    }

    $kwList = @($c.keywords -split '/' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $aliases = @($c.id, "$($c.vol)#$($c.id)", $c.title)

    # 关联：手工边优先，再补同主题兄弟（最多补到 6 条）
    $edges = New-Object System.Collections.Generic.List[string]
    if ($curated.ContainsKey($c.id)) { foreach ($e in $curated[$c.id]) { $edges.Add($e) } }
    foreach ($sib in ($byTopic[$c.topic] | Where-Object { $_ -ne $c.id })) {
        if ($edges.Count -ge 6) { break }
        if (-not $edges.Contains($sib)) { $edges.Add($sib) }
    }

    $fm = @()
    $fm += '---'
    $fm += 'type: memory'
    $fm += "status: $($c.status.Trim())"
    $fm += "created: $datePart"
    $fm += "updated: $datePart"
    $fm += "title: $($c.title)"
    $fm += 'project: dsh-dispatch-team'
    $fm += 'project_key: dsh-dispatch'
    $fm += "topic: $($c.topic)"
    $fm += "card_id: $($c.id)"
    $fm += "tags: [memory/$($c.topic), memory/$(($datePart -split '-')[0..1] -join '-')]"
    $fm += "aliases: [$($aliases -join ', ')]"
    $fm += "keywords: [$($kwList -join ', ')]"
    $fm += "origin: memory/archive/$month/$($vf.Name)#$($c.id)"
    $fm += '---'
    $fm += ''
    $fm += '## 一句话'
    $fm += $c.conclusion
    $fm += ''
    $fm += '## 要点'
    $fm += ''
    $fm += $bodyLines
    if ($crit.Count -gt 0) {
        $fm += ''
        $fm += '## 判据'
        $fm += ''
        $fm += $crit
    }
    $fm += ''
    $fm += '## 行为锚点'
    $fm += ''
    $fm += "- [[$datePart]] · ``$($c.id)`` · 原锚点 ``$($c.vol)#$($c.id)``"
    $fm += ''
    $fm += '## 关联'
    $fm += ''
    if ($edges.Count -eq 0) { $fm += '- （暂无）' }
    foreach ($e in $edges) {
        $t = ($cards | Where-Object { $_.id -eq $e } | Select-Object -First 1)
        if ($t) {
            # 只写文件名不写路径：Obsidian 按文件名解析 wikilink，跨月也能点到
            $fm += "- [[$($slugById[$e])|$e · $($t.title)]]"
        }
    }
    $fm += ''

    $plan += [pscustomobject]@{ Path = $path; Content = ($fm -join "`r`n"); Id = $c.id; Title = $c.title }
}

"计划写卡：$($plan.Count) 张；目录：$cardsRoot"
foreach ($p in ($plan | Select-Object -First 3)) { "  样例：$($p.Path)  ($($p.Id) · $($p.Title))" }

if (-not $Apply) { "预演结束（未写盘）。加 -Apply 真写。"; exit 0 }

foreach ($p in $plan) {
    $d = Split-Path -Parent $p.Path
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
    [IO.File]::WriteAllText($p.Path, $p.Content, (New-Object Text.UTF8Encoding $false))
}
"已写：$($plan.Count) 张"
$sizes = Get-ChildItem -LiteralPath $cardsRoot -Recurse -File | Measure-Object -Property Length -Sum
"cards 合计：$($sizes.Count) 文件 / $([math]::Round($sizes.Sum/1024,1)) KB；最大单卡 $([math]::Round(((Get-ChildItem -LiteralPath $cardsRoot -Recurse -File | Measure-Object -Property Length -Maximum).Maximum)/1024,2)) KB"