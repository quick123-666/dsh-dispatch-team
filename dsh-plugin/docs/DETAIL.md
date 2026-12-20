# dsh-dispatch-team 四层护栏 · DSH 侧

## 它做什么

把本项目 `control/guard/pre-tool-use.ps1` 接进 DSH 的 `tools/pre-execute` 门禁。
接上之后，DSH 里的工具调用也会被同一套规则过一遍：

| 层 | 规则 | 护栏里的 ID |
|---|---|---|
| 1 危险动作 | `rm -rf` / 强推 / 管道执行 / DROP / 改系统 / 读密钥 | R1–R6 |
| 2 保护路径 | `~/.ssh`、`~/.dsh`、`.git`、`Windows`、`Program Files`、`AppData` 等 | R8 |
| 3 项目边界 | 项目根外的任何写入 | R9 |

## 设计要点：判定逻辑不搬家

**规则只有一份**，在 `control/guard/pre-tool-use.ps1` 里。插件只做三件事：

1. 把 DSH 的工具调用转成那个脚本认的 payload（`{ tool_name, tool_input }`）
2. 用 `pwsh -File` 跑它，拿到 exit code 与 stderr
3. 映射成 DSH 的决策：`exit 0` → `allow`；非 0 → `deny`，理由取 stderr

工具名映射：`write`→`Write`、`edit`→`Edit`、`multiedit`→`MultiEdit`、
`notebookedit`→`NotebookEdit`、`bash`/`pwsh`/`shell`→`Bash`、
`read`→`Read`、`glob`→`Glob`、`grep`→`Grep`。

## 怎么装（本仓库不自带，装不装由你定）

这是一个标准 DSH bundle，源码就在 `dsh-plugin/`：

```powershell
# 1. 先离线验一遍接线（不需要装）
node .\dsh-plugin\verify-guard.mjs      # 期望 exit 0，FAIL 0 组

# 2. 装进 DSH profile（这会改 profile，装不装你定）
#    Plugins → Add plugin → 选 dsh-plugin 目录，或用 plugin_manager install_bundle
```

插件行配置在 `cordis.patch.yml` 里：

```yaml
- insert:
    - id: dsh-dispatch-team-guard
      name: '@local/dsh-dispatch-team-guard'
      config:
        hookScript: '<项目根>\control\guard\pre-tool-use.ps1'
        projectRoot: '<项目根>'
        timeoutMs: 8000
```

**改了项目位置要回来改 `hookScript` 与 `projectRoot` 这两行**——它们是绝对路径。

## 已知限制

- **超时按放行处理**：护栏 8 秒没回，就放行并记一行日志。宁可漏拦，不可卡死会话。
- **护栏崩了也放行**：护栏异常时记日志后放行，不让护栏自己成为故障源。
- **只覆盖文件类与 shell 类工具**：`read`/`glob`/`grep` 会过一遍脚本（放行），
  但护栏的白名单段只对写工具生效，所以读操作不会被误拦。
- **本插件不装 Claude Code 侧的行为**：Claude Code 侧的钩子由 `.claude/settings.json` 负责，
  两边各自独立、都指向同一个脚本。

## 怎么验它活着

1. 在 DSH 里做一次工具调用 → 护栏应被调用（插件日志可见）
2. 试一次越界写（写项目根外）→ 应被拒，理由里带 `[R9-outside]`
3. `node .\dsh-plugin\verify-guard.mjs` → 仍 exit 0

## 相关

- `RULES.md` —— **护栏规则的唯一真相源**（R 系列拦命令 / C 系列拦会崩的写法）
- `control/guard/pre-tool-use.ps1` —— 执行器：读 RULES.md 的机读区并按它判定
- `control/write-scope.json` —— 写入路径白名单（`allowAbsolute` 管根外）
- `docs/DSH护栏接法.md` —— 两条接法的对比（本插件是路线 B，官方桥接器是路线 A）
- `AGENTS.md` 硬约束段 —— 那条红字警告（未装本插件前它一直成立）
