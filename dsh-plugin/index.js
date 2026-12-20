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
import { z } from 'zod'

const require = createRequire(import.meta.url)

export const inject = ['shell']

// cordis 4.2 的 resolveConfig 直接调 Config["~standard"].validate(config)，
// 所以 Config 必须是 Standard Schema（zod 4 自带 ~standard），不能是普通描述对象。
export const Config = z.object({
  /** 护栏脚本的绝对路径（control/guard/pre-tool-use.ps1） */
  hookScript: z.string(),
  /** 项目根绝对路径；脚本用它算 $rootFull 判定「根内 / 根外」 */
  projectRoot: z.string(),
  /** 每次调用护栏的超时（毫秒）。超时按放行处理并记一行日志——宁可漏拦，不可卡死会话。 */
  timeoutMs: z.number().default(8000),
  /** 第 4 层审计：每次工具调用往 <projectRoot>/logs/tool-log.jsonl 追加一行。默认开。 */
  audit: z.boolean().default(true),
  /** 只读工具直接放行、不跑护栏（省一次 pwsh 进程开销）。默认开。 */
  skipReadOnly: z.boolean().default(true),
})

/** 只读工具：不写不删，跑护栏无意义。 */
const READ_ONLY = new Set(['Read', 'Glob', 'Grep', 'WebFetch', 'WebSearch', 'TodoWrite'])

/** 本地时间 ISO 串，带时区偏移（`2026-12-14T12:50:33.531+08:00`）。
 *  不用 toISOString()：那是 UTC，日志里会比本地时间少 8 小时，与项目其他日志对不上。 */
function localIso(d = new Date()) {
  const pad = (n, w = 2) => String(n).padStart(w, '0')
  const off = -d.getTimezoneOffset()          // 分钟，东八区 = +480
  const sign = off >= 0 ? '+' : '-'
  const abs = Math.abs(off)
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}` +
    `T${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}.${pad(d.getMilliseconds(), 3)}` +
    `${sign}${pad(Math.floor(abs / 60))}:${pad(abs % 60)}`
}

/** 第 4 层审计：一行一次调用，字段对齐 control/guard/post-tool-use.ps1。 */
function auditWrite(projectRoot, payload) {
  try {
    const dir = path.join(projectRoot, 'logs')
    fs.mkdirSync(dir, { recursive: true })
    let brief = ''
    try {
      brief = JSON.stringify(payload.tool_input ?? {})
      if (brief.length > 300) brief = brief.slice(0, 300)
    } catch {
      brief = ''
    }
    const rec = { ts: localIso(), tool: payload.tool_name, brief }
    fs.appendFileSync(path.join(dir, 'tool-log.jsonl'), JSON.stringify(rec) + '\n', 'utf8')
  } catch {
    // 记账失败不影响工具调用本身
  }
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

  // 会话开局（2026-12-14）：DSH 没给会话启动钩子，就用「本进程第一次工具调用」代替，
  // 每进程只跑一次且不阻塞——开局脚本只读几份文件、最多再记一条快线。
  let sessionStarted = false
  const sessionScript = path.join(path.dirname(hookScript), 'session-start.ps1')
  function startSessionOnce() {
    if (sessionStarted) return
    sessionStarted = true
    if (!fs.existsSync(sessionScript)) return
    try {
      const child = require('node:child_process').spawn(
        'pwsh',
        ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', sessionScript],
        { cwd: projectRoot, detached: true, stdio: 'ignore', windowsHide: true },
      )
      child.on('error', () => {})
      child.unref()
    } catch (err) {
      ctx.logger?.warn?.(`[dsh-dispatch-team-guard] 开局脚本没跑起来：${String(err)}`)
    }
  }

  const disposer = ctx.on('tools/pre-execute', async (exec, next) => {
    // 会话开局：本进程第一次工具调用就当「会话开始」（DSH 侧没有稳定的 session-start 事件），
    // 只跑一次；是否记快线由 session-start.ps1 的 6 小时闸自己判断。
    startSessionOnce()

    const payload = toHookPayload(exec)

    // 第 4 层：先记账（拦不拦都记，审计不能因为被拒而缺行）
    if (config.audit !== false) auditWrite(projectRoot, payload)

    // 只读工具不跑护栏：判定逻辑对它们只会放行，白付一次进程启动
    if (config.skipReadOnly !== false && READ_ONLY.has(payload.tool_name)) return next()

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
