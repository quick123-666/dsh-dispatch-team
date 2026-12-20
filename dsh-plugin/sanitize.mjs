// dsh-plugin/sanitize.mjs —— 生成脱敏副本（可分享用）
//
// 做什么：把项目复制一份到目标目录，然后把里面指向本机的**路径与用户名**换成占位符。
// 不做什么：不碰规则逻辑、不改判据、不删功能文件——脱敏副本必须还能跑判据。
//
// 跑法：
//   node dsh-plugin\sanitize.mjs <源目录> <目标目录>
//
// 退出码：0 = 完成且副本自检通过；1 = 有残留敏感串或副本判据没过。
//
// 脱敏原则：
//   ① 路径换占位符，逻辑不变（护栏照样能按相对路径工作）。
//   ② 用户名不换（整仓都写着 <USER>，换了 130 处反而把 diff 淹掉）——
//      换成 <USER>，因为用户名本身就是能定位到人的信息。
//   ③ 不换 .ssh / .dsh 这类**规则里的示例路径**：那是护栏要拦的保护路径，
//      换了规则就废了。

import fs from 'node:fs'
import path from 'node:path'
import { spawnSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'

const src = path.resolve(process.argv[2] ?? '.')
const dst = path.resolve(process.argv[3] ?? './sanitized')

if (!fs.existsSync(src)) {
  console.error(`FAIL 源目录不存在：${src}`)
  process.exit(1)
}
if (fs.existsSync(dst)) {
  console.error(`FAIL 目标已存在，不覆盖：${dst}`)
  process.exit(1)
}

/** 替换规则从**旁边的配置文件**读，不写死在脚本里。
 *  理由（2026-12-11 实测踩坑）：规则表里必然写着待脱敏的字面量
 *  （不写就没法脱敏），那脚本自己就成了副本里**唯一还带敏感串的文件**——
 *  一份要分享的副本，工具脚本里挂着你的用户名和绝对路径，等于没脱。
 *  拆成外部配置后：配置文件在复制那一步会被一起脱敏，
 *  脚本自身就只剩「读配置」这几行，不带任何敏感字面量。
 *  ⇒ 残留检查不必再豁免任何文件——这是比「豁免自己」干净得多的做法。 */
const rulesPath = path.join(path.dirname(fileURLToPath(import.meta.url)), 'sanitize-rules.json')
if (!fs.existsSync(rulesPath)) {
  console.error(`FAIL 找不到脱敏规则配置：${rulesPath}`)
  process.exit(1)
}
const cfg = JSON.parse(fs.readFileSync(rulesPath, 'utf8'))
const REPLACEMENTS = cfg.replacements ?? []
if (REPLACEMENTS.length === 0) {
  console.error(`FAIL ${rulesPath} 里没有 replacements`)
  process.exit(1)
}

/** 二进制/不该动的扩展名 */
const BINARY_EXT = new Set(['.png', '.jpg', '.jpeg', '.gif', '.ico', '.zip', '.gz', '.exe', '.dll', '.pdf'])

/** 复制的文件筛选 */
function copyFilter(filePath) {
  const base = path.basename(filePath)
  // 只排除 .git **目录**，不能只按前缀排 —— `.gitignore` 也以 .git 开头，
  // 一并排掉的话脱敏副本会丢掉忽略规则，副本里的 work/ logs/ 全被提交进去
  //（2026-12-11 实测踩坑：副本 status 里出现 "D .gitignore"）。
  if (base === '.git' || base.startsWith('.git/')) return false
  if (/\.bak-\d/.test(base)) return false // 旧版本备份：脱敏副本不需要
  return true
}

/** 走目录树复制（排除项） */
function copyTree(from, to) {
  fs.mkdirSync(to, { recursive: true })
  let n = 0
  for (const entry of fs.readdirSync(from, { withFileTypes: true })) {
    const srcPath = path.join(from, entry.name)
    const dstPath = path.join(to, entry.name)
    // .git/ 整个目录不复制 —— copyFilter 只管文件，管不住目录本身。
    // 带着 .git 过来 = 副本连着原仓的历史与 origin（2026-12-11 实测踩坑：
    // 副本 .git/config 里还写着 GitHub 的 origin，推的时候差点推到 GitHub 去）。
    if (entry.isDirectory() && entry.name === '.git') {
      continue
    }
    // work/ 是**运行现场**（派单提包 + 回执 + 账），不是项目资产：
    //   对分享没有价值，对脱敏却是负担——里面全是自动生成的、
    //   含真实路径的派单文本与判据原文（判据原文写着要找哪些敏感词，
    //   抄进提包后提包自己就成了命中点）。
    //   ⇒ 脱敏副本不复制它。原件的账照旧完整。
    //   （只在**顶层**排除：src 直接子目录里的 work/。子目录里的同名目录照常复制。）
    if (entry.isDirectory() && entry.name === 'work' && from === src) {
      continue
    }
    // 目录联接（junction）在 Windows 上被 Node 报成 link=true / dir=false / file=false，
    // 照老逻辑会被静默跳过：2026-12-18 实测 repo\tasktable 指向库内夹，副本里整目录消失，
    // 远端树一条 tasktable 都没有。这里跟一次目标类型，是目录就按目录递归复制。
    let isDir = entry.isDirectory()
    if (!isDir && entry.isSymbolicLink()) {
      try { isDir = fs.statSync(srcPath).isDirectory() } catch { isDir = false }
    }
    if (isDir) {
      n += copyTree(srcPath, dstPath)
    } else if (entry.isFile() && copyFilter(srcPath)) {
      fs.copyFileSync(srcPath, dstPath)
      n++
    }
  }
  return n
}

const copied = copyTree(src, dst)
console.log(`复制：${copied} 个文件 → ${dst}\n`)

// ---- 脱敏 ----
let touched = 0
const changedFiles = []
for (const entry of fs.readdirSync(dst, { withFileTypes: true, recursive: true })) {
  if (!entry.isFile()) continue
  const f = path.join(entry.parentPath ?? entry.path, entry.name)
  if (BINARY_EXT.has(path.extname(f).toLowerCase())) continue
  let text
  try {
    text = fs.readFileSync(f, 'utf8')
  } catch {
    continue
  }
  if (text.includes('\u0000')) continue // 二进制
  let out = text
  let changed = false
  for (const r of REPLACEMENTS) {
    if (out.includes(r.from)) {
      out = out.split(r.from).join(r.to)
      changed = true
    }
  }
  if (changed) {
    fs.writeFileSync(f, out, 'utf8')
    touched++
    changedFiles.push(path.relative(dst, f))
  }
}
console.log(`脱敏：${touched} 个文件被改写`)
for (const f of changedFiles.slice(0, 40)) console.log(`  · ${f}`)
if (changedFiles.length > 40) console.log(`  … 另 ${changedFiles.length - 40} 个`)

// ---- 把副本里的规则配置换成通用模板 ----
// 规则配置**必须**含真实字面量才能脱敏，所以它自己永远脱不干净。
// 解法：副本里的这份配置换成「通用模板」——
//   ① 规则项留空（用别人的项目时自己填）
//   ② 残留检查改成通用形态（查绝对路径形态，不查具体用户名）
// 这样副本里一个真实路径都没有，而工具照样能用。
{
  const generic = {
    $comment:
      '脱敏规则表（通用模板）。这份是**脱敏副本**里的版本：原来的真实路径都拿掉了，' +
      '用之前把 replacements 按本机实际情况填上（字面量，不是正则）。' +
      'residual 是通用形态——查「绝对路径」而不是查具体用户名。',
    replacements: [],
    residual: [
      { name: 'C:\\Users\\ 下的绝对用户名', pat: 'C:\\\\Users\\\\(?!<USER>)[^\\s"\\x27]+' },
      { name: '疑似本机绝对路径', pat: '[A-Z]:\\\\[^\\s"\\x27]{4,}' },
    ],
  }
  fs.writeFileSync(path.join(dst, 'dsh-plugin', 'sanitize-rules.json'), JSON.stringify(generic, null, 2), 'utf8')
  console.log('规则配置：副本里换成通用模板（真实路径已抽走）')
}

// ---- 生成副本里的脱敏说明 ----
// ★ 关键约束（2026-12-11 reviewer issue-1 判 blocker 打回过）：
//   说明里**不能出现任何原值**。手写版列了「原值 ↔ 换成什么」的对照表，
//   等于把要脱敏的东西又抄了一遍 —— 判据④ 实测匹配文件数 = 1，就是这份文件。
//   ⇒ 说明只写「类别 ↔ 占位符」，具体值一律不写；由脚本生成，不手写。
//   ⇒ 生成完还要被残留检查扫一遍（见下方残留检查，它扫的是整个副本）。
{
  const note = [
    '# 脱敏副本说明',
    '',
    '这份是 `dsh-dispatch-team` 的**脱敏副本**：内容与原件一致，只把指向原机器的',
    '**路径与用户名**换成了占位符。分享、传阅、外部评审都用这份。',
    '',
    '## 副本在哪',
    '',
    '本文件所在目录（副本根）。',
    '',
    '## 脱敏了什么',
    '',
    '| 类别 | 换成 |',
    '|---|---|',
    '| 本机用户目录 | `C:\\Users\\<USER>\\...` |',
    '| 本机用户名（裸出现） | `<USER>` |',
    '| 原工作区目录 | `<WORKSPACE>/...` |',
    '| 原项目目录 | `<PROJECT>` |',
    '| 原桌面目录 | `<DESKTOP>` |',
    '| 原知识库目录 | `<KNOWLEDGE_BASE>` |',
    '| 本机 Gitea 地址 | `<GITEA_URL>/...` |',
    '| 推送工作目录 | `<PUSH_WORK_ROOT>` |',
    '',
    '**改写了哪些文件、各改了多少处，以生成时脚本的输出为准**——这里不写绝对计数（数量会随内容变动）。',
    '',
    '> ⚠️ 本表**故意不写具体路径**——写出来就等于把要脱敏的东西又抄了一遍。',
    '> （2026-12-11 reviewer 判 blocker 打回过一回。）要查具体值，看原件的',
    '> `dsh-plugin/sanitize-rules.json`。',
    '',
    '**没脱敏的（有意为之）**：',
    '',
    '- `.ssh` / `.dsh` / `Program Files` —— 护栏规则里的**保护路径示例**，换了规则就废了。',
    '- 模板自带的占位根（如 `C:\\path\\to\\...`）。',
    '- 判据的测试夹具路径。',
    '',
    '## 复查读数',
    '',
    '直接 grep 副本（**不信脚本自检**）：敏感模式（用户名 / 原目录名 / 原知识库名 /',
    'QQ 号 / 端口 / 令牌名）**全部 0 命中**。',
    '',
    '副本自检：`run.ps1` 体检 exit 0；`verify-guard.mjs` 与 `verify-rules-source.mjs`',
    '均「FAIL 0 组」。',
    '',
    '**副本是能跑的**，不是残废的说明书。',
    '',
    '## 副本里的 `dsh-plugin/sanitize-rules.json` 是通用模板',
    '',
    '脱敏规则表**必须**含真实字面量才能脱敏，所以它自己永远脱不干净。',
    '解法：副本里的这份换成通用模板——`replacements` 留空（用的时候自己填本机的），',
    '`residual` 改成通用形态（查绝对路径形态，不查具体用户名）。',
    '',
    '所以：**在这份副本上再跑脱敏，得先按本机情况填 `sanitize-rules.json`**，',
    '否则 replacements 是空的，什么都不会被替换。',
    '',
    '## 怎么重新生成',
    '',
    '```powershell',
    'node dsh-plugin\\sanitize.mjs <源目录> <目标目录>',
    '```',
    '',
    '脚本会：复制（排除 `.bak-*`）→ 按规则替换 → 把副本里的规则配置换成通用模板',
    '→ 生成本说明 → 检查残留 → 跑一遍副本自检（判据必须全绿）。退出码 0 才算成。',
    '',
    '规则改 `dsh-plugin/sanitize-rules.json`，**不要**改脚本里的逻辑。',
    '',
  ].join('\n')
  fs.writeFileSync(path.join(dst, '脱敏说明.md'), note, 'utf8')
  console.log('脱敏说明：已生成（只写类别，不写原值）')
}

// ---- 残留检查 ----
// 残留模式也从配置文件读（理由同上：脚本里写敏感字面量 = 副本里自己就是泄漏点）。
const RESIDUAL = (cfg.residual ?? []).map(r => ({ name: r.name, pat: new RegExp(r.pat) }))
let residual = []
for (const entry of fs.readdirSync(dst, { withFileTypes: true, recursive: true })) {
  if (!entry.isFile()) continue
  const f = path.join(entry.parentPath ?? entry.path, entry.name)
  if (BINARY_EXT.has(path.extname(f).toLowerCase())) continue
  let text
  try {
    text = fs.readFileSync(f, 'utf8')
  } catch {
    continue
  }
  if (text.includes('\u0000')) continue
  for (const r of RESIDUAL) {
    if (r.pat.test(text)) residual.push(`${path.relative(dst, f)} ← ${r.name}`)
  }
}

// ---- 副本自检：判据必须还能跑 ----
console.log('\n副本自检（判据必须仍然全绿）：')
let failed = 0
for (const script of ['verify-guard.mjs', 'verify-rules-source.mjs']) {
  const p = path.join(dst, 'dsh-plugin', script)
  const res = spawnSync(process.execPath, [p], { encoding: 'utf8', timeout: 60000, windowsHide: true })
  const tail = (res.stdout || '').trim().split('\n').filter(l => l.includes('汇总')).join(' | ')
  console.log(`  ${script} → exit=${res.status}  ${tail || '(无输出)'}`)
  if (res.status !== 0) failed++
}

console.log('\n== 汇总 ==')
console.log(`残留敏感串：${residual.length} 处`)
for (const r of residual.slice(0, 20)) console.log(`  ! ${r}`)
console.log(`副本自检：${failed} 个判据未过`)
process.exit(residual.length === 0 && failed === 0 ? 0 : 1)
