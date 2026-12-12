---
type: memory
status: 仅历史
created: 2026-12-10
updated: 2026-12-10
title: 三处同改：路由特征词、dispatch kind、围栏写法
project: dsh-dispatch-team
project_key: dsh-dispatch
topic: 路由
card_id: e23
tags: [memory/路由, memory/2026-12]
aliases: [e23, 03#e23, 三处同改：路由特征词、dispatch kind、围栏写法]
keywords: [特征词, kind, 围栏]
origin: memory/archive/2026-12/07-记忆与账号.md#e23
---

## 一句话
三处同改：路由特征词、dispatch kind、围栏写法

## 要点

- 2026-12-10 23:2x **三处全改完（主人说「都做」）**：A 路由表第 3 行特征词加「写一份 / 压成一张卡 / 整理成文档」——原来「把结论压成一张卡」这种带交付物的口语活会落兜底 planner；B `dispatch.ps1` 给 routing.jsonl 加 `kind` 字段（route=路由判定 / dispatch=派单事件），两类记录不再混；C 提包代码围栏改用 `[char]96` 拼（可插值 here-string 里反引号是转义符，会吃掉围栏），顺带修好路径插值。**A 改完效果实测**：那句话从兜底 planner → 命中第 3 行 builder，且第二单派单直接 builder→reviewer 两跳，不再有 planner 兜底。

## 行为锚点

- [[2026-12-10]] · `e23` · 原锚点 `03#e23`

## 关联

- [[路由规则只住-control-routing.md|e2 · 路由规则只住 control/routing.md]]
- [[路由纪律取自知识库路由表-兜底行-特征互斥-只住一处|e10 · 路由纪律取自知识库路由表：兜底行、特征互斥、只住一处]]
- [[特征词每行都要补-带引号会被剥引号粘语义|e28 · 特征词每行都要补；带引号会被剥引号粘语义]]
