# logs/ 说明

三本账，都是**只追加**（不改、不删、不重排）。

| 账 | 记什么 | 谁写 |
|---|---|---|
| `routing.jsonl` | **路由判定**（每个运行一条）：`kind=route`，带 `matched_row`（命中第几行，0 = 兜底）、`fallback_used`、`reason` | `dispatch.ps1 new` |
| `dispatch.jsonl` | **派单事件**（每步一条）：`kind=dispatch`，带 `step`、`lane`、`reason` | `dispatch.ps1 submit`（转派） |
| `handoff.jsonl` | 角色交接 | `dispatch.ps1 submit` |
| `tool-log.jsonl` | 工具调用审计 | `control/guard/post-tool-use.ps1`（**DSH 下不自动触发**，见 AGENTS.md） |

## 为什么拆成两本（2026-12-10 23:2x）

原来两类记录混在 `routing.jsonl` 里，转派记录的 `matched_row` 是 `null`——
「路由判了几次」和「派了几次单」分不开，统计真判定条数时每次派单都把账加长，
判别力自检的数字永远在动。

现在：`routing.jsonl` 只记路由判定，`dispatch.jsonl` 只记派单事件。
统计口径见 `work/*/audit-verify.ps1` 第 2 组：**`matched_row >= 1` 即真判定**
（这个口径对新旧记录都成立——老记录没有 `kind` 字段，但转派记录的 `matched_row` 是 `null`）。

## 账里的两类记录

`routing.jsonl` 里既有**真活**，也有**路由探针**——为验证车道判定临时跑的任务。
探针的 `work/` 目录当场删了，但账是只追加的，所以记录留着。

| 类型 | 怎么认 | 用途 |
|---|---|---|
| 真活 | `work/` 下有同名目录 | 完整闭环的证据（planner→builder→reviewer→done） |
| 路由探针 | `work/` 下**没有**同名目录 | 判别力自检的样本：看 `matched_row` 与 `lane` 逐条对不对得上 |

**判别力自检**（`control/routing.md` 第七节）：抽记录核对 `matched_row` 与实际车道对不对得上。
探针记录正是为此产生的——**没有探针就没有样本**。

## 一条纪律

**产物里凡是会随时间变的计数，只写性质或标注增量语义，不写绝对条数。**
2026-12-10 23:2x 连续踩了两次：卡片写「routing 17 条」实测 18、写「26 条」实测 27——
因为每派单一次账就长一条。
