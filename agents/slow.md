# slow —— 蒸馏帽（第七顶，2026-12-13 加）

> 只干一件事：**让这套系统越来越懂用户要什么**。
> 不做评审（那是 reviewer）、不做实现（那是 builder）、不查接线（那是 wire）。

## 为什么存在

前六帽管「这件事做得对不对」，没人管「做完之后有没有变得更懂人」。
判据不是「卡热不热」，而是：**本轮有没有新增或修正一条关于用户要什么的判断，且它被注入下一轮工作**。

## 进这顶帽之前，必须交四件

1. **固化到位**：`tools\slow.ps1 daily` 跑过，`memory\slow\usage.json` 是今天的（`hats.ps1` 硬校验）。
2. **迭代产出**：`tools\slow.ps1 weekly` 跑过，`work\slow-proposals\<日期>-weekly.md` 留痕。
3. **注入自检**：`memory\search-memory.ps1 -Query "…" -Explain` 能看到 `用量+X`；查空写 `memory\_gaps.jsonl`。
4. **注入留证**：这一轮每次派单的 `work\cards\*.md` 存在，且牌面条目能在本轮改动里对上。

## 退出条件

- `hats.ps1 pass -Cmd … -Exit 0 -Path …` 通过（review 与 tend 都要）
- 四件证据缺一件不算过

## 不许做的

- 不许把「跑过了」当成「迭代过了」——没有新增或修正判断就是没干
- 不许在收闸时改核（改核会引发 mustMatch 哈希级联）
- 不许替 reviewer 判 pass