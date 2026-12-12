---
type: memory
status: 生效
created: 2026-12-11
updated: 2026-12-11
title: 方案闸进 AGENTS.md；R5/C3 收口、allowUnderDeny
project: dsh-dispatch-team
project_key: dsh-dispatch
topic: 闸门
card_id: e40
tags: [memory/闸门, memory/2026-12]
aliases: [e40, 03#e40, 方案闸进 AGENTS.md；R5/C3 收口、allowUnderDeny]
keywords: [方案闸, R5, C3, allowUnderDeny]
origin: memory/archive/2026-12/07-记忆与账号.md#e40
---

## 一句话
方案闸进 AGENTS.md；R5/C3 收口、allowUnderDeny

## 要点

- 2026-12-11 **方案闸 + 护栏收口**：AGENTS.md 加第五道闸（方案闸：人明确放行前只出方案、只读不写）；RULES.md 的 R5 扩到 Unregister/Disable/Stop-ScheduledTask、C3 改成「throw 后无 exit 才拦」；control/write-scope.json 补 allowUnderDeny（<APP> / <APP> 两处 User Data），pre-tool-use.ps1 补 stderr 强制 UTF-8。模板侧按方案 1 收口：allowUnderDeny 加泛化 glob **\User Data\**，并把 R9 对豁免项的前缀换算改成「豁免即放行」（glob 当路径算会静默得出错答案，见 docs 坑 13）。四副本判据 FAIL 0、run.ps1 副本 3×10 一致、表体检 blockers=0，push 至 bcab649；随后校准 AGENTS.md 三处漂移（体检计数去绝对数、硬约束补 allowUnderDeny 例外、方案闸进「必须」与入口表），push 至 5583be3。

## 行为锚点

- [[2026-12-11]] · `e40` · 原锚点 `03#e40`

## 关联

- [[结论必须带可打开的-evidence-路径|e5 · 结论必须带可打开的 evidence 路径]]
- [[评审-95-打回-有-blocker-直接-fail|e6 · 评审 <95 打回，有 blocker 直接 fail]]
- [[reviewer-第-6-条-引用型断言要给文件+行号|e15 · reviewer 第 6 条：引用型断言要给文件+行号]]
- [[先闸后做落地-四道闸-+-角色卡-v3|e26 · 先闸后做落地：四道闸 + 角色卡 v3]]
- [[gates-四布尔-plan-是所有人的前置|e39 · gates 四布尔，plan 是所有人的前置]]
