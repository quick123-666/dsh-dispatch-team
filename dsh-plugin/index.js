// dsh-plugin/index.js —— 把本项目的护栏接进 DSH
//
// 设计原则（2026-12-10 23:2x，2026-12-11 更新）：
//   **判定逻辑不搬家。** 危险动作规则住在项目根的 RULES.md（唯一真相源）；
//   路径白名单在 control/write-scope.json。两份都在 control/ 之外的中立位置，
//   不绑定任何宿主。本插件只做三件事：把 DSH 的工具调用转成护栏脚本认的 payload →
//   跑它 → 把它的 exit 码 + stderr 映射成 DSH 的 allow / deny 决策。
//   规矩只有一处（项目自己的纪律：路由只住一处、同一事实只写一处）。
//
// 用法（装进 DSH profile 的插件目录）：
//   把本目录装成一个 bundle，插件行配置：
//     - id: dsh-dispatch-team-guard
//       name: '@local/dsh-dispatch-team-guard'
//       config:
//         hookScript: '<项目根>/control/guard/pre-tool-use.ps1'
//         projectRoot: '<项目根>'
//         timeoutMs: 8000
//
// 扩展点（官方口径）：
//   tools/pre-execute —— 可重排的 allow/deny/ask 门禁；返回 deny 即拒绝这次调用。

import { createRequire } from 'node:module'
import path from 'node:path'
import fs from 'node:fs'

const require = createRequire(import.meta.url)

export const inject = ['shell']

export const Config = {
  /** 护栏脚本的绝对路径（control/guard/pre-tool-use.ps1） */
  hookScript: { type: 'string', required: true },
  /** 项目根绝对路径；脚本用它算 $rootFull 判定「根内 / 根外」 */
  projectRoot: { type: 'string', required: true },
  /** 每次调用护栏的超时（毫秒）。超时按放行处理并记一行日志——宁可漏拦，不可卡死会话。 */
  timeoutMs: { type: 'number', required: false, default: 8000 },
}

/** DSH 工具名 → 护栏脚本认的 Claude Code 工具名 */
const TOOL_NAME_MAP = {
  write: 'Write',
  edit: 'Edit',
  multiedit: 'MultiEdit',
  notebookedit: 'NotebookEdit',
  bash: 'Bash',
  pwsh: 'Bash',
  shell: 'Bash',
  read: 'Read',
  glob: 'Glob',
  grep: 'Grep',
}

/**
 * 把 DSH 的 exec 转成 Claude Code 钩子 payload。
 * 与 control/guard/pre-tool-use.ps1 期望的形状一致：
 *   { tool_name, tool_input: { file_path | command | ... } }
 */
function toHookPayload(exec) {
  const raw = exec?.arguments
  const args = raw && typeof raw === 'object' ? raw : {}
  const dshName = String(exec?.name ?? '').toLowerCase()
  const toolName = TOOL_NAME_MAP[dshName] ?? exec?.name ?? 'Unknown'

  const input = {}
  const filePath = args.file_path ?? args.path ?? args.notebook_path ?? args.filePath
  if (typeof filePath === 'string') input.file_path = filePath
  const command = args.command ?? args.cmd ?? args.script
  if (typeof command === 'string') input.command = command
  // 其它参数原样带上：护栏脚本用 tool_input 整体做危险动作匹配（命令藏在任何字段里都算）。
  for (const [k, v] of Object.entries(args)) {
    if (k in input) continue
    if (typeof v === 'string' || typeof v === 'number' || typeof v === 'boolean') input[k] = v
  }
  return { tool_name: toolName, tool_input: input }
}

/** 判定 payload 里有没有「会写文件」的工具（护栏的白名单段只对写工具生效） */
function isWriteTool(toolName) {
  return ['Write', 'Edit', 'MultiEdit', 'NotebookEdit'].includes(toolName)
}

/**
 * 跑护栏脚本。
 * 用 child_process 而不是 ctx.shell：护栏必须**同步于**当前进程的项目根，
 * 且不吃 shell 展开（命令里有引号/管道时不能被二次解释）。
 */
function runHook(scriptPath, payload, timeoutMs) {
  const res = require('node:child_process').spawnSync(
    'pwsh',
    ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', scriptPath],
    {
      input: JSON.stringify(payload),
      encoding: 'utf8',
      timeout: timeoutMs,
      windowsHide: true,
    },
  )
  return {
    exitCode: typeof res.status === 'number' ? res.status : 2,
    stderr: (res.stderr ?? '').trim(),
    stdout: (res.stdout ?? '').trim(),
    timedOut: res.signal === 'SIGTERM' || res.error?.code === 'ETIMEDOUT',
  }
}

export function apply(ctx, config) {
  const hookScript = path.resolve(config.hookScript)
  const projectRoot = path.resolve(config.projectRoot)
  const timeoutMs = config.timeoutMs ?? 8000

  if (!fs.existsSync(hookScript)) {
    ctx.logger?.warn?.(`[dsh-dispatch-team-guard] 找不到护栏脚本：${hookScript}（本插件不生效）`)
    return () => {}
  }

  const disposer = ctx.on('tools/pre-execute', async (exec, next) => {
    const payload = toHookPayload(exec)
    // 写类工具必须过白名单段；只读工具（Read/Glob/Grep）护栏也放行，直接放行省一次进程开销。
    if (!isWriteTool(payload.tool_name) && payload.tool_name === 'Bash') {
      // Bash 仍要过危险动作闸（R1–R6），所以不能跳过。
    }

    let outcome
    try {
      outcome = runHook(hookScript, payload, timeoutMs)
    } catch (err) {
      // 护栏自己崩了：不能因此卡死会话，但必须留痕并放行。
      ctx.logger?.error?.(`[dsh-dispatch-team-guard] 护栏执行异常：${String(err)}`)
      return next()
    }

    if (outcome.timedOut) {
      ctx.logger?.warn?.(
        `[dsh-dispatch-team-guard] 护栏超时（${timeoutMs}ms），按放行处理。工具=${payload.tool_name}`,
      )
      return next()
    }

    if (outcome.exitCode === 0) return next()

    // exit 2 = 拦截（护栏的约定）；其它非 0 也按拦截处理，但要说清是哪种失败。
    const reason =
      outcome.stderr ||
      `[dsh-dispatch-team-guard] 护栏以退出码 ${outcome.exitCode} 拒绝了这次 ${payload.tool_name} 调用。`
    return { kind: 'deny', reason }
  })

  return disposer
}
