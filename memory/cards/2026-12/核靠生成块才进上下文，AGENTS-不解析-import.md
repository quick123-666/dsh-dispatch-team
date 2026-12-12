---
type: memory
status: 生效
created: 2026-12-12
updated: 2026-12-12
title: 核靠生成块才进上下文，AGENTS 不解析 import
project: dsh-dispatch-team
project_key: dsh-dispatch
topic: 记忆
card_id: e64
tags: [memory/记忆, memory/2026-12]
aliases: [e64, 12#e64, 核靠生成块才进上下文，AGENTS 不解析 import]
keywords: [自动注入, 注入, @import, 常驻, 生成块, memory-core, 重读, M3]
origin: 2026-12-12 实测 @import 与每轮重读
---

## 一句话

宿主只认 `AGENTS.md` 一个注入面、每轮重读它、但不解析 `@import`；核要进上下文只能复制进 AGENTS 的生成块。

## 要点

- 实测一：在 AGENTS 写 `@memory/home.md` 与 `@_import-test.txt`，下一轮注入的仍是这两行字面量，文件内容没展开；放进去的随机令牌背不出来 → `@` 只是普通字符。
- 实测二：同时发现 AGENTS 是每轮重读的——上一轮改的两行，下一轮立刻出现在注入文本里，不必新开会话。
- 于是链条定为：`memory\home.md`（真源）→ `tools\build-agents-core.ps1`（生成）→ AGENTS 的 `<!-- BEGIN/END memory-core -->` 块 → 每轮注入。整块替换，块内不许手改。
- 生成块只留 `[eN] 结论`，去掉日期与状态，22 条约 1.1 KB；AGENTS 因此从 4.2 KB 涨到 6.4 KB。
- 顺序：改核 → 生成 → `run.ps1 -UpdateHash` → `sync -Apply`。核不在 mustMatch，但注入块在 AGENTS 里、AGENTS 在 mustMatch，所以改了核照样要重登记。
- `run.ps1` 新增 M3：调 `build-agents-core.ps1 -Check`，核与块不一致就 exit 1，防「自动注入的还是旧结论」。
- 生成器进了维护 skill 的 docs 白名单（project.json 13→14 条），否则副本 run.ps1 因缺件 exit 1（实测过，三个副本全红）。
- 平台自身的长期偏好（16 条）是另一个真注入通道，但只能放指针级内容，不能当核的第二份。

## 判据

- 负例：核里临时多一条、不重生成 → `run.ps1` 报「核 23 条 / AGENTS 里 22 条」+「注入块过期（M3）」，exit 1；补跑生成后 exit 0。
- 正例：`build-agents-core.ps1 -Check` exit 0；`run.ps1` 输出「注入块：注入块与核一致（随每轮上下文注入）」。
- 反证：注入块内容能在不读任何文件的情况下被复述，说明它确实在上下文里。

## 行为锚点

- [[2026-12-12]] · e64 · 原锚点 12#e64

## 关联

- [[已进-AGENTS-的纪律-核只留一个汇总指针]]
- [[记忆是单点真源-四份副本的-memory-用]]
- [[记忆从「卷-+-条目」升级成「一卡一条」的-wiki-形态]]