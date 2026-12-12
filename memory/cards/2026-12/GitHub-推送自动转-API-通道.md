---
type: memory
status: 生效
created: 2026-12-11
updated: 2026-12-11
title: GitHub 推送自动转 API 通道
project: dsh-dispatch-team
project_key: dsh-dispatch
topic: 工具
card_id: e46
tags: [memory/工具, memory/2026-12]
aliases: [e46, 05#e46, GitHub 推送自动转 API 通道]
keywords: [443, 连不上, 通道, api.github.com, fallback, tree 核对, exit 3]
origin: memory/archive/2026-12/07-记忆与账号.md#e46
---

## 一句话
git 试满 6 次自动转 Git API 推同一份脱敏副本，一致性按 tree 核，不等即 exit 3

## 要点

`github.com:443` 反复被重置期间（2026-12-11 全天多轮，单次失败约 21 秒超时），`push.ps1` 只会在 git 通道上重试 6 次然后 exit 3，推 GitHub 只能人手工拼 API 脚本（当天拼了两份一次性脚本）。现在把这条通道内置成 `Invoke-GitHubApiPush`：blob → tree → commit → 强指 `refs/heads/main`，空仓先铺 `.seed` 占位提交（否则 `/git/blobs` 返回 409 "Git Repository is empty"）。

落地时踩到三个坑，都写进脚本注释：旧代码里「连不上就 exit 3」的早退块没删，导致新分支永远执行不到（症状是打印旧提示语并以 3 退出）；`git push ... | Select-Object -Last 1` 之后 `$LASTEXITCODE` 不可信（出现 "Everything up-to-date" 却被记成失败），改为先取退出码再截断输出；函数内的进度语若直接输出会被调用方当成返回值，`$apiSha.Substring(0,7)` 于是拼出「API 通道： API 通道： 9caa89c」，改为 `[Console]::Out.WriteLine` 输出。

验收：git 通道真断时 exit 0、远端 `9caa89c`、tree 与副本一致；当天 443 恢复后 git 通道直推 `0359ef2` 同样 exit 0。
另一个坑是**字节口径**：API 通道最初按工作区文件上传，而工作区里是 CRLF、git 对象里是 LF（core.autocrlf 检出时换过行尾），于是远端树与副本树必然不同（实测 69 个文件、tree a8b6b1e vs 914fd43，内容等价但逐字节不同）。改成 ls-tree -r 枚举路径 + cat-file blob 取原始字节（经 cmd.exe 重定向，不让 PowerShell 管道改字节）后，上传回来的 blob sha 与本地对象完全相等（含 34 个 CR 的 MEMORY.md 也是）。教训：跨协议搬文件时，「同样的文本」不等于「同样的字节」，要按 git 对象搬，别按工作区搬。

## 判据

- 验收：git 通道真断时 exit 0、远端 `9caa89c`、tree 与副本一致；当天 443 恢复后 git 通道直推 `0359ef2` 同样 exit 0。

## 行为锚点

- [[2026-12-11]] · `e46` · 原锚点 `05#e46`

## 关联

- [[dispatch.ps1-显式退出码-命令名校验移出|e14 · dispatch.ps1 显式退出码，命令名校验移出 param]]
- [[哈希重登记改动单独提交-别占用调用者的-Message|e45 · 哈希重登记改动单独提交，别占用调用者的 -Message]]
- [[工具脚本硬编码本机路径-脱敏规则漏了就会推到远端|e56 · 工具脚本硬编码本机路径，脱敏规则漏了就会推到远端]]
