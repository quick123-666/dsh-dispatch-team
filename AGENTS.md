# dsh-dispatch-team —— 单脑七帽的纪律型工作流（v2.2）

一句话：一个执行体轮流戴七顶帽子，串行不并发。本文件只留「不写就会做错」的东西。

**上限与底线**：正文加四块注入不超过 **150 行 / 18 KB**，超了先砍再加。
**文档没写的，不许猜**——数字、路径、结论，文件里没有就直说「守则里没写」，不许自己补。

规则本体在 `RULES.md`，车道在 `control\routing.md`，角色卡在 `agents\`，历史在 `docs\AGENTS-历史与状态.md`。

## 三条铁律

1. **先闸后做**——改 mustMatch、护栏、闸、记忆口径、计划任务之前，先出「改什么、改哪几处、怎么验、失败怎么退」；**人说「做 / 按这个来」才动手，「沉默」「嗯」「看着办」都不算**。越过闸直接改，不是可选项。
2. **先搜提炼产物**——问答先问 `1-Notes` / `2-Maps` / `7-Optimize`；这三处答不了才扩，不整库 grep。
3. **改正本再同步**——只改 `<KNOWLEDGE_BASE>\3-Projects\dsh-dispatch-team\repo`，改完 `-UpdateHash` → `sync -Apply` → `push -Apply`。

## 命令（每日六组；全表见 `docs\命令-全表.md`）

| 目的 | 命令 |
|---|---|
| 体检（动手前必跑） | `.\run.ps1` |
| 答复渲染 | `.\tools\reply.ps1 -Text "…"`（桌面会话手写的判断类答复也要过它，否则不带自检号） |
| 闸 | `.\tools\gate.ps1 begin …` / `release -Cmd "pwsh -NoProfile -File .\run.ps1"` / `check` / `show` |
| 七帽 | `.\tools\hats.ps1 begin -Triage seven\|direct -Why "…"` → `stage -To …` → `pass -Cmd … -Exit 0 -Path …` → `close` |
| 派单 | `.\dispatch.ps1 new "…"` → `show` → `submit latest <回执>`；多件活先 `.\tools\docket.ps1 new` |
| 同步三连 | `.\run.ps1 -UpdateHash` → `sync.ps1 -Apply` → `push.ps1 -Apply` |

退出码：`0` 成功 / `1` 用法错 / `2` 输入不合格 / `3` 需人接手 / `4` 环境缺件。

## 检索入口：先搜提炼产物

问答先问下表这几处，不整库 grep；只有这几处答不了才扩到全库。

| 目录 | 放的是什么 | 什么时候先来这 |
|---|---|---|
| `1-Notes` | 卡片：一卡一条结论 | 结论类问题（是什么、怎么做） |
| `2-Maps` | 索引与日页：知识地图、方法地图、入口页 | 找入口、看主题分布、看某天发生了什么 |
| `7-Optimize` | 优化池：方法论 / 大原则 / 灵感 / 踩坑 | 怎么改更好、踩过什么坑 |
| `3-Projects` | 项目页与过程文档 | 某个项目现在到哪一步 |
| `5-Docs` | 文档：报告、方案、复盘原文 | 要原文本而不是结论 |
| `10-Mind` | 个人思维与行为账 | 他本人怎么干活、偏好与习惯 |
| `3-Debug` | 调试会话与故障档案 | 「这个坑以前踩过吗」 |

**第一档先搜默认三根** `1-Notes` / `2-Maps` / `7-Optimize`（869 篇 / 1.5 MB），这三处查不到再按下面的表扩根。

看到什么 → 立刻做什么（照表执行，别推演）：

| 看到什么 | 立刻做什么 |
|---|---|
| 三根命中 0，或只命中索引页 | 扩根：按问题加目录，见下表 |
| 一次命中 300 个以上文件 | 换更窄的关键词，**不扩根** |
| 命中全是 `3-Projects` 过程文档 | 在 `3-Projects` 内限定子目录并换词，**不扩到 5-Docs** |

扩根对照：问项目进度加 `3-Projects`；要原文加 `5-Docs`；问「他怎么干活」加 `10-Mind`；问「这坑踩过吗」先查 `3-Debug` 的调试档案再换词。

`0-Inbox`（待处理）与 `4-Archive`（归档）只当线索，命中后到 `1-Notes` 找落定结论。

```powershell
rg -n --glob "*.md" "<关键词>" "<KNOWLEDGE_BASE>\1-Notes" "<KNOWLEDGE_BASE>\2-Maps" "<KNOWLEDGE_BASE>\7-Optimize"
```

## 闸（先闸后做）

1. **方案闸**：先出「改什么、改哪几处、怎么验、失败怎么退」，人明确说「做 / 按这个来」才动手。
2. **动工闸**：变更面清单 + 快照已落盘 + 回滚一句话；不许先改再补快照。
3. **放行闸**：产物存在 + 验收命令退出码 0（由 `gate.ps1 release -Cmd` 自己跑出来）+ 证据路径能打开 + 接线已登记 + 有一次真实产出。
4. **失败闸**：同一失败出现两次即停，第三次禁止重试。

闸门判定写进回执首行。`gate begin` 五项必须齐全（任务 / 变更面 / 验收 / 回退 / 放行原话），放行原话必须是人说的原句。

## 硬顺序（跳过必红）

- 改 mustMatch 任一件（含 `run.ps1`、`AGENTS.md`、`control\copies.json`）：`run.ps1 -UpdateHash` → `sync.ps1 -Apply` → `push.ps1 -Apply`。
- 改文件先改正本；在 chat / desktop / template 副本里改完再 sync 会被判「目标比源新」拒覆盖。
- 回退或覆盖已有产物：`tools\revert.ps1 -Approval "原话"`，台账 `work\revert\` 是 M7 放行的唯一凭据。
- 新增 `tools\*.ps1`：同一次改动里登记 `control\wiring.json`；`kind=auto` 必须给 `caller_files` 且 H6 搜得到。
- 动 `run.ps1` / `AGENTS.md` / `copies.json` / `wiring.json` / 哈希清单前，先过 `tools\tablegate.ps1 -Target <表>`。
- 出判断 / 方案 / 卡 / 报告前先跑 `think-guard`，答复走 `tools\reply.ps1`；留痕落后 H9 红、回执落后 H10 红。
- 推送只走 `push.ps1`（本机 Gitea，脱敏副本）；正本 `git remote` 为空是设计。
- 写脚本三个坑：不拼 `Set-Content -Value`、中文显式 UTF-8、`pwsh -File` 不传数组（H11 静态扫）。

## 边界

- ✅ **总是**：动手前 `run.ps1` + 检索记忆；交付给「产物路径 + 验收命令 + 退出码」三件。
- ⚠️ **先问**：改 `control\copies.json`、改护栏规则、新建仓库。
- 🚫 **永不**：`rm -rf`、强推、管道执行、`DROP`、改系统配置、读密钥；不落快照就覆盖或删除。

## 状态（四块自动注入，勿手改）

- `gate` 块：`gate.ps1` 生成，任务 / 变更面 / 验收 / 回退 / 放行原话 / 错例闸 / 收尾。
- `hats` 块：`hats.ps1` 生成，阶段 / 帽子 / 车道 / 回环 / 分诊 / 产物 / 验收 / 评审。
- `memory-core` 块：`build-agents-core.ps1` 生成，≤30 条常驻结论。
- `handoff` 块：`pst.ps1` 生成，断点与下一步。

<!-- BEGIN gate (generated from work\gate\current.json; do not edit) -->
- 状态：released（2026-12-20 14:04 开闸）
- 任务：AGENTS.md 换 v2.2：正文结构化 + 四块注入保留
- 变更面：AGENTS.md 整份重写为 v2.2（三条铁律/六组命令/检索六根+3-Debug/闸/硬顺序/边界/四块注入原样搬运）；control\agents.spec.json 的 current 档换成 v2.2 阈值（150 行/18KB、必含词 默认三根·3-Debug·0-Inbox）；run.ps1 仍用 -Profile current 不改
- 验收：pwsh -NoProfile -File .\run.ps1
- 回退：用 _snapshots\agents-v22-<stamp> 的 AGENTS.md 与 agents.spec.json 覆盖，再 run.ps1 -UpdateHash → sync.ps1 -Apply
- 放行：「改你这边的agents.,d」
- 错例闸：AGENTS.md（登记 2 条，取 TOP2，高危 1）
  - [高] P-AG-01 手改 AGENTS 里的 hats / gate / memory-co… → 判据：pwsh -NoProfile -File .\tools\hats.ps1 check 与 .\tools\gate.ps1 check 都 exit 0
  - [中] P-AG-02 每次 stage 都重写 hats 块 → AGENTS 哈希变；没重登… → 判据：pwsh -NoProfile -File .\run.ps1 -UpdateHash 之后 .\run.ps1 exit 0（副本一致 + 哈希相符）
- 收尾：2026-12-20 14:11，验收 exit=0（实跑）
<!-- END gate -->

<!-- BEGIN hats (generated from work\workflow\current.json; do not edit) -->
- 阶段：close · 帽子：router · 车道：planner · 回环：0/3
- 分诊：seven（用户原话「改你这边的agents.,d」；改 mustMatch 正本守则，沿用七帽）
- 任务：AGENTS.md 换 v2.2（正文 90 行 + 四块注入）
- 产物：（待落）
- 验收：（待定）
- 评审：pass（pwsh -NoProfile -File .\tools\slow.ps1 daily exit=0）
- 下一步：已收口：dispatch submit 回执 → gate release → 提交
<!-- END hats -->

<!-- BEGIN memory-core (generated from memory\home.md; do not edit) -->
- [e1] 这是公开骨架，记忆核留空，克隆后按 README 口径自行填
<!-- END memory-core -->

<!-- BEGIN handoff (generated from 流程盘点\_index.json; do not edit) -->
- [!] 流程盘点缺失：<KNOWLEDGE_BASE>\流程盘点\_index.json
<!-- END handoff -->

## 变更记录

历史逐条写进 `docs\AGENTS-历史与状态.md`，本文件只维护当前口径。
