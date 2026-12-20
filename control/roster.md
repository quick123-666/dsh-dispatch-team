# roster —— 有几个人，各自管什么

| agent | 一句话职责 | 车道 | 记忆命名空间 |
|---|---|---|---|
| triage | 第 0 帽：判这活走七帽还是直接做 | 开工前的去不去，不归它拆活 | memory/triage/ |
| planner | 把模糊需求拆成可验收的步骤 | 拆解、多产物、边界不清 | memory/planner/ |
| researcher | 查证、比较、给结论和证据 | 调研、核实、选型 | memory/researcher/ |
| builder | 产出文件、代码、稿件、表格 | 一切"要交付物"的活 | memory/builder/ |
| reviewer | 按验收标准挑错、判 pass/打回 | 评审、复核、风险 | memory/reviewer/ |
| wire | 查接线（谁调用它）与空转（调了有没有产出） | 新增脚本、接采集点、定时任务 | memory/wire/ |
| router | 只做派单与转派，不干活 | 路由本身 | memory/router/ |
| slow | 蒸馏养护（第七帽）：日结算、周治理、注入自检与留证 | 蒸馏、记忆寿命、注入 | memory/slow/ |

## 规则

- 一个产物只有一个 owner；跨角色只能"申请输入"，不能"移交责任"。
- 每个 agent 只读写自己的命名空间 + `_shared`（即 `memory/home.md` 的核 + `memory/cards/` 的卡）。
- 新增 agent 必须同时：写 `agents/<name>.md`、在 `control/routing.md` 加一行、在 roster 加一行、建命名空间。
  四件缺一件，就等于加了个没人派的幽灵。
