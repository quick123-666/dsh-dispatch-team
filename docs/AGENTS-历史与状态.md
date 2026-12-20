# AGENTS.md 的历史与状态（摘自旧版索引式写法）

> 2026-12-11 AGENTS.md 重写为执行清单，本文件收留被移出的架构说明、目录导览、实测记录与副本口径。
> 这里是**背景资料**，不是规则——规则在 `AGENTS.md`、`RULES.md`、`control/`。

## 项目形态

一支 5 人 AI 团队的完整工作区：`planner / researcher / builder / reviewer / router`。
当前形态是**单脑七帽**——一个执行体（agent）按角色卡轮流扮演七个角色，**不接真多 agent、不支持并发**。
派单器 `dispatch.ps1` 判车道、拼 prompt 包、校验回执，但**不调模型**，只落文件；钩子需宿主触发。
想要真多 agent 需另立项。

## 目录导览

| 目录 | 性质 | 什么时候读 |
|---|---|---|
| `control/` | 纪律层：`routing.md`（车道表，唯一来源）、`how-we-work.md`（编队 7 条）、`memory-model.md`、`write-scope.json`、`copies.json`、`guard/` | 按 AGENTS.md「何时读什么」表 |
| `agents/` | 角色卡 ×5 + `README.md`（总表与边界校验） | 判出车道后 |
| `skills/` | 跨项目不变的能力（research / writing / design） | 命中能力再做，别提前全读 |
| `playbooks/` | 换项目就换的业务剧本（content / product / growth） | 任务属固定流程时读对应份 |
| `memory/` | 共享核 `MEMORY.md`（≤60 行，定稿才写）+ 私有 `memory/<agent>/` | 收尾回写共享核 |
| `logs/` | 只追加流水（`tool-log.jsonl` 为护栏审计） | 排查与取证 |
| `docs/` | 接法与背景（`DSH护栏接法.md`、本文件） | 需要时读 |
| `dsh-plugin/` | 自写护栏插件（本仓形态，未装进 profile） | 要接线时看 |

## 护栏四层的细节（正文只留表）

> **R 系列拦命令，C 系列拦写法。** `C-*` 是「这么写会崩」的代码级规则
> （无超时读 stdin、参数绑定阶段抛错、只 throw 不 exit、按代码页解码、catch 后静默 exit 0、
> 规则硬编码、根定位少一级、护栏崩了放行），每条对应一次真实事故，改代码时被护栏挡下。
> 规则本体只住 `RULES.md`；`pre-tool-use.ps1` 只负责读它、执行它。
> 写入**路径**白名单算配置不算规则，住 `control/write-scope.json`。

接法两条（`docs/DSH护栏接法.md` 有完整步骤）：
- A：装官方桥接器 `@deepseek-ai/dsh-hooks-claude-code`，读 `control/guard/hooks.json`；
- B：用本仓库 `dsh-plugin/`，判定逻辑同样只跑 `control/guard/pre-tool-use.ps1` 那一份。

## 实测记录

- 2026-12-10 22:48：DSH 里几十次工具调用，`logs/tool-log.jsonl` 行数 delta = 0
  ⇒ 宿主未接线时写作用域检查等于没跑：越界写、删文件、读密钥都没有拦截。
- 2026-12-10 23:2x：产物里写绝对计数连踩两次（写 17 实测 18、写 26 实测 27），
  每次派单账就长一条 ⇒ 改为只写性质或标注「以脚本输出为准」。
- 2026-12-08：每轮开场喊「【XX 接管】」污染输出、诱发误判 ⇒ 列为禁止项。

## 副本与哈希口径

- 本骨架在**工作区 / 桌面 / 库内模板**三处副本；清单在 `control/copies.json`。
- `run.ps1` 读 `copies.json` 的 `mustMatch` 比对 SHA256（S15），三处必须一致；
  `mayDiffer`（README、write-scope.json、memory/MEMORY.md）允许本地差异；路径不存在则跳过。
- 改任何 `mustMatch` 文件后：三处同步 → 现读 sha256 比对，别写死旧值。

## 历史节点

- 2026-12-11 副本口径从「三处」改「四处」（加入会话根层），`run.ps1` 补进 `mustMatch`——此前它不在名单里，等于只在会话根层生效，另外三处跑的是旧版脚本（实测 3251B vs 6288B）。`control\copies.json` 属 neverTouch，同步脚本不碰它，改它必须四处手改。
- 2026-12-11 哈希清单（S16）落地：`control/hash-manifest.json` 登记 `mustMatch` 各件的期望 SHA256，`run.ps1 -UpdateHash` 重登记、每个副本自核。两个盲区同时补上——「三处一起改错」原来看不出来（S15 只比彼此相同），「清单过期」也拦。篡改实测：只改 repo 一处 → `副本不一致（S15）` exit 1；四处一起改 → `哈希清单不符（S16）` exit 1。
- 2026-12-11 方案闸下沉到脚本层：`gates` 由三布尔扩为四布尔（新增 `plan`，任何角色交 `ok` 都要求它为真），`dispatch.ps1` 的校验与提示词模板同批改；沙盒 6 例判定（缺 gates / 缺 plan / plan=false / 全真 / builder 缺 plan / reviewer 缺 release）全对。
- 2026-12-11 先闸后做落地：四道闸进 AGENTS.md 与五张角色卡（v3），`dispatch.ps1` 校验回执 `gates`（缺键/闸没开 → exit 2）。
- 2026-12-10 建目录；同日 23:4x **移除 Claude 侧资产**：`.claude/` 整层删除（CLAUDE.md / settings.json / hooks/），
  护栏四脚本搬到中立位置 `control/guard/`，接线文件 `control/guard/hooks.json`，软约束并入 AGENTS.md。
- 2026-12-10 改名 `agent-team` → `dsh-dispatch-team`（工作区 / 桌面 / 库内模板三处内容同步，库内目录名保留 `Agent团队脚手架`）。
- 未建 `.agents/`：详情已在 `control/`、`agents/`、`skills/`、`playbooks/`，再建一份就是第二套真相。
---

## 附：2026-12-12 重写前的 AGENTS.md 全文（原文逐字保留，未改写）

# dsh-dispatch-team —— 单脑五帽的纪律型工作流

> 一个执行体按角色卡轮流扮演 `planner / researcher / builder / reviewer / router`，不接真多 agent、不并发。
> 本文件是**当场生效的执行清单**：规则就地写全，不指路、不复制副本。
> 危险动作的规则本体住 `RULES.md`，由 `control/guard/` 执行——改规则改 `RULES.md`，不要改脚本。

## 边界（动手前先确认）

- 只在仓库根内读写；根外、系统配置、线上数据一律算越界：先停，再问人。
- 车道只认 `control/routing.md`。命中不了任何一行 → 兜底 `planner`；`planner` 也判不出 → **只问一个问题**，禁止静默选车道。
- 交付必须有可打开的证据路径；拿不出来，就不许说「已完成」。

## 护栏现状（别默认有保护）

- 判定逻辑在 `control/guard/*.ps1`（中立位置，不绑宿主），但**仓库不自带运行时，宿主没接线时它们不执行**。
- 未接线 ⇒ 越界写、删文件、读密钥**都没有拦截**。实测 2026-12-10 22:48：DSH 里几十次工具调用，`logs/tool-log.jsonl` 行数 delta = 0。
- **前三层只在 DSH 上装了（2026-12-12）**：路线 B 插件 `dsh-dispatch-team-guard` 装进 `~\.dsh\plugins\` 并登记 profile（junction 绕开 pnpm），`tools/pre-execute` 调正本仓的 `pre-tool-use.ps1`，`audit: true` 记 `logs\tool-log.jsonl`。**它只对 DeepSeek Harness 生效**：豆包桌面会话（进程链里有 `<APP>.exe`）的每条命令是宿主生成的 `pwsh -NoProfile` 一次性包装，profile 与插件都够不着，**那边四层护栏一层都没有**。判宿主看进程链，别看目录。装/撤：`dsh-plugin\install.ps1 -Apply|-Uninstall`；重启 DSH 才加载。
- **收尾钩子已接线（2026-12-12）**：control/guard/stop.ps1 由当前用户 profile 在 pwsh 退出时触发（~\Documents\PowerShell\profile.ps1，进程内调用），每次收尾往 logs\sessions.jsonl 落一行（trigger / 工具调用数 / 记忆年龄 / 最新卷时间），5 分钟内去重。**但豆包桌面会话里它同样不触发**（那边的 pwsh 一律 `-NoProfile`）。DSH 里 pre-tool-use 那三层待重启生效。
- **至少留痕（2026-12-12）**：豆包桌面没有会话结束事件可用，能机械保证的只有「跑过 `run.ps1` 就留一行」——每次体检往 `logs\sessions.jsonl` 追加一行 `trigger=run.ps1`，带 `conv_id`（取 `MCP_VM_CONVERSATION_ID`）与 `host`；同一 conv 120 秒内重复只记一行（`-TraceIntervalSeconds 0` 可关掉去重），防 `sync` 连跑四副本刷屏。`stop.ps1` 的记录同样带 `conv_id`/`host`。
- DSH 侧当前真正生效的还有本文件（宿主自动注入）。两种接法见 `docs/DSH护栏接法.md`：A 官方桥接器 `@deepseek-ai/dsh-hooks-claude-code` 读 `control/guard/hooks.json`；B 本仓 `dsh-plugin/`。**装不装由人定**。

## 先闸后做（闸不开，不动手）

> 借 `fence-first` 的形，不搬它的全套：本仓不是代码工程，闸只卡五处，每处都能机械判定。
> 头一道是**方案闸**：人说「做」之前，只出方案，不动手。

| 闸 | 开启条件（**全部**满足） | 闸不开怎么办 |
|---|---|---|
| 方案闸 | 方案已发出，且人给过**明确放行**（「可以」「做吧」「按这个来」）；沉默、追问细节、「嗯」「看着办」都不算 | 只出方案：写清改什么、改哪几处、怎么验、失败怎么退；这段时间读文件、查状态可以，写文件 / 改配置 / 跑写命令一律不许 |
| 接手闸 | 五问答得出：交付物样例、做完标准、绝不许做什么、能碰哪些目录/数据、失败怎么回收（一句话，含秒数或「删目录」） | 回执 `status:"need_input"`，`need_from` 写明缺哪一问；禁止「边做边问」 |
| 动工闸 | 变更面清单（要改哪些路径）+ 快照已落盘 + 回滚动作一句话 | 退回 `planner` 先出变更面；不许先改再补快照 |
| 放行闸 | 产物存在 + 验收命令退出码 0 + 证据路径能打开 + `reviewer` 判 `verdict:"pass"` | `status:"fail"` 或 `"blocked"` 并写 `logs/`；禁止「基本完成」「已大体可用」 |
| 失败闸 | 同一失败已出现 2 次 | 第 3 次禁止重试，转 `blocked` 写 reason |

**硬规矩**

- 闸按顺序开，不能跳：方案闸没过就动手 = **擅自动手**（最重的一条）；接手闸没过就动手 = 返工；动工闸没过就写文件 = 越界。
- 闸门判定写进回执 `output` 首行，形如 `闸 方案✔ 接手✔ 动工✔ 放行✔`；没写 = 没开。
- 回执必须带 `gates:{plan,entry,work,release}` 四个布尔；`dispatch.ps1 submit` 已校验——缺键、类型不对、该开的闸没开，一律退出码 2 打回；`done=true` 但 `release` 没开同样拒收。
- 方案闸的判据落在 `gates.plan`：**任何角色**交 `status=ok` 都要它为 `true`；人没说「做」，它只能是 `false`，`submit` 直接以退出码 2 打回。
- 要更重的闸（冻结考卷、变异分层、L0–L3 四级放行、远端沙箱）走 `fence-first` skill，本仓不复制那套判据。

## 必须（每条都能判真假）

1. **先出方案，等人放行。** 任何请求——包括「顺手改一下」这种一句话——都先给方案：改什么、改哪几处、怎么验、失败怎么退。没拿到明确放行，只有读的权限。
2. 动手前跑 `pwsh -NoProfile -File .\run.ps1`，退出码 ≠ 0 立即停并报缺件。
3. 交付给三件：产物路径 + 验收命令 + 退出码。**看退出码，不看 stdout 里有没有「✔」**。
4. 判出车道后读 `agents/<角色>.md`，回执 `role` 与所读卡面一致。
5. 收尾三件：产物 → 证据（可打开路径）→ 回写记忆（写一张卡 `memory\cards\<年>-<月>\`，核 `memory\home.md` 加一行指针，带日期）。
6. 动 `control/copies.json` 的 `mustMatch` 里任一件（含 `run.ps1` 自己）后：先 `run.ps1 -UpdateHash` 重登记，再同步、再 push；`run.ps1` 会以退出码 1 拦住「清单过期」和「几处一起改错」。

## 常驻硬禁（从记忆核提炼，随本文件注入，不必先查再照做）

> 这五条是「忘了就会出事」里最硬的，代价最高、也最容易被表面任务盖住。列在这里是为了不依赖检索命中；核里保留完整锚点，要背景去 `memory\cards\`。

1. **护栏可能根本没在跑。** 仓库不自带运行时，宿主没接线时 `control/guard/*` 一行都不执行——别因为「脚本里写了拦截」就认为越界会被拦住。
2. **建仓须先问人。** GitHub、本机 Gitea 都算；没同意只能往已有仓里加，不许新开。
3. **改了 mustMatch 的件：先 `run.ps1 -UpdateHash`，再 sync，再 push。** 跳过任一步，四处副本就会拿旧清单互相判「不一致」或一起错成绿的。
4. **`pwsh -File` 传数组/逗号串会整串当一个参数；`Mandatory` 参数在无人值守时会挂住等输入。** 脚本自己拆参、自己判空。
5. **`Set-Content -Value a + b` 会被当成位置参数报错；中文一律按 UTF-8 显式读写。** 中文路径出过整条护栏静默失效的事故。

## 禁止

- 禁止把 `control/routing.md` 的车道表复制进任何别的文件——第二份真相必然漂移。
- 禁止在没有方案放行的情况下写文件、改配置、跑写命令；「顺手先做了」＝ 擅自动手。
- 禁止把「测一下 / 查一下 / 看看有没有问题」当成修复授权：这类请求只交结论 + 证据路径 + 建议清单，仓库一个字节不改；要修另起一轮方案，等放行。**推送是独立动作**——验收通过不等于可以推，方案里没写就得再问一次。判据见 `memory\cards\2026-12\测试授权不等于修复授权.md`。
- 禁止在产物里写会随时间变的绝对计数（如「共 17 条」）；写性质，或标注「以脚本输出为准」。
- 禁止开场话术「【XX 接管】」、禁止复述需求与寒暄。
- 禁止在没有证据路径时下「已完成」结论；禁止用「大概 / 应该是」代替「不知道 + 核实方式」。
- 禁止不落快照就删除、覆盖、批量改名。
- 禁止**未经人明确同意新建仓库**（GitHub、本机 Gitea 都算）；要加东西就往已有仓里加。确实需要新仓时先提出来说清「为什么要新仓、老仓放不下什么」，等人放行。2026-12-11 因为一句「推一下 GitHub」擅自建了独立仓 `kb-project-spec-tables`，随即被要求撤仓——这就是这条的由来。
- 禁止 `rm -rf` / 强推 / 管道执行 / `DROP` / 改系统配置 / 读密钥（R 系列，`RULES.md`）；`C-*` 系列拦「这么写会崩」的写法，每条对应一次真实事故。
- 禁止把原仓裸推到公开仓：**推 GitHub 只走 `push.ps1`**（两条远端线都推脱敏副本），本机绝对路径、用户名、知识库路径一律不许出现在公开仓；正本仓不挂远端，别在正本里 `git push` / `git pull`。2026-12-11 因公开仓挂着本机路径删仓重建过一次。

## 何时读什么（唯一入口 + 读完的硬门）

| 触发 | 必读 | 读完的硬门 |
|---|---|---|
| 任何请求（含一句话的小改） | 本文件「先闸后做」的方案闸 | 方案已发出 + 人给过明确放行；两条缺一，只有读的权限 |
| 任何任务动手前 | `pwsh memory\search-memory.ps1 -Query "<任务关键词>"` | **至少跑一次**：命中就照结论办（要原文加 `-Raw`）；无命中也要写出「查过记忆、无命中」才准动手 |
| 上一行的机械兜底（2026-12-11 起已接线） | `dispatch.ps1` 的 `Get-MemoryDigest` | 派单必经检索：`new` 先跑 `search-memory.ps1 -Digest`，命中写进提示词包（`## 记忆提示`）与 `state.json.mem_hint`；检索不可用则 `exit 4`，连运行目录都不建。`run.ps1 -Task "…"` 体检时也打一次，落 `work\_memory-hint.md` |
| 改了检索分词/打分/门槛，或给卷条目改了关键词 | `pwsh -NoProfile -File .\run.ps1 -Recall` | 30 条问法全过（exit 0）；失败先修关键词或打分，不许改表迁就结果 |
| 任何任务动手前 | `control/routing.md` | 回执里写出命中的车道号 1–5（或写明兜底 `planner`） |
| 判出车道之后 | `agents/<角色>.md` | 回执 `role` 与卡面一致；禁令、交付物、输出契约照卡面 |
| 跨角色交接或收尾 | `control/how-we-work.md` | `done=true` 前三条判据齐全 |
| 任务命中某项能力 | `skills/` 对应那份 | 只读命中的一份，不预读全目录 |
| 任务属于固定流程 | `playbooks/` 对应那份 | 只读对应一份，按「什么时候用 / 怎么做 / Skip for」执行 |

## 角色

| key | 一句话 | 卡 |
|---|---|---|
| `planner` | 把模糊需求拆成可验收的步骤 | `agents/planner.md` |
| `researcher` | 查证、比较、给结论和证据 | `agents/researcher.md` |
| `builder` | 产出文件、代码、稿件、表格 | `agents/builder.md` |
| `reviewer` | 按验收标准挑错、判 pass / 打回 | `agents/reviewer.md` |
| `router` | 只做派单与转派，不干活 | `agents/router.md` |

## 回执契约

所有角色返回同一形状（六字段齐，外加 `memory` 与 `gates` 两个必填项）：

```json
{"status":"ok|need_input|blocked|fail","output":"","evidence_paths":[],"need_from":"","next":"","done":false,"memory":"e56","gates":{"plan":true,"entry":true,"work":true,"release":true}}
```

`reviewer` 额外带 `verdict`（`pass|fail`）与 `score`（0-100）。
`gates` 是六字段之外的第七个必填项，四布尔：`plan` 方案闸 / `entry` 接手闸 / `work` 动工闸 / `release` 放行闸。
`memory` 是第八个必填项：写了记忆就给卡片 id（如 `e56`；旧写法 `05#e56` 仍认，`submit` 会去 `memory\cards` 核这张卡真实存在）；判定不必写就写 `无需：理由`（≥6 字）。**`release=true` 或 `done=true` 只认真锚点**——没交代记忆不给放行。
`done` 只有 `router` 能在 `reviewer` pass 之后置真；三条判据同时满足才算 done：**产物存在 + reviewer pass + evidence 路径能打开**。

## 命令

```powershell
pwsh -NoProfile -File .\run.ps1              # 体检（全部检查项齐全）+ 副本哈希 + 哈希清单 + 打印今日目标
pwsh -NoProfile -File .\run.ps1 -UpdateHash  # mustMatch 改完，重登记 control\hash-manifest.json（在哪处改就在哪处跑）
pwsh -NoProfile -File .\run.ps1 -TraceIntervalSeconds 0   # 取消留痕去重（默认同一会话 120 秒只记一行）
pwsh -NoProfile -File .\run.ps1 -Recall      # 记忆召回回归：跑 memory\questions.md 全表，改检索或改关键词后必跑
pwsh -NoProfile -File .\control\guard\stop.ps1   # 收尾留痕（平时由 profile 自动触发，这里是手动复核）
pwsh -NoProfile -File .\dsh-plugin\install.ps1 -WhatIf   # 看护栏插件要改什么（-Apply 真装 / -Uninstall 撤回）
node .\dsh-plugin\verify-guard.mjs                # 离线验护栏逻辑（不装宿主也能跑，应 FAIL 0 组）
.\dispatch.ps1 new "把 X 压成一张卡"          # 判车道，生成第 1 步 prompt 包
.\dispatch.ps1 show                          # 现在该谁干、要写哪个回执文件
.\dispatch.ps1 submit latest 01-planner.result.json   # 交回执，自动推进下一步
.\dispatch.ps1 status                        # 看所有运行的进度
```

退出码：`0` 成功 / `1` 用法错 / `2` 输入不合格 / `3` 需人接手 / `4` 环境缺件。

## 记忆布局

| 层 | 位置 | 硬上限 | 谁写 |
|---|---|---|---|
| 核 | `memory/home.md` | **≤ 3.5 KB / ≤ 30 条 / 单条 ≤ 70 字**（含 `- 日期 [状态] 结论 → eN` 整行；每轮常驻） | 只写「本文件 / `RULES.md` / 角色卡里没有、且不知道就会做错」的结论；**抄已有规则进核＝第二份真相，禁止**，形状 `- 日期 [状态] 结论 → eN` |
| 卡 | `memory/cards/<年>-<月>/<语义短标题>.md` | **单卡 ≤ 4 KB**（一张卡只讲一件事） | 一张卡一件事：frontmatter 13 字段 + `## 一句话 / ## 要点 / ## 判据 / ## 行为锚点 / ## 关联`，`eN` 降级为 `card_id` 与 alias |
| 索引 | `memory/_index.md` | **≤ 1 KB**，且「索引 + 最重卡 ≤ 12 KB」 | 生成物，跑 `tools\build-memory-index.ps1`，别手改 |
| 地图 | `memory/maps/MOC-<主题组>.md` | **单页 ≤ 4 KB** | 生成物，6 个 MOC 组，Obsidian 里点得开 |
| 私有 | `memory/<角色>/` | 不设限 | 只有本人 |
| 流水 | `logs/` | 不设限，只追加 | 审计，不改不删 |

- **记忆是「一卡一条」的库内 LLM Wiki 形态（2026-12-12）**：`archive` 卷已退役，原来的 `NN#eN` 变成卡上的 alias；`memory\MEMORY.md` 改名 `memory\home.md`。
- **记忆是单点真源（2026-12-12）**：真源在 `<KNOWLEDGE_BASE>\3-Projects\dsh-dispatch-team\repo\memory`（声明在 `control/copies.json` 的 `memoryRoot`），其余三份副本的 `memory\` 是 junction 指向它。**在哪个副本写记忆都是写那一份**。`memory\` 整组不进 mustMatch、也不进同步面 —— 否则会被 S15 逼着四处哈希一致，等于把「四份各一份记忆」请回来。
- 写卡口径、文件名规则、字段与段、主题词表、谁来搬：**只看 `memory/README.md`**（第二份真相必然漂移，这里不重复）。
- 找记忆走 `pwsh memory\search-memory.ps1 -Query "…"`：先核、再索引、再卡，命中也只回 id + 结论一行；要原文才加 `-Raw`。**禁止整目录读。**
- 体检走 `pwsh memory\lint-memory.ps1`，`run.ps1` 已接入（任一红线不过 exit 1）。**核里同一锚点最多一行**（两条指同一张卡＝该合并，多条结论挂双链；2026-12-12 全面测试抓到 `e51` 重复指向后加）
- 本次目标、待办写 `memory/<角色>/` 或 `work/`：**核是结论层，不放待办**。

## 硬约束四层（能不能做）

| 层 | 机制 | 位置 |
|---|---|---|
| 1 危险动作 | `rm -rf` / 强推 / 管道执行 / `DROP` / 改系统 / 读密钥 → 拦截 | `RULES.md` + `control/guard/pre-tool-use.ps1` |
| 2 保护路径 | `~/.ssh`、`~/.dsh`、`.git`、`Windows`、`Program Files`、`AppData` → 拒写；`allowUnderDeny` 是例外（agent 自己的工作区 `...\User Data\` 可写，否则改技能文件也被拒） | `RULES.md` R8 + `control/write-scope.json` |
| 3 项目边界 | 根外写入 → 拒写，白名单见 `allowAbsolute` | `RULES.md` R9 + `control/write-scope.json` |
| 4 审计 | 每次工具调用追加日志（插件内直接写，不依赖 stdin） | `dsh-plugin/index.js` 的 `auditWrite` → `logs/tool-log.jsonl` |

## 变更记录

> **读法**：本节按时间倒序，最新在上。每条是那一天的**事实记录**，原文一律不改写。
> 某条的口径后来被改了，在**原条目末尾**加一个 `〔已被 MM-DD 取代：…〕` 标记，指向取代它的那条，
> 不去改旧文字——旧记录本身就是「当时是什么口径」的证据，抹掉就没法追溯了。
> 判当前口径看**标记指向的新条目**，不看带标记的旧条目。

- 2026-12-12 补「测试授权 ≠ 修复授权」：起因是全面测试那一轮——用户只说「全面测试新的 memory」，我顺手修了 lint、合并了核行、改了 README 与本节、加了负例并推了两条远端，四道闸一道没过（结果全绿，但「修」和「推」两个动作没被授权）。修法：禁止段加一条（测试/排查类请求只交结论 + 证据路径 + 建议清单，修复另起方案等放行；推送算独立动作），判据落卡 `memory\cards\2026-12\测试授权不等于修复授权.md`（e63），含三种越界形状与「请求动词 → 该给什么」的对照。核不加行——已进本文件，按 e61 的口径核只留指针。为什么没做成硬检查：`gates` 只有走 `dispatch.ps1` 才被校验，绕过它就等于没闸；真要机械拦，得让 `run.ps1` 认「有改动没登记变更面」，而那会在四副本同步时全线变红，属另一件要单独议的事。

- 2026-12-12 新记忆的全面测试 + 一条新红线：七组验完 —— ①结构面：61 张卡、旧锚点 alias 覆盖 100%、索引重生成哈希不变（幂等）、307 条双链真死链 0、61 条日期链；②四个门全绿（`lint-memory` exit 0 核 22 条 2.61 KB / 卡 61 张最重 3.59 KB / 索引 0.42 KB + 最重 3.59 KB = 4.02 KB、`build-memory-index -Check` 一致、`test-recall` 28 pass / 0 fail / 2 skip、`test-memory` **33/33**）；③检索矩阵 15 例全过（含 `-Topic`/`-Since`/`-Status`/`-Max`/`-CoreOnly`/`-Raw`/`e56` 直取，2 例先判 FAIL 实为用例期望写错：`-Topic 闸门 + 快照` 合法命中 `e26`，`-CoreOnly` 输出不带 `[eN]`）；④junction 同一性实证：桌面副本写探针 → 真源立刻可见、真源删除 → 桌面同时消失；⑤派单 e2e（`%TEMP%` 镜像）：`new` exit 0 且提示词包注入 `## 记忆提示`、`submit` 四种 memory 写法分得清（`e61` 推进 / `05#e56` 旧写法推进 / `e9999` 与自由文本 exit 2）；⑥性能：单次检索约 1.1 s，几乎全是 `pwsh` 冷启动，索引与匹配本身可忽略；⑦发现一个真缺陷并修掉：核里 23 条只有 22 个唯一锚点，`e51` 被「mustMatch 11 件…」与「记忆单点真源…」两行同时指向，前者内容其实在 `e38`（哈希清单卡已写明 12→11 的组成变化）。修法不是改指一个了事 —— 核里本来已有一条 e38 行讲 mustMatch，第二行是重复结论，两行合并成一行（核 23 → 22 条 / 2.61 KB）。同时补一条硬检查防复发：**核里同一锚点最多一行**（`lint-memory.ps1` 新增，`tools\test-memory.ps1` 加负例 `L2b 核同锚点重复` 32→33 例），`memory\README.md` 红线行与本节同步。教训：`卡 ≤4KB`、`alias 唯一` 这类「文件级」红线早就有，但「同一张卡在核里出现几次」没人查，靠人工看 23 行才发现 —— 能机械判的东西别留给眼睛。

- 2026-12-12 记忆升级成库内 LLM Wiki 形态（一卡一条）：`memory\archive\` 卷退役，改为 `memory\cards\<年>-<月>\<语义短标题>.md` 一张卡一件事 —— frontmatter 13 字段（`type/status/created/updated/title/project/project_key/topic/card_id/tags/aliases/keywords/origin`）+ 五段（`一句话/要点/判据/行为锚点/关联`），关联段全是 `[[wikilink]]`，Obsidian 里点得开。**文件名走语义名（C 方案）**，`eN` 降级为 `card_id` 与 alias，旧锚点 `NN#eN` 也进 alias，所以老回执不会突然失效。核 `MEMORY.md` → `home.md`，29 条锚点统一写 `eN`。新增 `tools\migrate-memory-to-wiki.ps1`（迁移器，带 slug 清洗与重名追加）与 `tools\build-memory-index.ps1`（生成 `_index.md` + 6 页 MOC，`-Check` 供 lint 查新鲜度）。`lint-memory.ps1` 整份重写：核 3.5 KB/30 条/70 字 + 单卡 ≤4 KB + `_index` ≤1 KB + 地图单页 ≤4 KB + 索引+最重卡 ≤12 KB、13 字段、必填段非空、`card_id`/文件名/alias 三者唯一、`superseded` 必须带可解析的 `superseded_by`、`[[链接]]` 不得死链、卡内禁本机路径形状。`search-memory.ps1` 整份重写（保留全部开关，新增 `e56`/`05#e56` 直取单卡）。`dispatch.ps1` 的 memory 锚点校验从「去 `memory\archive` 找卷里的 `### eN`」改成「去 `memory\cards` 找 `card_id: eN`」，两种写法都认。`tools\test-memory.ps1` 按卡片世界重写为 32 例（去掉了卷缺字段那类，新增单卡超体积/缺字段/缺段/alias 重复/本机路径/superseded 缺指向/死链/索引过期）。踩坑三条：① 迁移器首版 slug 没清洗 `<`，写盘直接报「文件名语法不正确」，写了半批才炸；② lint 的段非空判断写 `\s*\S`，空段后面紧跟 `## 标题` 时会被那个 `#` 满足，负例 L5 才抓到，改成截到下一个 `## ` 再判空；③ `[IO.File]` 与 `Set-Content` 混用会把 CRLF/LF 记混，用 `$env:TEMP` 长度切 `FullName` 取相对路径也不行（TEMP 可能是 8.3 短路径）。验收：`lint-memory.ps1` exit 0（核 29 条 3.04 KB / 卡 59 张最重 3.59 KB / 索引 0.42 KB / 地图 6 页）、`test-recall.ps1` 28 pass（2 skip）、`test-memory.ps1` 32/32。

- 2026-12-12 维护 skill 的清单同步改（第二份真相）：改完真源才想起 `tools\dsh-dispatch-maintain\config\project.json` 是 `control\copies.json` 的**第二份真相** —— 它 mustMatch 还写 12 件（含 `memory\MEMORY.md`）、docs 还列 11 条 `memory\*`，全是过期的。危险不在报错，在**假绿**：`status.ps1` 拿自己那份过期清单去比，报「12/12 一致 → 结论 OK」，实际什么也没检到；而 `sync.ps1` 按这份清单同步，会**往 junction 里的文件写**（= 写真源自己），在真源里堆 `.bak` 垃圾。修法：`project.json` 的 mustMatch 去 `memory\MEMORY.md`（12→11）、docs 去全部 `memory\*`（17→6，记忆目录是 junction，同步过去等于自己覆盖自己）、neverTouch 加 `memory\`、加 `memoryRoot` 字段；`SKILL.md` 第 29 行**抄了一份 mustMatch 件名清单**（正是本文件禁止的「第二份真相」，而且抄的正是过期那份）改成只指向 `control\copies.json`，不抄件名不抄份数。同步到可加载副本走 `repo\tools\sync-maintain-skill.ps1 -Apply`（单向，带「副本更新」闸）。验收：正本 vs 副本 6 文件全 SAME；`status.ps1` → mustMatch 11/11 一致（四份）、docs 6 份 × 四处在位、exit 0；`sync.ps1` 预演 → 51 处全 noop、0 个 memory 条目。

- 2026-12-12 记忆改单点真源 + 多账号两条腿：①**记忆**：四份副本的 `memory/` 原本各存一份完整的（13 个文件逐个哈希全同），谁在哪个副本开项目就写进哪一份 —— 四套记忆互不相通。现改为**单点真源**：真源 = repo 副本那份，其余三份的 `memory\` 删掉后用 `New-Item -ItemType Junction` 重建指向真源，**不用改一行代码**（现有脚本全按 `$root\memory\...` 定位，junction 让那条路径照样通）。实证：写真源 → 三份副本立刻可见 → 回滚后全没有，是同一物理文件。配套：`memory\MEMORY.md` 移出 `mustMatch`（进 `mayDiffer`）—— 留在这儿会被 S15 强制四处哈希一致，等于把「四份各一份记忆」请回来；`control/copies.json` 加 `memoryRoot` 字段指明真源（该文件 neverTouch，四处手改）；哈希清单 `-UpdateHash` 重登记为 11 件。②**多账号**（主人定 A 方案 = 只隔离写入，召回不动）：`mind_server.py` 的 `report()` 加 `about_uid` 参数（缺省回落 `local_uid`，单账号行为不变），`/report` 按 `body.account` → `X-Whale-Account` 头 → 默认三级取，`/remember` 按 `body.about_uid` → `body.account` → `X-Whale-Account` 头 三级取，落进 `mem.about_uid`（该字段早有 58 处引用，只是从来没人真传值）。③**一人一卡**：撞车根因是 SQLite WAL 单写者（10:34 实测一次 `/report` 报 `database is locked`）—— `card_dir = dirname(db_path)`，租约文件就在 card_dir 里，所以「换一份 card_dir + 一个端口」就等于换一张卡，租约天然隔离，**零代码改动**。三条新判据进 `tools/`（不在 mustMatch）：`test-account-isolation.ps1`（6/6，负例去掉账号头必变红）、`test-one-card-per-account.ps1`（11/11，临时副本不碰生产库，两卡并发各写 5 次零 locked）。踩坑：卡有**语义去重**，探针换时间戳仍会命中上一轮旧行并返回旧 mem_id，标 `dead=1` 也照样命中 —— 判据自己会被上一次的残留污染，探针必须加随机串且清理要真 DELETE。

- 2026-12-12 至少留痕（run.ps1 记账）+ 宿主口径改准：豆包桌面（`<APP>.exe` 在进程链上）的工具 shell 是宿主生成的 `pwsh -NoProfile` 一次性包装，profile 的 `PowerShell.Exiting` 钩子永不触发、也没有可注册的会话结束事件，所以「每次会话都记」在这边机械做不到。退到能保证的最强口径：`run.ps1` 每次跑就往 `logs\sessions.jsonl` 追加一行（`trigger=run.ps1`、`conv_id` 取 `MCP_VM_CONVERSATION_ID`、`host=doubao-desktop`、`memory_age_m`、`vol_newest`），同一 conv 120 秒内重复只记一行（`-TraceIntervalSeconds 0` 关掉），防 `sync` 连跑四副本各写一行刷屏；`stop.ps1` 的记录也补了 `conv_id`/`host`。同时把「前三层已装待重启」改准为**只对 DSH 生效**——之前那句会让豆包桌面会话误以为有护栏，本轮就是被这个误判带偏过。实测：`run.ps1 -TraceIntervalSeconds 0` 落 `{"trigger":"run.ps1","conv_id":"…","host":"doubao-desktop",...}`；改前 exit 1（S15 副本不一致），是预期。
- 2026-12-12 前三层接线（路线 B 插件已装）：`control/guard/pre-tool-use.ps1` 之前只离线验过、没人调。本轮把 `dsh-plugin/` 打磨成可装形态并真装进桌面 profile：插件名去掉 `@local` 作用域（cordis 按 `insert.name` 走 node_modules 解析，作用域名与目录名对不上会解析失败），`cordis.patch.yml` 改指向正本仓脚本，新增 `audit`（每次调用直接写 `logs\tool-log.jsonl`，不再依赖 `post-tool-use.ps1` 的 `$input | Out-String`——那写法在 stdin 不关时会挂死）与 `skipReadOnly`（只读工具不跑 pwsh，省 0.3–0.8 s）。安装走 `dsh-plugin/install.ps1`：复制到 `~\.dsh\plugins\`、登记 `dependencies` + `dsh.profile.bundles`、建 junction 指向插件目录（**不跑 pnpm**，不动 lockfile），改前自动备份 profile `package.json`，`-Uninstall` 撤回。同时把四副本路径补进 `control\write-scope.json` 的 `allowAbsolute`——否则护栏以正本仓为根，往桌面/模板/会话副本同步会被判 `[R9-outside]`。验证：`node dsh-plugin/verify-guard.mjs` 21 例 FAIL 0（含 R1/R3/R5/R8/R9 与 C1/C2/C3/C5/C7、中文路径、R8 豁免、自指放行）；假 ctx 跑 `apply` → 根外写 deny、根内写 allow、`rm -rf` deny、只读 allow；装后 `import` 已装模块 exit 0。**生效需重启 DSH**：插件在宿主启动时加载，当前进程仍是旧状态，`logs\tool-log.jsonl` 尚未长出。
- 2026-12-12 收尾钩子真接线（stop.ps1）：此前 `stop.ps1` 会写 `logs\sessions.jsonl`，但没有任何 host 事件叫它，实测该文件长期不存在——等于「收尾提醒」整件事没发生。现按「进程退出」接入当前用户 profile（`~\Documents\PowerShell\profile.ps1`，`Register-EngineEvent PowerShell.Exiting`，进程内调用不再起子进程），并改脚本：`-Quiet / -Force / -MinIntervalSeconds`（默认 300 秒去重，防一次会话里几十个子进程退出各写一行）、`exit` 改 `return`（不掐宿主、不动 `$LASTEXITCODE`）、记录加 `trigger` 与 `vol_newest`。实测：带 profile 退出 → 落一行 `trigger=pwsh-exit`；紧接着再退 → 去重不写；`-NoProfile` → 不触发；`exit 4` 穿透后外层仍收到 4。踩坑两条：① 原版读 `$input | Out-String` 在 stdin 不关的父进程下会挂死，已彻底不读 payload；② 改 `[ordered]` 块时漏逗号会让整段收尾静默失效（被 try/catch 吞掉，只表现为「不落盘」），所以这段必须有端到端实测。`stop.ps1` 同时进维护技能 `docs` 清单，四副本已同步。DSH 侧另有 `dsh-ledger-hooks` 引擎（`~\.dsh\storages\hooks.json`）但只记事件不执行命令，故未走那条路。
- 2026-12-12 核单条长度口径统一为 70 字：文档写 `单条 ≤ 60 字`、`lint-memory.ps1` 实判 70，两处对不上。按「以脚本为准」改文档——`lint-memory.ps1` 头注释、`memory\README.md` 表与「写核」条、`memory\MEMORY.md` 文件头、本文件记忆布局表统一为 `单条 ≤ 70 字（含 `- 日期 [状态] 结论 → 卷#eN` 整行）`。60 字这个数从没被任何判据执行过，属于纸面口径。历史行（2026-12-11 那条变更记录、03 卷 e42 原文）保留原字，不改写。
- 2026-12-12 核条数线 20 → 30：`lint-memory.ps1` 新增 `-CoreMaxEntries`（默认 30）并弃用硬编码 20，`memory\README.md` 表与红线行、本文件记忆布局表同步改 30。体积线 3.5 KB **不动**——按现有条目平均约 112 B 计，30 条约 3.4 KB，真到 30 条时体积线会先卡住，条数上调只是把「先卡哪条」交回体积。负例实测：`-CoreMaxEntries 15` 报 `20 条 > 15 条`、`-CoreMaxKB 1.0` 报 `2.19 KB > 1 KB`，两条线各自独立生效。
- 2026-12-12 召回回归表 + `-Recall`：`memory\questions.md` 落 30 条问法（20 条对核条目、7 条对非核高价值条目、2 条待定、1 条必须查空的反例），`memory\test-recall.ps1` 逐条跑 `-Digest` 判锚点出不出现，入口是 `run.ps1 -Recall`。写表当天就逼出 3 条漏检：e43/e45 的关键词只写了参数名与概括词、e1 的问法被 e18 抢答——补口语词后 30/30（2 条 skip）。教训：关键词按「别人会怎么问」写，按「我怎么概括」写等于没写。另外 `run.ps1` 里的局部变量 `$recall` 与开关 `-Recall` 同名（PowerShell 大小写不敏感），会把开关覆盖成字符串并报类型错，已改 `$recallScript`。
- 2026-12-11 记忆检索挂进执行路径（M2）：核瘦身成 0.4 KB / 2 条指针后，「动手前必须查记忆」只是一句纸面规则——护栏没接线，不查没有任何后果，当天就漏了几次。现在改成机械强制：`memory\search-memory.ps1` 新增 `-Digest`（OR 语义、一行一条、恒 exit 0，专供一整句任务描述）；`dispatch.ps1 new` 先检索再判车道，命中注入提示词包 `## 记忆提示` 并存 `state.json.mem_hint`，检索不可用 `exit 4` 且不建运行目录；`run.ps1` 体检多一项「记忆检索可用」，给 `-Task` 就当场打命中结论并落 `work\_memory-hint.md`。验收：`new` 带记忆段 exit 0；临时改名检索脚本后 `new` exit 4 且运行目录数不变；`run.ps1` 全绿 30 项。

- 2026-12-11 核瘦身 + 公开仓禁令上台：核从 19 条砍到只剩「本文件 / `RULES.md` / 角色卡里没有」的少数几条——原来那 17 条与本文件逐条同义，等于把规则抄了第二份，`mustMatch 11 件` 这种过时计数就是漂移证据。同时把「推 GitHub 只推脱敏副本、正本不挂远端」写进禁止段（此前只在我脑子里和技能文档里），核里就不必再占位。**〔已被 12-12 取代：mustMatch 11 件 → 12 件——见下条 12-11 哈希清单；本行原文保留不改〕**

- 2026-12-11 记忆检索上硬门 + 常驻硬禁：在「何时读什么」加一行——任何任务动手前必须先跑 `search-memory.ps1 -Query "<任务关键词>"`，命中照办、无命中也要写明「查过记忆、无命中」；另新增「常驻硬禁」五条（护栏可能未接线 / 建仓须问人 / mustMatch 改完的 Hash→sync→push 顺序 / `pwsh -File` 传参与 `Mandatory` 挂起 / `Set-Content` 拼接与 UTF-8），因为它们最贵又最易被表面任务盖住，不依赖检索命中。起因：核不随宿主注入，「忘了会出事」的结论只有被想起才生效。
- 2026-12-11 记忆改三层：核（≤3.5 KB / ≤20 条 / 单条 ≤60 字）＋ 归档分卷（单卷 ≤12 KB）＋ 索引（≤1 KB，索引+最重卷 ≤12 KB），旧的一条条长记忆按主题拆进四卷、原文逐字保留（40 条 0 丢失）；新增 `memory/README.md`（口径唯一真相）、`memory/lint-memory.ps1`（四条红线 + 块头字段 + 锚点可解析）、`memory/search-memory.ps1`（先核→索引→卷，只回锚点+结论）；`memory/MEMORY.md` 从 neverTouch 提升进 mustMatch（mustMatch 11→12），卷与索引走 docs 同步类；`run.ps1` 接入记忆体检。阈值借 `kb-project-spec-tables` 的 3.5 / 12 / 12 KB，不自造数。**〔已被 12-12 取代：条数线 20 → 30、单条 60 字 → 70 字——见上两条 12-12 变更记录；本行原文保留不改〕**
- 2026-12-11 建仓须放行：新增禁止项「未经同意不得新建仓库，只能向已有仓添加」。起因是 2026-12-11 把「推一下 GitHub」理解成「给 skill 建个仓」，多出 `quick123-666/kb-project-spec-tables`，随后被要求撤销——需求是「往已有仓里加」，不是「开新仓」。
- 2026-12-11 维护技能收进仓库：`dsh-dispatch-maintain` 的正本从飘在外面的 `user_skills\` 移到 `repo\tools\dsh-dispatch-maintain\`（随仓走、可追溯），`user_skills\` 那份降级为「可加载副本」；新增 `repo\tools\sync-maintain-skill.ps1` 单向同步（repo → user_skills，排除 `*.bak*`，副本更新则拒覆盖、需 `-Force` 并留 `.bak-`）。`tools\` 不进 mustMatch、不进四副本同步——它是仓库里的东西，不是运行现场。

- 2026-12-11 哈希清单（S16）：新增 `control/hash-manifest.json` 登记 mustMatch 各件的期望 SHA256，`run.ps1 -UpdateHash` 重登记、`run.ps1` 每个副本自核——补上「几处一起改错也绿」的盲区；副本从三处扩到四处（加入会话根层），`run.ps1` 本身也进 `mustMatch`（此前它只活在会话根层，另三处跑的是旧版）。
- 2026-12-11 方案闸下沉到脚本层：`gates` 从三布尔扩到四布尔（新增 `plan`），任何角色交 `ok` 都要 `plan=true`；`dispatch.ps1` 的提示词模板与校验同批改，避免「改了校验没改生成端」的假绿。
- 2026-12-11 校准三处漂移：体检那句去掉绝对计数（写「全部检查项齐全」）；硬约束第 2 层补 `allowUnderDeny` 例外；方案闸进「必须」第 1 条与「何时读什么」的入口表。
- 2026-12-11 新增「方案闸」：任何请求先出方案，人明确放行后才执行；待批期间只读不写。
- 2026-12-11 引入「先闸后做」：接手闸 / 动工闸 / 放行闸 / 失败闸，闸门判定写进回执首行。
- 2026-12-11 重写：由「索引 + 读取时机」改为执行清单；护栏现状前置；历史状态移 `docs/AGENTS-历史与状态.md`。
- 2026-12-10 改名 `agent-team` → `dsh-dispatch-team`；移除 `.claude/` 侧资产，护栏四个脚本迁到 `control/guard/`。
- 2026-12-10 建目录，单脑五帽形态落地。

> 更早的架构说明、目录导览、实测记录、**四处**副本哈希口径见 `docs/AGENTS-历史与状态.md`（原写「三处」，12-11 哈希清单那轮扩到四处：加入会话根层）。

- 2026-12-12 16:0x 五帽机械化：真源 work\workflow\current.json + tools\hats.ps1（begin/stage/pass/fail/close/sync/check）+ AGENTS hats 注入块 + run.ps1 H1-H5（H4/H5 走 exit 3）+ 六条负例实测；核 25 条（e66），卡 66 张，33 项必检。

- 2026-12-12 16:5x 修 G1 假拒绝：判据改为「副本 mtime 与快照目录创建时间取较晚者」。原判据只看副本 mtime，而 Copy-Item 保留源 mtime，刚落的快照会被判成旧快照。A/B：2020 mtime 副本 + 新目录 → 放行；整目录无本轮快照 → 仍拒绝。

- 2026-12-13 16:1x 慢线收尾八件（闸「全做」，七帽 build→wire→review→tend→close 全绿，四副本 exit 0）：①`_hits.jsonl.bak` 超 2MB 或 60 天搬 `memory\_archive`（usage.json 记 `hitBakArchived`）；②引用拆两口——卡间提及算 `Cite`、进核另记 `CoreRef`，退役条件补「不在核」；③零命中缺口带查询摘要 `q`，weekly 落 `memory\router\待补卡-<日期>.md`；④`hats.ps1` 在 tend 阶段硬校验「usage.json 是今天 + 今天有周提案」，`run.ps1` H8 在 close 时再查一次 usage.json；⑤`docs\慢线定义.md`（按「越来越懂用户要做什么」重述）；⑥`tools\intent.ps1` 出 `memory\router\意图盘点-<日期>.md`（闸审批原话 + 高频卡 + 已取代卡 + 缺口），`gate.ps1 begin` 起把放行原话追加进 `work\gate\history.jsonl`；⑦`control\wiring.json` 16 条；⑧同步白名单加 `tools\intent.ps1`、`docs\慢线定义.md`。
- 2026-12-16 00:5x 收闸自愈（根治 M5 假红循环）：在 `tools\gate.ps1` 的 `release` 末尾加一段收口——先 `run.ps1 -UpdateHash -NoSnapshot` 重登记哈希，再只提交 `AGENTS.md` / `control\hash-manifest.json` / `work\gate\current.json` 三件（`git add --` 限定路径，不碰其他脏文件）。根因：收闸会改写 AGENTS 的 gate 注入块，而 AGENTS 是 mustMatch 件，M5 判的是「git 里 mustMatch 脏 + 闸非 open」，于是每次收闸后必然假红一次；重新 begin 修它又会再改一次 AGENTS，形成「收闸→红→开闸→红」循环。实测 begin→release→sync 一轮全绿（四处 run exit=0），自愈失败只告警、不影响收闸结论。

- 2026-12-17 23:5x 七帽说明出 AGENTS：阶段机抽成 skill `seven-hats`（宿主 `user_skills\seven-hats\SKILL.md`，七节：职责表 / 六阶段与三门 / tend 四件证据 / 命令表 / 判据指向 H1–H8 / 边界 / 落点）。AGENTS 那段压成「一句指针 + 一条硬规矩」，`<!-- BEGIN hats -->` 注入块原样保留——H1 仍靠 `hats.ps1 check` 校验块与 `work\workflow\current.json` 一致。正文 18346 → 16067 B。起因：AGENTS 里散文段与机器校验段混排，越写越长；机器判据不能删，能搬的只有说明。
- 2026-12-17 23:5x–2026-12-18 00:1x 定名往返一次：先改成 `hat-machine`（理由：机制是不可跳的状态机），按「直译」口径又改回 `seven-hats`。这轮踩到一个坑：`.user_skills` 下会按 `SKILL.md` 的 `name:` 重建同名目录，改名后出现两份同内容目录（各 4033 字符、零差异行）；处理是把重复目录移进 `4-Archive\backups\hat-machine-rename-20261218\hat-machine-dir`，没有删。以后改 skill 名：先改 `name:` 与标题，再确认目录只有一份。
- 2026-12-18 00:1x 续做段落成 skill `process-stocktake`：AGENTS 里那 5 条流程盘点规矩压成「一句指针 + 一条硬规矩」，`<!-- BEGIN handoff -->` 注入块保留（仍由 `_index.json` 生成，M3 照旧校验）。正文 16023 → 15647 B。两刀合计 2699 B、14 行；四个生成块（gate / hats / memory-core / handoff）一字未动。
- 2026-12-18 00:2x think-guard 加「第 0 步·上下文新鲜度」与「目标驱动循环」，模式库加 E8 无据否认（否定断言 ±120 字内无出处词即判脏；`excuse_regex` 豁免「拒绝/不许/不需要」类真禁令），负例台 15 → 17 条。起因：有活上一轮已经讨论过，下一轮却回「不会做」——没查最近三轮就否认；判据要能抓住这个，而不只是劝一句。
- 2026-12-18 13:09 会话级任务清单 docket（tools\docket.ps1）：一个会话 ≥2 件活先 `docket new` 自动切分、逐项建 run、串行推进（不设人工确认，用户原话「先跑 不要让人确认」）；撞 review 回环上限 3 时 item=blocked 并写 stopAt / why / 三条 options，`close` 单出「停在循环上限（需人定，不算完成）」段；close 机器校验：有 open 退 2、blocked 缺 why 退 3。实测 2 项清单 + next / sync / close 正负例各一次；AGENTS 加「## 多任务（一个会话给多件活）」节，wiring 21 → 22 条。
- 2026-12-18 13:09 两缺口补齐：① `docket done <项号> -Evidence "<路径>"` 手动打勾——证据必须真实存在且非空，缺证据或路径不存在都退 2，小事不必再走 planner→builder→reviewer 三步；② maps 超限根治——`tools\build-memory-index.ps1` 改按字节切页（单页预算 3600 B，溢出开 `MOC-<组>-2` 续页、页间互链），`_index.md` 标「（N 页）」，重生成后最重地图 4.03 KB、记忆体检 exit 0，巩固卡不再因 MOC 5.16 KB 被回滚。
- 2026-12-18 13:19 过期临时文件自动清理：新增 `tools\cleanup-temp.ps1`（白名单三类：仓外 `_snapshots` 目录 / 仓内散落 `*.bak` / `work\cards` 工作牌；logs、memory、work\gate、work\workflow、.git 永不进白名单）。默认 30 天；快照无论多旧留最新 10 份；删除＝先移仓外 `_trash\<日期>\` 保原相对结构、trash 超 60 天才真删；不加 `-Apply` 只预演；每次写 `work\cleanup\<时间戳>.json`。自动落 Windows 计划任务 `DSH-临时文件清理`（每天 22:47，走 run-hidden.vbs 隐藏窗口，`-Apply`），手动触发一次结果码 0。接线 22 → 23 条；AGENTS 命令表加「临时清理」一行。踩坑：白名单排除区的正则拼出 `'\logs\'` 直接抛 Invalid pattern，改成 `'\\' + Escape + '\\'` —— PowerShell 单引号不认转义，正则必须写两个反斜杠。
- 2026-12-18 13:29 临时清理改两步（用户口径：「当天的移动到你刚才指定的这个文件夹，之前的全部移动回收站」）：`cleanup-temp.ps1` 的 `-TrashDays` 默认 60 → 1；第一步把当天清出的对象移进 `_trash\<今天>\`（原相对结构不变），第二步把 `_trash` 里早于今天的日期目录整目录送 Windows 回收站（Microsoft.VisualBasic `DeleteDirectory(..., SendToRecycleBin)`），不再 `Remove-Item` 真删。目录名按 `yyyyMMdd` 判日期，非日期名只记 skipped。预演会把「trash→回收站」的旧目录一起列出来。报告字段 `purged` → `recycled` / `recycleFailed`。实测：造 `_trash\20261215\oldtest\a.txt` → 预演列出、实清后 trash 只剩 20261218，回收站索引 `\…` 13:24:05 原路径指向该目录且 `\` 内含 oldtest / a.txt，可还原。- 2026-12-18 13:3x docket 加「任务定位轴」（用户定：保留原话顺序，轴只做标注；重复项 ≥2 出归并建议）：`tools\docket.ps1` 新增 `Get-Axis`（四格 寿命 once/repeat、层次 inner/outer、判据 machine/human、版面 read/write，写成 item.axis，judge=keyword 标明是粗判）、`Format-Axis`/`Format-AxisShort`（中文与「复·内·验·写」短码）、`Get-AxisGate`（轴推闸：会写删→动工闸、可机器验→一条命令、会重复→落脚本）、`Get-MergeHint`（重复项 ≥2 才出「并成一个脚本 + 计划任务」）；`new` 逐项把轴写进 json 且**不重排**，`-DryRun` 只算轴与建议、不建 run 不落盘；`list`/`next`/`close` 各自显示轴，close 表格加「轴」列并单出「按轴归并（建议，未执行）」段。版面表一版补了整理/清空/归档/迁移/启停等动词（首测「每天整理临时文件」被判只读，属漏词，已修）。验收：三个 DryRun 正负例（2 重复项出建议、2 一次性项不出建议）exit 0；真实 docket `d-20261218132926` axis 落盘、`next` 打出轴与闸、close 报告有轴列。精判回写（planner 定轴 → sync 覆盖）未接，等 planner 输出带轴再补，本轮只留 `judge: keyword`。

- 2026-12-18 14:3x 文件信箱上线（用户口径：「照做：每 2 小时巡检一次，独立固定对话」）：新增 `tools\inbox.ps1`（-List 看未读 / -Take 取件并标已读 / -SelfTest 自检；信箱目录 = 正本仓库 `work\inbox`，路径从 `control\copies.json` 的 repo 那份解析，-Inbox 或 DSH_INBOX 可覆盖；信件 = 第一行 JSON 头 + 空行 + 正文，坏头当正文读不崩，`_` 前缀文件不算信）；接线登记 kind=task（计划任务『信箱巡检』每 2 小时，MCode 侧固定对话）；仓内 `work/` 已被 .gitignore 忽略 → 信不进 git、不推送。跨会话/跨机不写新代码：信件头带 `to:`，用现成 session_send / apb 转发。

## 2026-12-18 任务动作表 tasktable 落地

- 新增 tools\tasktable.ps1（new 落两页模板 / check 五条断言 / list 逐张结论 + 升级建议），wiring 登记 kind=manual（第 25 条）。
- 断言口径：A1 还原卡五格无 <待填>；A2 标「主」恰好 1 行、可做合计 ≤3；A3 可做行 程度/指法/判据/可逆 四项非空且指法不许「—」「未知」；A4 有基线行；A5 未知项非空退 3、写「无」必须带依据（退 2）。
- 改了两条原设计：① 结论不再要求唯一一行 → 主 1 + 附带 ≤2 + 其余写不做；② 「未知项=无」必须可证伪（`无（依据：…）`）。
- 演示表 work\tasktable\tt-20261218-1453（TailRemote 自启）五条断言全过退 0，未执行任何系统动作；负例 5 条（指法空/双主/无基线/未知非空/无依据）分别退 2/2/2/3/2。
- 角色卡：builder.md 新增「动作表」节（版本 4）、planner.md 步骤 2.1（碰系统状态先还原再拆步）。两卡与 tasktable.ps1 均不在 mustMatch，回滚=快照覆盖 + sync。
## 2026-12-18 tasktable 加判定（need）

- 新增 `need` 子命令：三问定档（ChangesState / ObjectUnique / Reversible），真值表一处，unknown 一律必跑兜底；输出「结论：必跑/可选/不跑 + 依据 + 下一步」。
- 实测六例：纯读→不跑、对象不唯一→必跑、不可逆→必跑、唯一可逆→可选、双 unknown→必跑（exit 0）；开关乱填 exit 2。
- 文档与卡同步：功能说明加「什么任务跑，什么任务不跑」节；builder.md 先 need 再 new；库内夹 _index 加判定段。

## 2026-12-18 tasktable 加 Q0 跑偏闸

- `need` 新增 `-OffTrack <次数>`：同一任务跑偏 ≥2 次 → 必跑，Q1–Q3 不再参与；纯读任务跑偏也建，主行写「对象 × 查法」；阈值 2 对齐失败闸「同一失败两次即停」。
- 实测四例：纯读+跑偏2 → 必跑（exit 0）、纯读+跑偏1 → 不跑（exit 0）、唯一可逆+跑偏5 → 必跑（exit 0）、-OffTrack -1 → 退 2。
- 文档：功能说明「三问定档」改「四问定档（Q0 优先）」，Q0 行置顶；_index 与 builder.md 同步；跑偏次数是人工输入，脚本不猜。

- 2026-12-18 15:2x 同步白名单补两条（用户口径：「补白名单，四处手改」）：白名单真源不是 control\copies.json（那份根本没有 docs 列表），而是维护技能的 config\project.json 的 docs 数组（26 → 28 条，加 tools\inbox.ps1 与 tools\tasktable.ps1）。copies.json 是 neverTouch 但本轮无需改——它只管 mustMatch 11 件与 mirror。project.json 改完必须跑 tools\sync-maintain-skill.ps1 -Apply 同步到宿主 user_skills 可加载副本（方向锁死 repo → user_skills），否则宿主那份仍是旧白名单。实证：给 inbox.ps1 加一行标记后 sync.ps1 -Apply 把四份副本铺成同一哈希 0B583C，白名单真生效。此前 tasktable.ps1 只在 repo、而 wiring.json 在白名单里 → 三份副本 H6 报「登记了不存在的脚本」，根因就是这条。

- 2026-12-18 16:0x AGENTS 硬顺序段登记 think-guard 本体仓：`admin/think-guard`（本机 Gitea 私有仓，main，root commit 51aa120）；写明活目录 `user_skills\think-guard` 不建仓、改动先复制到 `agent_mode\workspace\_staging\think-guard` 再走 `gitea-local-push\scripts\push-repo.ps1`、`.bak*` 不入库。
- 2026-12-18 16:0x run.ps1 的 hatMap 补 `tend = slow`（第 298 行），与 `tools\hats.ps1:66` 对齐。修前凡真走 tend 的任务 H2 必红；此前靠 version<3 的 `review -> close` 直通绕过第七帽，所以没暴露。起因：本任务进 tend 即红，fail 打回一次后按 A 方案扩范围修。
- 2026-12-18 16:0x 七帽用法三条实测：①close 要在 stage=tend 时直接调，先 `stage -To close` 再 close 会报「第七帽没过…现在是 close」；②每次 stage 都会重写 AGENTS 的 hats 注入块，哈希随之变，必须 -UpdateHash → sync -Apply → run.ps1 之后才谈验收；③G1 认的是「快照目录创建时间 ≥ 上次提交」，每轮 begin 后要落一份新目录快照，复用旧目录会被拒。
- 2026-12-18 16:4x 错例闸上线（用户口径：先问「是否需要一个闸，把和一张表相关的之前犯过的错误查一下，把最严重的写进去」，答「好，按你这个来做」）：新增 `control\table-pitfalls.json`（8 张表 / 12 条，每条四字段：错例 / 严重度 / 能跑的判据 / 证据；判据必须含 `.ps1` 或 `pwsh`，只写「注意 XX」进不了库）+ `tools\tablegate.ps1`（`-Target` 取 TOP3、`-Ack` 确认高危、`-List`、`-SelfTest` 含两条负例、`-Json` 机读；退出码 0/1/2/3）。`tools\gate.ps1 begin` 加 `-Target` / `-Ack`，把该表 TOP3 直接写进 AGENTS 的闸块（高危未确认 exit 3，开不了闸）；`run.ps1` 加 G3：变更面里有已登记的表却没带 `-Target` → exit 1。接线 26 条（tablegate kind=auto，caller_files=gate.ps1）；负例台 33 → 38 例（TG1–TG5 全 PASS），另在临时副本实测 G3 负例 exit 1 并点名 `run.ps1`。分工写死：工作牌管「这轮任务的同类错」，错例闸管「这张表的结构性错」。
- 2026-12-18 16:4x 同步白名单再补两条：`tools\tablegate.ps1` 与 `control\table-pitfalls.json` 起初只有 repo 有 → 另三份 run.ps1 的 H6 报「登记了不存在的脚本」，sync 自检三处 exit 1。根因仍是维护面 `config\project.json` 的 docs 数组（26 → 28）；补后 `tools\sync-maintain-skill.ps1 -Apply` + `sync.ps1 -Apply`，四副本 exit 0。重申：新增 tools 脚本要同时进 docs 白名单，光登记 wiring.json 不够。
- 2026-12-18 17:4x 撤销文件信箱机制（用户原话：「整个信箱机制全撤」）：15:0x 建的 tools\inbox.ps1、每 2 小时「信箱巡检」计划任务、接线登记、信箱目录、AGENTS 命令表行全部撤掉。保留的：维护技能 docs 白名单里的 tools\tasktable.ps1（它修的是「tasktable 只在 repo、而 wiring.json 在白名单」导致三份副本 H6 红的真问题，与信箱无关）；台账只追加不改历史。回退快照在 _snapshots\inbox-retract-20261218-1745\。

- 2026-12-18 18:0x 思路护栏留痕闸 H9 上线（用户原话：「机器侧比对：run.ps1 加一条 H9——当天留痕文件的 mtime 不得早于最近一次 mustMatch 改动或最近一次 commit，否则报红」，并明令禁用「宿主没钩子 / 自觉层」这类解释性说法）：`run.ps1` 新增 H9 段（param 加 `-ThinkLogPath` 仅测试用；汇总多一行「自检留痕：…」；判红 exit 1）。判据三路参照取最大——① `git log` 里改过 mustMatch 11 件的最近提交（跳过 `chore: 收闸 / 记忆流水 / 同步` 这类流程自动提交）② `control\hash-manifest.json` 的 `generatedAt` ③ 工作树里那 11 件的 mtime；被检对象是当天 `kb-logs\<日期>-think-guard.jsonl` 最后一行的 `at`（`THINK_GUARD_LOG_DIR` 可覆盖，缺省 `<KNOWLEDGE_BASE>\kb-logs`），容差 60 秒。只有正本（有 `.git`）判红，桌面/chat/template 三副本只警告——sync 刚覆盖完，文件必新，判红等于天天误伤。**已知局限（写死，不许含糊）**：只抓「一批改动过去了没自检」，单句漏跑与「草稿摘得太干净」两类都看不见。副作用是收闸会改 AGENTS（mustMatch），所以收闸后必须再跑一次自检才能绿、才能 push——这正是它想要的约束。
- 2026-12-18 18:0x 表述禁令入档（用户原话：「另外这句话以后不准出现了」+ 引用被禁的解释段）：AGENTS 硬顺序那条把「漏跑没有脚本抓」的说明删掉，改成「留痕落后由 H9 判红；没自检不许写成解释性理由，按 H9 红处理」；被禁的整句不抄进卡、日志、docs 任何永久文件，只在会话里存在。
- 2026-12-18 18:0x 负例：把当天留痕复制到 %TEMP%、末行 `at` 改成 16:00，`.\run.ps1 -ThinkLogPath <该文件>` → exit 1 且输出「自检留痕落后（H9）」，点名两时间与差值；tools\test-memory.ps1 加 TG6 同一场景，负例台 38 → 39 例。
## 2026-12-18 18:5x 四条代码化（闸实跑 / M10 / H11 / H10）

- 闸实跑验收：`tools\gate.ps1 release -Cmd "…"` 自己执行验收命令，退出码以实跑为准；实跑非 0 拒收（exit 3），与 `-ExitCode` 不符拒（exit 2），既不给 -Cmd 又不显式 -ExitCode 也拒（exit 2，不再默认 0）。只给 `-ExitCode` 记「手动声明」，写进 current.json 与 AGENTS 闸块，人一眼能看出这条没实跑。收闸自愈与快线文案同步改用实跑码。
- M10 仓库卫生：`run.ps1` 新增——正本 `git remote -v` 非空即红、`.git\hooks` 下非 `*.sample` 文件即红；三副本无 `.git` 只显示「跳过」。这两条此前一条都没查。
- H11 脚本写法：新增 `tools\lint-ps1.ps1`，静态扫三个已验证会崩的写法（管道执行/`Invoke-Expression`、`Set/Add-Content -Value` 用 `+` 拼接、写文件未显式 `-Encoding`）；红项让体检 exit 1，黄项只报数。`run.ps1` 每次体检调它。
- H10 答复回执：新增 `tools\reply.ps1`——答复正文交给它，先跑 think-guard，dirty 退 1 不出发答复；clean 把「自检号」写进正文，并落 `work\think-guard\last.json`（at / stamp / 正文 sha256 / 正文）。`run.ps1` 核三件：回执存在、sha256 与正文自洽、at 不早于 H9 那套参照点（60 秒容差）。已知边界：绕过脚本手写答复时回执过期，要等下次跑体检才红——它把漏跑从无痕变成有痕，不是拦截。
- 负例台新增 TG7（回执被改→H10 红）、TG8a/b/c（实跑非 0 拒收 / 码不符拒 / 实跑 0 收）、TG9（正本挂 remote→M10 红）、TG10（管道执行→H11 红），全量 PASS=45。

## 2026-12-19 19:5x 控制电脑「收口即出图」（pcflow 上线）
- 用户原话：「能不能再agents.md里加个功能，以后每次用控制电脑的结束的时候在obsi工作流程里画图，一个任务做完一个图也画好了」
- AGENTS.md 的《控制电脑：边做边画流程图》整节换成《控制电脑：边做边画，收口即出图（Obsidian）》：图不再落 repo 的 work\pc-flow\，改落库内 <库>\3-Projects\dsh-dispatch-team\控制电脑流程图\<yyyyMMdd-HHmm>-<短名>.md，收口写 _index.md 索引行；库根默认 <KNOWLEDGE_BASE>，-VaultRoot / DSH_VAULT_ROOT 可覆盖。
- 新增 	ools\pcflow.ps1：
ew（按 -Steps "a|b|c" 生成 mermaid flowchart LR，四色 classDef）/ step -Node <序号> -To <todo|doing|done|blocked> [-Note]（一次只改一个节点）/ close -Artifact <产物> -ExitCode <码>（全绿才记账，未全绿或 blocked 退 3）/ check（验收闸）/ list / -SelfTest（11 项：落图、改色、未全绿拒收、全绿收口、索引行、blocked 打红与「卡在：」）。台账 work\pc-flow\_index.json。
- 接线 control\wiring.json 登记 kind=manual、证据 work\pc-flow\_index.json；	ools\dsh-dispatch-maintain\config\project.json 的 docs 白名单加 	ools\pcflow.ps1，否则三副本 H6 报「登记了不存在的脚本」（本次真撞上，sync 后才四处自检全 0）。
- 前置红一并修：快线事件 323（herdr 口述）3.88 KB 超 2 KB 上限，M1 在体检第一段就红、整条链走不下去；按 2 KB 内裁到 1432 B（frontmatter 原话留 80 字、正文留 300 字 + 轨迹行号指针），原文件快照 _snapshots\pcflow-20261219-1944\f323.md。病因在自动抽取侧：长口述原话在 frontmatter 与正文各存一份，800 字必超 2 KB；那条修复面未动。
- 验收：pcflow.ps1 -SelfTest 11/11 exit 0；真实收口一张 20261219-1946-pcflow上线.md；un.ps1 exit 0（33 项齐全）；push 至本机 Gitea 校验 sha 一致。

## 2026-12-19 20:0x pcflow 加 look（开做前先看图）
- 用户原话：「在加一个，每次拍控制电脑之前先看图，然后在跑」
- 	ools\pcflow.ps1 新增 look：打印最近一张图的任务 / 开始与收口时间 / 断点（第一个 doing 或 todo 节点）/ blocked 节点上的「卡在：…」/ 产物。已收口 → exit 0；未收口或还卡着 → exit 3，并给一句下一步（续做完并 close）。
- AGENTS.md 控制电脑一节置顶一条「开做前先看图」：pcflow.ps1 look 退 3 就先按图处理断点（续做 / 改判据 / 缩范围），退 0 才准 
ew 开新图并动手；看完先把断点复述一句。
- 自检从 11 项加到 13 项（新增：已收口 look 退 0 / 卡住时 look 退 3），-SelfTest 13/13。真库 look 读到上一张 20261219-1946-pcflow上线.md，退 0。
## 2026-12-19 20:3x 七帽加第 0 帽：分诊 triage（判走不走七帽）
- 用户原话：「给七帽skill在加一帽，加在最开始的地方，就是判断一个工作是否应该走七帽，还是直接做，如果明确要求七帽则走七帽」
- 帽子表加第 0 顶 triage（分诊），阶段链变 triage→plan→build→wire→review→tend→close；七顶职责不变，`agents\triage.md` 新角色卡。
- tools\hats.ps1：begin 加 -Triage seven|direct 与 -Why（缺一即 exit 2）；seven 写状态停在 triage（version 4，带 triage 块），direct 不写状态只追加 work\workflow\direct.jsonl；Get-Hat / 合法迁移表加 triage→plan；注入块多一行「分诊：…」。
- run.ps1 H2 三处同改（踩的是本表 TOP1 错例「帽映射两份真源」）：$hatMap 加 triage、$hatLegal 加 triage=plan、version≥4 必须 triage.decision=seven 且 history 首条为 triage，否则红（手写状态绕不过分诊）。
- AGENTS.md：命令表七帽行改成「先分诊」，七帽段硬规矩加一条分诊（判不准问一句；direct 不免闸不免验收），目录改八张角色卡。
- 验收：缺 -Triage / 缺 -Why 各 exit 2；seven 起在 triage；direct 不建状态（状态仍是 seven 那条）；stage -To plan / -To build 顺走，hats check 一致。

## 2026-12-20 · AGENTS.md 采纳 v2.2

- 正文 208 行 → 90 行（+ 四块自动注入，合计 143 行 / 9.8 KB，上限 150 行 / 18 KB）。
- 结构：三条铁律 / 六组命令 / 检索入口（六根 + 3-Debug + 三档扩根）/ 闸 / 硬顺序 / 边界 / 状态块说明 / 变更记录。
- 口径变化：正文只留「不写就会做错」；命令全表移 `docs\命令-全表.md`；四块注入原样搬运，只由 hats/gate/build-agents-core/pst 重写。
- `control\agents.spec.json`：current 档换成 v2.2 阈值（150 行 / 18 KB、必含词 默认三根·3-Debug·0-Inbox），旧阈值改名为 legacy 留作回退对照。`run.ps1` 仍调 `-Profile current`。
- 负例台随之改三例：N5 换到「派单」行、N6 追加不存在必含词、N8 换成自造锚点句；冒烟台 S3 改判「think-guard → reply.ps1 → H10」。11 例 + 3 题全过。
- 改前快照 `_snapshots\agents-v22-20261220-140452`。