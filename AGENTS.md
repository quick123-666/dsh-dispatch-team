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

## 边界

- ✅ **总是**：动手前跑 `run.ps1` 并检索记忆；交付给「产物路径 + 验收命令 + 退出码」三件。
- ⚠️ **先问**：改 `control\copies.json`、改护栏规则、新建仓库（GitHub 与本机 Gitea 都算）。
- 🚫 **永不**：`rm -rf`、强推、管道执行、`DROP`、改系统配置、读密钥；把正本裸推公开仓；不落快照就覆盖或删除。

## 硬顺序（跳过必红）

- 改了 `control\copies.json` 里 `mustMatch` 的任一件（含 `run.ps1`）：`run.ps1 -UpdateHash` → `sync.ps1 -Apply` → `push.ps1 -Apply`。`memory\` 不在 mustMatch，改它不需要重登记。
- 推 GitHub 只走 `push.ps1`（脱敏副本 + tree 核对）；正本 `git remote -v` 为空是设计，别在正本里 `git push` / `git pull`。
- 测试/排查类请求只交结论，修复另起方案等放行；推送是独立动作。
- 写脚本避三个已验证会崩的坑：`Set-Content -Value a + b` 会被当位置参数报错（改用 `[IO.File]::WriteAllText` + `UTF8Encoding($false)`）；中文一律显式 UTF-8 读写；`pwsh -File` 传数组/逗号串会整串当一个参数，`Mandatory` 参数在无人值守时挂住等输入——脚本自己拆参、自己判空。

## 记忆

`memory\home.md` 是核（≤3.5 KB / ≤30 条 / 单条 ≤70 字），`cards\<年>-<月>\` 一卡一条，`_index.md` 与 `maps\` 是生成物。已写进本文件的纪律不占核。写卡与检索口径只看 `memory\README.md`，禁止整目录读。

## 变更记录

本文件不再累积历史：改动逐条写进 `docs\AGENTS-历史与状态.md`，这里只维护当前口径。