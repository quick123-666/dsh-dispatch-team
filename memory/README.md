# 记忆怎么放、怎么找（一卡一条 · LLM Wiki 形态）

一句话：**一张卡一件事，核只放「忘了会出事」的指针，卡里放「当时到底发生了什么」，流水只追加不改。**

形态借库内 LLM Wiki（`<KNOWLEDGE_BASE>\3-Projects\自生长知识库\wiki\concepts\` 那份母版）：
frontmatter + 固定段 + `[[双链]]`，区别只是这里按项目、按年月放。

## 记忆在哪（2026-12-12 起单点真源）

**真源只有一份**：`<KNOWLEDGE_BASE>\3-Projects\dsh-dispatch-team\repo\memory`
（声明在 `control\copies.json` 的 `memoryRoot` 字段 —— 那文件是 neverTouch，四处手改）

其余三份副本的 `memory\` 目录是 **junction（目录联接）**指向真源：

| 副本 | memory/ 是什么 |
|---|---|
| repo | **真源本体** |
| desktop / chat / template | junction → 真源 |

所以：**在哪个副本里写记忆，写的都是真源那一份**，四份永远一致，改一处四份都变。
`memory\` 整组不进 `mustMatch`、也不进 `sync.ps1` 的同步面 —— 留在这儿会被 S15 逼着四处哈希一致，
那等于把「四份各一份记忆」又请回来。

改记忆只改真源那一处。**别在副本里建 junction 之外的东西**，那会变回多份。

| 层 | 文件 | 硬上限 | 谁读 |
|---|---|---|---|
| 核 | `home.md` | **≤ 3.5 KB / ≤ 30 条 / 单条 ≤ 70 字**（含 `- 日期 [状态] 结论 → eN` 整行） | 每轮常驻 |
| 卡 | `cards/<年>-<月>/<语义短标题>.md` | **单卡 ≤ 4 KB**，一张卡只讲一件事 | 按需检索，一次读一张 |
| 索引 | `_index.md` | **≤ 1 KB**，且「索引 + 最重卡 ≤ 12 KB」 | 检索第二跳 |
| 地图 | `maps/MOC-<主题组>.md` | **单页 ≤ 4 KB** | 按主题逛（Obsidian 里点得开） |
| 流水 | `../logs/` | 不设限，只追加 | 审计 |

阈值仍借 `kb-project-spec-tables` 的体积口径：常驻红线 3.5 KB（每轮重复付）、单文件黄线 4 KB、单次读入 12 KB。

## 核怎么进上下文（2026-12-12，唯一一条真注入链）

宿主只认 `AGENTS.md` 一个注入面：它**每轮重读**这个文件，但**不解析** `@import`（实测过：`@memory/home.md` 只以字面量出现，文件内容没被展开）。所以核要进上下文，只能复制进 AGENTS：

```
memory\home.md（真源） → tools\build-agents-core.ps1（生成） → AGENTS.md 的 memory-core 块 → 每轮注入
```

```powershell
pwsh tools\build-agents-core.ps1          # 改完核就重生成（22 条，整块替换）
pwsh tools\build-agents-core.ps1 -Check   # 只比对；run.ps1 的 M3 每次体检都调它
pwsh .\run.ps1 -UpdateHash                # 注入块在 AGENTS.md 里，AGENTS 在 mustMatch
```

顺序不能反：核 → 生成 → 重登记 → sync。漏了生成，`run.ps1` 报「注入块过期（M3）」直接 exit 1，不会静默带旧结论上班。生成块带 `<!-- BEGIN/END memory-core -->` 标记，**别手改块内内容**，改了也会被下次生成覆盖。

## 写核

- 只写「如果不知道就会做错」的一句话结论，**整行不超过 70 字**（日期、状态、锚点都算在内；`lint-memory.ps1` 按整行长度判）；写不清就说明它该进卡
- **只收 AGENTS.md / RULES.md / 角色卡里都没有的**：本文件、规则、角色卡已经在每轮注入的话，抄进核就是第二份真相，迟早漂移（2026-12-11 核里 19 条有 17 条与本文件同义，`mustMatch 11 件` 就是漂移留下的错数）
- 形状固定：`- YYYY-MM-DD [状态] 结论 → eN`，例 `- 2026-12-11 [生效] gates 四布尔，plan 是所有人的前置 → e39`
- 锚点统一写 `eN`（卡片 id）；旧写法 `NN#eN`（卷号#条目）仍被检索与派单认，但核里不再用
- 状态只有三种：`生效` / `已被取代` / `仅历史`（卡里写 `superseded`，核里写「已被取代」，lint 两种都认）
- 核里不写过程、不写读数、不写「当时试了几次」

## 写卡

- 目录按年月：`cards/2026-12/`；**文件名是语义短标题**（C 方案，2026-12-12 定），不带 `eN-` 前缀，最长 30 字、断词处截断：
  `中文路径曾让护栏整条静默失效-stdin-必须按-UTF.md`
- `eN` 不再出门，它是卡的身份（`card_id`）与 alias：**三处唯一 —— `card_id` / 文件名 / `aliases` 任意组合都不许撞**（lint 硬校验，撞了点名到冲突值）
- 卡的样子：

```
---
type: memory
status: 生效                               # 生效 / 仅历史 / superseded
created: 2026-12-11
updated: 2026-12-12
title: 中文路径曾让护栏整条静默失效
project: dsh-dispatch-team
project_key: dsh-dispatch
topic: 护栏
card_id: e33
tags: [memory/护栏, memory/2026-12]
aliases: [e33, 07#e33, 中文路径曾让护栏整条静默失效]
keywords: [中文路径, stdin, UTF-8, fail-closed]
origin: memory/archive/2026-12/07-中文路径与编码.md
---

## 一句话

stdin 必须按 UTF-8 字节读，解不出载荷就 fail-closed。

## 要点

- （原来的条目正文，一字不改）

## 判据

- （正文里「验收」之后的片段；没有就留空）

## 行为锚点

- [[2026-12-12]] · e33 · 原锚点 07#e33

## 关联

- [[记忆从「卷-+-条目」升级成「一卡一条」的-wiki-形态]]
- [[另一张同主题的卡]]（链接只写文件名，不写路径，Obsidian 才解析得动）
```

- 13 个 frontmatter 字段必填：`type / status / created / updated / title / project / project_key / topic / card_id / tags / aliases / keywords / origin`
- 必填段三个且不许空：`## 一句话` / `## 要点` / `## 行为锚点`；`## 判据`、`## 关联`可选
- 被取代的卡：`status: superseded` + `superseded_by: [[新卡文件名]]`，两步缺一 lint 就红（2026-12-12 给 e25/e29/e42 补过这三处）
- 主题只能从词表里选：`骨架 / 决策 / 路由 / 闸门 / 护栏 / 副本 / 仓库 / 记忆 / 技能 / 环境 / 工具 / 纪律 / 事故 / 账本 / 闭环 / 验收 / 备份`
- **关键词就是检索词典，写它的标准是「别人会怎么问」，不是「我怎么概括」**（`lint-memory.ps1` 已硬校验）：至少 2 个、每个 ≥2 字、不许重复。同一个意思把口语说法也列上（`快照/备份/留底`、`未接线/钩子/拦住`、`先闸后做/方案闸/放行`）
- **不许用泛词当词典**：`脚本 / 路径 / 记忆 / 回执 / 规则 / 副本 / 快照` 这类单独出现能命中十张以上不同卡的词，会把这张卡在所有相关查询里顶到第一。换成只说一件事的说法（`硬编码 / 本机路径 / 单点真源 / 回执字段`）。判据是 `test-recall.ps1 -Max 1`：泛词一多，top1 就掉（2026-12-12 从 20/31 修到 31/31，见 e69）。泛词暂未做机械判据 —— 一刀切会一次红掉十几张卡，得先把存量逐张收窄再上 deny-list
- **别抄别人的词典**：把「评审/95分/快照/gates/四布尔」全塞进自己 `keywords` 的卡会变成万能磁铁（e61 曾如此）。词典只描述本卡那一件事
- **卡里不许出现本机路径形状**（盘符起头的绝对路径、带用户名的家目录、鲸鱼卡仓库路径等）：副本会推到公开远端，带路径的卡过不了 lint；要指位置就写相对路径，或写「见 `control\copies.json`」
- `eN` 一次分配终身不变；要更正就在卡里加 `- 更正：…`，不改原话

## 问答进慢线：他要什么、我缺在哪（2026-12-14 加）

慢线过去只读「命中 / 引用 / 缺口 / 放行原话」四口，**不读会话本身**——于是「他反复催同一件事」「我得先问一句才能动手」这类最能说明「更懂你」的痕迹，全丢了。现在补第五口：

| 侧 | 从哪来 | 谁写 |
|---|---|---|
| 用户侧 | 知识库 `work\sessions\<日期>\<会话>.md` 的 `## 用户` 段（`[Un]` 逐字原话） | 计划任务「KB-会话采集」自动（`capture-sessions.ps1`） |
| 助手侧（提问） | 同文件的 `## 助手（提问）` 段（`[Qn]`，抽问号短句、会话内去重、每会话 12 条） | 同上 |
| 助手侧（当场） | `memory\fast\<年>-<月>\fN-*.md` 的 `## 我问` 段 + frontmatter `ask:` | `tools\fast-log.ps1 -Ask "…"` |

```powershell
pwsh tools\slow.ps1 daily -Apply                 # 出 memory\slow\qa.json（默认读库内 work\sessions，窗口 30 天）
pwsh tools\slow.ps1 daily -QaDays 7              # 收窄窗口
pwsh tools\slow.ps1 daily -SessionsRoot '…'      # 换源（排查用）
pwsh tools\fast-log.ps1 -Ask "要不要合并这两个夹" -UserWords "是一个就合并" -Add "归属确认后合并同名项目" -Topic 项目
```

`qa.json` 字段：`sessions / days / userLines / askLines / topics[] / topUser[] / pairs[] / pairCount / recentAsk[] / byDate[]`。

**配对（2026-12-14 补）**：旧版按 role 分三堆收集，顺序一丢，「我的提问」和「你的原话」就各自成列、对不上。现在采集按消息先后走轮次，会话文件多一段 `## 问答配对`：

```
[P1] 我问：要接吗？ ⇒ 他答：全部真接
```

配对规则机械可判、写在采集脚本里：助手某轮问的**最后一个**问题先挂起，紧接的那条真人消息即答案；若那条消息本身是反问（以 `？` 结尾，或以「吗/呢/多少/什么/为什么/怎么/是否」收尾，或以「能不能/要不要/有没有」开头）则视为换话题，丢掉这一问不硬配——**宁可少配，不许错配**。自动化消息（cron 台词）不算答，挂起的问题留给下一条真人消息。实测今日一份会话 20 组、问与答都能在原文逐字对上。

口径三条，别越界：

- **统计是素材，不是结论**。数字不进核；判断要写成卡：`kind: user` + `project: 全局` + `evidence_ids` 指向 `memory/slow/qa.json` 或 `work/sessions/…`，例 `e107`（30 天里「做了多少了」26 次 → 主动报进度）。
- **主题分类是关键词兜底**，不是语义。`短指令`（≤3 字）与 `自动化消息` 各自单列——它们是画像信号（他只回「做」「2」）和噪声（定时任务台词），不该混进「其它」。
- **两侧都要看**：只看他说什么会把「我反复追问」这种我自己的缺口藏起来；`recentAsk` 用来复盘「下次同类问题，能不能一次问到能判死的答案」。

## 快线：EPG 层（2026-12-13 加，借 GAM）

慢线（`cards\` + `maps\`）是结论层；快线是**原始证据层**，对应 GAM 的 Event Progression Graph。两层物理分开，实时噪声进不了慢线。

| 层 | 位置 | 规则 |
|---|---|---|
| 快线 EPG | `fast\<年>-<月>\fN-<短名>.md` | 一条原话一件，**只追加不改**；必填 `type/tier/seq/id/topic_guess/created/source`；≤2 KB；**禁出链**（否则污染引用计数与晋级）；永不进核 |
| 慢线 TAN | `cards\` + `maps\MOC-*.md` | 现有全部规矩不变 |

### 账号分房间 + 号段（2026-12-16 起，多账号并行写）

- **房间**：`-Account` 非空时写 `fast\<account>\<年>-<月>\fN-*.md`，frontmatter 多一行 `account: <同键|shared>`；不带 `-Account` 的老调用照旧写 `fast\<年>-<月>\`（DSH 侧 SessionStart/闸收尾不受影响）。
- **账号键**：`<客户端>-<profile>`，如 `doubao-default` / `doubao-profile2` / `work-profile2`。客户端里**没有稳定账号标识文件**（2026-12-16 实测），所以同一 profile 换号仍会混档、同一账号在两套客户端会分成两个房间——这是已知边界，别当成缺陷去「修」。
- **序号**：`_seq-alloc.json` 记全局 `last` 与每账号已租号段；租号与发号都进 `.seq.lock`（CreateNew 独占、30 秒陈旧自愈）。并发**只会浪费号**（空洞），绝不重号；空洞台账 `_seq-alloc.jsonl`（`block_reuse:false` 那行是租号）。
- **列举**：`_index.jsonl` 一行一件（account/seq/id/path/topic），跨账号**只读这一份**；`_seq.json` 保留为最大号兼容字段。
- **召回不隔离**：`search-memory.ps1` 递归扫 `fast\`，账号只隔离写、不隔离读；核（`home.md`）仍单点，永不按账号分支。

```powershell
pwsh tools\fast-log.ps1 -Add "闸门五项缺一不可，放行原话只认人说的" -Topic 闸门
pwsh memory\search-memory.ps1 -Query "检索三因子" -Scope fast     # 只看未巩固证据
pwsh memory\search-memory.ps1 -Query "检索三因子" -Scope both     # 结论 + 证据
```

检索默认 `-Scope slow`，**行为与以前完全一致**；快线没有结论，只回「（快线·未巩固）」。

## 项目归属：-Project（2026-12-13 加）

单脑只有一套记忆，默认**不筛项目**（行为不变）。要防串项目就显式传：

```powershell
pwsh memory\search-memory.ps1 -Query "快线" -Project dsh-dispatch-team   # 只留本项目 + 全局卡
pwsh memory\search-memory.ps1 -Query "偏好" -Project 全局                # 只查跨项目画像卡
```

口径：卡上 `project` + `project_key` 两个字段；`project_key: global` 的卡（画像/通用习惯）在任何项目筛选下都在。写卡时用 `tools\mind.ps1 -Project … -ProjectKey …`（画像默认就是 `全局 / global`）。

## 巩固：语义边界触发（2026-12-13 加）

不靠定时、不靠条数阈值，靠**语义边界**决定什么时候把一段事件压成一张卡（GAM 的 Semantic-Event-Triggered State Switching）：

```powershell
pwsh tools\consolidate.ps1            # 试跑，只打印提案，不写文件
pwsh tools\consolidate.ps1 -Apply     # 落卡：一段一卡，写完自动跑 lint，红就删卡回滚、游标不动
```

- 边界：相邻两件的 2-gram Jaccard < `-Threshold`（默认 0.10），或 `topic_guess` 变化 → 切段
- 兜底强制切：单段 > `-MaxSpan`（默认 8 件）或跨 > `-SpanDays`（默认 3 天）——防边界漏判导致永不巩固
- 不足 `-MinEvents`（默认 2 件）的尾段**留在快线待积**，不动游标推进的一部分
- 游标在 `fast\_state.json` 的 `lastSeq`；**事件本身永不改写**（流水只追加），重跑试跑结果一致
- 实话：这是**词面边界**（确定性、离线、可复算），不是 embedding 语义。要真语义得接本地向量模型，接口留在这里

## 双粒度与三因子（2026-12-13 加）

- **双粒度**：检索每条命中多回一行 `≈ 一句话`（摘要层，取自 `## 一句话`），判断要不要 `-Raw` 下钻明细层。卡结构没变，只是把已有的两段用起来。
- **三因子重排**：分数 = `(检索分 + 引用加成 + 层级加成) × β_time × β_role × β_conf`，默认 β=1.4，`-BetaTime/-BetaRole/-BetaConf` 可调。
  - β_time：查询带「上次 / 最近 / 最新 / 本周 / 2026-12」这类时间词才启用，按 `updated` 新旧 1.4 / 1.0 / 0.7
  - β_role：查询带角色或工序词（planner / builder / reviewer / router / 派单 / 评审 / 路由）且卡的 `topic` 对得上才启用
  - β_conf：查询带「判据 / 验收 / 证据 / 凭什么」这类置信意图，且卡是 `生效` 又有非空 `## 判据` 才启用
  - **只在同层内乘**，不动「生效 → 仅历史 → 已被取代垫底」；三因子出问题的第一档降级是把三个 β 全设 1.0（等价关闭）
  - `-Explain` 打印三个因子，`test-recall.ps1` 两种模式的通过数必须不低于改动前（Digest 32/32、Default 30/34）

分级**不手填**，由事实算（`lint-memory.ps1` 的「层级」行、`search-memory.ps1` 的引用加成同一口径）。手填的分级一定会僵在某一级 —— 母版 wiki 里 47 页全是 `seedling` 就是这么来的。

| 档 | 判据（机械可算） | 待遇 |
|---|---|---|
| 草稿 | `生效` + 建卡 < 7 天 + **零引用**（没有一张卡 `[[链接]]` 它） | 检索里不加成；7 天还零引用就该合并或退役 |
| 生效 | `生效` + 其余 | 正常参与检索 |
| 常青 | `生效` + **被 ≥2 张卡引用** + 存在 **≥14 天** + 未被取代 | 检索 +1；核里优先挂它 |

- 引用数 = 有几张卡的正文 `[[本卡文件名]]` 指向它。想让它晋级，就**在别的卡里真的引用它**，不是改个字段。
- **核的准入**：核条目只许指向 `生效` 卡（`superseded` / `仅历史` 一律 lint 红）。核是每轮付钱的常驻层，只放现行口径。
- 降级不用写代码：卡被 `superseded` 后自动退出全部加成；引用被删掉就掉回草稿。

## 合并：一个概念只留一页

- 同一 `title` 出现两张 → lint 红（「同标题多页」）。合并方式仍是老的：旧卡 `superseded` + `superseded_by`，新卡写新口径，双链互指。
- 文件名不许是 hash 形（母版那种 `kb-self-growth-src-004e8cbb.md`）→ lint 红。语义短名是 C 方案（2026-12-12）定下的硬规矩，改回来就等于退回母版。

## 索引与地图（生成物，别手改）

```powershell
pwsh tools\build-memory-index.ps1            # 重生成 _index.md 与 maps\MOC-*.md
pwsh tools\build-memory-index.ps1 -Check     # 只比对不写盘（lint 的新鲜度检查调它）
```

6 个 MOC 组：规则与纪律 / 闸门与路由 / 仓库与副本 / 事故与写法 / 记忆与账号 / 环境与工具。
手改地图 = lint 报「索引过期」，所以卡一动就重跑一次。

## 卡上必须有「原话」和「错」（2026-12-13 起，底座口径）

判据只有一条：**这张卡能不能指向「用户当时怎么说的」和「我错在哪」**。指不到，就不是这一层的东西。

| 字段 | 写什么 | 硬口径 |
|---|---|---|
| `user_words` | 用户那句话的**逐字原文** | 一个字都不许改、不许压缩成「用户要求 X」。多个片段用 ` \|\| ` 分隔，各带时间戳 |
| `error` | 我犯的错，三段：`现象` / `判据`（怎么算错）/ `改法` | 三段缺一不许写卡；只写「要小心」这种没有判据的不算 |
| `kind` | `user` / `error` / `system` | 缺省当 `system`（历史卡即如此），**system 不进核** |
| `evidence_ids` | 支撑这张卡的证据：`eN` 卡 id、`logs/…` 或 `work/…` 路径 | 挂不上任何证据 → `status: pending`，不许 `生效` |

三条由此派生：

- 进核资格 = `kind ∈ {user, error}` **且** `evidence_ids` 非空；热度（`Hits`/`Cite`）只决定先后，不决定资格。
- 事件卡（`memory\fast\`）里的「原话」段必须是逐字原文；我写摘要就写摘要，不许占用这个段。摘要放「处理」段。
- 特例：`system` 卡可以进核，但只能走人工钉住（手工写进 `home.md` 并注明理由），不走 `slow.ps1` 自动晋级。
## 找记忆

```powershell
pwsh memory\search-memory.ps1 -Query "中文路径"          # 先核、再索引、再卡，只回 id + 结论一行
pwsh memory\search-memory.ps1 -Query "哈希" -Topic 副本    # 收窄主题
pwsh memory\search-memory.ps1 -Query "e56" -Raw          # 要原文才加 -Raw（打整张卡）
pwsh memory\search-memory.ps1 -Query "05#e56" -Max 1     # 旧锚点仍可直取（alias 命中）
```

判读量：核（常驻）+ 索引 + 最重卡 ≤ 3.5 + 12 KB 之内，**永远不要整目录读**。

### 长问句先拆词（2026-12-12，借鉴 Schema-Mem 的 K_q=LLM(q)）

中文问句没有空格，把整句当一个 token 是**真实故障**，不是理论洁癖：同一套 34 条考卷，`-Max 1` 下只按空格切词时 top1 是 1/32，拆词后 19/32（`test-recall.ps1 -Mode Default` 可复算），查空条数归零。

| 层 | 判据 | 治什么 |
|---|---|---|
| tier 3 | 原拼写 token 全中 | 精确查询、旧锚点 `05#e56`，行为与改造前一致 |
| tier 2 | 去标点、去停用词后切出的词块覆盖 ≥60% | 「过期作废卡还会不会抢答排第一」这类口语长问句 |
| tier 1 | 字符 2-gram 覆盖率混分 ≥0.1 | 词块也切不准时兜底，保证不查空 |

- **兜底只在严格命中全空时启用**：多词且每个词都是短关键词（≤5 字）＝用户在指定 AND，如 `-Query "中文路径 不存在的词"` 必须返回无命中；`strictHits` 非空就只回严格结果。词里夹英文的长句（「mustMatch 现在到底要登记几件」）算句子，允许兜底。
- 词块整串没命中时，允许用它自己的 2-gram 六成命中算命中——治「作废卡还会抢答」vs「作废卡不再抢答」这类一字之差。
- 停用词表是写死的，不调 LLM：可复算、离线、跑得起回归。想加词改 `Split-QueryTerms`，改完重跑两种模式。

### 检索带邻居（-Neighbors）

```powershell
pwsh memory\search-memory.ps1 -Query "作废卡抢答" -Max 2 -Neighbors
```

每张命中的卡后面跟最多 2 行 `↳ [eNN] 标题（邻居）`，取自该卡「关联」段的 `[[双链]]`；邻居在**过滤范围之外**的卡里找（`-Topic` 收窄时也能补出来），跳过已被取代的、已经显示过的。理由：只回一张卡等于把「它依赖哪条前提」藏起来，模型拿半条规则去执行是最贵的错。默认关，`test-recall.ps1` 不走它，考卷格式不变。（2026-12-12 前是单卡返回，且默认模式整句查空。）

## 体检

```powershell
pwsh memory\lint-memory.ps1          # 红线 + 字段 + 唯一性 + 死链 + 本机路径 + 索引新鲜度
```

红线（任一不过 exit 1，`run.ps1` 会连带报错）：核 ≤3.5 KB、核 ≤30 条、单卡 ≤4 KB、`_index` ≤1 KB、地图单页 ≤4 KB、索引+最重卡 ≤12 KB、**核里同一锚点最多一行**（两条指同一张卡 ＝ 该合并，多条结论挂双链）。

## 谁来搬

- 新决策：先写一张卡（原话进「要点」），再在核里加一行指向它；核满了先把最老的「仅历史」条目降级出核
- 口径变了不删旧卡：旧卡 `status: superseded` + `superseded_by`，新卡写新口径，双链互指
- 月度收口：新卡进 `cards/<年>-<月>/`，跑一次 `build-memory-index.ps1`
- 改结构（分层、阈值、字段、词表）先改这个文件，再改 `lint-memory.ps1`，两者对不上就是假绿

## 过滤口径（三层一致）

- -Since / -Status 对**核条目也生效**（核里每行都有日期与状态）。
- -Topic 对核条目按「它指向的那张卡的主题」判，判不出就剔除——不静默放行。
- **索引行不参与任何条件收窄**（它那列是卡名不是词表主题，也没有日期/状态），否则会漏进假命中。
- -Status 只认 生效 / 仅历史 / superseded / 已被取代，写别的直接 exit 2；写错一个字若静默返回 0 条，等于把「查过、无命中」变成假证据。
- -Raw 时只打命中那张卡的全文；不 -Raw 时核优先（当前有效口径）。
- 排序（实现见 `search-memory.ps1` 的 `Get-StatusRank` / `Get-PromoteBoost`）：**生效 → 仅历史 → 已被取代垫底**；同层比「分数 + 引用加成」，同分新卡优先。写在这儿的契约，代码里没有就是假绿（2026-12-12 之前正是：契约写了「已被取代垫底」，排序只按分数，四条探针 top1 全是作废卡）。

## 负例测试台

```powershell
pwsh tools\test-memory.ps1        # 在 %TEMP% 镜像里把东西改坏，验 32 条红线；真仓只读
```

覆盖：核超体积 / 核超条数 / 单卡超体积 / 卡缺字段 / 卡缺内容段 / alias 重复 / 卡内本机路径 / superseded 缺指向 / 死链 / 索引过期 / S16 改坏一件 / 检索十一个用例 / 派单闸十例。退出码 0 全过、1 有用例不过。

### 真实留出集（没有标准答案的题）

```powershell
pwsh tools\test-holdout.ps1 -Sample 20      # 抽 20 条真实提问，写 memory\holdout-<日期>.csv
```

题从 `.sessions\**\system\trajectory.jsonl` 的 `role=user` 原文里取（当前去重后 1563 条），按 sha256 排序取前 N（同一批题换机器换时间都一样），并剔除 `questions.md` 里已当过考题的句子。判三件事：查空率（>20% exit 1）、top-N 命中条数、邻居带出率；**不判对错**——它没有标准答案，假装能判对错就是自欺。自己写的 34 条只证明「照我的问法能查到」，留出集才证明「照别人的问法也能捞到」。