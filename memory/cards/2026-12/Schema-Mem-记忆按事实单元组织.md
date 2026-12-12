---
type: memory
status: 生效
created: 2026-12-12
updated: 2026-12-12
title: Schema-Mem 把记忆拆到事实单元
project: dsh-dispatch-team
project_key: dsh-dispatch
topic: 记忆
card_id: e77
tags: [memory/记忆, memory/2026-12]
aliases: [e77, Schema-Mem-记忆按事实单元组织, Schema-Mem, SchemaMem, 中科大记忆论文]
keywords: [Schema-Mem, 事实单元, schema unit, 记忆碎片化, 事实纠缠, Linking, BM25, 留出集]
origin: 会议对话 2026-12-12（arXiv 2612.03541）
---

## 一句话

Schema-Mem（中科大认知智能全国重点实验室，arXiv 2612.03541）把记忆单位降到事实级 schema unit⟨内容, 关键词, 时间戳, 标签⟩，用 Linking 把碎事实连起来，检索时同时取「单元 + 被链接单元 + 原始话语」。

## 要点

- 针对两个病：**事实碎片化**（一条事实散在多轮对话里）与**事实纠缠**（多个事实挤在一个大块记忆里说不清）。
- 四模块：Schema Extraction（抽成单元）／Linking（α·语义相似 + (1−α)·BM25，再用 LLM 校验连接是否成立）／Update（LLM 批量合并冲突、原地演化）／Retrieval（三源拼上下文）。
- 评测在 LoCoMo、LongMemEval 上做，代码 github.com/JiajunZhu530/Schema-Mem。
- 我们借了三条，都是不需要模型的：检索带邻居（它的 Linking）、查询先拆词（它的 K_q）、真实留出集（它的评测观）。
- 我们**没**搬两条：语义向量检索（本机要可复算、离线）与 LLM 原地合并（会抹掉 `superseded_by` 替代链，「旧口径为什么废」是我们要保的证据）。

## 判据

- 论文给的是「怎么做更不漏」，我们守的是「怎么不撒谎」：任何借鉴都要能在 `test-recall.ps1` 两个模式 + `test-holdout.ps1` 上复算，否则不进代码。
- 「原地演化」与我们「旧卡不删、只标 superseded」直接冲突，冲突时保留替代链。

## 行为锚点

- 有人拿这篇论文要求改记忆时，先分清要的是「不漏」还是「可追责」。
- 新增 LLM 参与的记忆环节前，先回答：这一步失败会不会静默毁掉旧证据。

## 关联

- [[长问句先拆词-整句检索必然查空]]
- [[考题要留出集-自己出的题量不出泛化]]
- [[检索带邻居-单卡返回会藏掉前提]]