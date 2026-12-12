---
type: memory
status: 生效
created: 2026-12-12
updated: 2026-12-12
title: 记忆是单点真源，四份副本的 memory/ 用 junction 指向它
project: dsh-dispatch-team
project_key: dsh-dispatch
topic: 记忆
card_id: e51
tags: [memory/记忆, memory/2026-12]
aliases: [e51, 07#e51, 记忆是单点真源，四份副本的 memory/ 用 junction 指向它]
keywords: [记忆, 单点真源, junction, 联接, 副本, 四份, memoryRoot, 各写各的, 合并]
origin: memory/archive/2026-12/07-记忆与账号.md#e51
---

## 一句话
记忆真源在 repo 副本那份 memory/，其余三份的 memory/ 是 junction 指向它

## 要点

- 2026-12-12 主人定：**四份副本里的记忆合并成一份**。动手前先量：四份副本的 memory/ 下 13 个文件**逐个哈希全同**（`MEMORY.md` 21 条核，SHA256 `3357E63E1198`），所以「合并」不是合并内容，是**选定唯一真源 + 其余三份改成指向它**。
- **做法**：真源 = `<KNOWLEDGE_BASE>\3-Projects\dsh-dispatch-team\repo\memory`；其余三份的 `memory\` 目录删掉，用 `New-Item -ItemType Junction` 重建指向真源。**不用改一行代码** —— 现有脚本全都按 `$root\memory\...` 定位，junction 让那条路径照样通，但物理上只有一份文件。
- **实证**：往真源核里加一行探针 → 三份副本立刻都能读到 → 回滚后三份都没有。同一物理文件，不是拷贝。
- **配套**：`memory\MEMORY.md` 从 `mustMatch` 移出（进 `mayDiffer`），否则 S15 会强制四处哈希一致 —— 那等于逼着记忆回到「四份各一份」。`control/copies.json` 加 `memoryRoot` 字段指明真源（这文件是 neverTouch，要四处手改）。哈希清单 `-UpdateHash` 重登记为 11 件。
- **坑**：第一版把 `memory/` 整个搬到 `memory\archive-moved-<ts>`，PowerShell 直接报错「目标不能在源内部」；改成 junction 后先建后清才对。

## 行为锚点

- [[2026-12-12]] · `e51` · 原锚点 `07#e51`

## 关联

- [[记忆分三层-核-3.5KB-归档分卷-12KB-检索脚本|e42 · 记忆分三层：核 3.5KB、归档分卷 12KB、检索脚本]]
- [[账号键落在-about_uid-写入侧隔离-召回侧暂不动|e52 · 账号键落在 about_uid；写入侧隔离，召回侧暂不动]]
- [[一人一卡-每人一份-card_dir-+-一个端口|e53 · 一人一卡：每人一份 card_dir + 一个端口，租约天然隔离]]
- [[判据要能自己变红-负例测过才算数|e54 · 判据要能自己变红：负例测过才算数]]
- [[维护-skill-的清单是第二份真相-——-改真源就得改它|e55 · 维护 skill 的清单是第二份真相 —— 改真源就得改它]]
- [[检索过滤要三层一致-索引行不参与条件收窄-负例测试逼出来的|e43 · 检索过滤要三层一致；索引行不参与条件收窄（负例测试逼出来的）]]
