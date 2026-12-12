---
type: memory
status: 生效
created: 2026-12-12
updated: 2026-12-12
title: 账号键落在 about_uid；写入侧隔离，召回侧暂不动
project: dsh-dispatch-team
project_key: dsh-dispatch
topic: 记忆
card_id: e52
tags: [memory/记忆, memory/2026-12]
aliases: [e52, 07#e52, 账号键落在 about_uid；写入侧隔离，召回侧暂不动]
keywords: [多账号, 账号键, about_uid, account, X-Whale-Account, 写入隔离, 召回, 软过滤]
origin: memory/archive/2026-12/07-记忆与账号.md#e52
---

## 一句话
/remember 与 /report 接受 account，落进 mem.about_uid；召回暂不做硬过滤

## 要点

- 2026-12-12 主人定：**A 方案 —— 只隔离写入，召回不动**。
- **现状（改之前）**：`mem` 表早就有 `about_uid` 字段（58 处引用），但 `/remember` 只从 body 取、`/report` 直接用服务端环境变量的 `local_uid` —— 谁的账号都写进同一个 uid，**等于没有账号概念**。`~/.dsh/plugins/` 里 grep `about_uid` → 0 命中，插件侧从没传过。
- **改法**（`mind_server.py`，改前 `.bak-account-20261212-104908`）：`report()` 加 `about_uid` 参数，缺省回落 `self.local_uid`（单账号行为不变）；`/report` 入口取 `body.account` → `X-Whale-Account` 头 → 都没有才用默认；`/remember` 入口按 `body.about_uid` → `body.account` → `X-Whale-Account` 头 三级取。
- **为什么不改召回**：`card2.py` 的 recall 里 `about_uid` 是**软加权不是硬过滤**（注释原话：「卡的 about_uid 覆盖率只有三成」），要硬隔离得动 recall 主路径（455 KB 的文件），收益/风险比不划算。

## 行为锚点

- [[2026-12-12]] · `e52` · 原锚点 `07#e52`

## 关联

- [[记忆是单点真源-四份副本的-memory-用|e51 · 记忆是单点真源，四份副本的 memory/ 用 junction 指向它]]
- [[一人一卡-每人一份-card_dir-+-一个端口|e53 · 一人一卡：每人一份 card_dir + 一个端口，租约天然隔离]]
- [[记忆分三层-核-3.5KB-归档分卷-12KB-检索脚本|e42 · 记忆分三层：核 3.5KB、归档分卷 12KB、检索脚本]]
- [[检索过滤要三层一致-索引行不参与条件收窄-负例测试逼出来的|e43 · 检索过滤要三层一致；索引行不参与条件收窄（负例测试逼出来的）]]
- [[召回回归表-30-条-关键词按「别人会怎么问」写|e48 · 召回回归表 30 条：关键词按「别人会怎么问」写]]
