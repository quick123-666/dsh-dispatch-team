---
type: memory
status: 生效
created: 2026-12-10
updated: 2026-12-10
title: 补 AGENTS.md 作 DSH 注入的读取入口，不建 .agents/
project: dsh-dispatch-team
project_key: dsh-dispatch
topic: 骨架
card_id: e19
tags: [memory/骨架, memory/2026-12]
aliases: [e19, 04#e19, 补 AGENTS.md 作 DSH 注入的读取入口，不建 .agents/]
keywords: [AGENTS.md, DSH, 注入]
origin: memory/archive/2026-12/07-记忆与账号.md#e19
---

## 一句话
补 AGENTS.md 作 DSH 注入的读取入口，不建 .agents/

## 要点

- 2026-12-10 补接线：新增根 `AGENTS.md`（DSH 宿主自动注入），把 `control/routing.md` + `agents/*.md` + `skills/` + `playbooks/` 的**读取时机**写死，让 DSH 里的执行体开工前先读车道表、判出车道后再读角色卡。**没建 `.agents/`**：详情已在 `control/`/`agents/`/`skills/`/`playbooks/`，再建一份就是第二套真相（违反「路由只住一处」）。`.claude/CLAUDE.md` 保留为 Claude Code 侧软约束副本，只加了一行指向 `AGENTS.md`。

## 行为锚点

- [[2026-12-10]] · `e19` · 原锚点 `04#e19`

## 关联

- [[一支-5-人-AI-团队的工作区-单脑轮流扮演|e1 · 一支 5 人 AI 团队的工作区，单脑轮流扮演]]
- [[骨架按视频模板结构建立|e9 · 骨架按视频模板结构建立]]
- [[骨架固化为库内模板-write-scope-用占位根|e16 · 骨架固化为库内模板，write-scope 用占位根]]
