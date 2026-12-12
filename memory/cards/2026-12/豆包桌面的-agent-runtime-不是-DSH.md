---
type: memory
status: 生效
created: 2026-12-12
updated: 2026-12-12
title: 豆包桌面的 agent runtime 不是 DSH，护栏插件只对 DSH 生效
project: dsh-dispatch-team
project_key: dsh-dispatch
topic: 环境
card_id: e50
tags: [memory/环境, memory/2026-12]
aliases: [e50, 06#e50, 豆包桌面的 agent runtime 不是 DSH，护栏插件只对 DSH 生效]
keywords: [豆包版, <APP>.exe, agent_infra, DSH, DeepSeek Harness, 宿主, -NoProfile, 包装脚本, 插件只对 DSH, 混了]
origin: memory/archive/2026-12/07-记忆与账号.md#e50
---

## 一句话
当前会话跑在豆包桌面 runtime，不是 DSH；装进 ~/.dsh 的护栏插件对本会话完全无效

## 要点

- 2026-12-12 **把两个宿主搞混过一次，代价是给了一个假的「护栏已生效」结论**。事实：豆包办公会话的进程链是 `pwsh.exe → <APP>.exe → <APP>.exe`，每条 PowerShell 命令由 `agent_infra\to\lr_*\non_interactive_command_*.ps1` 这类临时包装脚本承载，用 `pwsh -NoLogo -NoProfile -NonInteractive -File <wrapper>` 执行，**一条命令一个进程、-NoProfile 写死**，所以 `Documents\PowerShell\profile.ps1` 那套 Exiting 钩子在这边永远不触发；包装脚本里唯一每命令必经的是 `. sandbox_runtime\bases\<hash>\activate.ps1`，属宿主运行时（AppData 保护路径、客户端更新即覆盖），不能当接线点。而 `dsh-dispatch-team-guard` 装在 `~\.dsh\profiles\desktop`，只对 DeepSeek Harness 这个宿主生效。判宿主看进程链，不看目录长得像不像：<APP>.exe 在链上就是豆包版，DSH 的运行时在 `~\.dsh\dsh-runtimes\`。会话号在环境变量 `MCP_VM_CONVERSATION_ID` 里（只用来给流水打标，不打印值）。

## 行为锚点

- [[2026-12-12]] · `e50` · 原锚点 `06#e50`

## 关联

- [[DSH-里四层护栏未接线就不生效-已标红|e21 · DSH 里四层护栏未接线就不生效，已标红]]
- [[前三层护栏装进-DSH-路线-B-插件-待重启生效|e49 · 前三层护栏装进 DSH（路线 B 插件），待重启生效]]
- [[钩子用-pwsh-写-本机跑不了-.sh|e11 · 钩子用 pwsh 写，本机跑不了 .sh]]
- [[一人一卡-每人一份-card_dir-+-一个端口|e53 · 一人一卡：每人一份 card_dir + 一个端口，租约天然隔离]]
