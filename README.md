# dsh-dispatch-team

**简体中文** | [English](README.en.md)

**一个文件夹装一支 AI 团队：单执行体、五张角色卡、四道闸。**

面向单模型执行体的纪律型工作流骨架。它不启动多个 agent 进程，而是让同一执行体按 `planner → researcher → builder → reviewer → router` 的角色卡轮流工作，由派单器校验回执契约与闸门状态，把模糊需求压成可验收、可审计、可回滚的交付链路。

- 运行时：PowerShell 7+（不依赖 Node、Python 或任何 agent 宿主）
- 状态：可运行的最小骨架，本机实测通过（详见「已知边界」）
- 许可：尚未声明（见「许可」）

---

## 目录

- [为什么用它](#为什么用它)
- [核心特性](#核心特性)
- [工作流程](#工作流程)
- [目录结构](#目录结构)
- [快速开始](#快速开始)
- [命令参考](#命令参考)
- [回执契约](#回执契约)
- [配置](#配置)
- [护栏与规则体系](#护栏与规则体系)
- [已知边界](#已知边界)
- [路线图](#路线图)
- [贡献](#贡献)
- [许可](#许可)
- [参考](#参考)

---

## 为什么用它

把多 agent 协作直接塞给一个模型，常见结果是：角色互相客套、需求被反复复述、交付没有证据、出错后无限重试。本项目反过来做——**先把闸关上，再谈分工**：

- 交付必须有可打开的证据路径，拿不出来就不许说「已完成」；
- 每次交接只传「结论 + 证据路径」，不传完整历史，避免上下文越长越糊；
- 同一失败出现两次即转 `blocked`，禁止第三次空转；
- 回执缺字段、闸没开、`done=true` 但放行闸未开，派单器一律以退出码 `2` 打回。

## 核心特性

| 特性 | 说明 |
|---|---|
| 单脑五帽 | 一个执行体按角色卡轮流工作，无并发、无跨进程通信 |
| 派单器 | `dispatch.ps1` 现读路由表判车道，生成下一步提示词包，校验回执后推进 |
| 统一回执契约 | 六字段 + `gates` 四布尔，形状固定，机器可校验 |
| 先闸后做 | 方案 / 接手 / 动工 / 放行 / 失败五道闸，闸门结论写进回执首行 |
| 规则单一真相源 | 危险动作与崩溃类写法的规则只写在 `RULES.md`，脚本只做执行器 |
| 四层写入护栏 | 危险动作、保护路径、项目边界、全量审计 |
| 跨副本校验 | `control/copies.json` 列出必须一致的文件，`run.ps1` 比对哈希 |
| 全程留痕 | 路由、派单、交接、工具调用、会话收尾分别落 `logs/` 下的追加日志 |

## 工作流程

```mermaid
flowchart LR
    A["需求"] --> B{"路由"}
    B -->|命中/兜底| C["planner"]
    C --> F["builder"]
    C -.->|需查证| E["researcher"]
    E -.-> F
    F --> G["reviewer"]
    G -->|pass| H["收口"]
    G -->|打回| F
```

图上只留主链与两条旁支：打回回 `builder`，旁支 `researcher` 按需插入；`reviewer` 满 3 轮仍未过则升级给人，同一失败第 3 次转 `blocked`——这两条终止判据写在正文，不挤进图里。路由读 `control/routing.md`，收口落 `work/<run>/result.md`。

每一步的实际执行者是同一个模型，角色卡只规定「这一步该看什么、该交什么、不许做什么」。派单器负责机械校验，不负责判断内容好坏。

## 目录结构

```
dsh-dispatch-team/
├── AGENTS.md              执行清单：边界 / 先闸后做 / 必须 / 禁止
├── RULES.md               护栏规则唯一真相源（R 系列拦命令，C 系列拦会崩的写法）
├── README.md              本文件
├── run.ps1                一键入口：体检 + 副本一致性 + 今日目标
├── dispatch.ps1           派单器：new / show / submit / status
├── control/               控制面
│   ├── routing.md         工作 → 车道唯一路由表（含兜底与终止判据）
│   ├── roster.md          角色与记忆命名空间
│   ├── how-we-work.md     编队级规则
│   ├── memory-model.md    记忆布局与预算
│   ├── write-scope.json   写入白名单（第 3、4 层护栏配置）
│   ├── copies.json        三处副本清单与 mustMatch 口径
│   └── guard/             四个钩子脚本（中立位置，不绑宿主）
├── agents/                五张角色卡
├── skills/                可复用能力：research / writing / design
├── playbooks/             固定流程剧本：content / product / growth
├── dsh-plugin/            DSH 侧接线插件与判据脚本
├── docs/                  接线说明、历史与状态、骨架踩坑记录
├── memory/MEMORY.md       跨会话共享记忆
├── logs/                  路由、派单、交接、工具、会话日志（只追加）
└── work/                  派单运行现场（一次运行一个目录，不进仓）
```

## 快速开始

**前置条件**

- PowerShell 7.0 或更高（`pwsh`）
- Git（仅克隆与版本管理需要）

**安装与首次运行**

```powershell
git clone https://github.com/quick123-666/dsh-dispatch-team.git
cd dsh-dispatch-team
pwsh -NoProfile -File .\run.ps1
```

`run.ps1` 退出码为 `0` 表示体检通过；非 `0` 会列出缺失文件，按提示补齐即可。项目文件数会随演进变化，**以脚本输出为准**，不要照抄文档里的计数。

**跑通一次派单闭环**

```powershell
.\dispatch.ps1 new "把一篇长文压成一张卡片"     # 判车道，生成第 1 步提示词包
.\dispatch.ps1 show                          # 现在该哪个角色干、要写哪个回执文件
# 按提示词包产出回执 JSON 后：
.\dispatch.ps1 submit latest 01-planner.result.json
.\dispatch.ps1 status
```

## 命令参考

| 命令 | 作用 | 主要退出码 |
|---|---|---|
| `run.ps1` | 体检、副本哈希比对、打印今日目标 | `0` 通过 / `1` 缺件或副本不一致 |
| `dispatch.ps1 new "<任务>"` | 建一次运行，判车道，出第一步提示词 | `0` / `4` 路由表缺失 |
| `dispatch.ps1 show [id\|latest]` | 查看当前持有人、提包与回执路径 | `0` / `2` 找不到运行 |
| `dispatch.ps1 submit <id> <回执>` | 校验回执契约与闸门，推进下一步 | `0` / `2` 不合格 / `3` 需人接手 |
| `dispatch.ps1 status` | 列出全部运行与轮次 | `0` |

**退出码语义**

| 码 | 含义 |
|---|---|
| `0` | 成功（含推进到下一步） |
| `1` | 用法错误（参数缺失、未知命令） |
| `2` | 输入不合格（回执缺字段、`status` 非法、`gates` 缺失或闸未开、`plan=false` 却交 `ok`、`done` 但放行闸未开） |
| `3` | 任务未走完（`waiting_human` / `escalated`），需人接手 |
| `4` | 环境缺件（`control/routing.md` 缺失或解析不出车道） |

判成败看退出码，不要看 stdout 里有没有对勾。

## 回执契约

所有角色回同一形状，六个字段齐全，另带三个闸门布尔：

```json
{
  "status": "ok",
  "output": "闸 接手✔ 动工✔ 放行✔",
  "evidence_paths": ["work/<run>/result.md"],
  "need_from": "",
  "next": "",
  "done": false,
  "gates": { "plan": true, "entry": true, "work": true, "release": true }
}
```

| 字段 | 取值 | 说明 |
|---|---|---|
| `status` | `ok` / `need_input` / `blocked` / `fail` | `ok` 时须满足该角色的闸门下限 |
| `output` | 字符串 | 首行写闸门结论，未写视为未开 |
| `evidence_paths` | 路径数组 | 必须可打开 |
| `need_from` | 字符串 | `need_input` 时写明缺什么 |
| `verdict` / `score` | `pass`/`fail`、0–100 | 仅 `reviewer`，缺任一项按不合格处理 |
| `done` | 布尔 | 仅 `router` 可在 `reviewer` pass 之后置真 |
| `gates` | 四布尔 | `plan` 方案闸 / `entry` 接手闸 / `work` 动工闸 / `release` 放行闸 |

闸门下限：所有角色都要 `plan`（方案没放行不许交 `ok`）；`planner`、`researcher`、`router` 另需 `entry`；`builder` 需 `entry + work`；`reviewer` 判 `pass` 需四条全 `true`。

## 配置

| 文件 | 管什么 | 改它的后果 |
|---|---|---|
| `control/routing.md` | 工作 → 车道的唯一映射 | 派单器现读此表，改完无需改脚本 |
| `control/write-scope.json` | 保护路径与根外白名单 | 越界写入的判定依据 |
| `RULES.md` | 危险命令与崩溃类写法的规则本体 | 改完须跑 `node dsh-plugin\verify-guard.mjs` |
| `control/copies.json` | 必须保持一致的文件清单 | `run.ps1` 据此做跨副本哈希比对 |

同一条车道规则不允许在任何角色卡里再写一份——第二份真相必然漂移。

## 护栏与规则体系

| 层 | 管什么 | 落地位置 |
|---|---|---|
| 1 危险动作 | `rm -rf`、强推、管道执行、`DROP`、改系统、读密钥 | `RULES.md` R1–R6 |
| 2 保护路径 | `~/.ssh`、`~/.dsh`、`.git`、系统目录、`AppData` | `write-scope.json` + R8 |
| 3 项目边界 | 项目根之外的写入 | `write-scope.json` + R9 |
| 4 审计 | 每次工具调用落 `logs/tool-log.jsonl` | `control/guard/post-tool-use.ps1` |

另有一组 **C 系列**规则，拦的不是「命令危险」，而是「这么写会崩」——无超时读 stdin 会挂死、`ValidateSet` 会在参数绑定阶段抛错并吞掉自定退出码、按 GBK 解码会让中文路径 JSON 转义坏掉等。每条都对应一次真实事故并附实测读数。

## 已知边界

- **护栏需要宿主接线才生效。** 判定逻辑在 `control/guard/`，但仓库不自带运行时；未接线时越界写、删文件、读密钥都没有拦截。接法见 `docs/DSH护栏接法.md`。
- **角色卡是提示词，不是机制。** 真正会被强制执行的只有两处：`dispatch.ps1` 的契约与闸门校验、`run.ps1` 的体检。其余靠模型遵守。
- **只验证过 Windows + PowerShell 7。** 脚本以 `pwsh` 调用、不依赖 bash，但 Linux / macOS 未做回归。
- **`work/` 与 `logs/*.jsonl` 不进仓。** 运行现场属本地资产，需要复现时重跑而非提交。

## 路线图

- [ ] 宿主接线一键化（官方桥接器与本仓 `dsh-plugin/` 各出一份最小安装脚本）
- [ ] 派单器回归用例集（契约、闸门、退出码各若干例，作为发版闸）
- [ ] Linux / macOS 路径与编码回归
- [ ] 许可证与贡献指南定稿

## 贡献

1. 先跑 `pwsh -NoProfile -File .\run.ps1`，退出码非 `0` 不要提 PR。
2. 改了 `RULES.md` 必须让 `node dsh-plugin\verify-guard.mjs` 全绿。
3. 改了 `control/` 或 `agents/` 下的 mustMatch 文件，需三处副本同步后比对哈希一致。
4. 提交信息写明「改了什么 + 怎么验的 + 退出码」。

## 许可

仓库目前**未附加许可证文件**。在补充 `LICENSE` 之前，默认保留所有权利，请勿直接商用或再分发；如需开源，建议 MIT 或 Apache-2.0，由维护者决定后添加。

## 参考

- 目录形态取自《怎么搭建你的第一个 AI Agent 团队》一类实践模板
- 闸门设计借 `fence-first` 的「证据四件套 + 分级放行」之形，未搬其全套判据
- README 结构与章节顺序参考 The Good Docs Project 的 README 模板及通用开源项目指南
- 项目自身的实测踩坑（退出码为空、参数绑定吞错、钩子挂死、护栏静默放行、引用断言判轻、副本漂移）见 [`docs/踩坑-骨架与护栏.md`](docs/踩坑-骨架与护栏.md)
