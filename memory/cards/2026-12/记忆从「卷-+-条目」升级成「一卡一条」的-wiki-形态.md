---
type: memory
status: 生效
created: 2026-12-12
updated: 2026-12-12
title: 记忆从「卷 + 条目」升级成「一卡一条」的 wiki 形态
project: dsh-dispatch-team
project_key: dsh-dispatch
topic: 记忆
card_id: e58
tags: [memory/记忆, memory/2026-12]
aliases: [e58, 07#e58, 记忆从「卷 + 条目」升级成「一卡一条」的 wiki 形态]
keywords: [wiki, 卡片, 双链, aliases, 别名, 迁移, 记忆升级, 一卡一条, maps, MOC, 单卡4KB, 卷退役, 召回, lint]
origin: 本轮改造（无旧卷出处）
---

## 一句话

记忆改成「一条一张卡 + 别名锚点 + 双链 MOC」，卷退役，旧锚点靠 aliases 兜住

## 要点

- 2026-12-12 主人拍板：memory 从「核 + 卷 + 索引」升级成库内 LLM Wiki 形态，格式对齐 `3-Projects/*/wiki/concepts` 的 frontmatter + 五段式。
- 形制：`memory/cards/<年-月>/<语义短标题>.md`；frontmatter 必填 `type/status/created/updated/title/project/project_key/topic/card_id/tags/aliases/keywords/origin`；正文固定 `## 一句话 / ## 要点 / ## 判据 / ## 行为锚点 / ## 关联`。
- 文件名走语义名（C 方案），编号只当别名：`e56`、`05#e56`、标题三个 alias 同时挂，所以 `dispatch.ps1` 的 `NN#eN` 校验与 30 条召回回归都不用改写法。
- 卷（`memory/archive`）本轮退役：57 条全量搬进卡片，`origin` 记原出处；退役前的快照落在项目夹 `_snapshots\memory-pre-wiki-<时间戳>`。
- 红线重算：核 `home.md` ≤3.5 KB / ≤30 条 / 单条 ≤70 字；**单卡 ≤4 KB**；`_index.md` ≤1 KB；`maps\` 单页 ≤4 KB；「索引 + 最重单页 ≤12 KB」。
- 新增三条硬检查：文件名重复、alias 重复、卡内本机路径形状（用户名目录、鲸鱼卡仓库路径等）——都直接判红。
- 迁移器 `tools/migrate-memory-to-wiki.ps1` 可重跑（预演 / `-Apply`），原文一字不改地搬进「要点」，编号断档或重号会 exit 2。
- 取代表达成字段：`status: superseded` + `superseded_by`（值写指向新卡的 wikilink），不再靠正文里写〔已被…取代〕的散文。

## 判据

- 验收：`lint-memory.ps1` 全绿 + `run.ps1 -Recall` 30 条全过 + `tools/test-memory.ps1` 全 PASS + `dispatch.ps1` 真实派单能收口。

## 行为锚点

- [[2026-12-12]] · `e58` · 原锚点 `07#e58`

## 关联

- [[记忆分三层-核-3.5KB-归档分卷-12KB-检索脚本|e42 · 记忆分三层：核 3.5KB、归档分卷 12KB、检索脚本]]
- [[记忆是单点真源-四份副本的-memory-用|e51 · 记忆是单点真源，四份副本的 memory/ 用 junction 指向它]]
- [[召回回归表-30-条-关键词按「别人会怎么问」写|e48 · 召回回归表 30 条，关键词按「别人会怎么问」写]]
- [[判据要能自己变红-负例测过才算数|e54 · 判据要能自己变红：负例测过才算数]]
- [[工具脚本硬编码本机路径-脱敏规则漏了就会推到远端|e56 · 工具脚本硬编码本机路径，脱敏规则漏了就会推到远端]]
- [[负例用例里的阈值也写死了-——-改线必须同批改用例|e57 · 负例用例里的阈值也写死了 —— 改线必须同批改用例]]