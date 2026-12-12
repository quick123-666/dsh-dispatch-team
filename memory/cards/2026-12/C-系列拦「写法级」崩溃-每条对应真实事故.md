---
type: memory
status: 生效
created: 2026-12-11
updated: 2026-12-11
title: C 系列拦「写法级」崩溃，每条对应真实事故
project: dsh-dispatch-team
project_key: dsh-dispatch
topic: 事故
card_id: e35
tags: [memory/事故, memory/2026-12]
aliases: [e35, 02#e35, C 系列拦「写法级」崩溃，每条对应真实事故]
keywords: [C系列, 写法级, 写法, 崩溃, 事故]
origin: memory/archive/2026-12/07-记忆与账号.md#e35
---

## 一句话
C 系列拦「写法级」崩溃，每条对应真实事故

## 要点

- 2026-12-11 00:3x **C 系列：把「会导致重新崩溃的大错误」写进 RULES.md**。R 系列拦命令，C 系列拦**写法**——每条对应一次真实事故，都有实测读数：C1 无超时读 stdin（挂死会话超 2 分钟 ×2、stop.ps1 100% 挂住）／C2 参数绑定阶段抛错（ValidateSet/Mandatory，退出码 1/2 浮动 + 转交互提问挂死计划任务）／C3 只 throw 不显式 exit（$LASTEXITCODE 空）／C4 按控制台代码页解码（中文路径坏转义）／C5 catch 后无条件 exit 0（静默放行，护栏全体放假）／C6 规则硬编码进脚本（第二份真相）／C7 根定位少一级（.ssh 被判 R9 而非 R8）／C8 护栏崩了就 next() 放行。规则本体在 RULES.md 的机读区，护栏第 2 层执行（`kind: content` + `fileMatch`），只在改代码时拦。

## 行为锚点

- [[2026-12-11]] · `e35` · 原锚点 `02#e35`

## 关联

- [[搬家三坑-根定位层级-批量替换-旧路径|e30 · 搬家三坑：根定位层级、批量替换、旧路径]]
- [[中文路径曾让护栏整条静默失效-stdin-必须按-UTF|e33 · 中文路径曾让护栏整条静默失效；stdin 必须按 UTF-8 字节读]]
- [[RULES.md-机读区两坑-正文别抄标记与围栏|e34 · RULES.md 机读区两坑：正文别抄标记与围栏]]
- [[C-系列自指坑-规则要先剥注释-C7-分不清层级|e36 · C 系列自指坑：规则要先剥注释、C7 分不清层级]]
