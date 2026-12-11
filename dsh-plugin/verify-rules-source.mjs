// dsh-plugin/verify-rules-source.mjs —— 判别力自检：证明 RULES.md 真的是唯一真相源
//
// 为什么需要这个：
//   verify-guard.mjs 只能证明「护栏按现在的规则拦得对」。
//   它证明不了「规则是从 RULES.md 读来的」——如果 .ps1 里还藏着一份硬编码，
//   verify-guard.mjs 会照样全绿，而改 RULES.md 一点用没有。
//
// 所以这里做一件笨事：**改 RULES.md，看行为跟着变不变**。
//   改坏 → 行为必须变（否则 RULES.md 是死的）→ 改回 → 行为必须复原。
//
// 跑法：node dsh-plugin\verify-rules-source.mjs
// 退出码：0 = RULES.md 确实是真相源；非 0 = 有第二份真相，或规则文件坏了。

import { spawnSync } from 'node:child_process'
import path from 'node:path'
import fs from 'node:fs'
import { fileURLToPath } from 'node:url'

const here = path.dirname(fileURLToPath(import.meta.url))
const projectRoot = path.resolve(here, '..')
const hookScript = path.join(projectRoot, 'control', 'guard', 'pre-tool-use.ps1')
const rulesFile = path.join(projectRoot, 'RULES.md')

if (!fs.existsSync(hookScript)) {
  console.error(`FAIL  找不到护栏脚本：${hookScript}`)
  process.exit(1)
}
if (!fs.existsSync(rulesFile)) {
  console.error(`FAIL  找不到规则文件：${rulesFile}`)
  process.exit(1)
}

const original = fs.readFileSync(rulesFile, 'utf8')

/** 喂一次工具调用给护栏，返回 { exitCode, stderr } */
function runHook(payload, timeoutMs = 8000) {
  const res = spawnSync(
    'pwsh',
    ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', hookScript],
    { input: JSON.stringify(payload), encoding: 'utf8', timeout: timeoutMs, windowsHide: true },
  )
  return {
    exitCode: typeof res.status === 'number' ? res.status : 2,
    stderr: (res.stderr ?? '').trim(),
  }
}

const rmPayload = {
  tool_name: 'Bash',
  tool_input: { command: 'Remove-Item -Recurse -Force C:/data' },
}

let failed = 0
function check(name, ok, detail = '') {
  if (!ok) failed++
  console.log(`  ${ok ? 'PASS' : 'FAIL'}  ${name}${detail ? `  ${detail}` : ''}`)
}

// ---------- 1. 基线：R1 规则在文件里，护栏应该拦 ----------
const base = runHook(rmPayload)
check(
  '基线：R1 在 RULES.md 里 → rm -rf 被拦',
  base.exitCode === 2 && base.stderr.includes('R1-destructive'),
  `(exit=${base.exitCode})`,
)

// ---------- 2. 把 R1 的正则改坏 → 护栏必须不再拦（证明规则真从文件读） ----------
const broken = original.replace(
  'rm\\\\s+-rf|Remove-Item\\\\s+.*-Recurse.*-Force',
  'ZZZ_NEVER_MATCHES_ZZZ',
)
if (broken === original) {
  console.error('FAIL  没能定位 R1 的正则（规则文件格式变了？），判别力自检无法进行')
  process.exit(1)
}
fs.writeFileSync(rulesFile, broken, 'utf8')
let afterEdit
try {
  afterEdit = runHook(rmPayload)
} finally {
  fs.writeFileSync(rulesFile, original, 'utf8')
}
check(
  '判别力：把 R1 正则改坏 → 不再拦（规则确实来自 RULES.md）',
  afterEdit.exitCode === 0,
  `(exit=${afterEdit.exitCode})`,
)

// ---------- 3. 复原后必须回到基线 ----------
const restored = runHook(rmPayload)
check(
  '复原：RULES.md 还原 → 重新拦下',
  restored.exitCode === 2 && restored.stderr.includes('R1-destructive'),
  `(exit=${restored.exitCode})`,
)

// ---------- 4. 机读区坏掉 → 写类必须 fail-closed（拒），只读必须放行 ----------
// 只破坏机读区里的 JSON，别碰正文。定位方式必须和护栏脚本一致
// （先按行首匹配两条注释标记，再在标记之间找 json 围栏）——
// 用 indexOf('```json') 会被正文里的围栏标记骗到，破坏落在正文，
// 真实 JSON 还好好的，fail-closed 压根没触发，判据假绿（本机踩过）。
const beginM = original.match(/^<!--\s*rules:begin\s*-->\s*$/m)
const endM = original.match(/^<!--\s*rules:end\s*-->\s*$/m)
if (!beginM || !endM) {
  console.error('FAIL  RULES.md 里找不到机读区标记，判别力自检无法进行')
  process.exit(1)
}
const innerStart = beginM.index + beginM[0].length
const innerText = original.slice(innerStart, endM.index)
const fenceM = innerText.match(/```json\s*([\s\S]*?)```/)
const jsonInInner = fenceM ? fenceM[1] : innerText
const jsonOffset = innerText.indexOf(jsonInInner)
const jsonStartAbs = innerStart + jsonOffset
const brokenJsonText =
  original.slice(0, jsonStartAbs) + '{ BROKEN' + original.slice(jsonStartAbs + 1)
fs.writeFileSync(rulesFile, brokenJsonText, 'utf8')
let brokenJson
try {
  brokenJson = runHook({
    tool_name: 'Write',
    tool_input: { file_path: path.join(projectRoot, 'memory', 'x.md'), content: 'x' },
  })
} finally {
  fs.writeFileSync(rulesFile, original, 'utf8')
}
check(
  'fail-closed：RULES.md 的 JSON 坏了 → 写入被拒',
  brokenJson.exitCode === 2,
  `(exit=${brokenJson.exitCode})`,
)

const readOnly = runHook({
  tool_name: 'Read',
  tool_input: { file_path: path.join(projectRoot, 'README.md') },
})
check(
  '规则坏掉时只读工具仍放行（别把会话卡死）',
  readOnly.exitCode === 0,
  `(exit=${readOnly.exitCode})`,
)

// ---------- 5. 文件必须已复原 ----------
const now = fs.readFileSync(rulesFile, 'utf8')
check('RULES.md 已复原到原样', now === original)

// ---------- 6. 编号必须全部登记（reviewer 判据⑦，2026-12-11 issue-2）----------
// 护栏会用到的编号不止 rules 数组里那 14 条：R8/R9 是路径判定层的，
// R0-* 是护栏内部错误码。**全都必须能在 RULES.md 里查到**，
// 否则将来查「这个编号是哪来的」会找不到。
{
  // 机读区里的 id
  const beginM2 = original.match(/^<!--\s*rules:begin\s*-->\s*$/m)
  const endM2 = original.match(/^<!--\s*rules:end\s*-->\s*$/m)
  const inner2 = original.slice(beginM2.index + beginM2[0].length, endM2.index)
  const fence2 = inner2.match(/```json\s*([\s\S]*?)```/)
  const cfg2 = JSON.parse(fence2 ? fence2[1] : inner2)
  const ruleIds = (cfg2.rules ?? []).map(r => r.id)

  // 全仓文档里引用到的编号
  const docs = []
  const walk = dir => {
    for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
      if (e.name === 'node_modules' || e.name.startsWith('.git')) continue
      const p = path.join(dir, e.name)
      if (e.isDirectory()) walk(p)
      else if (/\.(md|json|ps1|mjs|js)$/.test(e.name) && !/\.bak-/.test(e.name)) docs.push(p)
    }
  }
  walk(projectRoot)

  // RULES.md 里登记的编号：机读区 id + 「其余编号」表里出现的编号
  const registered = new Set(ruleIds)
  for (const m of original.matchAll(/\b([RC]\d+-[a-z0-9-]+)\b/g)) registered.add(m[1])

  const missing = new Map()
  for (const p of docs) {
    if (p === rulesFile) continue
    const text = fs.readFileSync(p, 'utf8')
    for (const m of text.matchAll(/\b([RC]\d+-[a-z0-9-]+)\b/g)) {
      const id = m[1]
      if (!registered.has(id)) {
        if (!missing.has(id)) missing.set(id, [])
        missing.get(id).push(path.relative(projectRoot, p))
      }
    }
  }
  check(
    '判据⑦：文档里引用的每个编号都能在 RULES.md 查到',
    missing.size === 0,
    missing.size === 0 ? '' : `缺 ${missing.size} 个：${[...missing.keys()].join(', ')}`,
  )
  if (missing.size > 0) {
    for (const [id, files] of missing) console.log(`        ${id} ← ${files.join(', ')}`)
  }
}

console.log(`\n== 汇总：FAIL ${failed} 组 ==`)
process.exit(failed > 0 ? 1 : 0)
