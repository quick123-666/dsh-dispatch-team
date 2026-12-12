---
type: memory
status: 仅历史
created: 2026-12-10
updated: 2026-12-10
title: 三件全做：回填 kind、路由账拆本、dsh-plugin 源码
project: dsh-dispatch-team
project_key: dsh-dispatch
topic: 账本
card_id: e27
tags: [memory/账本, memory/2026-12]
aliases: [e27, 04#e27, 三件全做：回填 kind、路由账拆本、dsh-plugin 源码]
keywords: [routing.jsonl, dispatch.jsonl, 拆本]
origin: memory/archive/2026-12/07-记忆与账号.md#e27
---

## 一句话
三件全做：回填 kind、路由账拆本、dsh-plugin 源码

## 要点

- 2026-12-10 23:3x **三件全做完（主人说「都做」）**：① 回填老记录 kind（routing.jsonl 27 条 → route 22 / dispatch 5；规则：matched_row 为 null ⇒ dispatch，其余 ⇒ route；备份 logs/routing.jsonl.bak-backfill-*）② 路由账拆本（dispatch.ps1 改写：routing.jsonl 只记 kind=route，dispatch.jsonl 记 kind=dispatch；另加 logs/README.md 说明三本账口径与「真活 vs 探针」怎么认）③ DSH 护栏插件源码写在项目里 `dsh-plugin/`（**未装**；判定逻辑不搬家，仍只有 .claude/hooks/pre-tool-use.ps1 一份；用 tools/pre-execute 门禁；`node dsh-plugin\verify-guard.mjs` 六例全过 exit 0）。

## 行为锚点

- [[2026-12-10]] · `e27` · 原锚点 `04#e27`

## 关联

- （暂无）
