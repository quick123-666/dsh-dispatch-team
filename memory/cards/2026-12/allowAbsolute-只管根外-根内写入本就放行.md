---
type: memory
status: 生效
created: 2026-12-10
updated: 2026-12-10
title: allowAbsolute 只管根外；根内写入本就放行
project: dsh-dispatch-team
project_key: dsh-dispatch
topic: 护栏
card_id: e17
tags: [memory/护栏, memory/2026-12]
aliases: [e17, 01#e17, allowAbsolute 只管根外；根内写入本就放行]
keywords: [allowAbsolute, 根内, R9]
origin: memory/archive/2026-12/07-记忆与账号.md#e17
---

## 一句话
allowAbsolute 只管根外；根内写入本就放行

## 要点

- 2026-12-10 修正模板说明里 R9 的说法：`allowAbsolute` 只管根外路径，项目根内写入本就放行（`pre-tool-use.ps1` 恒定加 `$rootFull`）；对照实验：占位原样 vs 清空，根内均 exit 0、根外均 exit 2。修复记录见 `修复记录-20261210.md`。

## 行为锚点

- [[2026-12-10]] · `e17` · 原锚点 `01#e17`

## 关联

- [[护栏规则只住-RULES.md-脚本只执行|e3 · 护栏规则只住 RULES.md，脚本只执行]]
- [[write-scope.json-是配置不是规则|e4 · write-scope.json 是配置不是规则]]
- [[第-4-层护栏落地-四种用例实测|e12 · 第 4 层护栏落地，四种用例实测]]
- [[DSH-里四层护栏未接线就不生效-已标红|e21 · DSH 里四层护栏未接线就不生效，已标红]]
- [[规则本体搬进-RULES.md-机读区-脚本只管执行|e32 · 规则本体搬进 RULES.md 机读区，脚本只管执行]]
- [[前三层护栏装进-DSH-路线-B-插件-待重启生效|e49 · 前三层护栏装进 DSH（路线 B 插件），待重启生效]]
