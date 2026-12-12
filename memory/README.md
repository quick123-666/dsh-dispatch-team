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
- **卡里不许出现本机路径形状**（盘符起头的绝对路径、带用户名的家目录、鲸鱼卡仓库路径等）：副本会推到公开远端，带路径的卡过不了 lint；要指位置就写相对路径，或写「见 `control\copies.json`」
- `eN` 一次分配终身不变；要更正就在卡里加 `- 更正：…`，不改原话

## 索引与地图（生成物，别手改）

```powershell
pwsh tools\build-memory-index.ps1            # 重生成 _index.md 与 maps\MOC-*.md
pwsh tools\build-memory-index.ps1 -Check     # 只比对不写盘（lint 的新鲜度检查调它）
```

6 个 MOC 组：规则与纪律 / 闸门与路由 / 仓库与副本 / 事故与写法 / 记忆与账号 / 环境与工具。
手改地图 = lint 报「索引过期」，所以卡一动就重跑一次。

## 找记忆

```powershell
pwsh memory\search-memory.ps1 -Query "中文路径"          # 先核、再索引、再卡，只回 id + 结论一行
pwsh memory\search-memory.ps1 -Query "哈希" -Topic 副本    # 收窄主题
pwsh memory\search-memory.ps1 -Query "e56" -Raw          # 要原文才加 -Raw（打整张卡）
pwsh memory\search-memory.ps1 -Query "05#e56" -Max 1     # 旧锚点仍可直取（alias 命中）
```

判读量：核（常驻）+ 索引 + 最重卡 ≤ 3.5 + 12 KB 之内，**永远不要整目录读**。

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
- 排序：未取代在前，已被取代 一律垫底。

## 负例测试台

```powershell
pwsh tools\test-memory.ps1        # 在 %TEMP% 镜像里把东西改坏，验 32 条红线；真仓只读
```

覆盖：核超体积 / 核超条数 / 单卡超体积 / 卡缺字段 / 卡缺内容段 / alias 重复 / 卡内本机路径 / superseded 缺指向 / 死链 / 索引过期 / S16 改坏一件 / 检索十一个用例 / 派单闸十例。退出码 0 全过、1 有用例不过。