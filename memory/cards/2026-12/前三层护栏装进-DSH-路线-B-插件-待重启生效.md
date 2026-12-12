---
type: memory
status: 生效
created: 2026-12-12
updated: 2026-12-12
title: 前三层护栏装进 DSH（路线 B 插件），待重启生效
project: dsh-dispatch-team
project_key: dsh-dispatch
topic: 护栏
card_id: e49
tags: [memory/护栏, memory/2026-12]
aliases: [e49, 01#e49, 前三层护栏装进 DSH（路线 B 插件），待重启生效]
keywords: [pre-tool-use, 插件, dsh-plugin, install.ps1, pre-execute, tool-log, junction, pnpm, 作用域, audit, 重启 DSH]
origin: memory/archive/2026-12/07-记忆与账号.md#e49
---

## 一句话
dsh-dispatch-team-guard 插件已装桌面 profile，重启 DSH 后才真拦；卸载一行命令

## 要点

- 2026-12-12 **`pre-tool-use.ps1` 终于有人调了**：路线 B 插件 `dsh-dispatch-team-guard` 装进 `~\.dsh\plugins\`，登记 profile `dependencies` 与 `dsh.profile.bundles`，`node_modules` 里是 junction（**绕开 pnpm，不动 lockfile**），改配置前自动备份。插件挂在 `tools/pre-execute`，返回 `{kind:'deny',reason}` 即拒；`exit 2` 的 stderr 原样回给模型。三个坑：① 包名不能带 `@local/` 作用域，cordis 按 `insert.name` 走 node_modules 解析，作用域名与目录名对不上就加载不到；② 审计不调 `post-tool-use.ps1`（它用 `$input | Out-String`，stdin 不关会挂死），改在插件里 `auditWrite` 直接追加 `logs\tool-log.jsonl`；③ 护栏以正本仓为 `projectRoot`，四副本路径必须进 `control\write-scope.json` 的 `allowAbsolute`，否则同步会被判 `[R9-outside]`（write-scope 是 neverTouch，改要四处手改 + 备份）。离线验 21 例 FAIL 0，假 ctx 验 deny/allow 四种。**当前进程仍是旧状态，重启宿主后才生效**；回滚 `dsh-plugin\install.ps1 -Uninstall`。

## 行为锚点

- [[2026-12-12]] · `e49` · 原锚点 `01#e49`

## 关联

- [[DSH-里四层护栏未接线就不生效-已标红|e21 · DSH 里四层护栏未接线就不生效，已标红]]
- [[豆包桌面的-agent-runtime-不是-DSH|e50 · 豆包桌面的 agent runtime 不是 DSH，护栏插件只对 DSH 生效]]
- [[护栏规则只住-RULES.md-脚本只执行|e3 · 护栏规则只住 RULES.md，脚本只执行]]
- [[write-scope.json-是配置不是规则|e4 · write-scope.json 是配置不是规则]]
- [[第-4-层护栏落地-四种用例实测|e12 · 第 4 层护栏落地，四种用例实测]]
- [[allowAbsolute-只管根外-根内写入本就放行|e17 · allowAbsolute 只管根外；根内写入本就放行]]
