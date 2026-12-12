---
type: memory
status: 生效
created: 2026-12-10
updated: 2026-12-10
title: DSH 里四层护栏未接线就不生效，已标红
project: dsh-dispatch-team
project_key: dsh-dispatch
topic: 护栏
card_id: e21
tags: [memory/护栏, memory/2026-12]
aliases: [e21, 01#e21, DSH 里四层护栏未接线就不生效，已标红]
keywords: [DSH, 未接线, 不生效, 钩子, 接线, 拦住, 拦截]
origin: memory/archive/2026-12/07-记忆与账号.md#e21
---

## 一句话
DSH 里四层护栏未接线就不生效，已标红

## 要点

- 2026-12-10 22:5x **DSH 里四层护栏不生效，已标红**：实测 `tool-log.jsonl` 在 DSH 里几十次工具调用期间 delta=0，钩子一次没触发；手工喂 payload 时钩子本身是好的（exit 2 `[R9-outside]`）——「有牙但没人叫」。`AGENTS.md` 硬约束段改成红字警告 + 新增 `docs/DSH护栏接法.md`（两条接法：官方桥接器 `@deepseek-ai/dsh-hooks-claude-code` / 自己写插件；扩展点映射、两个坑、验证三步）。**本仓库不装任何 DSH 插件，装不装由主人定。**

## 行为锚点

- [[2026-12-10]] · `e21` · 原锚点 `01#e21`

## 关联

- [[前三层护栏装进-DSH-路线-B-插件-待重启生效|e49 · 前三层护栏装进 DSH（路线 B 插件），待重启生效]]
- [[豆包桌面的-agent-runtime-不是-DSH|e50 · 豆包桌面的 agent runtime 不是 DSH，护栏插件只对 DSH 生效]]
- [[护栏规则只住-RULES.md-脚本只执行|e3 · 护栏规则只住 RULES.md，脚本只执行]]
- [[write-scope.json-是配置不是规则|e4 · write-scope.json 是配置不是规则]]
- [[第-4-层护栏落地-四种用例实测|e12 · 第 4 层护栏落地，四种用例实测]]
- [[allowAbsolute-只管根外-根内写入本就放行|e17 · allowAbsolute 只管根外；根内写入本就放行]]
