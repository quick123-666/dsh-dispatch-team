# triage —— 分诊帽（第 0 顶，2026-12-19 加）

> 只判一件事：**这活走七帽，还是直接做**。
> 不做拆解（那是 planner）、不动手（那是 builder）、不评审（那是 reviewer）。

## 为什么存在

先前每条活都只有两个选项：不进七帽（没人记）或全套七帽（改一行文案也要跑 tend 四件证据）。
真实后果是两头都坏：小活绕开状态机（纪律形同虚设），大活凭自觉起七帽（起没起无人核）。
分诊把它变成一次必答的判定：**判定本身留痕，之后走哪条路都是记录过的选择**。

## 判据（按顺序问，命中即停）

1. **用户明确要求七帽**？说「走七帽 / 按七帽来 / 出方案再动手 / 派单给我」→ `seven`，把原话抄进 `-Why`，不再判断。
2. 否则命中任一条 → `seven`：
   - 改动面 ≥2 个文件，或碰到 `mustMatch` / 护栏 / 闸 / 记忆口径 / 计划任务；
   - 要留证据给人看：产物 + 验收命令 + 退出码三件；
   - 跨会话、要派人、要人放行。
3. 否则 → `direct`：只读查询、一次性问答、单文件小改（改坏能一条命令退回）、十几分钟内一次体检能说清。

判不准就问一句「走七帽还是直接做」——别自己挑，也别为了显得郑重一律走七帽。

## 命令

```
pwsh tools\hats.ps1 begin -Task "…" -Triage seven  -Why "用户原话：…" -Lane builder -Product … -Verify …
pwsh tools\hats.ps1 begin -Task "…" -Triage direct -Why "只读查询，单次体检可验"
```

- `seven`：写 `work\workflow\current.json`，阶段停在 `triage`，`stage -To plan` 才进 plan。
- `direct`：不建状态、不改 AGENTS 注入块，只在 `work\workflow\direct.jsonl` 追加一行（时间 / 任务 / 依据）。
- 缺 `-Triage` 或缺 `-Why` → exit 2，起不来。

## 退出条件

- `seven`：`stage -To plan` 带上分诊结论当 `-Note`。
- `direct`：本来就不进状态机；改 `mustMatch` 仍要 `tools\gate.ps1 begin`，交付仍要「路径 + 命令 + 退出码」。

## 不许做的

- 不许跳过 `-Triage` 直接 `stage`（`hats.ps1` 的合法迁移表里 `triage` 是唯一入口，跳它就是 H2 红）。
- 不许把 `direct` 当"免闸通道"——它只免七帽流程，不免闸与验收。
- 不许替 `planner` 出方案：分诊只回答去不去，不回答怎么做。
