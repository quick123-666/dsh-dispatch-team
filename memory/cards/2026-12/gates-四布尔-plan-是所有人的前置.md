---
type: memory
status: 生效
created: 2026-12-11
updated: 2026-12-11
title: gates 四布尔，plan 是所有人的前置
project: dsh-dispatch-team
project_key: dsh-dispatch
topic: 闸门
card_id: e39
tags: [memory/闸门, memory/2026-12]
aliases: [e39, 03#e39, gates 四布尔，plan 是所有人的前置]
keywords: [gates, 四布尔, plan, 开关, 回执字段]
origin: memory/archive/2026-12/07-记忆与账号.md#e39
---

## 一句话
gates 四布尔，plan 是所有人的前置

## 要点

- 2026-12-11 **方案闸下沉到脚本层**：`gates` 由三布尔扩为四布尔（`plan`/`entry`/`work`/`release`），`plan` 是所有人的前置——任何角色交 `status=ok` 而 `plan=false` 一律 exit 2；`dispatch.ps1` 的校验与提示词模板同批改（只改校验会「假绿」：生成端仍教人交三键）；沙盒 6 例验证（缺 gates / 缺 plan / plan=false / 全真 / builder 缺 plan / reviewer 缺 release）全部按预期 exit 2 或 0。

## 行为锚点

- [[2026-12-11]] · `e39` · 原锚点 `03#e39`

## 关联

- [[先闸后做落地-四道闸-+-角色卡-v3|e26 · 先闸后做落地：四道闸 + 角色卡 v3]]
- [[结论必须带可打开的-evidence-路径|e5 · 结论必须带可打开的 evidence 路径]]
- [[评审-95-打回-有-blocker-直接-fail|e6 · 评审 <95 打回，有 blocker 直接 fail]]
- [[reviewer-第-6-条-引用型断言要给文件+行号|e15 · reviewer 第 6 条：引用型断言要给文件+行号]]
- [[方案闸进-AGENTS.md-R5-C3-收口|e40 · 方案闸进 AGENTS.md；R5/C3 收口、allowUnderDeny]]
