---
type: memory
status: 生效
created: 2026-12-12
updated: 2026-12-12
title: 派单回执必填 memory，只认真锚点才给 release
project: dsh-dispatch-team
project_key: dsh-dispatch
topic: 闸门
card_id: e59
tags: [memory/闸门, memory/2026-12]
aliases: [e59, 03#e59, 派单回执必填 memory，只认真锚点才给 release]
keywords: [memory字段, 回执, release, 放行闸, 记忆强制, dispatch, submit, 打回, 锚点, 收口, 绕开派单]
origin: 本轮改造（无旧卷出处）
---

## 一句话

回执里的 `memory` 是必填项：给不出真锚点就不许 `release`，记忆从「靠自觉」变成机械强制

## 要点

- 2026-12-12 主人定：`dispatch.ps1 submit` 的回执契约加第八个必填项 `memory`，`release=true` 或 `done=true` 只认真锚点（`eN` 或 `NN#eN`），写「无需：理由」不放行。
- 五道判定全 exit 2：缺字段、空串、既非锚点也非「无需：≥6 字」、锚点不存在、release/done 却只写「无需：…」。
- 提示词模板、`control/routing.md` 契约段、`AGENTS.md` 回执契约同批改——只改校验不改生成端＝假绿。
- `logs\handoff.jsonl` 每行多一个 `memory` 字段，事后能查「这一步到底记没记、记到哪条」。
- 边界：只管走派单的活。直接跑脚本、翻文件、口头结论不经过 `submit`，这条闸碰不到；豆包桌面 `pwsh -NoProfile` 下 `stop.ps1` 仍不触发。
- 同一轮还修了 `tools/test-memory.ps1` 的 `L3 核22条`：条数线 20→30 后该用例补到 22 条不再超限，改成补到 31 条。

## 判据

- 验收：`tools/test-memory.ps1` 25 PASS / 0 FAIL；真实派单缺 memory → exit 2，带真锚点 + reviewer pass → exit 0 收口。

## 行为锚点

- [[2026-12-12]] · `e59` · 原锚点 `03#e59`

## 关联

- [[先闸后做落地-四道闸-+-角色卡-v3|e26 · 先闸后做落地：四道闸 + 角色卡 v3]]
- [[gates-四布尔-plan-是所有人的前置|e39 · gates 四布尔，plan 是所有人的前置]]
- [[判据要能自己变红-负例测过才算数|e54 · 判据要能自己变红：负例测过才算数]]
- [[负例用例里的阈值也写死了-——-改线必须同批改用例|e57 · 负例用例里的阈值也写死了 —— 改线必须同批改用例]]
- [[记忆从「卷-+-条目」升级成「一卡一条」的-wiki-形态|e58 · 记忆从「卷 + 条目」升级成「一卡一条」的 wiki 形态]]