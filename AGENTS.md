# dsh-dispatch-team —— 单脑五帽的纪律型工作流

> 一个执行体轮流戴 `planner / researcher / builder / reviewer / router`，串行、不并发。
> 本文件只留「不写就会做错」的东西：命令、现状、闸、边界、硬顺序。
> 规则本体在 `RULES.md`（护栏）、`control\routing.md`（车道）、`agents\<角色>.md`（角色卡）、`memory\README.md`（记忆口径）；历史在 `docs\AGENTS-历史与状态.md`。

## 命令（仓库根，`pwsh -NoProfile -File`）

| 目的 | 命令 |
|---|---|
| 体检（动手前必跑） | `.\run.ps1` |
| 改 mustMatch 后重登记 | `.\run.ps1 -UpdateHash` |
| 记忆检索 / 召回回归 | `memory\search-memory.ps1 -Query "…"`（`-Raw` 取原文） / `.\run.ps1 -Recall` |
| 记忆体检 / 负例台 | `memory\lint-memory.ps1` / `tools\test-memory.ps1` |
| 派单 | `.\dispatch.ps1 new "…"` → `show` → `submit latest <回执>` |
| 开闸 / 收闸 | `tools\gate.ps1 begin -Task … -Change … -Verify … -Rollback … -Approval "用户原话"` / `release -ExitCode 0` / `check` / `show` |
| 五帽阶段 | `tools\hats.ps1 begin -Task … ` / `stage -To build\|review` / `pass -Cmd … -Exit 0 -Path …` / `fail` / `close` / `sync` / `check` |
| 四副本 | `status.ps1` / `sync.ps1 [-Apply]` / `push.ps1 [-Apply]`（脚本在 `.user_skills\dsh-dispatch-maintain\scripts`） |

退出码：`0` 成功 / `1` 用法错 / `2` 输入不合格 / `3` 需人接手 / `4` 环境缺件。

## 目录

- `control\` 车道与回执契约（`routing.md`）、角色表（`roster.md`）、护栏规则与脚本（`guard\`）；回执八字段的形状以 `routing.md` 与 `agents\router.md` 为准
- `agents\` 五张角色卡；`work\` 派单现场；`logs\` 只追加，不改不删
- `memory\` 记忆（单点真源，四副本的 `memory\` 是 junction 指向它）
- `_snapshots\`（仓外）改前快照

## 现状：护栏只对 DSH 生效

豆包桌面会话的命令是宿主生成的 `pwsh -NoProfile` 一次性包装，profile 钩子与插件都够不着——**那边四层护栏一层都不跑**，越界写、删文件、读密钥都没有拦截。判宿主看进程链，别看目录。

## 闸（先闸后做）

1. **方案闸**：先出「改什么、改哪几处、怎么验、失败怎么退」，人明确说「做 / 按这个来」才动手；沉默、「嗯」「看着办」不算。
2. **动工闸**：变更面清单 + 快照已落盘 + 回滚一句话；不许先改再补快照。
3. **放行闸**：产物存在 + 验收命令退出码 0 + 证据路径能打开。
4. **失败闸**：同一失败出现两次即停，第三次禁止重试。

闸门判定写进回执首行（`闸 方案✔ 接手✔ 动工✔ 放行✔`）。`dispatch.ps1 submit` 校验 `gates` 四布尔与 `memory` 锚点：没写记忆不给 `release`，`done=true` 只认 reviewer pass。

## 当前任务闸（自动注入）

真源 `work\gate\current.json`，由 `tools\gate.ps1 begin / release` 生成下面这块。开闸五项必须齐全（任务 / 变更面 / 验收 / 回退 / 放行原话），**放行原话必须是人说的原句，不能自己编**；没有它能开不了闸。`run.ps1` 的 M4 校验块与真源一致，M5 拦「改了 mustMatch 却没有 open 闸」——这两条让「先闸后做」不再只靠自觉。

<!-- BEGIN gate (generated from work\gate\current.json; do not edit) -->
- 状态：released（2026-12-12 22:49 开闸）
- 任务：Schema-Mem 借鉴三条：检索带邻居 + 查询拆词 + 真实留出集
- 变更面：memory\search-memory.ps1;memory\test-recall.ps1;tools\test-holdout.ps1（新增）;memory\README.md;memory\cards\2026-12（新增 4 卡）;memory\_index.md;memory\maps\MOC-*.md;<KNOWLEDGE_BASE>\1-Notes\Schema-Mem把长期记忆拆到事实单元.md（新增）
- 验收：test-recall -Digest 32/32 不掉；test-recall -Mode Default 19/32（改前 1/32）；test-holdout -Sample 20 查空 2/20 exit 0；-Neighbors 出邻居行；lint exit 0；run.ps1 exit 0
- 回退：用 _snapshots\schema-mem-20261212-221202 的 search-memory.ps1 / test-recall.ps1 / README.md 覆盖回去，删 tools\test-holdout.ps1 与四张新卡，重跑 build-memory-index + lint
- 放行：「做123优化一夹五帽」
- 收尾：2026-12-12 22:50，验收 exit=0
<!-- END gate -->

## 当前任务：五帽阶段（自动注入）

真源 `work\workflow\current.json`，由 `tools\hats.ps1` 写。阶段只能顺走：`plan → build → review → close`；review 打回回 build，回环上限 3。**进 build 必须先开闸；close 必须有 reviewer pass，且 pass 带「命令 + 退出码 0 + 能打开的路径」**。`run.ps1` 的 H1–H5 查这张记录：注入块不同步、跳步、没 pass 就收口、回环超限，全部报红。角色卡告诉你「这顶帽该干什么」，这块告诉你「你现在戴的是哪顶、下一步卡在哪」。

<!-- BEGIN hats (generated from work\workflow\current.json; do not edit) -->
- 阶段：close · 帽子：router · 车道：builder · 回环：0/3
- 任务：Schema-Mem 借鉴三条：检索带邻居 + 查询拆词 + 真实留出集
- 产物：memory\search-memory.ps1;memory\test-recall.ps1;tools\test-holdout.ps1;memory\README.md;memory\cards\2026-12（e74-e77）
- 验收：pwsh memory\test-recall.ps1 -Max 1 exit 0; pwsh memory\test-recall.ps1 -Mode Default -Max 1 达 19/32; pwsh tools\test-holdout.ps1 -Sample 20 exit 0; pwsh memory\lint-memory.ps1 exit 0; pwsh run.ps1 exit 0
- 评审：pass（.\run.ps1 exit=0）
- 下一步：已收口：dispatch submit 回执 → gate release → 提交
<!-- END hats -->

## 边界

- ✅ **总是**：动手前跑 `run.ps1` 并检索记忆；交付给「产物路径 + 验收命令 + 退出码」三件。
- ⚠️ **先问**：改 `control\copies.json`、改护栏规则、新建仓库（GitHub 与本机 Gitea 都算）。
- 🚫 **永不**：`rm -rf`、强推、管道执行、`DROP`、改系统配置、读密钥；把正本裸推公开仓；不落快照就覆盖或删除。

## 硬顺序（跳过必红）

- 改了 `control\copies.json` 里 `mustMatch` 的任一件（含 `run.ps1`）：`run.ps1 -UpdateHash` → `sync.ps1 -Apply` → `push.ps1 -Apply`。
- 改 `memory\home.md`（核）：`tools\build-agents-core.ps1` → `run.ps1 -UpdateHash` → `sync.ps1 -Apply`。核本身不在 mustMatch，但注入块写在 `AGENTS.md` 里、AGENTS 在 mustMatch，所以改了核照样要重登记。
- 推 GitHub 只走 `push.ps1`（脱敏副本 + tree 核对）；正本 `git remote -v` 为空是设计，别在正本里 `git push` / `git pull`。
- 测试/排查类请求只交结论，修复另起方案等放行；推送是独立动作。
- 写脚本避三个已验证会崩的坑：`Set-Content -Value a + b` 会被当位置参数报错（改用 `[IO.File]::WriteAllText` + `UTF8Encoding($false)`）；中文一律显式 UTF-8 读写；`pwsh -File` 传数组/逗号串会整串当一个参数，`Mandatory` 参数在无人值守时挂住等输入——脚本自己拆参、自己判空。

## 记忆

`memory\home.md` 是核（≤3.5 KB / ≤30 条 / 单条 ≤70 字），`cards\<年>-<月>\` 一卡一条，`_index.md` 与 `maps\` 是生成物。已写进本文件的纪律不占核。写卡与检索口径只看 `memory\README.md`，禁止整目录读。改核后必须重新生成下面那块注入，否则注入的还是旧结论。

## 本轮常驻：记忆核（自动注入）

宿主不解析 `@import`，但每轮都重读本文件，所以核的结论直接复制在这里。**别手改下面这块**，改 `memory\home.md` 后跑 `tools\build-agents-core.ps1`；`-Check` 校验一致性。

<!-- BEGIN memory-core (generated from memory\home.md; do not edit) -->
- [e1] 一支 5 人 AI 团队的工作区，单脑轮流扮演
- [e4] write-scope.json 是配置不是规则
- [e18] 保持单脑五帽，不接真多 agent（有意选择）
- [e21] DSH 里四层护栏未接线就不生效，已标红
- [e32] 规则本体搬进 RULES.md 机读区，脚本只管执行
- [e33] 中文路径曾让护栏整条静默失效；stdin 必须按 UTF-8 字节读
- [e35] C 系列拦「写法级」崩溃，每条对应真实事故
- [e38] 副本四处、mustMatch 11 件（记忆移出后组成变）、改后重登记哈希
- [e41] 未经同意不建新仓，只能往已有仓加
- [e44] GitHub 公开仓只推脱敏副本，原仓永不裸推
- [e58] 记忆一卡一条、卷退役；单卡 ≤4KB，旧锚点靠别名兜
- [e47] neverTouch 两件改要四处手改，sync 不管
- [e51] 记忆单点真源，其余三份副本 memory/ 用 junction 指向它
- [e52] 账号键落 about_uid；只隔离写入，召回不动
- [e53] 一人一卡：各自 card_dir + 端口，租约天然隔离
- [e54] 账号隔离与一人一卡各有判据，负例测过会变红
- [e55] 维护 skill 的 project.json 是第二份真相，改真源得改它
- [e50] 豆包桌面 runtime 不是 DSH，护栏插件只对 DSH 生效
- [e59] 派单回执必填 memory：只认真锚点，否则不给 release
- [e56] 脚本别硬编码本机路径：脱敏规则漏了就推到远端
- [e60] 记忆迁到卡片后，契约面没改认卡＝新结构只是摆设
- [e61] 已写进 AGENTS/RULES/角色卡的纪律不再逐条占核，见汇总
- [e64] 核靠生成块进 AGENTS 才注入，改了必重生成
- [e65] 先闸后做=闸记录+M4/M5+G1 三闸，非自觉
- [e66] 五帽顺序=阶段机+注入块+H1-H5，跳步与空收口必红
- [e67] AGENTS 只有被脚本校验的段落真生效，纯文字违规零成本
<!-- END memory-core -->

## 变更记录

本文件不再累积历史：改动逐条写进 `docs\AGENTS-历史与状态.md`，这里只维护当前口径。