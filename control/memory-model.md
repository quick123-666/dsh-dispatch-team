# memory-model —— 记忆怎么放、放多少

> 2026-12-12 起记忆是**一卡一条的库内 LLM Wiki 形态**，并且是**单点真源**（真源在 repo 副本那份 `memory/`，其余三份副本的 `memory\` 是 junction 指向它）。
> 真源位置声明在 `control/copies.json` 的 `memoryRoot` 字段。**口径细节只看 `memory/README.md`**（唯一真相源）。

## 层

| 层 | 位置 | 放什么 | 谁写 |
|---|---|---|---|
| 核 | `memory/home.md` | 一行一条结论 + 指向卡的 id（`→ eN`） | 全员可读，只有定稿才写 |
| 卡 | `memory/cards/<年>-<月>/<语义短标题>.md` | 一件事一张卡：frontmatter 13 字段 + `一句话/要点/判据/行为锚点/关联` | 谁做的事谁写 |
| 索引 | `memory/_index.md` + `memory/maps/MOC-*.md` | 生成物，按主题组给入口 | `tools/build-memory-index.ps1` |
| 私有 | `memory/<agent>/` | 该角色的过程记录、草稿、局部结论 | 只有本人 |
| 流水 | `logs/` | 路由日志、工具日志、会话记录 | 只追加，不改不删 |

## 规矩

- 事实写成**一张卡**（原话进「要点」），核里只留一行指针；同一件事不复制两份。
- 核有预算：红线 **≤ 30 条 / ≤ 3.5 KB / 单条 ≤ 70 字**（由 `memory/lint-memory.ps1` 判定，`run.ps1` 连带）。满了先把最老的「仅历史」条目降级出核。
- 单卡 **≤ 4 KB**，超了就按主题拆卡；一张卡只讲一件事。
- 口径变了不删旧卡：旧卡 `status: superseded` + `superseded_by: [[新卡]]`，新卡写新口径，双链互指。
- 决策要写**理由和日期**，否则下次会被推翻重来。
- 流水定期压成结论落卡，原始流水保留不删。
- **待办不进核**：核是结论层，本次目标与待办写 `memory/<角色>/` 或 `work/`。
- 卡里不许写本机绝对路径（副本会推到公开远端，lint 会拦）。

## 卡的最小骨架

```
---
type: memory
status: 生效
created: YYYY-MM-DD
updated: YYYY-MM-DD
title: 一句话说清这件事
project: <项目名>
project_key: <项目键>
topic: <词表里的主题>
card_id: eN
tags: [memory/<主题>, memory/<年>-<月>]
aliases: [eN, 旧锚点, 标题]
keywords: [别人会怎么问, ...]
origin: <这张卡的来源>
---

## 一句话
## 要点
## 判据
## 行为锚点
## 关联
```