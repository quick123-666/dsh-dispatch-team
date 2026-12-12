---
type: memory
status: 生效
created: 2026-12-12
updated: 2026-12-12
title: 一人一卡：每人一份 card_dir + 一个端口，租约天然隔离
project: dsh-dispatch-team
project_key: dsh-dispatch
topic: 环境
card_id: e53
tags: [memory/环境, memory/2026-12]
aliases: [e53, 07#e53, 一人一卡：每人一份 card_dir + 一个端口，租约天然隔离]
keywords: [一人一卡, 撞车, database is locked, WAL, 单写者, card_dir, 租约, WRITER-LEASE, 端口]
origin: memory/archive/2026-12/07-记忆与账号.md#e53
---

## 一句话
撞车根因是 SQLite WAL 单写者；一人一卡把「同库并发写」变成「两库各写各的」

## 要点

- 2026-12-12 实测撞车：10:34 一次 `/report` 报 `HTTP 500 database is locked`（request_id `d014bb49`，942 ms），锁一放就通。**不是丢记忆，是瞬时写锁**。卡服务 + 两个 hindsight 进程 + 豆包会话同时在写。
- **机制**：`card_dir = dirname(db_path)`，租约文件 `WRITER-LEASE.json` 就在 card_dir 里 —— 所以「换一份 card_dir」就等于「换一张卡」，租约天然分开，不用改代码。`mind_server.py --db <路径> --port <端口>` 两个参数就够。
- **接法三个要点**（都是实测踩出来的）：
  1. **租约文件不能拷**。`copy_card_db` 只清**库内**的 `writer_lease` 表，不清**文件** `WRITER-LEASE.json`；拷过去副本启动就 `readonly=True reason=lease_held`，两张卡都写不了。
  2. **token 要自己的**。副本卡得有自己的 `qq_state/api_token.txt`，用生产卡的 token 会 401。
  3. **库用 sqlite 在线备份拷**（`tests/_cardcopy.py` 的 `copy_card_db`），`shutil.copy2` 会撞 WAL 锁、拷到半截状态。
- **判据**：`tools/test-one-card-per-account.ps1` 11/11 PASS —— 两服务都活着、都 writer、租约 holder_id 不同（`…:13160:WG-8B5EFD02` vs `…:20320:WG-8B5EFD02`）、A 卡召回不到 B 写的、**两卡并发各写 5 次零 locked**。全部用临时副本，不碰生产库。

## 行为锚点

- [[2026-12-12]] · `e53` · 原锚点 `07#e53`

## 关联

- [[记忆是单点真源-四份副本的-memory-用|e51 · 记忆是单点真源，四份副本的 memory/ 用 junction 指向它]]
- [[账号键落在-about_uid-写入侧隔离-召回侧暂不动|e52 · 账号键落在 about_uid；写入侧隔离，召回侧暂不动]]
- [[钩子用-pwsh-写-本机跑不了-.sh|e11 · 钩子用 pwsh 写，本机跑不了 .sh]]
- [[豆包桌面的-agent-runtime-不是-DSH|e50 · 豆包桌面的 agent runtime 不是 DSH，护栏插件只对 DSH 生效]]
