---
type: memory
status: 生效
created: 2026-12-11
updated: 2026-12-11
title: 中文路径曾让护栏整条静默失效；stdin 必须按 UTF-8 字节读
project: dsh-dispatch-team
project_key: dsh-dispatch
topic: 事故
card_id: e33
tags: [memory/事故, memory/2026-12]
aliases: [e33, 02#e33, 中文路径曾让护栏整条静默失效；stdin 必须按 UTF-8 字节读]
keywords: [中文路径, stdin, UTF-8, fail-closed]
origin: memory/archive/2026-12/07-记忆与账号.md#e33
---

## 一句话
中文路径曾让护栏整条静默失效；stdin 必须按 UTF-8 字节读

## 要点

- 2026-12-11 00:1x **修掉一个差点看不见的洞：中文路径下整条护栏静默失效**。病根：stdin 按控制台代码页（本机 GBK）解码，双字节解码会**吃掉一个反斜杠**（`\\memory` → `\memory`）→ JSON 报「Bad JSON escape sequence: \m」→ 旧版对解析失败 `exit 0` **静默放行**——等于对所有中文路径（含库内模板 `<KNOWLEDGE_BASE>\9-Templates\Agent团队脚手架`）护栏全体放假。修法：绕开 `$input`，用 `[Console]::OpenStandardInput()` + UTF-8 StreamReader 读原始字节（读超时 5 秒兜底，别用 `Console.In.ReadToEnd()`，父进程开着 stdin 不写会挂死）；载荷解不出来时写类改判 deny（`[R0-bad-payload]`）。回归卷已进 `verify-guard.mjs`（8 例，含中文路径两条）。三处副本 verify-guard + verify-rules-source 全绿。

## 行为锚点

- [[2026-12-11]] · `e33` · 原锚点 `02#e33`

## 关联

- [[搬家三坑-根定位层级-批量替换-旧路径|e30 · 搬家三坑：根定位层级、批量替换、旧路径]]
- [[前三层护栏装进-DSH-路线-B-插件-待重启生效|e49 · 前三层护栏装进 DSH（路线 B 插件），待重启生效]]
- [[RULES.md-机读区两坑-正文别抄标记与围栏|e34 · RULES.md 机读区两坑：正文别抄标记与围栏]]
- [[C-系列拦「写法级」崩溃-每条对应真实事故|e35 · C 系列拦「写法级」崩溃，每条对应真实事故]]
- [[C-系列自指坑-规则要先剥注释-C7-分不清层级|e36 · C 系列自指坑：规则要先剥注释、C7 分不清层级]]
