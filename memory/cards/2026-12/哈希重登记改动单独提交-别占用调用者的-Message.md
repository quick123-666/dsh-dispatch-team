---
type: memory
status: 生效
created: 2026-12-11
updated: 2026-12-11
title: 哈希重登记改动单独提交，别占用调用者的 -Message
project: dsh-dispatch-team
project_key: dsh-dispatch
topic: 工具
card_id: e45
tags: [memory/工具, memory/2026-12]
aliases: [e45, 05#e45, 哈希重登记改动单独提交，别占用调用者的 -Message]
keywords: [push.ps1, 哈希重登记, 重登记, 提交信息错位, 提交信息, 哈希清单, reset --soft]
origin: memory/archive/2026-12/07-记忆与账号.md#e45
---

## 一句话
纯哈希重登记改动用固定信息单独提交；判据是「脏文件只有 hash-manifest」

## 要点

- 2026-12-11 **标题与内容错位**：`run.ps1 -UpdateHash` 的改动被 `push.ps1 -Apply` 塞进调用者给的 `-Message`，于是出现「标题写脱敏、内容只有 hash-manifest.json」的提交。改法：脏文件只有 `control\hash-manifest.json` 时用固定信息「哈希：重登记 S16 清单」单独提交；若还有别的改动则合并提交（否则中间那条提交的清单过期，`run.ps1` 会报 S16）。错位那条因后面压着提交、amend 用不上，按 `reset --soft` 回退后按内容重提修正，净差异逐文件比对过；新分支在一次性克隆里实测（故意传错 `-Message`，固定信息仍生效、提交只含清单）。

## 行为锚点

- [[2026-12-11]] · `e45` · 原锚点 `05#e45`

## 关联

- [[dispatch.ps1-显式退出码-命令名校验移出|e14 · dispatch.ps1 显式退出码，命令名校验移出 param]]
- [[GitHub-推送自动转-API-通道|e46 · GitHub 推送自动转 API 通道]]
- [[工具脚本硬编码本机路径-脱敏规则漏了就会推到远端|e56 · 工具脚本硬编码本机路径，脱敏规则漏了就会推到远端]]
