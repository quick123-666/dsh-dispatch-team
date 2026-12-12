---
type: memory
status: 生效
created: 2026-12-11
updated: 2026-12-11
title: 命令层与内容层按 kind 分流，否则判据假绿
project: dsh-dispatch-team
project_key: dsh-dispatch
topic: 护栏
card_id: e37
tags: [memory/护栏, memory/2026-12]
aliases: [e37, 02#e37, 命令层与内容层按 kind 分流，否则判据假绿]
keywords: [kind, 命令层, 内容层]
origin: memory/archive/2026-12/07-记忆与账号.md#e37
---

## 一句话
命令层与内容层按 kind 分流，否则判据假绿

## 要点

- 2026-12-11 00:3x **命令层与内容层必须按 kind 分流**：第一版没分流，content 类规则被当成命令级规则匹配整包载荷 → 「同样内容写 .md 该放行」那条卷直接判错。修法：命令层开头 `if kind -eq 'content' continue`。教训：加了规则种类，判定层和判据必须同步改，否则会出「规则写了但判据还在按老口径跑」的假绿。

## 行为锚点

- [[2026-12-11]] · `e37` · 原锚点 `02#e37`

## 关联

- [[护栏规则只住-RULES.md-脚本只执行|e3 · 护栏规则只住 RULES.md，脚本只执行]]
- [[write-scope.json-是配置不是规则|e4 · write-scope.json 是配置不是规则]]
- [[第-4-层护栏落地-四种用例实测|e12 · 第 4 层护栏落地，四种用例实测]]
- [[allowAbsolute-只管根外-根内写入本就放行|e17 · allowAbsolute 只管根外；根内写入本就放行]]
- [[DSH-里四层护栏未接线就不生效-已标红|e21 · DSH 里四层护栏未接线就不生效，已标红]]
- [[规则本体搬进-RULES.md-机读区-脚本只管执行|e32 · 规则本体搬进 RULES.md 机读区，脚本只管执行]]
