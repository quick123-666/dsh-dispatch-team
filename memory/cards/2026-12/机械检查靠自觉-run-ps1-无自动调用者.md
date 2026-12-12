---
type: memory
status: 生效
created: 2026-12-12
updated: 2026-12-12
title: 机械检查是半自动的，run.ps1 没有自动调用者
project: dsh-dispatch-team
project_key: dsh-dispatch
topic: 纪律
card_id: e72
tags: [memory/纪律, memory/2026-12]
aliases: [e72, 机械检查靠自觉-run-ps1-无自动调用者, run.ps1 没人自动调]
keywords: [体检靠自觉, 罚单要买票, 检查不自动跑, 三问全 yes 才算生效, 判定器会被调用吗, 脚本还得有人跑]
origin: 2026-12-12 主人问「机械检查是怎么生效的」「这和纯文字的有什么不一样」
---

## 一句话

判据脚本存在 ≠ 判据会自动跑：`run.ps1` 全仓没有自动调用者，机械检查是「半自动」——真正自动拦的只有脚本自己查自己的那两族（`hats.ps1 close` 查 H4、`dispatch.ps1 submit` 查 gates 与 memory 锚点）。

## 要点

- e67 那条「有脚本校验的段落才真生效」要补一个前提：**判定器还得被调用**。今晚实测补全成三问 —— ① 有没有判定器 ② 判定器会不会被调用 ③ 调用了会不会真拦（退出码非 0 且调用方尊重它）。三问全 yes 才叫生效。
- AGENTS.md 的注入是**自动**的（宿主 `dsh-agent-instructions` 插件：首请求加载链 + 每次成功的 read/write/edit 后刷新下一轮），但**机械检查不是**：`run.ps1` 在全仓 ps1/mjs/js/json/yml 里搜下来，只有 `sync.ps1`（同步后核对四副本退出码）、`push.ps1`（推前自检）、`gate.ps1`/`hats.ps1`（在自己的报错信息里引用它）四处提到，**没有一处会自动执行它**。
- `control\guard\session-start.ps1`（会话启动钩子）**只打印上下文**（roster / routing / home.md / 上次收尾），**不调 run.ps1** —— 所以「每轮体检」并不存在。
- `logs\sessions.jsonl` 的留痕印证：trigger=`run.ps1` 共 57 次，其中 **15 次 `conv_id` 为空**（命令行手敲），其余有 conv_id（Agent 主动调）。**两种都靠「记得跑」。**
- 自动 vs 半自动的分界：脚本**自己查自己**的闸天然自动（`hats.ps1 close` 查 H4「没 reviewer pass 就收口」、`dispatch.ps1 submit` 查「release/done 只认真锚点」「记忆锚点不存在 → 打回」）；需要**外部有人先跑一遍**的（`run.ps1` 的 M1–M5 / S15 / S16 / G1 / H1–H5）全是半自动。
- 今晚被拦两次（G1「改了却没有快照」、M5「未开闸却改了保护文件」）—— **两次都是我自己先跑了 run.ps1**，不是我被动撞上的。**没跑就没人拦。**
- 另一处同病：四层护栏的判定器（`pre-tool-use.ps1` 读 RULES.md 机读区）实测 `rm -rf /` → exit 2 `[R1-destructive]`，**判定器是好的**，但插件没在 profile 的 `cordis.patch.yml` 里登记（第 4 层审计 `logs\tool-log.jsonl` 在真源里不存在）→ 同样落进「有牙但没人叫」（见 e21）。

## 判据

- 复现「半自动」：`Get-ChildItem -Recurse -Include *.ps1,*.mjs,*.js | Select-String 'run\.ps1'` → 命中全是「引用」不是「执行」；`Select-String session-start.ps1 -Pattern 'run\.ps1'` → 0 命中。
- 反过来验：若哪天 `session-start.ps1` 或某个 hook 里开始执行 `run.ps1`，这条判据就该改写（说明体检自动了）。

## 行为锚点

- [[2026-12-12]] · e72 · 主人原话「你看看机械检查是怎么生效的」→ 追问「这和纯文字的有什么不一样」→「所以有现在是真的在拦截是吗」

## 关联

- [[AGENTS-里只有被脚本校验的段落才真生效]]
- [[DSH-里四层护栏未接线就不生效-已标红]]
- [[先闸后做靠闸记录与三条机械检查]]
