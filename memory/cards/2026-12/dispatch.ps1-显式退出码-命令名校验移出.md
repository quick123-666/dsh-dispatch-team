---
type: memory
status: 生效
created: 2026-12-10
updated: 2026-12-10
title: dispatch.ps1 显式退出码，命令名校验移出 param
project: dsh-dispatch-team
project_key: dsh-dispatch
topic: 工具
card_id: e14
tags: [memory/工具, memory/2026-12]
aliases: [e14, 03#e14, dispatch.ps1 显式退出码，命令名校验移出 param]
keywords: [退出码, ValidateSet, param]
origin: memory/archive/2026-12/07-记忆与账号.md#e14
---

## 一句话
dispatch.ps1 显式退出码，命令名校验移出 param

## 要点

- 2026-12-10 `dispatch.ps1` 补显式退出码（0/1/2/3/4），并把命令名校验从 `param` 挪进脚本体——`ValidateSet`/`Mandatory` 在参数绑定阶段抛错，退出码不受脚本控制，无参数时还会转交互式提问（S12）。

## 行为锚点

- [[2026-12-10]] · `e14` · 原锚点 `03#e14`

## 关联

- [[哈希重登记改动单独提交-别占用调用者的-Message|e45 · 哈希重登记改动单独提交，别占用调用者的 -Message]]
- [[GitHub-推送自动转-API-通道|e46 · GitHub 推送自动转 API 通道]]
- [[工具脚本硬编码本机路径-脱敏规则漏了就会推到远端|e56 · 工具脚本硬编码本机路径，脱敏规则漏了就会推到远端]]
