---
type: memory
status: 生效
created: 2026-12-12
updated: 2026-12-12
title: 维护 skill 的清单是第二份真相 —— 改真源就得改它
project: dsh-dispatch-team
project_key: dsh-dispatch
topic: 仓库
card_id: e55
tags: [memory/仓库, memory/2026-12]
aliases: [e55, 07#e55, 维护 skill 的清单是第二份真相 —— 改真源就得改它]
keywords: [维护skill, 维护面, 第二份真相, 清单漂移, project.json, copies.json, 维护脚本过期, status假绿, 假绿]
origin: memory/archive/2026-12/07-记忆与账号.md#e55
---

## 一句话
维护 skill 的 config\project.json 是 copies.json 的第二份真相；改了真源必须同步改它

## 要点

- 2026-12-12 做完 e51 后去查维护 skill，发现**它自己那份清单过期了**：`tools\dsh-dispatch-maintain\config\project.json` 里 mustMatch 还写 12 件（含 `memory\MEMORY.md`），docs 还列 11 条 `memory\*` 条目 —— 而真源的 `copies.json` 已经是 11 件、记忆整组退出了同步面。
- **危险在哪**：skill 的 `sync.ps1` 按 `project.json` 的白名单同步。清单里留着 `memory\MEMORY.md` ⇒ 下次 `sync -Set code` 会**往 junction 里的文件写**（= 写真源自己），在真源里堆 `.bak` 垃圾；docs 里留着 `memory\archive\*.md` 同理。
- **更隐蔽的一层**：`status.ps1` 报「mustMatch: 12/12 一致（四份）→ 结论 OK」—— **这是假绿**。它拿自己那份过期清单去比，当然一致；真源的 `copies.json` 已经变了它不知道。**判据用了过期输入，绿了也不算数**。
- **修法**（改前 `.bak-memsrc-20261212-110512`）：
  - `project.json`：mustMatch 去掉 `memory\MEMORY.md`（12→11）；docs 去掉全部 `memory\*`（17→6，理由：记忆目录是 junction，同步过去等于自己覆盖自己）；neverTouch 加 `memory\`（整个目录）；加 `memoryRoot` 字段指明真源。
  - `SKILL.md`：第 29 行**抄了一份 mustMatch 件名清单** —— 正是 AGENTS.md 禁止的「第二份真相必然漂移」，而且抄的还是过期的那份。改成只指向 `control\copies.json`，不抄件名不抄份数；第 32 行 neverTouch 里的 `memory\MEMORY.md` 改成 `memory\`。
  - 同步到可加载副本：`repo\tools\sync-maintain-skill.ps1 -Apply`（单向 repo → user_skills，带「副本更新」闸）。
- **验收**：skill 正本 vs 副本 6 文件全 SAME；`status.ps1` 用新配置跑 → mustMatch 11/11 一致（四份）、docs 6 份 × 四处在位、exit 0；`sync.ps1` 预演 → 51 处全 noop、**0 个 memory 条目**。
- **教训**：`copies.json`（骨架的真相源）与 `project.json`（维护 skill 的真相源）**两份清单必须一起改**。忘了改的后果不是报错，是**假绿**——skill 自己检查自己，全绿，但什么也没检到。

## 判据

- 验收**：skill 正本 vs 副本 6 文件全 SAME；`status.ps1` 用新配置跑 → mustMatch 11/11 一致（四份）、docs 6 份 × 四处在位、exit 0；`sync.ps1` 预演 → 51 处全 noop、**0 个 memory 条目**。

## 行为锚点

- [[2026-12-12]] · `e55` · 原锚点 `07#e55`

## 关联

- [[记忆是单点真源-四份副本的-memory-用|e51 · 记忆是单点真源，四份副本的 memory/ 用 junction 指向它]]
- [[neverTouch-两件-sync-不管-改要四处手改|e47 · neverTouch 两件 sync 不管，改要四处手改]]
- [[未经同意不建新仓-只能往已有仓加|e41 · 未经同意不建新仓，只能往已有仓加]]
- [[公开仓只收脱敏副本-裸推原仓已删仓重建|e44 · 公开仓只收脱敏副本，裸推原仓已删仓重建]]
