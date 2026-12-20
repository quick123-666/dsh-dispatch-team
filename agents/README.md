# agents —— 五张角色卡

一句话：**五张卡、五个字段、一套回执**。加角色就按同样的五行加一行，不新造机制。

## 总表

| key | 名称 | 禁令（一句话） | 交付物 | 实时状态行 |
|---|---|---|---|---|
| `planner` | 拆解者 | 不写产物；不替人定阈值与去向 | 3–7 步清单，每步带 owner / 路径 / 判据 | `问题 {id} · 步 {n}/7 · 待定 {k} 项` |
| `researcher` | 调研者 | 不把检索摘要当结论；不给路径不写"已验证" | 3–5 条结论，每条带可打开的位置 | `问题 {id} · 结论 {n} 条 · 单源 {k} 条` |
| `builder` | 执行者 | 不无备份覆盖；不自判 done | 能打开能跑的产物 + 自检输出 | `产物 {n} 个 · 自检 {passed}/{total} · 待 round {r}` |
| `reviewer` | 质检者 | 不改产物；不采信自报；不把 major 降级 | pass/fail + 分数 + 带 `文件:行` 的问题清单 | `已审 {n} 项 · 打回 {m} · round {r}/3` |
| `router` | 派单员 | 无执行权；重派不超 3 次 | 一条路由日志 + 一次转派 | `步 {step} · 车道 {lane} · 兜底 {是/否}` |

## 统一回执

五张卡交回的都是同一张 JSON，只是 `issues` 只有 reviewer 有：

```json
{"status":"ok|need_input|blocked|fail","output":"","evidence_paths":[],"need_from":"","next":"","done":false}
```

`done` 只有 router 能在 reviewer pass 之后置真；`status=blocked` 必须写清 `need_from` 是谁。

## 闸的归属（先闸后做）

四道闸在 `AGENTS.md` 定义，按卡分工，每张卡只碰自己那几道：

| 角色 | 开 / 判的闸 | 不做什么 |
|---|---|---|
| `planner` | 开**接手闸**（五问齐）；出**动工闸**的变更面（只出清单） | 不执行写入，不代替 builder 落快照 |
| `researcher` | 判**证据闸**（每条结论有可打开定位；单源标注） | 不把摘要当结论，不边查边改题 |
| `builder` | 执行**动工闸**（变更面 + 快照 + 回滚）；跑**自检闸** | 不开放行闸、不置 `done` |
| `reviewer` | 判**放行闸**（产物 / 退出码 0 / 证据可打开 / `round<3`）与**失败闸** | 不改产物，不为走完流程降级 |
| `router` | **派单前查闸** + **闸门记账**（路由日志 `gates` 三布尔） | 无执行权，不重派第三次 |

闸状态写在回执 `output` 首行（`闸 接手✔ 动工✔ 放行✔`）；没写 = 没开。
`dispatch.ps1` 已校验 `gates`：缺键、类型不对、或该开的闸没开（`status=ok` 时）一律退出码 2 打回；`done=true` 但 `release` 没开也拒收。
闸门之外的部分（变更面、快照、回滚）仍靠角色卡自律，脚本不代劳。
## 六类边界校验

借自库内「轻harness 多bot实验项目 · 角色卡与边界校验」，逐条能机器验：

| 校验 | 本项目怎么验 |
|---|---|
| 只读 | 只给 reviewer 的复核不写盘；写完用哈希比对产物未被二次改动 |
| 越界 | 写入必须落在 `control/write-scope.json` 的 allow 内，deny 命中即拒；危险动作按 `RULES.md` 的规则拒 |
| 质量闸 | 回执结构由 `dispatch.ps1` 校验（六字段齐、`status` 合法、`done` 布尔） |
| 预算 | 一个 run 的 `round` 上限 3，超了升级给人，不无限回环 |
| 交接 | 只允许 `planner→researcher→builder→reviewer→router` 顺序；不许自交、不许成环 |
| 身份 | 卡面以文件为准；改任何一张卡必须 bump `frontmatter.version` 并在修复记录里记一行 |

## 已知边界（别指望它替你兜底）

- `agents/*.md` 是**提示词**，靠模型遵守。`settings.json` 的 permissions 与 `hooks/*.ps1` 只在 Claude Code 那类运行时装得上；在豆包运行时**不会触发**，写作用域检查等于没跑。
- 真正兜底的只有三样：`dispatch.ps1` 的流程校验、`run.ps1` 的体检、reviewer 自己跑的命令。
- 所以 builder 的自检和 reviewer 的数字复核必须是**可执行命令**，不能是"我看过了"。
