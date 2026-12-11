---
name: dsh-dispatch-maintain
description: dsh-dispatch-team（单执行体多角色工作流骨架）的专用维护面。用户提到「维护 dsh-dispatch-team」「骨架四副本对齐」「同步项目副本」「推送这个项目」「五表/踩坑台账体检」「9-Templates 骨架要不要更新」，或修改了 AGENTS.md / RULES.md / dispatch.ps1 / docs 之后要落地时使用。一个技能管住三处副本 + 一套规范表。
---

> **位置**：唯一真相源在 `<KNOWLEDGE_BASE>\3-Projects\dsh-dispatch-team\repo\tools\dsh-dispatch-maintain\`，随项目仓库走。
> `user_skills\dsh-dispatch-maintain\` 只是「可加载副本」（skill 只能从那里被加载），只读不手改；改完仓库那份，跑 `repo\tools\sync-maintain-skill.ps1` 同步过去。

# dsh-dispatch-maintain

一个维护面，管两样东西：**这个项目的全部规范表**，和**这几个副本目录**。

不做的事：不新建项目夹、不复制五表（那是 `kb-project-spec-tables`）、不改 `.obsidian`、不读 `work/` 与 `logs/` 现场、不给桌面副本建 git。

## 一、维护面长什么样

| 对象 | 路径 | 角色 |
|---|---|---|
| 库内仓库副本 | `<KNOWLEDGE_BASE>\3-Projects\dsh-dispatch-team\repo` | 唯一真相源（含 .git，**不挂远端**；推 GitHub 由 `push.ps1` 生成脱敏副本代劳） |
| 桌面副本 | `<PROJECT>` | dsh 正在运行的现场，有 work/ logs/ |
| 会话根层副本 | `<WORKSPACE>` | 骨架住在会话根层，同层还有别的项目目录 |
| 分发模板 | `<KNOWLEDGE_BASE>\9-Templates\Agent团队脚手架` | 新项目复制用 |
| 项目夹 | `<KNOWLEDGE_BASE>\3-Projects\dsh-dispatch-team` | 六份表 + 模块台账 + 上面那个 repo |

路径只写在 `config\project.json`，脚本读它，任何脚本里不许再硬编码。

维护面内的文件分三档：

- **mustMatch（必须字节一致；清单只认 `control\copies.json`，不在这里抄份数）**：`run.ps1`、AGENTS.md、RULES.md、docs\DSH护栏接法.md、control\routing.md、dispatch.ps1、control\guard\pre-tool-use.ps1、control\guard\hooks.json、dsh-plugin\index.js、dsh-plugin\verify-guard.mjs、dsh-plugin\verify-rules-source.mjs、memory\MEMORY.md
- **docs（5 份，四处都在且同步）**：README.md、README.en.md、docs\踩坑-骨架与护栏.md、docs\AGENTS-历史与状态.md、control\hash-manifest.json
- **哈希清单（S16）**：`control\hash-manifest.json` 登记 mustMatch 各件的期望 SHA256，`run.ps1 -UpdateHash` 重登记；`run.ps1` 在每个副本都拿自己那份清单比对登记值——抓「几处一起改错」与「清单过期」，这两件事 S15 的「彼此相同」抓不到。
- **neverTouch（永不覆盖）**：`control\write-scope.json`（桌面 593B / repo 555B，故意不同）、`control\copies.json`、`memory\MEMORY.md`、`work\`、`logs\`、`*.bak-*`

## 二、四条铁律

1. **先定方向，再同步。** 默认 `-From repo`，但 repo 不一定是新的。`status.ps1` 报漂移后先看时间与内容：谁新谁当源（例：会话根层 AGENTS.md 2026-12-11 10:57 带「方案闸」，repo 9:19 版没有 → 该 `-From chat`）。注意 `-Set code` 会把 mustMatch 里的 **AGENTS.md 一并按源覆盖**：某处 AGENTS 更新时先 `-From 那一处`，否则只能靠 `AGENTS.md.bak-<时间戳>` 还原（2026-12-11 实际发生过一次）。
   - **自动兜底**：`sync.ps1` 自带「目标更新」闸——目标文件比源新（容差 5 秒）就标 `newer-skip` 拒覆盖、退出码 1；确要覆盖加 `-Force`。它只挡「方向选错」，不替你判内容谁对。
2. **只动白名单。** 白名单外的文件一个都不碰，尤其桌面 `write-scope.json` 与 `MEMORY.md`；`sync.ps1` 命中 neverTouch 直接拒跑。
3. **改前必留底。** 覆盖目标文件前自动写 `<文件>.bak-<yyyyMMdd-HHmmss>`；桌面已有 10 个 `*.bak-*`，不要当垃圾清。
4. **幂等可重跑。** 同日重跑 `sync` 全是 noop；`push` 靠「副本 tree 与远端 tree 相同」短路，返回 0 并打印「无需推送」；`tables` 重跑结论不变。

## 三、标准流程

```powershell
$S = "<APPDATA>/<APP>\User Data\Default\.<APP>\agent_mode\workspace\.user_skills\dsh-dispatch-maintain\scripts"

pwsh -NoProfile -File "$S\status.ps1"          # 1 体检：四副本哈希矩阵 + git/远端 + 六表
pwsh -NoProfile -File "$S\sync.ps1"            # 2 预演，只打印计划，不写盘
pwsh -NoProfile -File "$S\sync.ps1" -Apply     # 3 真同步（自动 bak + 逐处跑 run.ps1）
pwsh -NoProfile -File "$S\push.ps1" -Apply -Message "docs：..."   # 4 提交正本 + 生成脱敏副本 + 推送 + 远端核对
pwsh -NoProfile -File "$S\tables.ps1" -Lint    # 5 表体检（阻塞项必须 0）
```

改了 `mustMatch` 里任一件（`run.ps1` 也在内）时，第 3 步之前插一步：在**你改的那一处**跑

```powershell
pwsh -NoProfile -File .\run.ps1 -UpdateHash    # 重登记 control\hash-manifest.json
```

顺序反了会看到「哈希清单不符（S16）」——那是闸在工作，不是脚本坏了：回到改的那处重登记、再 sync。

**推 GitHub 只有一条路：`push.ps1`（两条远端线都推脱敏副本）。** 正本仓自 2026-12-11 起**不挂远端**（`git remote -v` 为空是设计）：远端跑的是脱敏副本的独立历史，正本历史不出本机。所以别在正本里 `git push` / `git pull`，也别拿 `git status` 的领先/落后数判断同步——那个数只对同一条历史成立（2026-12-11 就因为正本还挂着已删旧仓的 origin，`ahead 5` 看着像没同步）。要看同步看 `status.ps1` 或 `gh api repos/<remote>/commits/main`。

反向同步（会话根层/桌面先改的场合）：

```powershell
pwsh -NoProfile -File "$S\sync.ps1" -From chat -Apply
pwsh -NoProfile -File "$S\push.ps1" -Apply -Message "AGENTS：补方案闸"
```

改完必须能看到 `run.ps1  exit=0` 且输出「副本一致」与「哈希清单：相符」。**件数跟着 `copies.json` 走**，别把数字抄进别的文档（抄了必漂移）。

## 四、命令参考

| 脚本 | 参数 | 退出码 |
|---|---|---|
| `status.ps1` | `-Json` 出机读 JSON | 0 无漂移；1 有漂移/缺件/表异常 |
| `sync.ps1` | `-From repo\|desktop\|chat\|template`、`-Set code\|docs\|all`、`-Apply`、`-Force`（越过「目标更新」闸） | 0 成功；1 有失败或目标更新被拒 |
| `push.ps1` | `-Message "..."`、`-Apply`、`-Remote gitea\|github`（两条线都推脱敏副本；gitea 保留「不带 -Apply 也真推」的旧行为，github 不带 -Apply 只预演）、`-Sanitize`（= `-Remote gitea` 旧叫法） | 0 已推或无需推送；1 无改动（仅 github 预演）；2 用法错；3 推送失败/远端不一致 |
| `tables.ps1` | `-Lint` 追加官方体检 | 0 全过；1 有阻塞项 |

## 五、表的口径（当前基线，会变，靠脚本读不靠记）

五表行数：SDP 69 / SDD 50 / 编程规范 55 / 计划验收 57 / 踩坑与反例 45，末列空填必须 0。
踩坑台账：12 行、16 列、编号 PIT-001 起连续、状态只许 `open|armed|retired`、`armed` 四件齐（不存在「缺口」占位、落位点、verified_at、fp_budget≠0）。

官方体检只能走**临时镜像库**：`kb-project-spec-tables\scripts\lint-spec-tables.ps1 -Vault <临时库> -InstancesOnly`。直接对 `<KNOWLEDGE_BASE>` 全库跑会崩（`认知向量化` 里旧 4 列 K 行导致 `$cells[5]` 空引用），`tables.ps1 -Lint` 已封装这一步，别绕过它手跑全库。

期望体检结果：`files=6 blockers=0 warns=11`，报告落 `<KNOWLEDGE_BASE>\kb-logs\spec-tables-lint-dsh-<日期>.json`。warns 基本都是 `review_by` 为空与体积超 12KB 黄线，属已知不阻塞。

## 六、已知失败模式

- **github.com:443 间歇丢包**（api.github.com 同时 200）：`push.ps1` 先 6 次重试 + 远端 sha 核对；git 试满就**自动转 GitHub API 通道**（同一份脱敏副本，blob→tree→commit→强指 main），不用人手工拼脚本。只有两条通道都失败才留现场（副本在 `<PUSH_WORK_ROOT>\dsh-push-<target>-<时间戳>`）并 exit 3。代价：API 通道的远端 commit 与本地副本不是同一个对象，脚本改用 **tree 比对**收尾（远端 commit 的 tree 必须等于副本 `HEAD^{tree}`，不等就 exit 3、副本留现场），不再靠嘴说「内容一致」。空仓会自动铺一个占位提交再强指，占位提交成孤儿。
- **正本仓 `git remote -v` 为空是设计**（2026-12-11 主动移除）：远端只有脱敏副本的历史，`git status` 的领先/落后和 `git push` 都失去意义。要恢复远端一条 `git remote add origin <url>` 即可，但恢复后**不要**直接 push——那等于把本机路径再挂回公开页。
- **`git fetch` 可能整段失败**：远端状态改走 `gh api repos/.../commits/main`。
- **Bash 不可用**：本机只能 `PowerShell` 工具跑 pwsh，别写 bash 语法。
- **开关与变量同名会炸**：`param([switch]$Lint)` 之后不能再写 `$lint = ...`（PowerShell 变量名大小写不敏感，等于给 switch 赋字符串）。新增脚本沿用 `$xxxPath` 这类后缀。
- **桌面 `write-scope.json` 与 repo 不同是设计**：别「统一」，别备份后覆盖。
- **`newer-skip` 不是故障**：看到「目标比源新，已拒覆盖」先 `Get-Item` 看两边时间、`git log` 看谁改的，再决定 `-From` 方向或 `-Force`；直接 `-Force` 等于把对方那份扔进 `.bak-`。
- **`copies.json` 是 neverTouch，改它要四处手改**：repo / desktop / chat / template 各一份，`sync.ps1` 故意不同步它。改完对一眼四处哈希是否一致，否则 `run.ps1` 每处算出不同的副本数。
- **哈希重登记改动单独提交**：`push.ps1` 遇到「脏文件只有 `control\hash-manifest.json`」时，用固定信息 `哈希：重登记 S16 清单` 提交，不占用你给的 `-Message`。起因 2026-12-11：`-UpdateHash` 的改动被塞进「脱敏：…」名下，出现一条标题与内容不符的提交。反之若还有其他改动，清单跟着那批一起提交（否则中间那条提交的清单过期，`run.ps1` 会报 S16）。
- **`run.ps1` 曾经是「会话根层新、另三处旧」的隐形漂移**：它当初不在 `mustMatch` 里、`sync` 也不带它，改完体检脚本后另三处跑的还是老版本（实测 3251B vs 6288B）。现已进 `mustMatch`，改它同样要 `-UpdateHash`。
- **会话根层目录大**（上万文件）：`status.ps1` 只数维护面 14 件，不复刻全树统计。

## 七、与相邻技能的分工

- `kb-project-spec-tables`：造表、复制五表、体检规则本体。本项目只是它的一个实例。
- `kb-carrot-workdesk`：任务看板状态推进，与副本无关。
- `gitea-local-push`：提供推本机 Gitea 的推手（`push.ps1 -Remote gitea` 调它的 `push.mjs`）；GitHub 那条线用本技能自带的 `git push` + `gh api` 回读。
- 需要给骨架换宿主接线（DSH hooks）时改 `docs\DSH护栏接法.md` 与 `control\guard\`，改完回来跑本技能第 3、4 步。
