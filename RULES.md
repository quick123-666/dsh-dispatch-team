# RULES.md —— 护栏规则的唯一真相源

> **这份文件是规则本体。** `control/guard/pre-tool-use.ps1` 在每次工具调用前读它、
> 按它判定、命中就拒绝（exit 2）。改规则 = 改这个文件，**不要去改 .ps1**。
>
> 判定逻辑只有一份，就在这里。护栏脚本只是执行器。
>
> 另：写入**路径**白名单（根外允许哪些目录、保护路径有哪些）在
> `control/write-scope.json`——那是配置不是规则，所以分开住。

---

## 怎么读这份文件

文件里有一块 json 围栏标记的**机读区**。护栏只认那块——
也就是两行 HTML 注释（开头带 `rules:begin`、结尾带 `rules:end`）之间的内容，
围栏可有可无。围栏外面是人读的说明，改坏了护栏也不认，但人会读到。

> ⚠️ 说明文字里**不要**照抄那两行注释的原文，也**不要**写出 json 围栏标记——
> 护栏按行首精确匹配围栏，正文里混进一模一样的字符串会让它抓错位置
> （本机踩过两次：一次抓到说明里的注释，长度 5 字符、解析出 0 条规则；
> 一次抓到说明里的围栏，破坏测试落在正文，真实 JSON 没坏，判据假绿）。

---

## 三类规则

| kind | 查什么 | 什么时候查 |
|---|---|---|
| `command`（默认） | **整包**工具载荷（命令藏在任何字段里都算） | 每次工具调用 |
| `content` | **被写入文件的内容** | 只对 `fileMatch` 命中的文件类型 |
| `content` + `appliesTo: "read"` | 读文件时也查（防「先写坏再读」） | 每次读写 |

**字段**

| 字段 | 含义 |
|---|---|
| `id` | 规则号。会出现在拒绝原因的方括号里，如 `[R1-destructive]`、`[C1-stdin-hang]` |
| `kind` | `command`（默认）/ `content` |
| `pattern` | 正则 |
| `why` | 一句话原因，出现在拒绝信息里 |
| `appliesTo` | `all` = 所有工具；`write` = 只对写类工具（Write/Edit/MultiEdit/NotebookEdit） |
| `fileMatch` | 只对 `content` 类：文件名匹配（glob）。省略 = 任何文件 |

**C 系列的编号含义**：`C` = crash class（会导致崩溃/挂死/静默失效的大错误）。
每条都对应一次真实事故，有实测读数，写在下面的表里。

---

## 规则表

<!-- rules:begin -->
```json
{
  "version": 3,
  "updated": "2026-12-13",
  "rules": [
    {
      "id": "R1-destructive",
      "kind": "command",
      "pattern": "rm\\s+-rf|Remove-Item\\s+.*-Recurse.*-Force|del\\s+/[sf]|format\\s+[a-z]:|Clear-Disk",
      "why": "高危删除/格式化",
      "appliesTo": "all"
    },
    {
      "id": "R2-git-force",
      "kind": "command",
      "pattern": "git\\s+push\\s+.*--force|git\\s+reset\\s+--hard",
      "why": "强推/硬重置会丢历史",
      "appliesTo": "all"
    },
    {
      "id": "R3-pipe-exec",
      "kind": "command",
      "pattern": "curl[^\\|]*\\|\\s*(ba)?sh|iwr[^\\|]*\\|\\s*iex|Invoke-Expression",
      "why": "管道执行远端脚本",
      "appliesTo": "all"
    },
    {
      "id": "R4-db-drop",
      "kind": "command",
      "pattern": "DROP\\s+(TABLE|DATABASE)|TRUNCATE\\s+TABLE",
      "why": "破坏性 SQL",
      "appliesTo": "all"
    },
    {
      "id": "R5-system",
      "kind": "command",
      "pattern": "reg\\s+delete|bcdedit|Set-ExecutionPolicy\\s+Unrestricted\\s+-Scope\\s+LocalMachine|schtasks\\s+/delete|Unregister-ScheduledTask|Disable-ScheduledTask|Stop-ScheduledTask",
      "why": "改系统设置 / 删停计划任务（Register/Set/Enable-ScheduledTask 不拦：改排期是日常工作，拦了就没人能调巡检时间）",
      "appliesTo": "all"
    },
    {
      "id": "R6-secret",
      "kind": "command",
      "pattern": "\\.ssh\\\\id_|\\.dsh\\\\\\.credentials|SILICONFLOW_API_KEY\\s*=|MINIMAX.*KEY\\s*=",
      "why": "读取或写入密钥",
      "appliesTo": "all"
    },
    {
      "id": "C1-stdin-hang",
      "kind": "content",
      "fileMatch": "*.ps1",
      "pattern": "\\[Console\\]::In\\.ReadToEnd\\(\\)|OpenStandardInput\\(\\)\\.ReadToEnd\\(\\)|\\.StandardInput\\.ReadToEnd\\(\\)",
      "why": "无超时读 stdin 会永久阻塞：父进程开着 stdin 不写数据时，脚本挂住不返回（实测两次把会话卡死超 2 分钟，stop.ps1 无管道调用 100% 挂住）。要读就用带超时的异步读（ReadToEndAsync + Wait(ms)），或只认 $input",
      "appliesTo": "write"
    },
    {
      "id": "C2-param-binding",
      "kind": "content",
      "fileMatch": "*.ps1",
      "pattern": "\\[ValidateSet\\(|\\[Parameter\\([^\\)]*Mandatory\\s*=\\s*\\$?true",
      "why": "参数绑定阶段抛错：ValidateSet/Mandatory 在脚本体一行没执行时就抛，退出码由 PowerShell 定（实测 1/2 浮动）；Mandatory 还会转成交互式提问，把自动化调用和计划任务挂死。校验必须放在脚本体里",
      "appliesTo": "write"
    },
    {
      "id": "C3-no-explicit-exit",
      "kind": "content",
      "fileMatch": "*.ps1",
      "pattern": "(?s)\\bthrow\\b(?!.*\\bexit\\b)",
      "why": "只 throw 不显式 exit N，$LASTEXITCODE 不会被写，自动化脚本读不到成败（只能靠 stdout 有没有符号，那是拿文本匹配当退出码）。自定退出码的脚本末尾必须统一 exit $code",
      "appliesTo": "write"
    },
    {
      "id": "C4-codepage-decode",
      "kind": "content",
      "fileMatch": "*.ps1",
      "pattern": "Get-Content\\s+[^\\)]*\\)\\s*\\|\\s*pwsh|Out-String\\)|\\$input\\s*\\|\\s*Out-String",
      "why": "按控制台代码页（本机 GBK）解码文本：路径里有中文会被解成乱码，双字节解码还会吃掉一个反斜杠（\\\\memory → \\memory）→ JSON 报 Bad JSON escape sequence。读 stdin 必须自己按 UTF-8 解码（OpenStandardInput + UTF8Encoding），读文件要 -Encoding UTF8",
      "appliesTo": "write"
    },
    {
      "id": "C5-silent-failopen",
      "kind": "content",
      "fileMatch": "*.ps1",
      "pattern": "catch\\s*\\{[^}]*exit\\s+0",
      "why": "解析失败 catch 之后无条件 exit 0 = 静默放行：载荷乱码/格式变了/规则文件坏了，整条护栏全体放假（实测中文路径下护栏对 <KNOWLEDGE_BASE>\\9-Templates\\Agent团队脚手架 完全失效）。写类必须 fail-closed 判 deny",
      "appliesTo": "write"
    },
    {
      "id": "C6-duplicate-rule-source",
      "kind": "content",
      "fileMatch": "*.ps1",
      "pattern": "\\$rules\\s*=\\s*@\\(|\\$rules\\s*=\\s*@\\s*\\(",
      "why": "把规则硬编码进脚本 = 制造第二份真相，必然漂移（2026-12-10 反复踩：规则散在 .claude/hooks、.ps1、文档三处）。规则只住 RULES.md，脚本只做执行器",
      "appliesTo": "write"
    },
    {
      "id": "C7-root-level-off-by-one",
      "kind": "content",
      "fileMatch": "*.ps1",
      "pattern": "(?<!Split-Path\\s+-Parent\\s+\\()Split-Path\\s+-Parent\\s+\\$PSScriptRoot",
      "why": "根定位少一级：护栏住在 control\\guard\\ 下，要往上两级（Split-Path 两次）才是项目根。少一级时 .ssh 被判成 [R9-outside] 而不是 [R8-protected]（R8 保护路径优先级更高），判定整个错位",
      "appliesTo": "write"
    },
    {
      "id": "C8-no-failclosed-on-guard",
      "kind": "content",
      "fileMatch": "*.mjs",
      "pattern": "catch\\s*\\([^)]*\\)\\s*\\{\\s*return\\s+next\\(\\)",
      "why": "护栏自己崩了就 next() 放行 = 静默失效。护栏异常必须记日志**并按 deny 处理写类调用**；宁可误拦，不可漏拦",
      "appliesTo": "write"
    },
    {
      "id": "R10-revert-unapproved",
      "kind": "command",
      "pattern": "Copy-Item[^|]*(_snapshots|\\\\.bak-\\\\d{8})|sync\\\\.ps1[^|]*(-Apply[^|]*-Force|-Force[^|]*-Apply)|git\\\\s+checkout\\\\s+(--|\\\\.)|robocopy\\\\s+[^|]*_snapshots",
      "why": "未经批准的回退/覆盖：用快照或旧备份盖现有产物、force 同步盖掉较新副本、git 硬回退。回退必须走 tools\\\\revert.ps1 并带用户原话批准；豆包桌面不跑本钩子时，由 run.ps1 的 M7（哈希倒退）事后核",
      "appliesTo": "all"
    }
  ]
}
```
<!-- rules:end -->

---

## 逐条说明

### R 系列 · 命令级（拦你不能干的命令）

| 规则 | 拦什么 | 例子 |
|---|---|---|
| **R1-destructive** | 高危删除 / 格式化 / 清盘 | `rm -rf`、`Remove-Item -Recurse -Force`、`format c:`、`Clear-Disk` |
| **R2-git-force** | 强推 / 硬重置（丢历史） | `git push --force`、`git reset --hard` |
| **R3-pipe-exec** | 管道执行远端脚本 | `curl x \| bash`、`iwr x \| iex`、`Invoke-Expression` |
| **R4-db-drop** | 破坏性 SQL | `DROP TABLE`、`TRUNCATE TABLE` |
| **R5-system** | 改系统设置 / 删停计划任务 | `reg delete`、`bcdedit`、`Set-ExecutionPolicy Unrestricted -Scope LocalMachine`、`schtasks /delete`、`Unregister-ScheduledTask`、`Disable-ScheduledTask`、`Stop-ScheduledTask`（`Register`/`Set`/`Enable-ScheduledTask` 放行） |
| **R6-secret** | 碰密钥 | `.ssh\id_`、`.dsh\.credentials`、`*_API_KEY=` |
| **R10-revert-unapproved** | 未经批准的回退 / 覆盖 | `Copy-Item … _snapshots`、`Copy-Item … .bak-2026xxxx`、`sync.ps1 -Apply -Force`、`git checkout --`、`robocopy … _snapshots`。回退只走 `tools\revert.ps1`（带用户原话）；豆包桌面不跑本钩子，由 `run.ps1` 的 M7 事后核 |

### C 系列 · 代码级（拦会让东西崩掉的写法）

**这些不是「命令危险」，是「这么写会崩」。每条都对应一次真实事故。**

| 规则 | 崩在哪 | 实测读数（来源） |
|---|---|---|
| **C1-stdin-hang** | 无超时读 stdin → 永久阻塞 | 会话卡死超 2 分钟 ×2；`stop.ps1` 无管道 100% 挂住（2026-12-10 19:50） |
| **C2-param-binding** | `ValidateSet`/`Mandatory` 在参数绑定阶段抛错 | 退出码实测 1/2 浮动；`Mandatory` 无参数时转交互提问，挂死计划任务（2026-12-10 19:26） |
| **C3-no-explicit-exit** | 只 throw 不 exit → `$LASTEXITCODE` 空 | 自动化脚本读不到成败，只能靠 stdout 有没有「✔」（2026-12-10 19:05）。判定是条件式：`throw` 之后全文没有 `exit` 才拦，`catch { throw }` + 末尾 `exit $code` 放行（2026-12-11 修） |
| **C4-codepage-decode** | 按 GBK 解码 → 中文路径坏转义 | `\\memory` → `\memory`，JSON 报 Bad JSON escape sequence（2026-12-11 00:1x） |
| **C5-silent-failopen** | catch 后无条件 exit 0 → 静默放行 | 中文路径下护栏对库内模板**完全失效**（2026-12-11 00:1x） |
| **C6-duplicate-rule-source** | 规则硬编码进脚本 → 第二份真相 | 规则散在三处反复漂移（2026-12-10 23:4x） |
| **C7-root-level-off-by-one** | 根定位少一级 → 判定错位 | `.ssh` 被判 R9 而非 R8（2026-12-10 23:4x） |
| **C8-no-failclosed-on-guard** | 护栏自己崩了就放行 → 静默失效 | 同 C5 的病根在插件侧（2026-12-11） |

> **C4 / C5 现在在护栏自己身上已经修好了**（护栏按 UTF-8 解码、写类 fail-closed）。
> 但规则留着是为了**防止它们再回来**——修好一处不等于不会再犯。

### 第 4 层：路径白名单（R8 / R9）不在这块 JSON 里

R8（保护路径拒写）和 R9（项目根外拒写）**不是模式匹配**，是路径判定，
规则内容在 `control/write-scope.json`（`deny` / `allowAbsolute` / `allowUnderDeny`）。
`allowUnderDeny` 是 deny 的豁免层：agent 自己的工作区在 `AppData\Local\...\User Data\**` 下，
不豁免就等于接线后连自己的技能文件都改不了（2026-12-11 部署前修）。
护栏脚本读这份文件做路径判定，命中照样 exit 2。

### 其余编号（R 系列 / C 系列之外的）

**护栏会用到的编号不止 rules 数组里那 14 条。** 完整登记如下——
查「这个编号是哪来的」时看这张表，不要只看机读区：

| 编号 | 属于哪一层 | 含义 | 配置/实现在哪 |
|---|---|---|---|
| **R8-protected** | 第 2 层（路径判定） | 拒写保护路径（`.ssh`/`.dsh`/`.git`/`Windows`/`Program Files`/`AppData`…）；`allowUnderDeny` 里的 agent 工作区除外 | `control/write-scope.json` 的 `deny` / `allowUnderDeny` 数组；判定在 `pre-tool-use.ps1` |
| **R9-outside** | 第 3 层（项目边界） | 拒写项目根之外的路径 | `control/write-scope.json` 的 `allowAbsolute`；判定在 `pre-tool-use.ps1` |
| **R9-badpath** | 第 3 层（项目边界） | 写路径解析不了（非法路径）→ 拒 | `pre-tool-use.ps1` 的路径解析段 |
| **R0-rules-unreadable** | 护栏内部错误码 | 规则本体读不出来 → 写类调用 fail-closed 拒 | `pre-tool-use.ps1` 的 `Read-RuleSet` |
| **R0-bad-payload** | 护栏内部错误码 | 工具载荷解析不了（多半编码不对）→ 写类调用拒 | `pre-tool-use.ps1` 的载荷解析段 |
| **R0-bad-pattern** | 护栏内部错误码 | 某条规则的正则非法 → 跳过该条并记一行 | `pre-tool-use.ps1` 的规则遍历段 |

> **口径（写死，别临场发挥）**：
> - **rules 数组只放 R1–R6 + C1–C8**（共 14 条）。
> - **其余编号一律进上面这张表**，包括 R8 / R9 / R0-*。
> - 出现新编号时**必须**同时登记到这里，否则判据⑦（引用型断言可定位）不过。
> - R0-* 是护栏**自身出错**时的编号，不是"拦住了什么"的编号——
>   它们出现在 stderr 里表示护栏有问题，而不是某条规则命中了。

---

## 改规则的规矩

1. **只改这份文件。** 改 `.ps1` 里的正则 = 制造第二份真相，必然漂移。
2. **改完必跑判据**：`node dsh-plugin\verify-guard.mjs` —— 退出码 0 才算完。
3. **改判据要重冻结。** 判据是冻结卷，改用例等于改考卷，得重跑判别力自检。
4. **一条规则一行 JSON 对象**，不要合并、不要写注释（JSON 不认注释）。
5. **正则要双反斜杠**：`\s` 写成 `\\s`（JSON 字符串里 `\s` 是非法转义）。
6. **C 系列加新条目前先查事故账**：没有真实事故、没有实测读数的，不许加——
   否则这表会退化成「我觉得应该防」，跟 AGENTS.md 里的软约束没区别。

---

## 这份文件管不管得住自己

**管的是「模型不该做的事」，管不了「模型忘了不遵守」。**

护栏在机制层：工具调用和执行之间有一道闸，脚本说不行，工具就**根本没跑**。
所以这份文件里的每一条都是**必然拦下**，不是「模型自觉」。

代价：**护栏必须装进宿主才生效。**
判定逻辑在本仓（`control/guard/pre-tool-use.ps1`），接线在
`dsh-plugin/`（挂 `tools/pre-execute`）。装没装看宿主插件列表——
没装就是死代码，规则写得再对也不拦。

判据：`node dsh-plugin\verify-guard.mjs` 全绿 = 规则本身没写错。
宿主里真拦 = 还要装插件 + 实测。
