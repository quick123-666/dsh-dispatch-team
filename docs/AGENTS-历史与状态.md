# AGENTS.md 的历史与状态（摘自旧版索引式写法）

> 2026-12-11 AGENTS.md 重写为执行清单，本文件收留被移出的架构说明、目录导览、实测记录与副本口径。
> 这里是**背景资料**，不是规则——规则在 `AGENTS.md`、`RULES.md`、`control/`。

## 项目形态

一支 5 人 AI 团队的完整工作区：`planner / researcher / builder / reviewer / router`。
当前形态是**单脑五帽**——一个执行体（agent）按角色卡轮流扮演五个角色，**不接真多 agent、不支持并发**。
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