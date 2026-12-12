---
type: memory
status: 生效
created: 2026-12-11
updated: 2026-12-11
title: 规则本体搬进 RULES.md 机读区，脚本只管执行
project: dsh-dispatch-team
project_key: dsh-dispatch
topic: 护栏
card_id: e32
tags: [memory/护栏, memory/2026-12]
aliases: [e32, 01#e32, 规则本体搬进 RULES.md 机读区，脚本只管执行]
keywords: [RULES.md, 机读区, 执行器]
origin: memory/archive/2026-12/07-记忆与账号.md#e32
---

## 一句话
规则本体搬进 RULES.md 机读区，脚本只管执行

## 要点

- 2026-12-11 00:0x **规则本体搬进 `RULES.md`（唯一真相源）**：护栏的 R1–R6 正则、规则号、拒绝原因全住在根目录 `RULES.md` 的机读区（两行 `rules:begin`/`rules:end` 注释之间 + json 围栏）；`control/guard/pre-tool-use.ps1` 改成只做执行器，不再硬编码 `$rules`。路径白名单算配置不算规则，仍住 `control/write-scope.json`。新增 `dsh-plugin/verify-rules-source.mjs` 做**判别力自检**：改坏 RULES.md 里的正则 → 护栏必须不再拦；还原 → 必须重新拦；机读区 JSON 坏了 → 写类必须 fail-closed 拒、只读仍放行。**规则读不出来时写类一律拒**（fail-closed），只读放行（别把会话卡死）。

## 行为锚点

- [[2026-12-11]] · `e32` · 原锚点 `01#e32`

## 关联

- [[护栏规则只住-RULES.md-脚本只执行|e3 · 护栏规则只住 RULES.md，脚本只执行]]
- [[write-scope.json-是配置不是规则|e4 · write-scope.json 是配置不是规则]]
- [[第-4-层护栏落地-四种用例实测|e12 · 第 4 层护栏落地，四种用例实测]]
- [[allowAbsolute-只管根外-根内写入本就放行|e17 · allowAbsolute 只管根外；根内写入本就放行]]
- [[DSH-里四层护栏未接线就不生效-已标红|e21 · DSH 里四层护栏未接线就不生效，已标红]]
- [[前三层护栏装进-DSH-路线-B-插件-待重启生效|e49 · 前三层护栏装进 DSH（路线 B 插件），待重启生效]]
