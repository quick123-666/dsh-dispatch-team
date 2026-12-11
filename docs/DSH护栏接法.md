# DSH 侧护栏接法

> 这份文档只讲**怎么把本项目的四层护栏在 DeepSeek Harness 里接活**。
> 本仓库**不自带**任何 DSH 插件，装不装由你定。
>
> 事实与读数全部来自 2026-12-10 22:48–22:57 的实查，不是推测。

## 一、问题（实测读数）

`control/guard/*.ps1` 是 **Claude Code 侧**钩子。DSH 不会自动触发它们。

| 测什么 | 结果 |
|---|---|
| DSH 插件目录里有 `.claude` 兼容层吗 | 没有。10 个插件无一桥接 Claude Code 钩子；`_archive` 里命中的 `PostToolUse` 全是 Grok 侧旧插件 |
| DSH 里几十次工具调用，`logs/tool-log.jsonl` 长了没 | **delta = 0**。日志只有 2 行（19:30 / 19:31），是当初 Claude Code 手动跑那两单留下的 |
| 钩子脚本本身坏了吗 | 没坏。手工喂 payload，写 `D:\other\x.md` → **exit 2**，报 `[R9-outside] 拒写项目外路径` |

结论：**钩子有牙，但 DSH 不叫它**。在 DSH 里，越界写、删文件、读密钥都没有拦截。

## 二、DSH 侧的扩展点（官方口径）

DSH 的工具调用是一条固定流水线，四道护栏对应四个位置：

```
tool/call* → tools/pre-execute → (单调守卫) → tools/execute → tools/post-execute → tool/result*
```

| Claude Code 事件 | DSH 扩展点 | 能做什么 |
|---|---|---|
| `SessionStart` | `agent/created` | 附加模型可见上下文 |
| `PreToolUse` | `tools/pre-execute` | **阻塞工具**（映射为 `ask`）或请求批准 |
| `PostToolUse` | `tools/post-execute` | 带反馈阻塞结果，或附加上下文 |
| `Stop` | `agent/turn-stopping` | 带原因强制再执行一步 |

另有 `ctx.tools.guard(fn)`：同步、**单调拒绝**——返回理由即拒绝，后续监听器无法撤销。
「顺序无关地必须拦住」的场景用它；需要等用户答复的用 `tools/pre-execute` 返回 `ask`。

## 三、两条接法

### 路线 A：装官方桥接器（省事，官方维护）

DSH 官方有 `@deepseek-ai/dsh-hooks-claude-code`，作用就是把 Claude Code 的
`hooks.json` / settings 里的 `hooks` 段映射到上面那四个扩展点。
**钩子脚本一行都不用改**——本项目的 `.claude/settings.json` 已经是标准 Claude Code 格式。

```yaml
# 插件行（patch 层）
- insert:
    - id: hooks-claude-code
      name: '@deepseek-ai/dsh-hooks-claude-code'
      config:
        configPath: '<绝对路径>/.claude/settings.json'
        defaultTimeoutMs: 15000
```

配置字段：

| 字段 | 必填 | 说明 |
|---|---|---|
| `configPath` | ✅ | `hooks.json` 或含 `hooks` 键的 settings 文件路径 |
| `pluginRoot` | — | 替换命令里的 `${CLAUDE_PLUGIN_ROOT}` |
| `projectDir` | — | 替换 `${CLAUDE_PROJECT_DIR}` 并设同名环境变量；**不设时每次运行取会话工作目录** |
| `defaultTimeoutMs` | — | 每钩子超时，Claude Code 默认 600000 |

**两个坑**：

1. `configPath` 是**进程级**的——插件加载时只读一次，相对路径按**进程启动目录**解析，
   所以必须写**绝对路径**。
2. 桥接器在 `packages/experimental/` 下，属官方实验特性；它**不随 DSH 安装分发**，
   需要自己从 npm 装（`@deepseek-ai/dsh-hooks-claude-code@<跟本机 DSH 同版本>`）。

**接上之后**：钩子在 **Session 当前工作目录**里跑，`pwd`、payload 的 `cwd`、相对路径三者一致 ——
所以本项目钩子命令里那些相对路径（`control/guard/pre-tool-use.ps1`）天然对。

### 路线 B：自己写插件（可控，**本仓库已备好源码**）

**源码在 [`dsh-plugin/`](../dsh-plugin/)**（2026-12-10 23:3x 写好并离线验过）。

关键设计：**判定逻辑不搬家**。R1–R9 的规则仍只有一份，在
`control/guard/pre-tool-use.ps1` 里；插件只做三件事——

1. 把 DSH 的工具调用转成脚本认的 payload（`{ tool_name, tool_input }`）
2. 用 `pwsh -File` 跑它，拿到 exit code 与 stderr
3. 映射成 DSH 决策：`exit 0` → `allow`；非 0 → `deny`，理由取 stderr

扩展点用 `tools/pre-execute`（官方口径：可重排的 allow/deny/ask 门禁，返回 deny 即拒绝）。

**离线验过**（不需要装进 DSH）：

```powershell
node .\dsh-plugin\verify-guard.mjs
```

实测 2026-12-10 23:3x：6 例全过（根内写放行 / 根外写拦 [R9-outside] / .ssh 拦 [R8-protected] /
rm -rf 拦 [R1-destructive] / curl|bash 拦 [R3-pipe-exec] / 根内读放行），exit 0。

**装不装由你定**——本仓库不自带进 profile，装了才会生效。

**路线 A 和 B 的差别只是谁来跑那几个 PowerShell 脚本**，判定逻辑本身不用改。

## 四、接上之后怎么验

1. 在 DSH 里做一次工具调用 → `logs/tool-log.jsonl` 行数 **+1**
2. 试一次越界写（写项目根外）→ 应被拒，并回一句 `[R9-outside]`
3. `pwsh -NoProfile -File .\run.ps1` → 仍 exit 0

## 五、本仓库当前状态（2026-12-12 更新）

- **路线 B 已装**：插件在 `~\.dsh\plugins\dsh-dispatch-team-guard`，登记进 `~\.dsh\profiles\desktop\package.json` 的 `dependencies` 与 `dsh.profile.bundles`，`node_modules` 里是指向插件目录的 junction（**没跑 pnpm**，不动 lockfile）。
- **待重启生效**：插件在宿主启动时加载，当前这轮会话仍是「没护栏」状态。
- 装/撤都走一个脚本（在仓库里，幂等）：

```powershell
pwsh -NoProfile -File .\dsh-plugin\install.ps1 -WhatIf    # 只看要改什么
pwsh -NoProfile -File .\dsh-plugin\install.ps1 -Apply     # 装（会自动备份 profiles\desktop\package.json）
pwsh -NoProfile -File .\dsh-plugin\install.ps1 -Uninstall # 撤回登记 + junction（重启后彻底不加载）
```

- 插件配置在 `dsh-plugin\cordis.patch.yml`：`hookScript` 指向**正本仓**的 `control\guard\pre-tool-use.ps1`，`projectRoot` 是正本仓，`audit: true`（第 4 层记账）、`skipReadOnly: true`（只读工具不跑 pwsh，省启动开销）。
- 四副本都在 `control\write-scope.json` 的 `allowAbsolute` 里——否则护栏以正本仓为根，往桌面/模板/会话副本同步会被判成 `[R9-outside]`。
- **两个已知代价**：① 每次写类工具调用多一次 `pwsh` 启动（约 0.3–0.8 s）；② 插件若在宿主启动时报错，按 cordis 惯例只影响该插件，但确实需要一次重启来验证。
- `AGENTS.md` 的「护栏现状」已同步这条状态；重启后按第四节三步验收。
