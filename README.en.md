# dsh-dispatch-team

[简体中文](README.md) | **English**

**One folder, one AI team: a single executor, five role cards, five gates.**

A discipline-oriented workflow skeleton for a single-model executor. It does not spawn multiple agent processes. Instead, the same executor rotates through the role cards `planner → researcher → builder → reviewer → router`, while a dispatcher validates the receipt contract and gate state — turning vague requests into deliverables that are reviewable, auditable, and reversible.

- Runtime: PowerShell 7+ (no Node, Python, or agent host required)
- Status: minimal runnable skeleton, verified locally (see "Known limitations")
- License: not declared yet (see "License")

---

## Contents

- [Why use it](#why-use-it)
- [Core features](#core-features)
- [Workflow](#workflow)
- [Repository layout](#repository-layout)
- [Quick start](#quick-start)
- [Command reference](#command-reference)
- [Receipt contract](#receipt-contract)
- [Configuration](#configuration)
- [Guardrails and rule system](#guardrails-and-rule-system)
- [Known limitations](#known-limitations)
- [Roadmap](#roadmap)
- [Contributing](#contributing)
- [License](#license)
- [References](#references)

---

## Why use it

Handing multi-agent collaboration straight to a single model usually produces the same failure modes: roles exchanging pleasantries, requirements restated three times, deliverables without evidence, and endless retries after a failure. This project takes the opposite order — **close the gates first, then talk about division of labour**:

- A deliverable must come with an openable evidence path; without one, nobody may claim "done".
- Each handoff carries only "conclusion + evidence path", never the full history, so context does not grow into mush.
- A repeated failure twice turns the step to `blocked`; a third attempt is forbidden.
- Missing receipt fields, an unopened gate, or `done=true` without the release gate are all rejected by the dispatcher with exit code `2`.

## Core features

| Feature | Description |
|---|---|
| Single brain, five hats | One executor rotates through role cards; no concurrency, no inter-process messaging |
| Dispatcher | `dispatch.ps1` reads the routing table live, renders the next prompt package, validates the receipt, and advances the run |
| Uniform receipt contract | Six fields plus four gate booleans, fixed shape, machine-checkable |
| Gates first | Plan / entry / work / release / failure gates, with the gate verdict on the first line of `output` |
| Single source of truth | Dangerous commands and crash-class code patterns live only in `RULES.md`; scripts are executors |
| Four-layer write guardrails | Dangerous actions, protected paths, project boundary, full audit |
| Cross-copy verification | `control/copies.json` lists files that must match; `run.ps1` compares hashes |
| Full trail | Routing, dispatch, handoff, tool calls, and session closure each append to `logs/` |

## Workflow

```mermaid
flowchart LR
    A["Request"] --> B{"Route"}
    B -->|hit / fallback| C["planner"]
    C --> F["builder"]
    C -.->|research| E["researcher"]
    E -.-> F
    F --> G["reviewer"]
    G -->|pass| H["close"]
    G -->|send back| F
```

The diagram keeps only the main chain plus two side paths: a failed review returns to `builder`, and `researcher` is inserted on demand. Two stop criteria stay in prose rather than crowding the chart: three failed review rounds escalate to a human, and a third identical failure turns the step to `blocked`. Routing reads `control/routing.md`; closure writes `work/<run>/result.md`.

Every step is executed by the same model. A role card only defines what to read, what to deliver, and what is forbidden at that step. The dispatcher performs mechanical validation; it does not judge content quality.

## Repository layout

```
dsh-dispatch-team/
├── AGENTS.md              Execution checklist: boundaries / gates / musts / prohibitions
├── RULES.md               Single source of truth for guardrail rules (R: commands, C: crash-class code)
├── README.md              Chinese readme
├── README.en.md           This file
├── run.ps1                Entry point: health check + copy consistency + today's goal
├── dispatch.ps1           Dispatcher: new / show / submit / status
├── control/               Control plane
│   ├── routing.md         The only work-to-lane routing table (fallback and stop criteria included)
│   ├── roster.md          Roles and memory namespaces
│   ├── how-we-work.md     Team-level rules
│   ├── memory-model.md    Memory layout and budget
│   ├── write-scope.json   Write allowlist (guardrail layers 3 and 4)
│   ├── copies.json        Copy list and mustMatch criteria
│   └── guard/             Four hook scripts (host-neutral)
├── agents/                Five role cards
├── skills/                Reusable capabilities: research / writing / design
├── playbooks/             Fixed-flow plays: content / product / growth
├── dsh-plugin/            DSH host wiring plugin and verification scripts
├── docs/                  Wiring guide, history and state
├── memory/home.md        Memory core (one line per conclusion)
├── memory/cards/         One file per memory (LLM Wiki style)
├── logs/                  Routing, dispatch, handoff, tool, and session logs (append-only)
└── work/                  Run workspaces (one directory per run, not committed)
```

## Quick start

**Prerequisites**

- PowerShell 7.0 or later (`pwsh`)
- Git (clone and version control only)

**Install and run once**

```powershell
git clone https://github.com/quick123-666/dsh-dispatch-team.git
cd dsh-dispatch-team
pwsh -NoProfile -File .\run.ps1
```

Exit code `0` means the health check passed; any non-zero code lists missing files. The file count changes as the project evolves — **trust the script output**, not numbers written in docs.

**Run one dispatch loop**

```powershell
.\dispatch.ps1 new "Compress a long article into one card"   # route, render step-1 prompt
.\dispatch.ps1 show                                         # who holds the task, which receipt file to write
# after producing the receipt JSON as instructed:
.\dispatch.ps1 submit latest 01-planner.result.json
.\dispatch.ps1 status
```

## Command reference

| Command | Purpose | Main exit codes |
|---|---|---|
| `run.ps1` | Health check, copy hash comparison, today's goal | `0` pass / `1` missing file or copy mismatch |
| `dispatch.ps1 new "<task>"` | Create a run, route it, render the first prompt | `0` / `4` routing table missing |
| `dispatch.ps1 show [id\|latest]` | Show current holder, prompt package, receipt path | `0` / `2` run not found |
| `dispatch.ps1 submit <id> <receipt>` | Validate contract and gates, advance the run | `0` / `2` invalid / `3` human needed |
| `dispatch.ps1 status` | List all runs with rounds | `0` |

**Exit code semantics**

| Code | Meaning |
|---|---|
| `0` | Success (including advancing to the next step) |
| `1` | Usage error (missing argument, unknown command) |
| `2` | Invalid input (missing receipt field, illegal `status`, missing `gates`, unopened gate, `plan=false` with `ok`, `done` without release gate) |
| `3` | Run not finished (`waiting_human` / `escalated`), human must take over |
| `4` | Missing environment piece (`control/routing.md` absent or unparsable) |

Judge success by exit codes, not by checkmarks in stdout.

## Receipt contract

Every role returns the same shape: six fields plus three gate booleans.

```json
{
  "status": "ok",
  "output": "gates plan✔ entry✔ work✔ release✔",
  "evidence_paths": ["work/<run>/result.md"],
  "need_from": "",
  "next": "",
  "done": false,
  "gates": { "plan": true, "entry": true, "work": true, "release": true }
}
```

| Field | Value | Notes |
|---|---|---|
| `status` | `ok` / `need_input` / `blocked` / `fail` | `ok` must satisfy that role's gate minimum |
| `output` | string | First line states the gate verdict; absent means "not opened" |
| `evidence_paths` | array of paths | Must be openable |
| `need_from` | string | Required when `need_input`; state what is missing |
| `verdict` / `score` | `pass`/`fail`, 0–100 | `reviewer` only; missing either is treated as invalid |
| `done` | boolean | Only `router`, and only after a `reviewer` pass |
| `gates` | four booleans | `plan` / `entry` / `work` / `release` |

Gate minimums: every role needs `plan` (no `ok` without an approved plan); `planner`, `researcher`, `router` also need `entry`; `builder` needs `entry + work`; `reviewer` passing needs all four `true`.

## Configuration

| File | Governs | Consequence of change |
|---|---|---|
| `control/routing.md` | The only work-to-lane mapping | The dispatcher reads it live; no script edit needed |
| `control/write-scope.json` | Protected paths and out-of-root allowlist | Basis for out-of-boundary write decisions |
| `RULES.md` | Rule bodies for dangerous commands and crash-class code | Re-run `node dsh-plugin\verify-guard.mjs` afterwards |
| `control/copies.json` | Files that must stay identical across copies | `run.ps1` compares hashes against it |

A lane rule must never be duplicated inside any role card — a second source of truth always drifts.

## Guardrails and rule system

| Layer | Scope | Implementation |
|---|---|---|
| 1 Dangerous actions | `rm -rf`, force push, pipe-to-shell, `DROP`, system changes, secret reads | `RULES.md` R1–R6 |
| 2 Protected paths | `~/.ssh`, `~/.dsh`, `.git`, system directories, `AppData` | `write-scope.json` + R8 |
| 3 Project boundary | Any write outside the project root | `write-scope.json` + R9 |
| 4 Audit | Every tool call appended to `logs/tool-log.jsonl` | `control/guard/post-tool-use.ps1` |

A separate **C-series** covers code that is not "dangerous" but "guaranteed to break things": unbounded stdin reads that hang forever, `ValidateSet` raising during parameter binding and swallowing custom exit codes, GBK decoding that corrupts JSON escaping on Chinese paths, and similar. Each rule maps to a real incident with measured readings.

## Known limitations

- **Guardrails work only when the host is wired.** The logic lives in `control/guard/`, but the repo ships no runtime; unwired, out-of-boundary writes, file deletions, and secret reads are not intercepted. See `docs/DSH护栏接法.md`.
- **Role cards are prompts, not mechanisms.** Only two things are truly enforced: the contract and gate checks in `dispatch.ps1`, and the health check in `run.ps1`. The rest depends on the model complying.
- **Verified on Windows + PowerShell 7 only.** Scripts are invoked through `pwsh` and do not depend on bash, but Linux/macOS have not been regressed.
- **`work/` and `logs/*.jsonl` stay out of the repo.** Run artifacts are local assets; reproduce by re-running rather than committing.

## Roadmap

- [ ] One-step host wiring (minimal install scripts for both the official bridge and this repo's `dsh-plugin/`)
- [ ] Dispatcher regression suite (contract, gates, exit codes) used as a release gate
- [ ] Linux / macOS path and encoding regression
- [ ] Finalise license and contributing guide

## Contributing

1. Run `pwsh -NoProfile -File .\run.ps1` first; do not open a PR with a non-zero exit code.
2. If you changed `RULES.md`, `node dsh-plugin\verify-guard.mjs` must pass.
3. If you changed mustMatch files under `control/` or `agents/`, sync all copies and confirm the hashes match.
4. Commit messages state what changed, how it was verified, and the exit code.

## License

No license file is attached yet. Until a `LICENSE` is added, all rights are reserved — do not use commercially or redistribute. For open sourcing, MIT or Apache-2.0 is suggested; the maintainer decides and adds it.

## References

- Directory shape follows common "build your first AI agent team" practice templates
- Gate design borrows the shape of `fence-first` (evidence quartet plus tiered release), not its full criteria set
- README structure and section order follow The Good Docs Project README template and general open-source conventions
- Real pitfalls hit while building this project (empty exit codes, parameter-binding swallowing errors, hooks blocking on stdin, guards failing open, underrated citation claims, copy drift) are recorded in [`docs/踩坑-骨架与护栏.md`](docs/踩坑-骨架与护栏.md) (Chinese)
