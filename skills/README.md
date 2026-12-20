# skills —— 可复用能力（跨项目不变）

一个能力一份文件，写清三件事：**什么时候用 / 怎么做 / Skip for**。
能力与业务解耦：换项目只换 `playbooks/`，`skills/` 不动。

| 技能 | 文件 | 管什么 |
|---|---|---|
| research | `research.md` | 检索、核实、比较 |
| writing | `writing.md` | 稿件、文档、说明 |
| design | `design.md` | 图、海报、视觉稿 |

新建技能的两条硬要求（来自 frontend-design-pro 的注册表写法）：
1. `description` 必须同时写「做什么」和「Skip for 不做什么」；
2. 触发关键词写具体，最具体的优先（"表单校验" 归表单，不归"React 组件"）。
