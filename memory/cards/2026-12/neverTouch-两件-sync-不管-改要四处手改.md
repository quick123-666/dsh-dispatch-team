---
type: memory
status: 生效
created: 2026-12-11
updated: 2026-12-11
title: neverTouch 两件 sync 不管，改要四处手改
project: dsh-dispatch-team
project_key: dsh-dispatch
topic: 副本
card_id: e47
tags: [memory/副本, memory/2026-12]
aliases: [e47, 01#e47, neverTouch 两件 sync 不管，改要四处手改]
keywords: [neverTouch, copies.json, write-scope.json, 四处手改, mustMatch 件数, 同步不管, 手动改]
origin: memory/archive/2026-12/07-记忆与账号.md#e47
---

## 一句话
copies.json 与 write-scope.json 属 neverTouch，sync 不同步，改一处等于四处不一致

## 要点

- 2026-12-11 **改配置前先想清楚它在不在同步范围**：control\copies.json 与 control\write-scope.json 标了 neverTouch，sync.ps1 有意跳过它们（防「一边改、一边被覆盖」互相打死）。所以改这两件必须四处手改（repo / desktop / chat / template），改完跑 
un.ps1 让四处哈希互核；只改一处时 
un.ps1 会报 SV15 不一致，但反过来——四处都拿旧清单——会一起错成绿的，这才是真危险。另：mustMatch 的件数别往文档里写死（曾写「11 件」，实际 12 件），一律写「以 control\copies.json 为准」。

## 行为锚点

- [[2026-12-11]] · `e47` · 原锚点 `01#e47`

## 关联

- [[哈希清单-S16-+-副本扩到四处|e38 · 哈希清单 S16 + 副本扩到四处]]
- [[记忆是单点真源-四份副本的-memory-用|e51 · 记忆是单点真源，四份副本的 memory/ 用 junction 指向它]]
- [[S15-缺口-AGENTS.md-曾只在桌面-补|e20 · S15 缺口：AGENTS.md 曾只在桌面，补 copies.json + 校验]]
- [[mustMatch-从-2-件扩到-4-件|e25 · mustMatch 从 2 件扩到 4 件]]
