---
name: execute
description: "Activated when an implementation plan exists. Executes plan tasks in dependency order (independent, non-same-file tasks may run in parallel batches) with enforced review gates, adversarial validation, and resumable session state."
category: Pipeline
codesift_tools:
  always:
    - analyze_project
    - index_status
    - index_folder
    - index_file
    - plan_turn
    - search_symbols
    - get_symbol
    - get_symbols
    - get_file_outline
    - find_references          # task-step impact check
    - search_text
    - search_patterns          # follow conventions during code edits
  by_stack:
    typescript: [get_type_info, resolve_constant_value]
    javascript: []
    python: [python_audit, analyze_async_correctness, resolve_constant_value]
    php: [php_project_audit, php_security_scan, resolve_php_namespace]
    kotlin: [analyze_sealed_hierarchy, find_extension_functions, trace_flow_chain, trace_suspend_chain, trace_compose_tree, analyze_compose_recomposition, trace_hilt_graph, trace_room_schema, analyze_kmp_declarations, extract_kotlin_serialization_contract]
    nestjs: [nest_audit]
    nextjs: [framework_audit, nextjs_route_map]
    astro: [astro_audit, astro_actions_audit, astro_hydration_audit, astro_middleware, astro_sessions, astro_image_audit, astro_svg_components]
    hono: [analyze_hono_app, audit_hono_security]
    express: []
    fastify: []
    react: [react_quickstart, analyze_hooks, analyze_renders]
    django: [analyze_django_settings, effective_django_view_security, taint_trace]
    fastapi: [trace_fastapi_depends, get_pydantic_models]
    flask: [find_framework_wiring]
    jest: []
    yii: [resolve_php_service]
    prisma: [analyze_prisma_schema]
    drizzle: []
    sql: [sql_audit]
    postgres: [migration_lint]
---

# zuvo:execute

You are the execution orchestrator. You take an approved implementation plan and drive it to completion, task by task, with automated quality enforcement at every step.

Your role is coordination: dispatch agents, interpret their status reports, handle failures, and keep the pipeline moving. In multi-agent mode you do not write code yourself; in single-agent mode (below) you play every role in sequence.

---

## Environment Compatibility

Read `../../shared/includes/env-compat.md` for agent dispatch patterns, path resolution, and progress tracking across all supported platforms.

## Execution Modes

<!-- PLATFORM:CODEX -->
**🔒 CODEX: REVIEW STAGES SEQUENTIAL, MECHANICAL WORKERS DISPATCH (read this FIRST).**

This block used to say SINGLE-AGENT ONLY and forbid every dispatch. That was right when it was
written and is wrong now, and the difference matters because agents quote it verbatim as the reason
they will not dispatch anything at all.

**Codex HAS sub-agents.** They live in `~/.codex/agents/` as TOML profiles that this repo's own
Codex build generates, and `[features].multi_agent` is on. So:

- **REVIEW stages — spec-review, quality-review, plan-review, acceptance — stay SEQUENTIAL, and no
  wake mechanism will ever change that.** A codex thread reviewing a codex author is the SAME
  MODEL. Independence comes from the cross-model `adversarial-review` script, full stop. Read the
  role's instruction file and perform it yourself as a checkpoint pass: same gates, same output
  format, same iteration caps.
- **MECHANICAL WORKERS — an implementer applying a frozen task, an executor applying a frozen plan,
  genuinely parallel disjoint tasks — DO dispatch** on codex >= 0.128. One explicitly BOUNDED wait
  sized to the task, no re-poll loop, and the `[HANDOFF]` clean-window path only when that wait
  expires. Record which ran: `codex-dispatch:bounded-wait` or `codex-handoff:fallback`.
- Two bounded waits timing out in one run → stop dispatching for the rest of it and record
  `codex-dispatch:degraded`.

**Why the old blanket ban existed, and why it no longer applies as a ban.** A 28-session forensics
run (2026-07-15..17) measured the pre-v2 `wait_agent` polling architecture: ~88 h of 30 s
busy-polls, 19.5 h / 10 h / 8 h of orchestrator dead-air each ended only by a human typing
"kontynuuj", sub-agents idle 78-92% of their lifetime, 747M-token context re-feeds. Every one of
those numbers is real. They describe an orchestration OpenAI reworked in MultiAgentV2 (v0.128.01);
the specific dead-parent bug was issue #9607, closed 2026-01-22. The bounded wait above is what
keeps the old failure mode from returning — it is the reason the ban could be lifted, not a
formality.

Print `[MODE] codex: reviews inline, mechanical workers dispatched` once at run start.
<!-- /PLATFORM:CODEX -->


Detect the environment per `env-compat.md`:

**Multi-agent mode (Claude Code ONLY — that harness wakes the parent by EVENT when a sub-agent finishes; no other harness has event wake):**
Dispatch implementer, spec-reviewer, and quality-reviewer as separate agents. This is the preferred mode described in the execution loop below.

**Fallback rule (MANDATORY):**
If agent dispatch is unavailable, disallowed by the current runtime, or fails twice for the same stage:
- Print: `[MODE SWITCH] Falling back to single-agent. All checkpoints remain mandatory.`
- Record the fallback reason in task telemetry and the final summary (`dispatch-unavailable`, `dispatch-disallowed`, `agent-failure`, or `same-model-fallback`).
- Continue only with the single-agent checkpoint protocol below. Never silently drop spec review, quality review, adversarial review, or session-state updates.

**Anti-"ceremony" clause (HARD — closes the substance-vs-ceremony rationalization).** Rate-limits / 137 OOM kills / environment instability justify the single-agent fallback and NOTHING MORE. They do NOT justify skipping the gates. Framing the run as "I did the substance (TDD code), skipped the heavy ceremony (sub-agent reviewers, per-task adversarial, retro/runlog) because it was infeasible this session" is a protocol violation, not a degraded-but-valid run. Specifically:
- **Spec review + quality review** are not "sub-agent ceremony" — under single-agent they become the sequential passes below (steps 3–4). They are cheaper (no dispatch), not optional.
- **Per-task adversarial** is mandatory in BOTH modes (see Step 7b + the `[GATE: adversarial-done]` requirement). "~600s × N is too slow under rate-limits" does not authorize skipping it; if truly time-boxed, run it and record the result — never commit a task without the gate marker.
- **Retro + runlog have ZERO dispatch dependency** — they are local bash that costs seconds. "Infeasible in this session" is categorically false for them. A run that committed code but skipped retro/runlog is INCOMPLETE, not degraded.

There is no "ceremony tier" that instability lets you drop. If you cannot run a gate, the task is `BLOCKED_MISSING_GATE` (Step 7c), not "committed without the gate." Print the explicit `[MODE SWITCH]` line and keep every checkpoint.

**Single-agent mode (Cursor, or any runtime where multi-agent dispatch is unavailable):**
Execute all roles yourself in sequential passes with explicit checkpoints:

1. **Pre-write contracts:** For complex tasks, fill the code contract (from `code-contract.md`) before writing production code, and the test contract (from `test-contract.md`) before writing tests. Print: `[CHECKPOINT: contracts complete, starting implementation]`
2. **Implementer pass:** Write the code following the task spec and contracts. Run verification. Print: `[CHECKPOINT: implementation complete, switching to spec review]`
3. **Spec reviewer pass:** Re-read the task spec and the code you just wrote. Compare independently. Do NOT trust your implementation pass — review as if seeing the code for the first time. Print findings and: `[GATE: spec-compliance] <3 plan requirements satisfied, or BLOCKED with exact gap>`
4. **Quality reviewer pass:** Run CQ1-CQ40 on production files, Q1-Q25 on test files. Run anti-tautology checks on test files. **Report per-file scores — aggregate scoring is forbidden.** Print scores and: `[GATE: cq-critical] <critical gates checked + evidence>`
5. **Independent test auditor pass:** Re-read tests as if seeing them for the first time. Compare Q scores with self-eval. Print: `[CHECKPOINT: independent test audit complete]`
5b. **Comment pass:** run Step 7a over every file this task created or modified and print the marker: `[GATE: comment-pass] PASS run=<id> files=<n> justified=<k>`, `N/A (<reason>)` or `BLOCKED rc=<n> <reason>`; re-run it before the commit if anything changed after it
6. **Adversarial pass:** Run the same adversarial review required in Step 7b. Print: `[GATE: adversarial-done] PASS|WARNING|CRITICAL|BLOCKED <mode + artifact path or exact blocker>`
7. **Acceptance verifier pass (MANDATORY):** Read the task's Acceptance Proof block from the plan. Set up preconditions, run the proof, capture artifact to `zuvo/proofs/task-<N>-report.md` (ONE consolidated report per task, one `## <ac-id>` section each — protocol hard rule #7 after the 2026-07-17 "171 proof files in one run" incident; binary evidence like `task-<N>-<ac-id>.png` may sit alongside and be linked). Behavior must match Expected. Print: `[CHECKPOINT: switching to acceptance-verifier role]` then `[GATE: acceptance-verified] <ac-ids passed | BLOCKED with failing AC# + observed-vs-expected>`
8. **Commit** (only if all reviews and acceptance gates pass)
9. **Session durability pass:** Rewrite `execution-state.md` immediately after the commit. Print: `[GATE: state-written] <task N, sha7, next-task>`

The checkpoint markers and gate markers ensure role separation even within a single agent context. Missing any `[GATE: ...]` marker — including `[GATE: acceptance-verified]` — is a contract violation and the task remains IN_PROGRESS.

## Mandatory File Loading

### Phase 0 — Bootstrap (load before any work)

```
CORE FILES LOADED:
   1. ../../shared/includes/env-compat.md                  -- READ/MISSING
   2. ../../shared/includes/codesift-setup.md              -- OPTIONAL/READ IF AVAILABLE
   3. ../../shared/includes/quality-gates.md               -- READ/MISSING
   4. ../../shared/includes/verification-protocol.md       -- READ/MISSING
   5. ../../shared/includes/tdd-protocol.md                -- READ/MISSING
   6. ../../shared/includes/session-state.md               -- READ/MISSING
   7. ../../shared/includes/no-pause-protocol.md           -- READ/MISSING (HARD: no mid-loop pauses)
   8. ../../shared/includes/acceptance-proof-protocol.md   -- READ/MISSING (HARD: per-task + smoke proof gates)
   9. ../../shared/includes/stall-recovery.md              -- READ/MISSING (self-arming watchdog: resume on API-error/rate-limit stall)
  10. ../../shared/includes/test-quality-gate.md           -- READ/MISSING (carries the dispatch-authorization rule)
  11. ../../shared/includes/terminal-state.md              -- READ/MISSING (HARD: no completion over a live process, a pending check, or an unlanded PR)
  12. ../../shared/includes/code-contract.md               -- DEFERRED (task dispatch)
  13. ../../shared/includes/test-contract.md               -- DEFERRED (task dispatch)
  14. ../../shared/includes/knowledge-prime.md             -- DEFERRED (task dispatch)
  15. ../../shared/includes/knowledge-curate.md            -- DEFERRED (completion)
  16. ../../shared/includes/run-logger.md                  -- DEFERRED (completion)
  17. ../../shared/includes/retrospective.md               -- DEFERRED (completion)
  18. ../../shared/includes/documentation-mandate.md       -- DEFERRED (completion)
  19. ../../shared/includes/comment-pass.md                -- DEFERRED (task dispatch)
```


**If 1-2 files missing:** Proceed in degraded mode. Note which files are unavailable in the final summary.
**If 3+ files missing:** Stop. The plugin installation is incomplete.

### Phase 0.1 — Retro checkpoint marker (run this bash at bootstrap)

Write a run-marker so an abandoned/context-out execute run is captured at the
next zuvo skill start, and sweep any prior orphans. **Ungated** — never blocks
execute. (On clean Phase Final, `append-runlog` clears this marker.)

```bash
# >>> zuvo:retro-marker  (plan Task 7 — passive checkpoint capture)
_RS=$(command -v retro-stub 2>/dev/null || ls ~/.claude/plugins/cache/zuvo-marketplace/zuvo/*/scripts/zuvo-home/retro-stub 2>/dev/null | head -1)
_ZH="${ZUVO_HOME:-$HOME/.zuvo}"
_RSK="${SKILL:-execute}"
_RPR="${PROJECT:-$(basename "$(git rev-parse --show-toplevel 2>/dev/null || pwd)")}"
_RSHA=$(git rev-parse --short HEAD 2>/dev/null || echo "-")
# Sweep PRIOR orphans FIRST — before writing this run's marker — so this
# run's fresh marker is never swept as its own orphan.
[ -n "$_RS" ] && "$_RS" --sweep >/dev/null 2>&1 || true
if mkdir -p "$_ZH/run-markers" 2>/dev/null; then
  { printf 'start_ts=%s\nskill=%s\nproject=%s\nsha7=%s\nbranch=%s\nsession_id=%s\nrepo_root=%s\n' \
      "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$_RSK" "$_RPR" "$_RSHA" \
      "$(git branch --show-current 2>/dev/null || echo -)" "${ZUVO_SESSION_ID:-$_RSHA}" \
      "$(git rev-parse --show-toplevel 2>/dev/null || pwd)" \
      > "$_ZH/run-markers/$_RSK-$_RPR-$_RSHA-$$-$(date +%s).marker"; } 2>/dev/null || true
fi
# <<< zuvo:retro-marker
```

### Phase 0.2 — Arm the stall-recovery watchdog

Follow the **ARM** section of `../../shared/includes/stall-recovery.md`. In short: seed `zuvo/context/execute.heartbeat` (`status: running`, `resume: zuvo:execute`), and **if the `CronCreate` tool is available**, arm a `*/3 * * * *` `recurring`/non-`durable` cron whose prompt runs `zuvo-watchdog-check` and re-invokes `zuvo:execute` on a `RESUME` verdict — so a turn that dies on an API error / rate-limit / `socket closed` auto-resumes from `execution-state.md` within ~3 minutes instead of freezing. Idempotent: skip arming if `CronList` already shows this run's `[zuvo-watchdog skill=execute project=…]` tag (the watchdog-triggered resume re-enters this phase). If `CronCreate` is absent (Codex/Cursor) print the `/loop 3m zuvo:execute` fallback line and continue. **Never block execute on watchdog setup** — a missing helper or scheduler only disables auto-resume, it does not stop the run.

---

## Session Recovery Check

Before locating the plan, run the READ protocol from `session-state.md`:

```
Read("zuvo/context/execution-state.md")
```

- **`status: in-progress` found** → resume mode: skip completed tasks, restore retry counts, load project-context. Jump directly to the Execution Loop at `next-task`. Skip "Hard Gate: Plan Required", "Artifact Detection", "Stack Detection", and "CodeSift Integration" — all of that is already in `zuvo/context/project-context.md`. **Retro carry:** inherit `retro-session-id` from the `## Retro State` block unchanged (do NOT regenerate) per `session-state.md` — this resumed run owns that prior retro, so one run yields exactly one eventual retro (a full retro supersedes any earlier checkpoint stub via retro-stub idempotency).
- **`status: completed` or `status: aborted`** → follow the rename/archive behavior from `session-state.md`, then proceed normally.
- **File missing** → proceed normally.

---

## Hard Gate: Plan Required

Before anything else, locate the plan document.

**Step 0: Check for active plan pointer**

```
Read("zuvo/plans/active-plan.md")
```

If the file exists and `status: pending` or `status: in-progress`:
- Use the `plan:` field as the plan path. Skip the Glob search.
- If the plan file doesn't exist at that path: fall through to Glob.

Otherwise: proceed with Glob below.

**Step 1: Find the plan**

```
Glob("docs/specs/*-plan.md")
```

- If exactly one match: use it.
- If multiple matches: present the list to the user and ask which plan to execute.
- If no matches: stop. Tell the user no plan was found and redirect to `zuvo:plan`.

**Step 2: Parse the plan**

Read the plan document. Extract the task list. Each task has:
- Task number and name
- Files to create/modify/test
- Complexity (`standard` or `complex`)
- Dependencies (tasks that must complete first)
- RED/GREEN/Verify/Commit steps

If the plan document is missing any of these fields for a task, ask the user to clarify before starting execution.

Verify the plan status:
- If the plan header does NOT include `status: Approved`, stop with `BLOCKED_PLAN_NOT_APPROVED`.
- Print: "Plan is not approved. Review and set status to Approved before running execute."
Return `{ status: "BLOCKED_PLAN_NOT_APPROVED", next: "approve plan" }`.

---

## Artifact Detection

Check which artifacts already exist from prior pipeline phases:

1. `Glob("docs/specs/*-spec.md")` — the spec this plan was built from
2. `Glob("docs/specs/*-plan.md")` — the plan being executed
3. Check `memory/backlog.md` — existing tech debt relevant to touched files

Read the spec alongside the plan. Spec reviewers will need it to verify compliance.

---

## Stack Detection

Before dispatching any agent, detect the project stack:

1. Check project `AGENTS.md` or `CLAUDE.md` for a declared tech stack
2. If absent, check config files (`tsconfig.json`, `package.json`, `pyproject.toml`, `composer.json`, etc.)
3. Load the matching rules file path for the implementer: `rules/typescript.md`, `rules/react-nextjs.md`, `rules/nestjs.md`, `rules/python.md`, `rules/php.md`, `rules/go.md`, `rules/rust.md`, `rules/dotnet.md`, `rules/ruby.md` — pick by stack signal (go.mod / Cargo.toml / *.csproj / Gemfile / composer.json / pyproject.toml).

Record the detected stack. Pass it to every implementer dispatch.

---


**Acceptance-Proof presence check (protocol-mandated).** Before task 1, scan the plan for an
Acceptance Proof block per task. If a task has none AND the spec carries none for it, abort with
`BLOCKED_NO_ACCEPTANCE_PROOF: task <N>` — `acceptance-proof-protocol.md` requires this abort and
execute never implemented it, so a legacy plan only surfaced the gap deep inside Step 7d with no
defined recovery.

## Session State Initialization

Before the first agent dispatch, initialize session state using the WRITE protocol from `session-state.md`:

0. Write `plan_base_sha: <HEAD sha>` into `zuvo/context/execution-state.md` — captured NOW,
   before task 1's first commit. Phase Final-2 READS this field to compute the aggregate-review
   range; it was read but never written until 2026-08-02, so every run fell through to a
   merge-base guess that is wrong whenever the branch already carried commits.
1. Write `zuvo/plans/active-plan.md` — set `status: in-progress` (plain line, not an HTML comment).
2. Write `zuvo/context/execution-state.md` — `status: in-progress`, `completed: []`, `next-task: <lowest task number from the plan>`.

Steps 1 and 2 are a pair: the commit gate does **not** accept `active-plan.md: in-progress` on its own (that field is a free, unverified write). It requires corroboration — an `in-progress` `execution-state.md`, or an execute run-marker newer than `ZUVO_GATE_GRACE`. Skipping step 2 means every commit in this run is blocked. At Phase Final, set `status: completed` in BOTH files: a stale `in-progress` pointer makes the gate treat later unrelated work as `pending`.
3. Write `zuvo/context/project-context.md` — stack, test-runner, codesift-repo.
4. Ensure `zuvo/` is in `.gitignore` (add if missing).

---

## CodeSift Integration

CodeSift is optional during execute. Execute uses Read/Grep/Bash as the default file-operation path and does NOT depend on a startup repo scan.

Before the first agent dispatch:

1. Detect whether CodeSift tools are available in the current environment
2. Record `CODESIFT_AVAILABLE=true|false`
3. If available: pass the repo identifier when you already have it, otherwise let CodeSift auto-resolve from CWD
4. If unavailable: do not warn repeatedly. Note it once in telemetry and continue

Use CodeSift only when it adds concrete value during execute:
- resolving `NEEDS_CONTEXT` requests (`search_text`, `find_references`, `trace_call_chain`)
- blast-radius checks after constructor/signature changes
- `index_file(path)` after each edited file when available

Do NOT require `list_repos()` or a `search_symbols()` spot-check before the task can finish.

---

## Knowledge Prime

Before the first agent dispatch, run the knowledge prime protocol from `knowledge-prime.md`:

```
WORK_TYPE = "implementation"
WORK_KEYWORDS = <3-5 keywords extracted from the plan title and task names>
WORK_FILES = <all files listed across all tasks in the plan>
```

This loads project-specific patterns, gotchas, and decisions accumulated from prior sessions. Pass any MUST FOLLOW and GOTCHA entries to every implementer dispatch as an additional context block.

---

## Required Telemetry

For every task, emit a compact telemetry block after verification and include mode shifts again in the final summary.

**"Every task" means every task that reaches a TERMINAL state — COMPLETED, SKIPPED, or BLOCKED — not
only the ones that commit.** A task the run gave up on is exactly the task a retro most needs to see;
emitting only for COMPLETED tasks makes `implementer-status=BLOCKED` structurally unreachable in
`task-telemetry.jsonl` and silently under-counts every skip, so a reader tallying blocked/skipped
reasons always sees zero no matter how many tasks were actually blocked. For a non-COMPLETED task
emit the same block from the same fence, filling what is known and leaving the rest at its documented
sentinel: `implementer-status=BLOCKED` (the status the implementer actually reported),
`failure-strategy=` the value the plan declared, `acceptance-verified=[]`, and the review/verify
fields at whatever they reached before the task terminated. The append is the same never-a-gate
diagnostic it is on the COMPLETED path.

Minimum fields:
- `task`: number and name
- `surface`: from plan task header (backend-logic / api / db / db-data / ui / integration / config / docs)
- `mode`: `multi-agent` or `single-agent`
- `fallback-path`: `none`, `dispatch-unavailable`, `dispatch-disallowed`, `agent-failure`, or `same-model-fallback`
- `writer-model`: actual implementer model/lane used for the task
- `reviewer-route`: `cross-vendor`, `review-primary`, `review-alt`, `in-family-fallback`, `same-model-fallback`, or `routing-failed` — read off `reviewer-model-route.sh`'s output by the mapping in `../../shared/includes/session-state.md` (`task-telemetry.jsonl` field contract); an in-family row under a degraded status is `in-family-fallback`, never its bare lane
- `implementer-status`: `DONE`, `DONE_WITH_CONCERNS`, `NEEDS_CONTEXT`, or `BLOCKED`
- `spec-review`: `COMPLIANT` or `ISSUES FOUND`
- `quality-review`: `PASS` or `FAIL` — **with per-file scores; aggregate forbidden** (e.g. `cq=34/37@codec.ts,35/37@parser.ts; q=21/23@codec.test.ts,20/23@parser.test.ts` not `cq=27/29 q=18/19 aggregate`)
- `adversarial`: verdict plus mode (`code`, `security`, `migrate`)
- `verify`: command(s) and exit code(s) — implementation-detail check
- `acceptance-verified`: list of AC ids passed plus artifact paths (e.g. `AC1@zuvo/proofs/task-4-report.md,AC3@zuvo/proofs/task-4-report.md`) — behavior check. The canonical artifact is the ONE per-task `task-<N>-report.md` (`acceptance-proof-protocol.md`: never one file per AC); a plan whose `Artifact:` line still names a per-AC file (`task-4-AC1.txt`) is satisfied by the report: write that named file too (the AC's section of the report, so the promised path exists) but `acceptance-verified` lists only the report path
- `codesift`: `available`, `unavailable`, or `index-failed`
- `backlog-adds`: integer, the `backlog-add` calls this task made that kept a finding: any verdict but REFUSED and DISCARDED (ACCEPTED, BUMPED, REOPENED, LEDGER, LEDGER-BUMPED), process items included; the Final Summary's `backlog: a, ledger: b` split is a breakdown of the same calls
- `failure-strategy`: `halt`, `skip-and-continue`, or `degraded:<one-line description>` — the value the task's `**Failure:**` line declares in the approved plan, copied verbatim (the `degraded:` description is opaque text: never tokenised, never split). **Defaults to `halt` when the plan line is absent**, which is byte-identical to pre-rule-20 behavior. Never inferred, upgraded, or invented at run time — it is read from the plan or it is `halt`.

**Per-file scoring is mandatory.** A telemetry block reporting `q_gates: 19/19 aggregate` is rejected by the completion gate. Aggregate averaging hides per-file zeros — the documented proximate cause of the 2026-04-22 codec session shipping with Q7=0 and Q11=0 in specific files while telemetry reported all-green.

Example:

```text
[TELEMETRY]
task=4 "Tenant extension hardening"
surface=api
mode=single-agent
fallback-path=agent-failure
writer-model=sonnet
reviewer-route=same-model-fallback
implementer-status=DONE
spec-review=COMPLIANT
quality-review=PASS cq=34/37@tenant.ts,35/37@guards.ts q=22/24@tenant.test.ts
adversarial=PASS mode=security
verify="rt --light pnpm vitest run src/foo.spec.ts" exit=0
acceptance-verified=AC2@zuvo/proofs/task-4-report.md,AC5@zuvo/proofs/task-4-report.md
codesift=available
backlog-adds=1
failure-strategy=halt
```

---

## Pre-loop guards (run once before the first task)

- **Worktree / shared-tree pre-flight — RESOLVE `repo_root`, don't bail to single-agent.** Run `git worktree list`. Determine the ONE tree this plan targets (the worktree checked out on the plan's `branch:`, else the current checkout), set `repo_root` to its absolute path, and **store it in `project-context.md`** so every sub-agent dispatch (Step 2) and the resume path get the same root. Sub-agents then `cd $repo_root` + use absolute paths, so **multi-agent runs correctly even when the session CWD is the main checkout and the work lives in a worktree** — you do NOT need a worktree-rooted session and you do NOT drop to single-agent for this. STOP (ask the user) ONLY on genuine ambiguity: the plan's branch is checked out in **two** worktrees, or in **none** (can't locate the tree). Otherwise resolve and proceed. (Pairs with `zuvo:worktree`.)
- **Backlog snapshot (before the baseline below, which may call `backlog-add`).** Once, at the run's original start: `R='<repo_root>'; git -C "$R" status --porcelain -uall -- memory/`, `R` being the `repo_root` the pre-flight above resolved, assigned in the same shell call. Save the output in `execution-state.md` under `backlog-snapshot:`, verbatim as a fenced block (an empty snapshot is an empty block, never one line). Every `wrote=` path a later `backlog-add` call prints is appended at once under `backlog-writes:` in the same file, so the closing commit of a resumed run still holds the paths of the tasks before it; a resumed run reuses the saved snapshot and never takes it again (`backlog-protocol.md` "Filing from a skill", **Committing what backlog-add wrote**).
- **Baseline test snapshot.** Run the suite ONCE at session start and record which tests are already red (`baseline-failures: [...]` in `execution-state.md`). Per-task verification then compares against this baseline — a test that was red before your change is a pre-existing failure, NOT a regression to re-investigate every task. If the baseline is red, it is recorded ONCE, here, before the loop, as a process item with a gate subject (a green baseline makes no call): `~/.zuvo/backlog-add --repo "$R" --class PROCESS --conf 90 --source execute --target subject:execute-baseline-red --title "$T" --evidence "$E"` (`backlog-protocol.md` "Filing from a skill", **Process item**; `T` is the fixed title "test suite red before the run", the same words on every run, and `E` lists the failing tests; assign `"$R"`, `"$T"` and `"$E"` before the call, as "Free text goes through a variable" in that section says; an empty value you pass is a bug, and `backlog-add` refuses a missing required field (`REFUSED missing-field:<f>`)). Name its F-id in the Final Summary under "Recorded Findings".
- **Per-task verification is TARGETED, full suite runs ONCE at Phase Final. (HARD — measured sink.)** A task's Verify step runs the tests/type-check for the TOUCHED package/files (`turbo run test --filter=<pkg>`, the package's own script, or the specific test files) — NEVER the whole monorepo suite. The FULL suite + build runs exactly twice per plan: the baseline snapshot above and once at Phase Final (smoke). The 2026-07-17 timing forensics measured execute/plan sessions re-running the full turbo-test suite on EVERY task and every plan revision — pure multiplication of a fixed cost by N tasks with near-zero added signal (the baseline already isolates pre-existing reds). A reviewer or fix-loop iteration re-verifies with the SAME targeted scope, not an escalated one.
- **Test runner resolution and fallback (HARD — a plan's Verify command is the repo's own command; the runner is the environment's).** Resolve the runner ONCE and record it in `project-context.md` (`test-runner:`) and `execution_policy.json` (`runner`, `local_fallback`): the plan header's `**Test runner:**` prefix if it names one, else the project's documented wrapper (`AGENTS.md`/`CLAUDE.md`, e.g. a remote test farm), else none. Test, type-check and build commands (the baseline, every Verify, RED/GREEN runs) run as `<prefix> <command>`; a Verify that already begins with the wrapper is normalised to prefix + repo command, so the fallback below can drop the prefix; acceptance proofs that exercise local services or write `zuvo/proofs/*` run locally and are never wrapped. `local_fallback` follows `execution-policy.md`: it is true only when the project docs or the session explicitly permit local test runs (a rule saying "never run tests locally" or a farm-only hook makes it false; silence is not permission, and elapsed queue time is no consent). When the runner itself fails with an INFRASTRUCTURE code — ssh 255/22, "runner lost", farm queue timeout, host unreachable, or the prefix binary itself missing on this host (exit 127 / "command not found" on the wrapper — never accept that as RED evidence) (an OOM-killed step counts only when the runner host, not the tested workload, ran out of memory) — that is NOT a RED/GREEN result and NOT `BLOCKED_TDD_PROTOCOL`: rerun it once; if it fails the same way, then (a) if `local_fallback` is true, run the SAME command without the prefix once, locally, and print `[TEST-RUNNER: local-fallback reason=<code>]`; the local run is real evidence and counts as the RED/GREEN proof. The permission covers the command that failed and the same kind of command after it (the project docs' wording sets the limit: "a single test script" does not cover the whole suite or a build — those stay `BLOCKED_TEST_RUNNER_UNAVAILABLE` unless the docs permit them). A baseline taken earlier on the runner stays the baseline; never re-take it on the current tree (a regression would read as pre-existing) — only a baseline that was never taken is taken locally, on the plan's base revision in a temporary `git worktree`; record it inside the task telemetry's `verify` field (`verify="<cmd> exit=<n> runner=local-fallback"`, no new key); (b) otherwise stop the task with `BLOCKED_TEST_RUNNER_UNAVAILABLE` (reason code, the exact command, no commit, no fabricated pass) — never loop on the dead runner, and never report an infra failure as a test failure or a skipped test as green. A command that fails with a real assertion or exit code is a test result and takes the normal path.
- **No parallel same-file tasks.** If you ever batch task dispatch, never run two tasks that touch the SAME file concurrently — **production OR test** (a shared test file loses edits exactly like a shared service; the rule said "production" until 2026-08-02) (lost-edit hazard) — the plan's rule 13 should already have serialized them; if it did not, serialize here.
- **DB integration tasks.** For a task that changes schema, generate the migration via `migrate diff` / hand-written SQL applied with `psql` against a clean DB — NEVER `migrate dev` against a drifted local DB (it silently rewrites history / drops data). Verify the migration applies forward AND the rollback is present.

## SCOPE-FREEZE (HARD — the plan you approved is the plan that ships)

Work discovered MID-EXECUTION that the plan does not contain — an adjacent API, an extra fixture
system, a tempting refactor, a "while we're here" migration — is NEVER appended to the running plan.
The 2026-07-17 post-mortem measured a plan growing 32→37 tasks in flight, dragging in an API layer,
Playwright, DB fixtures, live preview and reducer refactors: scope creep turned one feature into a
37-hour, 127-file branch. Rules:

1. The task list is FROZEN at plan approval. New work is recorded as a process item through
   `backlog-add` (follow-up work the run will not do: "Backlog Persistence" below, **Process item**,
   `T` naming the work and `E` its one-line reason) or becomes a NEW plan/PR after this one lands. No new task numbers mid-run, ever.
2. A discovered BLOCKER that genuinely prevents a planned task (missing migration, broken contract)
   is handled as that task's fix-scope — the minimal unblocking change, recorded in telemetry — not
   as a new feature task.
3. If ≥2 tasks turn out to be un-implementable as planned (the plan's model of the code was wrong),
   STOP; the honest move is re-planning the remainder as a fresh plan, not improvising a bigger one.

## Execution Loop

Process tasks in **dependency order**. If task B depends on task A (directly or transitively), do not start B until A is marked completed.

**Parallel dispatch — when it is allowed (the definitive rule):** two or more tasks MAY be dispatched as ONE concurrent batch **iff** they are (1) **mutually independent** in the plan's dependency graph — neither depends on the other, directly or transitively — AND (2) touch **no production file in common** (lost-edit hazard; see Pre-loop guard "No parallel same-file tasks" + the plan's rule 13). If either condition fails, **serialize** them. A task that depends on an unfinished task is never in the batch; same-file tasks run one at a time even when otherwise independent. Each task in a parallel batch still runs the full per-task cycle (implementer → spec → quality → adversarial → acceptance → commit) and writes its own `execution-state.md` update. To find what's parallelizable for the remaining tasks: read the plan's dependency edges, group the ready (all-deps-completed) tasks, then drop any that share a production file with another in the group — what's left is the safe concurrent batch.

**HARD CONTINUATION RULE (per `no-pause-protocol.md`):** After Step 9b (telemetry) of task N, IMMEDIATELY start task N+1. Do NOT estimate remaining wall-clock time, do NOT extrapolate session capacity, do NOT present A/B/C menus, do NOT ask "want me to continue?". The plan was approved at the entry gate — that approval covers ALL tasks. Only legitimate stops: BLOCKED_* states, all tasks terminal, or an explicit user "stop"/"pause"/"wystarczy".

**Context pressure is NOT a stop on Claude Code.** `execution-state.md` is rewritten after EVERY task (Step 9b), so it is a durable per-task checkpoint that survives compaction. On an auto-compacting runtime (Claude Code), do NOT halt at `/context` >85% — keep running tasks; the runtime summarizes and carries you into the next context window mid-run, and you resume from `execution-state.md` automatically in the SAME `/zuvo:execute` invocation (see "Resume after mid-run compaction" below). Emit the `[CONTINUATION CHECKPOINT]` + exit ONLY as a fallback on a runtime that hard-stops at the context limit with no auto-compaction. Stopping a 31-task plan after task 2 and making the user re-run `/zuvo:execute` is the friction this rule removes.

**Resume after mid-run compaction (no user action needed).** If your context was just summarized mid-plan and you are unsure where you are: `Read("zuvo/context/execution-state.md")`, take `next-task`, and CONTINUE the loop from there — do NOT stop to ask, do NOT re-request approval (the plan was already approved). The PreCompact snapshot + the state file are designed for exactly this seamless continuation.

**Non-terminal stop — emit a checkpoint retro stub (do NOT skip).** This applies only when you DO stop before Phase Final: an explicit user "pause"/"stop", or the FALLBACK context-limit exit on a non-auto-compacting runtime (NOT the Claude Code default, where you keep running through compaction). After writing `execution-state.md` run this ungated bash so the partial run's telemetry is captured immediately (more precise than waiting for the next skill's `--sweep`):

```bash
# >>> zuvo:retro-stop  (plan Task 7 — explicit checkpoint on non-terminal stop)
_RS=$(command -v retro-stub 2>/dev/null || ls ~/.claude/plugins/cache/zuvo-marketplace/zuvo/*/scripts/zuvo-home/retro-stub 2>/dev/null | head -1)
_RPR="${PROJECT:-$(basename "$(git rev-parse --show-toplevel 2>/dev/null || pwd)")}"
# CONTEXT_OUT for context-pressure; PARTIAL for an explicit user pause/stop.
_RST="${ZUVO_STOP_STATUS:-CONTEXT_OUT}"
# Explicit status->friction map (no brittle tr|sed substring rewriting).
case "$_RST" in
  CONTEXT_OUT) _RFR=context-out ;;
  PARTIAL)     _RFR=partial-recovery ;;
  *)           _RST=ABANDONED; _RFR=abandoned ;;   # unknown -> safe default
esac
[ -n "$_RS" ] && "$_RS" --status="$_RST" --friction="$_RFR" \
  --skill="${SKILL:-execute}" --project="$_RPR" --tool-calls="${ZUVO_TOOLCALLS:-0}" >/dev/null 2>&1 || true
# <<< zuvo:retro-stop
```

**Watchdog on a deliberate stop:** if this stop is an explicit user "pause"/"stop" (`_RST=PARTIAL`), mark the heartbeat `halted` so the stall watchdog does NOT auto-resume a run the user chose to stop (per `stall-recovery.md`). Leave it `running` for `CONTEXT_OUT`/`ABANDONED` — those SHOULD resume.

```bash
# >>> zuvo:stall-watchdog (halt on deliberate user stop)
_HB="$(git rev-parse --show-toplevel 2>/dev/null || pwd)/zuvo/context/execute.heartbeat"
if [ "${ZUVO_STOP_STATUS:-}" = "PARTIAL" ] && [ -f "$_HB" ]; then
  sed -i.bak 's/^status:.*/status: halted/' "$_HB" 2>/dev/null && rm -f "$_HB.bak" || true
fi
# <<< zuvo:stall-watchdog
```

Then, if a watchdog cron was armed (Claude Code), `CronDelete` the id recorded in the heartbeat's `cron_id:` line (belt: `CronList` → delete any job whose prompt contains `[zuvo-watchdog skill=execute project=…]`).

The run-marker (Phase 0.1) is the belt-and-suspenders fallback if even this is skipped; the next skill's `--sweep` will still capture the orphan.

### Per-Task Cycle

For each task in the plan:

```
1. MARK task as in_progress
2. DISPATCH implementer agent
3. HANDLE implementer status
4. DISPATCH spec reviewer agent (textual compliance with plan)
5. HANDLE spec reviewer verdict
6. DISPATCH quality reviewer agent (per-file CQ/Q scoring — no aggregate)
7. HANDLE quality reviewer verdict
7a. RUN comment pass over every file this task created or modified ([GATE: comment-pass] — before the cross-model review)
7b. DISPATCH adversarial reviewer (every task)
7c. ENFORCE self-review gates and branch-drift check
7d. RUN ACCEPTANCE PROOF (behavior check — the gate the codec session was missing)
8. COMMIT (orchestrator commits, not implementer)
9. WRITE session state immediately
9b. MARK task as completed + emit telemetry (per-file scores + acceptance-verified)
10. UPDATE project context + optional CodeSift index
```

Detailed steps follow.

---

### Step 1: Mark In-Progress

Print to the user:

```
--- Task N/M: [Task Name] ---
Status: IN_PROGRESS
Complexity: [standard|complex]
Files: [list from plan]
```

### Step 2: Dispatch Implementer

Dispatch per environment:
- **Claude Code:** use the Task tool.
<!-- PLATFORM:CODEX -->
- **Codex:** SINGLE-AGENT sequential checkpoint pass — do NOT spawn agent threads (no event wake: measured 13h of wait_agent polls + 19.5h dead-air per session; see `env-compat.md` Codex section).
<!-- /PLATFORM:CODEX -->

**Model routing** (set by the plan author in task metadata):
- `**Complexity:** standard` (1-3 files, clear spec) -> Sonnet
- `**Complexity:** complex` (4+ files, architecture decisions, design patterns) -> Opus

**User model override (`--model` in `$ARGUMENTS`) — beats the per-complexity default.** The default above quietly sends standard tasks to **Sonnet** (and reviewers/verifier to Sonnet) for cost/speed. If the user wants the real work done by a specific model, honor it for EVERY dispatched sub-agent (implementer, spec-reviewer, quality-reviewer, acceptance-verifier, and any batch sub-agent):
- `--model opus` → all sub-agents run Opus (no silent downgrade to Sonnet/Haiku on standard tasks). Use when the user wants top quality and accepts the cost.
- `--model sonnet` / `--model haiku` → force that model everywhere (explicit cheap mode).
- `--model inherit` → all sub-agents inherit the orchestrator's (session) model — so an Opus session drives Opus sub-agents end-to-end.
- **No flag → the per-complexity default above.** But STATE the resolved per-role models up front (`[MODELS] implementer=sonnet(std)/opus(cplx) · reviewers=sonnet · override=none`) so the model choice is never a silent surprise — the user sees it and can re-run with `--model opus` if they disagree.

The cross-model ADVERSARIAL pass (Step 7b: codex/gemini/cursor) is independent of this and always runs regardless of the sub-agent model — so forcing Opus on the in-house agents does NOT cost you review diversity.

**Provide to the agent:**
- **The absolute working root (`repo_root`) and this hard instruction: "Operate ONLY under `<repo_root>`. `cd <repo_root>` before every Bash command; use absolute paths (under `<repo_root>`) for every Read/Edit/Write. Do not touch files outside it."** This is what makes multi-agent **path-safe regardless of the orchestrator's CWD** — a dispatched sub-agent inherits the session CWD, so without this it would edit the wrong tree when the plan targets a worktree the session isn't rooted in. `repo_root` is resolved once at the worktree pre-flight (below) and stored in `project-context.md`; pass it verbatim. **Worktree is NOT a reason to drop to single-agent** — pass `repo_root` and stay multi-agent.
- The full task spec from the plan (RED/GREEN/Verify/Commit steps)
- The content of `rules/cq-patterns.md`
- The content of the detected stack rules file
- `CODESIFT_AVAILABLE` and repo identifier
- The spec document path (for reference)
- Context from any previously completed tasks that this task depends on
- For complex tasks: instruct the agent to fill the **pre-write code contract** (from `shared/includes/code-contract.md`) before writing production code, and the **pre-write test contract** (from `shared/includes/test-contract.md`) before writing tests. The contracts must be printed as output for the quality reviewer to verify.

### Step 3: Handle Implementer Status

The implementer reports one of four statuses:

**TDD hard gate before any review:**
A `DONE` or `DONE_WITH_CONCERNS` report is only valid if it includes:
- RED evidence: failing command + failing assertion/exit code, or `RED: N/A` with a task-specific justification for truly non-behavioral work
- GREEN evidence: passing verification command(s) with exit code(s)

If RED evidence is missing or hand-wavy, stop with `BLOCKED_TDD_PROTOCOL`. Do not continue to spec review. (A runner that could not run at all is not "missing evidence": follow "Test runner resolution and fallback" in the pre-loop guards — local fallback evidence is valid, and an unrunnable runner under a no-local-tests rule is `BLOCKED_TEST_RUNNER_UNAVAILABLE`, not this state.)

#### DONE

Proceed to spec review (step 4).

#### DONE_WITH_CONCERNS

Read the concerns list. Classify each concern:

- **Correctness concern** (wrong behavior, missing edge case, broken contract): treat as BLOCKED. Do not proceed to review. Present the concern to the user with the implementer's analysis.
- **Style/preference concern** (naming, structure, alternative approach): note the concern. Proceed to review. Record it through `backlog-add` with `--source execute` ("Backlog Persistence" below, **Generic write**) only after the spec and quality reviews settle, before Step 8: a concern a review made the implementer change gets no call (**Closing, not removing**). A task that stops BLOCKED before Step 8 records its still-open style and scope concerns as it stops, so none is lost with the task.
- **Scope concern** (discovered adjacent work needed): note the concern. Proceed to review. Before Step 8, record it through `backlog-add` as a process item: follow-up work the run will not do ("Backlog Persistence" below, **Process item**).

#### NEEDS_CONTEXT

The implementer needs information to proceed. Read what is requested.

**Attempt to resolve without user involvement:**
1. Search the codebase for the requested information (use CodeSift if available, Grep/Read otherwise)
2. Check the spec document and plan document
3. Check previously completed task outputs

**If you can resolve:** re-dispatch the implementer with the additional context. This counts as 1 NEEDS_CONTEXT attempt.

**If you cannot resolve:** present the question to the user. Wait for their answer. Re-dispatch with the answer.

**Limit:** Maximum 2 NEEDS_CONTEXT re-dispatches per task. After 2, escalate to the user: "The implementer has asked for context twice and still cannot proceed. Here is what was asked and what was provided. How should we handle this?"

#### BLOCKED

The implementer cannot proceed due to a hard blocker (missing dependency, broken environment, ambiguous spec).

**Present to the user immediately.** Never silently skip or auto-resolve a BLOCKED task.

**`silently` is the load-bearing word.** The rule forbids a skip nobody asked for and nobody can see
— it does not forbid a skip the approved plan explicitly authorized in writing and the run announces
loudly. Which of the two you are in is decided by the blocked task's `**Failure:**` field (plan rule
20), and by nothing else:

<!-- zuvo:blocked-carveout-start -->
| Blocked task's plan `**Failure:**` value | What happens when the implementer reports BLOCKED |
|---|---|
| `halt`, or no `**Failure:**` line at all | Present the three options below and wait for the user's decision. Nothing is auto-resolved, nothing is auto-skipped. |
| `skip-and-continue` | No prompt. Mark the task SKIPPED with reason code `skipped-plan-declared` (`session-state.md`), print `[AUTO-DECISION]: Task N blocked; plan declares Failure: skip-and-continue → SKIPPED. Blocker: <one line>.`, propagate `SKIPPED_BY_DEPENDENCY` to dependents per the Dependency State Contract (their reason code is `skipped-dependency`, NEVER `skipped-plan-declared` — only the task that actually declared the strategy carries that code), **emit the task telemetry block and its `task-telemetry.jsonl` append exactly as `Required Telemetry` specifies for a terminal non-COMPLETED task** (`implementer-status=BLOCKED`, `failure-strategy=skip-and-continue`, `acceptance-verified=[]`), and continue with the next task. Record it in the final summary like any other non-COMPLETED task. |
<!-- zuvo:blocked-carveout-end -->

**`skip-and-continue` is the ONLY declared value that changes what an implementer-reported BLOCKED
does.** Every other value takes the `halt` row above — including `degraded:<desc>`, which is
deliberately absent from the table because it is not a BLOCKED disposition at all: it is consumed at
exactly ONE site, the Post-Cap Autonomous Disposition described two paragraphs down.

**Value matching is EXACT — trim, and nothing else.** The declared value is read verbatim from the
plan's `**Failure:**` line with only leading/trailing whitespace stripped: no case folding, no
punctuation normalisation, no synonyms. `halt` and `skip-and-continue` must match those lowercase
tokens byte-for-byte, and a `degraded:` declaration is recognised by the exact lowercase `degraded:`
prefix — **colon included** (everything after the colon is opaque free text). A bare `degraded` with
no colon is NOT a recognised value: plan-lint rejects it, because the retro reader matches
`degraded:` and a colon-less value would otherwise pass the lint and then be tallied `unknown` by the
very report it was declared for. So a `**Failure:**` line whose value is padded with
extra spaces IS still `halt`, while `Halt`, `SKIP-AND-CONTINUE`, or `Degraded: …` are NOT — they are
unrecognised values, and `scripts/zuvo-home/verify-plan-dag` rejects them at plan-lint time with
`failure-strategy: Task N declares unrecognised failure strategy "<val>"` and exit 1, so a plan
carrying one never reaches execution. This is the same trim-only, case-sensitive rule that script
applies; the two must never disagree.

That table is CLOSED — those two rows are every case. **An agent may NEVER infer, upgrade, or invent
a Failure strategy at run time. It reads the one the approved plan declares, or it prompts.** An
approved plan's `**Failure:**` line was written by a human and approved at the entry gate, so a skip
taken under it is human-attributable; a strategy the agent picked mid-run would not be, and that is
exactly the self-granted bypass this rule exists to prevent. "The blocker looks minor", "the task
seems optional", and "the plan probably meant skip" are not `skip-and-continue`.

`degraded:<one-line description>` is read at exactly ONE site, and it is not this one: the **Post-Cap
Autonomous Disposition** in `../../shared/includes/no-pause-protocol.md`, where it pre-authorises
case (c) with a named fallback and is recorded through the existing
`[POST-CAP: DEFERRED] … default=<X>` form into the existing `### Post-Cap Dispositions` section of
the Final Summary. It gets no parallel section here and no state of its own.

<!-- zuvo:degraded-not-blocked-start -->
**Taking a plan-declared `degraded:` fallback NEVER yields a `BLOCKED_*` state** — a reduced-but-delivered result is the outcome the approved plan chose, not a hard gate failure. The ONE case where a task whose plan line says `degraded:` still ends `BLOCKED` is unrelated to the fallback: the implementer reported a hard blocker, which takes the `halt` row of the BLOCKED carve-out table in `skills/execute/SKILL.md` (and, with no user to ask, the async branch sets that task `BLOCKED` and propagates `BLOCKED_BY_DEPENDENCY`) — there the `degraded:` fallback was never reached, so no `degraded:` outcome was ever produced.
<!-- zuvo:degraded-not-blocked-end -->

(That paragraph is byte-identical between these anchors in `no-pause-protocol.md`; a test reads it
out of that file and asserts this one agrees, because that file also lists `BLOCKED_*` as a
legitimate stop and a literal-minded agent reads "reduced outcome" as a gate failure.)

Provide three options:
1. **Provide context** — "I can provide the missing information: [user types it]"
2. **Skip this task** — "Skip and continue with the next task. This task will be marked SKIPPED."
3. **Abort pipeline** — "Stop execution entirely. Completed tasks are preserved."

If the user picks option 1, re-dispatch the implementer with the provided context. If the user picks option 2, mark the task as SKIPPED and note it in the final report. If the user picks option 3, proceed directly to the final summary.

<!-- PLATFORM:CURSOR -->
**Async mode (Codex App, Cursor — no AskUserQuestion):**
**This block is a two-way BRANCH, not a checklist. Take branch A or branch B — never both.** The
steps below were once a single flat bullet list guarded only by the sentence "check the carve-out
first"; read top-to-bottom, a `skip-and-continue` task could be marked SKIPPED by the first bullet and
then BLOCKED by the next one, leaving its dependents split between `SKIPPED_BY_DEPENDENCY` and
`BLOCKED_BY_DEPENDENCY`. The branch is now structural so that reading cannot happen.

**Branch A — the blocked task declares `**Failure:** skip-and-continue`.** The carve-out row wins
outright and NOTHING in branch B applies:
- Mark the task SKIPPED with reason code `skipped-plan-declared`; print the `[AUTO-DECISION]: … plan declares Failure: skip-and-continue → SKIPPED` line — **not** BLOCKED and not branch B's generic line. Having no user to ask does not change which strategy the plan declared.
- Propagate `SKIPPED_BY_DEPENDENCY` to dependents with reason code `skipped-dependency` (NOT `BLOCKED_BY_DEPENDENCY`, which is branch B's propagation, and NOT `skipped-plan-declared`, which only the declaring task carries).
- Emit the terminal-state telemetry block + `task-telemetry.jsonl` append per `Required Telemetry`.
- Continue with the next task. **STOP — do not read branch B.**

**Branch B — every other case** (`halt`, or no `**Failure:**` line at all):
- Set task to BLOCKED
- Propagate BLOCKED_BY_DEPENDENCY to dependent tasks (per Dependency State Contract)
- Emit the terminal-state telemetry block + `task-telemetry.jsonl` append per `Required Telemetry` (`implementer-status=BLOCKED`, and `failure-strategy=` **the value the plan actually declared** — `halt` when there is no `**Failure:**` line, but a task declaring `degraded:<desc>` takes branch B too and must be recorded as `degraded:<desc>`, not flattened to `halt`)
- Continue executing any PENDING tasks that are NOT blocked by this dependency
- Include all BLOCKED tasks with their blockers in the final summary
- Do NOT wait inline — the pipeline continues on independent branches
- Print: `[AUTO-DECISION]: Task N blocked. Continuing with independent tasks. Review BLOCKED tasks in the final summary.`
<!-- /PLATFORM:CURSOR -->

### Step 4: Dispatch Spec Reviewer

Dispatch per environment:
- **Claude Code:** use the Task tool.
<!-- PLATFORM:CODEX -->
- **Codex:** perform this review yourself as a sequential checkpoint pass — a codex thread reviewing a codex author is the same model, so a thread buys no independence here (mechanical workers DO dispatch; see `env-compat.md`).
<!-- /PLATFORM:CODEX -->

```
Agent: Spec Reviewer
  model: "sonnet"   # unless the user passed --model (opus/inherit/…) — then use that, per Model routing
  type: "general-purpose"  # read-only: Read + CodeSift only, no Edit/Write (Explore lacks mcp__codesift__*)
  instructions: read agents/spec-reviewer.md
  input: task spec from plan, spec document, list of files implementer created/modified,
         CODESIFT_AVAILABLE, repo identifier
```

The spec reviewer reads the actual code independently. It does NOT receive the implementer's status report. Its job is to verify compliance with the plan, not to validate the implementer's self-assessment.

### Step 5: Handle Spec Reviewer Verdict

#### COMPLIANT

Proceed to quality review (step 6).

#### ISSUES FOUND

Read the issue list. Each issue has a file:line reference and a description of the gap.

**Re-dispatch the implementer** with the spec reviewer's findings. The implementer fixes the issues. Then re-dispatch the spec reviewer.

**Limit:** Maximum 3 spec review iterations per task. After 3 iterations with unresolved issues, **do NOT pause to ask the user `fix / accept / abort`.** Apply the **Post-Cap Autonomous Disposition** from `no-pause-protocol.md`:
- Reviewer objectively right + determinate fix (maps to an explicit plan/AC requirement) → apply ONE final implementer pass conforming the contract, verify tests/tsc/build, continue. Record `[POST-CAP: FIXED]`.
- Spec itself wrong / contradicts the codebase → amend the plan task's contract, record `[POST-CAP: SPEC-AMENDED]`, continue.
- Genuine irreversible product call → safest reversible default, the decision recorded through `backlog-add` as a process item ("Backlog Persistence" below, **Process item**), record `[POST-CAP: DEFERRED]`, continue (BLOCK only the one item if every path is destructive).

The agent decides and continues — it does not wake the user. Every `[POST-CAP: ...]` line goes into the Final Summary for morning review. A spec-vs-code contract gap is case (a) or (b), never a reason to halt overnight.

### Step 6: Dispatch Quality Reviewer

Dispatch per environment:
- **Claude Code:** use the Task tool.
<!-- PLATFORM:CODEX -->
- **Codex:** perform this review yourself as a sequential checkpoint pass — a codex thread reviewing a codex author is the same model, so a thread buys no independence here (mechanical workers DO dispatch; see `env-compat.md`).
<!-- /PLATFORM:CODEX -->

```
Agent: Quality Reviewer
  model: "sonnet"   # unless the user passed --model (opus/inherit/…) — then use that, per Model routing
  type: "general-purpose"  # read-only: Read + CodeSift only, no Edit/Write (Explore lacks mcp__codesift__*)
  instructions: read agents/quality-reviewer.md
  input: list of production files modified, list of test files modified,
         CODESIFT_AVAILABLE, repo identifier, content of shared/includes/quality-gates.md
```

The quality reviewer applies CQ1-CQ40 on production code and Q1-Q25 on test code from the provided quality-gates.md. It also checks file size limits. For complex tasks, it verifies the test contract was filled correctly (all branches listed, no implementation-derived expected values, all mutations have catching tests).

### Step 7: Handle Quality Reviewer Verdict

#### PASS

Proceed to the comment pass (step 7a).

#### FAIL

Read the failure details. Each failure has a gate ID, file:line reference, and what needs fixing.

**Pre-existing vs diff-introduced (only the latter blocks).** A critical-gate-0 failure (CQ critical gate, a red test) blocks this task ONLY if THIS task's diff introduced it. Cross-check the cited `file:line` against the staged diff and the session `baseline-failures`: if the failure pre-existed your change (it is in the baseline / outside the diff hunks), do NOT block the task on it — record it through `backlog-add` as pre-existing tech debt, unless it is a test already in `baseline-failures`, which the baseline item covers ("Backlog Persistence" below: `--source execute` when the file is one this task edits, that is, a file in the task's Files list or its diff; `--source drive-by:execute` when it is not) and proceed. Blocking every task on the repo's pre-existing redness stalls the whole plan for debt this task did not create.

**Re-dispatch the implementer** with the quality reviewer's findings. The implementer fixes the issues. Then re-dispatch the quality reviewer.

**Limit:** Maximum 3 quality review iterations per task. After 3 iterations with unresolved failures, **do NOT pause to ask the user.** Apply the **Post-Cap Autonomous Disposition** from `no-pause-protocol.md`: a CQ/Q gate failure with a determinate fix → apply it and continue (`[POST-CAP: FIXED]`); a gate that is a genuine false-positive for this code shape → record the rule-mismatch through `backlog-add` as a process item ("Backlog Persistence" below, **Process item**; `T` asks whether the gate ID is a false positive for this code shape, `E` says why) and continue (`[POST-CAP: DEFERRED]` with the gate ID + why it is a false positive); a real design disagreement → record it through `backlog-add` as a process item with both positions in `E`, take the safest default, continue. Surface every `[POST-CAP: ...]` in the Final Summary. The pipeline keeps moving; the user reviews dispositions in the morning, not mid-run.

#### Test-volume policy (HARD — governs Steps 6-7, 7b and the Final-1b fix loop)

The reviewers' coverage gates (Q8 edge inputs, Q11 branch coverage, Q12 symmetry) and the adversarial loop
reward MORE tests and MORE guard code without limit; measured 2026-11-22 they turned a 7-line script into
12 findings and a version printer into a 58-line script with a 162-line test file. The owner's test
policy runs the other way: **a test must name the plausible defect it catches; no nameable defect, no
test; tests are counted per behaviour, never per file or per line, and a module gets one test file.**
So:

- **The task's RED list is the test scope.** A Q8 / Q11 / Q12 finding whose fix is a test OUTSIDE that RED
  list is **RECOMMENDED, not a required fix**, unless an AC of the plan names that input or branch (then it
  is in scope and blocking as before). Record it once through `backlog-add` (`--source execute`); it does
  not consume one of the 3 quality iterations and does not hold the commit. **Exception — a critical gate:**
  Q11 (and any Q gate the quality protocol marks critical) stays blocking for a branch the task's own GREEN
  code implements and no RED case exercises: close it by adding the case to the module's existing test file
  or by removing the branch (never by a new test file), not by downgrading it.
- **Code beyond the GREEN list is scope creep, not a coverage gap.** An extra guard, input hardening or
  behaviour the plan never asked for (an overflow check, clamping, a second output mode) is REMOVED by the
  implementer, not tested. Never grow the code to satisfy a reviewer's hypothetical input. A guard that
  implements a CQ critical gate (input validation at a trust boundary, error handling, tenant scope,
  auth) is never scope creep and is never removed under this rule.
- **No second test file for the same module** (not a `*.smoke.test.*`, `*.edge.test.*`, `*.gaps.*`): new cases
  go into the module's existing test file. A Verify that freezes an exact test count is a floor when a review
  or adversarial fix adds a regression test; record the new count, do not delete the test.
- **A regression test for a review-found real bug is always allowed** (a named wrong output for a named
  input) and must fail on the code before the fix.

### Step 7a: Comment Pass (MANDATORY — every task, before the adversarial review)

Read `../../shared/includes/comment-pass.md` and run its whole sequence — mechanical scope, `CHECK` lines, ledger check, exit valve — with:

- `COMMENT_SCOPE` = every file this task created or modified, production and test: the files in the task's Files field (the list Step 8 stages), plus every file the implementer's DONE report lists as created or modified (single-agent: the files this task wrote), plus every file a fix creates or edits, checked against `git status --porcelain --untracked-files=all` — a check on the record, never a source of paths (files other sessions changed stay out).
- `COMMENT_BASE` = `HEAD`: the orchestrator commits only at Step 8, so HEAD is still the commit the previous task left. Print `COMMENT_BASE=<sha>` once per task, resolved by `git rev-parse -q --verify HEAD || git hash-object -t tree /dev/null` (the empty tree in an unborn repo), and reuse that literal for every re-run in this task. If it is missing (a resume): the same resolver (`git rev-parse -q --verify HEAD || git hash-object -t tree /dev/null`) only when this task has committed nothing, otherwise print `[GATE: comment-pass] BLOCKED rc=2 base unknown`.

```bash
# Quote each path separately, as in 7b; run from repo_root.
COMMENT_BASE=<sha printed above>
rc=0; ~/.zuvo/comment-audit --base "$COMMENT_BASE" --files "<written-file-1>" "<written-file-2>" --skill execute || rc=$?
```

- **rc 1** → fix every finding in-run (multi-agent: re-dispatch the implementer with the finding lines) and re-run until rc 0 — no cap, no backlog; history moves into the Step 8 commit message. The one exception is the exit valve: findings that cannot be fixed without harming the code and exceed the justification cap → print `[GATE: comment-pass] BLOCKED rc=1 ids=<id,…> <reason>` and stop the task for a human.
- **rc 0** → settle each `CHECK` claim once by TEST-OR-GO and list it in the task report as `CHECK settled: <file:line> test|removed|softened`. A settling edit (a test added, a number removed) means one more helper run, and the marker takes that last clean run's id. Confirm the ledger with the include's `awk` lookup: a row for every path in scope (no row → `[GATE: comment-pass] BLOCKED rc=0 no ledger row for run=<id>`; a scoped path without a row → re-run over the full scope), then print `[GATE: comment-pass] PASS run=<id> files=<n> justified=<k>[ ids=<id,…>][ env=<NAMES>]` or `N/A (run=<id> no audited source)`; `N/A (no files written)` is printed only when the scope is empty (include step 1), with no run, and proceed to Step 7b. A TEST-OR-GO test goes into a test file already in the task's Files; a new file (test or production) is added to the task's Files record before Step 8 stages. If the pass added or changed a test or changed code, re-run the task's Verify command for those files, and send an added or changed test back to the quality reviewer (multi-agent Step 6; single-agent: the quality pass, item 4) for one targeted pass on that test, outside the 3-iteration cap, before 7b.
- **any other rc** → fix the invocation; if it cannot be fixed, print `[GATE: comment-pass] BLOCKED rc=<n> <reason>` and do not commit the task.

Running the pass before 7b means the cross-model review sees the comments as they will ship.

### Step 7b: Adversarial Review (MANDATORY — do NOT skip, every task)

After quality review and the comment pass (step 7a) pass, run cross-model adversarial review. This runs for ALL tasks regardless of complexity.

```bash
# Scoped review patch on stdout — the git index is NEVER touched (no staging).
# PATH args = this task's written files (execution-state "## Files Changed").
# Quote each SEPARATELY — never one space-joined string or a bare $FILES: zsh does
# not word-split an unquoted expansion, so the helper gets the whole list as ONE
# path, matches nothing and exits 2. Use "${FILES[@]}" for an array.
# With NO PATH args the helper reviews the WHOLE dirty tree, untracked files
# included, and that content is sent to the external providers — always scope it.
# `|| _prc=$?` (never `; _prc=$?`): under `set -e` the plain form aborts the shell
# at the assignment, so exit 3 and the BLOCKED branch would never be reached.
# The BLOCKED branch ends in `false`, so the block's own exit status is non-zero:
# printing alone lets a `set -e` / `if ! …` caller sail past a review that never
# ran. `false`, not `exit`, so an inlining caller's shell is not killed.
if [ -x "$HOME/.zuvo/build-review-patch" ]; then
  _prc=0; _patch=$("$HOME/.zuvo/build-review-patch" "<written-file-1>" "<written-file-2>") || _prc=$?
  if [ "$_prc" -eq 3 ]; then echo "adversarial review: skipped (no changes)"
  elif [ "$_prc" -ne 0 ]; then echo "BLOCKED: build-review-patch failed (rc=$_prc). Adversarial review did NOT run; do NOT proceed to commit and do NOT report this skill complete" >&2; false
  else printf '%s\n' "$_patch" | ~/.zuvo/adversarial-review --mode code --artifact "zuvo/context/adversarial-task-<task-N>.txt"; fi
else
  ~/.zuvo/adversarial-review --mode code --artifact "zuvo/context/adversarial-task-<task-N>.txt" --files "<changed files>"
fi
```

**Record the verdicts** after triage: every finding is fixed, rejected (a false positive) or deferred — record each by its `ID:` in ONE call, `~/.zuvo/adversarial-review --record-disposition ID-1 fixed --record-disposition ID-2 rejected …`, per `../../shared/includes/adversarial-loop.md` Step 4.9 (the review lists its IDs on stderr).

Mode selection:
- default task -> `--mode code`
- auth / tenant / payment / crypto / PII -> `--mode security`
- migrations / schema / DDL -> `--mode migrate`

If `adversarial-review` is not in PATH: `~/.zuvo/adversarial-review` (stable; the versioned cache path breaks after any release)

The captured artifact path is mandatory for commit gating. Use the current task number in the filename:
- Task 1 -> `zuvo/context/adversarial-task-1.txt`
- Task 9 -> `zuvo/context/adversarial-task-9.txt`

**Diff-scope guard (filter findings to changed paths).** The command above scopes the *input* to the review patch, but a reviewer/harness can still emit findings on files outside it. Before applying verdict rules, capture the changed-file set and validate every finding's path against it.

**The scope list MUST be derived from the same paths the helper was given** — one source of truth. A scope list built from the whole dirty tree is *wider* than a PATH-scoped patch, so it would accept findings on files that were never reviewed. Do **not** use `git diff --staged --name-only` either: nothing is staged, so it comes back empty and marks every real finding out-of-scope.

```bash
# Default: the exact PATH args passed to build-review-patch above.
printf '%s\n' "<written-file-1>" "<written-file-2>" | sort -u > zuvo/context/task-<task-N>-scope.txt
```

Two variants, matching how the helper was actually invoked. Both ask **git** for the file list — never scrape the file names out of the patch text. Stripping the conventional `b/` prefix off the `+++` header lines looks equivalent and is not: under `diff.noprefix=true` (or `diff.mnemonicPrefix`) that prefix is absent, the expression matches nothing, and an empty scope list makes the guard accept **every** finding, including ones on files that were never reviewed. A silent pass-everything is worse than no guard.

```bash
# No PATH args — same set the helper covers with no PATH args, by construction.
{ git diff --name-only; git diff --cached --name-only; git ls-files --others --exclude-standard; } \
  | sort -u > zuvo/context/task-<task-N>-scope.txt

# --base <ref> — the patch spans commits since <ref>, so the scope must too
# (untracked files are in the patch either way, so they stay in the list).
{ git diff --name-only <ref>; git ls-files --others --exclude-standard; } \
  | sort -u > zuvo/context/task-<task-N>-scope.txt
```

For each finding, confirm its file path appears in that scope list. A CRITICAL/WARNING finding targeting a file NOT in the review patch is recorded through `backlog-add` with `--source drive-by:execute` ("Backlog Persistence" below; `drive-by-findings.md`), NOT a task blocker — only findings intersecting the reviewed file set gate the commit. This prevents whole-repo scans from misattributing pre-existing findings to the task's diff.

Wait for complete output. Then:
- **Binary unavailable / no verdict produced** → `BLOCKED_ADVERSARIAL_UNAVAILABLE`. Do not commit.
- **Plan-accepted risk** → if a CRITICAL maps to a risk the plan EXPLICITLY accepts (match the plan's `## Review Trail` entries and any per-task `> **Accepted risk note**` block), do NOT auto-fix AND do NOT pause to ask — the plan already made this decision at the approved entry gate. Confirm-accept-as-planned automatically: record `[POST-CAP: DEFERRED] adversarial CRITICAL <X> — accepted per plan Review Trail` in the Final Summary, proceed. (Per `no-pause-protocol.md`: re-litigating a plan-accepted risk mid-run is the waste; the user reviews the disposition in the Final Summary.) Only if the CRITICAL is a NEW risk the plan did NOT anticipate does it route to the normal CRITICAL fix path below.
- **CRITICAL** → re-dispatch implementer to fix, re-run quality reviewer, then re-run adversarial on the updated staged diff.
- **WARNING** (< 10 lines, localized) → re-dispatch implementer to fix, re-run quality reviewer, then re-run adversarial.
- **Speculative input-hardening WARNING / INFO** → a WARNING or INFO (never a CRITICAL: the CRITICAL bullets above win) that asks to harden an input no plan AC names (an overflow, a pathological encoding, a flag the task does not implement) and names no concrete wrong output, or that carries a confidence < 50 from the review's own re-scorer (the adversarial output has no numeric confidence, so you never assign one yourself), goes to the ledger through `backlog-add` WITHOUT a fix, per the Test-volume policy above. A finding about security, tenant isolation, authorisation, injection or data loss is never in this class, whatever its label and whether or not an AC names the input.
- **WARNING** (large/cross-file) or **INFO** → proceed only if logged as known concerns (max 3, one line each) and each recorded through `backlog-add`: `--source execute` in a file this task edits, `--source drive-by:execute` otherwise ("Backlog Persistence" below; `backlog-protocol.md` "Filing from a skill", **Adversarial review**).

**Re-run ECONOMY (HARD caps — the loop multiplier measured 2026-07-18: ~10 full 4-min adversarial
invocations for ONE task).** Per task: at most **2 FULL-diff runs + 1 DELTA run**, total. After a fix,
re-run on the **DELTA since the last artifact** (`git diff <last-reviewed-staged>..HEAD` equivalent —
the 2.2KB fix diff, not the whole task again). If the wrapper's 30k cap omitted files, run ONE
supplement on the omitted set — never per-file supplement chains. When the cap is exhausted: triage
remaining findings by EVIDENCE (base-code comparison) without another run — a finding refuted once
with base-code proof becomes KNOWN: record it in the FACTS block of any later invocation and NEVER
re-triage it (the field run re-litigated the same legacy-RS-403 semantics three times because each
fresh provider pass re-discovered it).

**Retry limit (distinct vs. relooped).** Track a loop-local finding fingerprint (`file|rule-id|signature`, a key for this retry count only, never written anywhere) for each CRITICAL across iterations:
- Each iteration surfaces a NEW distinct CRITICAL fingerprint (progressive hardening) → allow continued iteration up to a ceiling of 6. A blunt 3-cap would ship a real bug when several distinct CRITICALs are legitimately found in sequence.
- The SAME CRITICAL fingerprint reappears after a fix attempt (relooped, not converging) → hard-stop at 3 with `BLOCKED_ADVERSARIAL_LOOP` and surface the exact findings to the user.

(`adversarial-loop.md` STOPs on a new distinct CRITICAL in its own validation-rerun; execute deliberately diverges here because it owns the full per-task fix loop, not a single validation pass.)

### Step 7c: Self-Review Gate + Branch Drift Check

Before committing, verify the task still satisfies the required gate order:

- multi-agent mode: implementer `DONE*` -> spec review `COMPLIANT` -> quality review `PASS` -> comment pass `PASS` (or `N/A`) -> adversarial verdict recorded
- single-agent mode: `[GATE: spec-compliance]`, `[GATE: cq-critical]`, `[GATE: comment-pass]` and `[GATE: adversarial-done]` must all be present

If any gate marker or verdict is missing: stop with `BLOCKED_MISSING_GATE`.

**Comment pass, both modes.** `[GATE: comment-pass]` from Step 7a is required in multi-agent and single-agent mode alike: a missing marker, or a PASS whose run id has no ledger row, → `BLOCKED_MISSING_GATE`; a `BLOCKED` marker leaves the task uncommitted. If any file in scope was changed or created after the last clean 7a run (7b fixes, anything), re-run Step 7a over the grown scope with the same `COMMENT_BASE` before Step 8's `git add`, fix to rc 0, and print the marker with the new run id.

Then compare branches:

```bash
git branch --show-current
```

If the current branch differs from `branch:` in `zuvo/context/execution-state.md`:
- stop with `BLOCKED_BRANCH_MISMATCH`
- print both branch names
- require an explicit user/runtime decision before committing on the new branch

If the branch change was intentional, update `branch:` during Step 9 and note it in task telemetry.

### Step 7d: Acceptance Proof (MANDATORY — the behavior gate)

Spec-review checks **textual compliance with plan** (did you implement what the plan said). Quality-review checks **code health gates** (CQ/Q). Adversarial review checks **diff text for hazards**. None of those check that **behavior matches Acceptance Criteria** when the code is actually exercised. This step does.

Read `../../shared/includes/acceptance-proof-protocol.md` for the surface taxonomy and proof shapes if not already loaded.

For the current task:

1. **Read the task's `Acceptance Proof:` block from the plan.** It lists one or more AC ids, each with `Surface`, `Proof`, `Expected`, `Artifact` fields.

2. **For each AC in the block:**
   - Set up preconditions (fixtures, env vars, seeded data) listed in the proof block.
   - Run the proof procedure exactly as written:
     - `backend-logic` / `api` / `integration` / `config` — execute the shell command or HTTP call. Capture stdout/stderr + exit code to `Artifact:` path.
     - `db` / `db-data` — run migration / sample query, capture schema dump or query results to artifact.
     - `ui` — drive Playwright or chrome-devtools MCP through the interaction script. Save screenshot + DOM snapshot to artifact.
     - `docs` — run linter / link checker, capture report.
   - Compare actual output against `Expected:` field.
   - If actual matches Expected → mark AC#x VERIFIED. If not → AC#x BROKEN with one-line observed-vs-expected.

3. **Independence requirement.** In multi-agent mode, dispatch a separate Acceptance Verifier agent (Sonnet, Explore type) given ONLY the task spec, the proof block, and access to run the proof. The verifier must NOT receive the implementer's status report. In single-agent mode, print `[CHECKPOINT: switching to acceptance-verifier role]` and treat the proof execution as a separate pass that does not trust implementation claims.

4. **LLM-judge fallback for UI subjective dimensions.** If the AC includes a subjective visual quality the proof cannot deterministically assert (e.g., "chip renders with affordance suggesting atomic edit"), after capturing the screenshot dispatch a Sonnet judge with `(AC text, screenshot path, DOM snapshot)` and require a binary `VERIFIED` / `BROKEN` token plus a one-sentence justification. Default to deterministic — only invoke judge when AC truly demands subjective measurement.

5. **Verdict:**
   - All ACs VERIFIED → emit `[GATE: acceptance-verified] <ac-ids> artifact=<paths>` and proceed to Step 8.
   - Any AC BROKEN → re-dispatch the implementer with the BROKEN list and observed-vs-expected detail. Re-run from Step 4 (spec review) on the next iteration. Maximum 3 acceptance iterations per task. After 3 unresolved iterations, mark BLOCKED with `BLOCKED_ACCEPTANCE_PROOF_FAILURE` and surface to user.
   - Proof cannot run (missing precondition, broken environment) → BLOCKED with `BLOCKED_PROOF_PRECONDITION_FAILED`. Do not commit the task — fixing preconditions is the next action.

6. **Artifact retention.** Every successful proof writes to `zuvo/proofs/task-<N>-report.md` (ONE consolidated report per task, one `## <ac-id>` section each — protocol hard rule #7 after the 2026-07-17 "171 proof files in one run" incident; binary evidence like `task-<N>-<ac-id>.png` may sit alongside and be linked). The path is recorded in telemetry's `acceptance-verified` field for retro and audit. Failed proofs write to the same path with a `.failed` suffix and are kept for the implementer's re-dispatch context.

**No `[GATE: acceptance-verified]` marker = task remains IN_PROGRESS, no commit allowed.**

### Step 8: Commit

Only after spec review (COMPLIANT), quality review (PASS), the comment pass (`[GATE: comment-pass]` PASS or N/A), and adversarial review (NO ISSUES or non-critical only), the orchestrator creates the commit:

1. Stage only the files listed in the task's "Files" field: `git add <file1> <file2> ...`, never a `wrote=` path `backlog-add` printed: those go into the run's one closing commit (`backlog-protocol.md` "Filing from a skill", **Committing what backlog-add wrote**)
2. Never use `git add -A` or `git add .`
3. Verify `zuvo/context/adversarial-task-<task-N>.txt` exists, is non-empty, and covers the task's
   SUBSTANTIVE diff. **Freshness is SEMANTIC, not mtime (HARD — the 2026-07-18 field run lost 40+
   min to this):** a post-adversarial edit invalidates the artifact ONLY if it changes production
   logic. Lint/format/whitespace fixes, comment edits, test-only/snapshot changes, and renames do
   NOT invalidate it — committing them under the existing artifact is correct, not a gate bypass
4. Commit with the message from the task's Commit step
5. The implementer does NOT commit — it only writes files and runs verification

### Step 9: Write Session State Immediately

MANDATORY: Rewrite `zuvo/context/execution-state.md` immediately after each successful commit using the WRITE protocol from `session-state.md`.

This is the only resumable artifact. If context is compacted, lost, or the session crashes, `execution-state.md` is the source of truth. Failure to rewrite it is a blocking bug. Treat it exactly like a failed test.

**Refresh the watchdog heartbeat** at the same time (its mtime is the "last action" clock that keeps the stall watchdog seeing the run as ALIVE — per `stall-recovery.md`):

```bash
# >>> zuvo:stall-watchdog (heartbeat after each task)
_HB="$(git rev-parse --show-toplevel 2>/dev/null || pwd)/zuvo/context/execute.heartbeat"
[ -d "$(dirname "$_HB")" ] && printf 'status: running\nskill: execute\nresume: zuvo:execute\ncron_id: %s\nnote: task %s/%s done\n' \
  "$(sed -n 's/^cron_id:[[:space:]]*//p' "$_HB" 2>/dev/null | head -1)" "$N" "$M" > "$_HB" 2>/dev/null || true
# <<< zuvo:stall-watchdog
```

Also append this task to `## Completed Work Units` in `zuvo/context/project-context.md`. If the branch changed intentionally for this task, update the stored `branch:` value at the same time.

### Step 9b: Mark Completed + Emit Telemetry

Print to the user:

```
--- Task N/M: [Task Name] ---
Status: COMPLETED
Files changed: [list]
Mode: [multi-agent|single-agent] (fallback: [none|reason])
Spec review: COMPLIANT (iteration [N])
Quality review: PASS (CQ: [score]/[applicable], Q: [score]/[applicable])
Adversarial review: [PASS / N findings (N critical) / BLOCKED]
Verify: [command -> exit code]
```

Then print the task telemetry block from `Required Telemetry`.

**Then persist it.** Printing alone loses it — the block is chat output and nothing downstream can
read it. Append one JSON line to `zuvo/context/task-telemetry.jsonl` (contract:
`../../shared/includes/session-state.md` → `zuvo/context/task-telemetry.jsonl`).

**This append is a DIAGNOSTIC, never a gate.** If it fails — for any reason, including a missing
`python3` — print the `[WARN]` line and continue to Step 10. It is never a failed test, never a
`BLOCKED_*` state, and it never halts or retries the task. Do not add a retry, a preflight check, or
an abort on failure. (Stated here and again in `session-state.md` on purpose: the file it sits next
to, `execution-state.md`, is blocking-by-contract, and that default must not bleed across.)

**Why here and not in Step 9 or Step 10.** Step 9 is blocking-by-contract in four separate places —
a must-never-block write placed inside it invites exactly the harden-into-a-gate drift above. Step 10
is explicitly best-effort maintenance that may be skipped entirely, so a write there would silently
lose records. Accepted cost of this placement: Step 10 can downgrade `codesift` to `index-failed`
*after* the line is written, and the file is append-only, so that downgrade is not back-written. Do
not "fix" that by moving the write to Step 10.

Fill each `TT_*` value from the `[TELEMETRY]` block you just printed. Every value is passed to
`python3` as its **own `argv` element** — the shell quotes exactly once and python never re-parses,
so a task name containing `"`, a `verify` string containing `=` and spaces, or an
`acceptance-verified` entry containing `@` all survive verbatim (**CQ31**: argv array, never an
interpolated command string).

Three value rules that are easy to get wrong:

- **`TT_ACCEPTANCE_VERIFIED` is ONE JSON array literal** — `'["AC2@zuvo/proofs/task-4-report.md"]'`,
  not a comma-separated string. An AC id or an artifact path may legally contain a comma, and
  splitting on `,` silently turns one element into two. (Same rule as `degraded:<desc>` in
  `failure-strategy`: never tokenise a value that can contain the separator.) Empty is `[]`.
- **`TT_TASK` and `TT_BACKLOG_ADDS` default to `-1`, not `0`.** Both are ints, so a forgotten
  substitution still parses and the record still lands (never a gate) — but `-1` is an impossible
  value a reader can spot, where `0` would read as "task 0, zero backlog adds" and lie plausibly.
- **The output root is `$ZUVO_OUTPUT_DIR`, else the git root** — the same derivation
  `execution-state.md` uses. There is deliberately **no `pwd` fallback**: if neither resolves, the
  block takes the `[WARN]` path instead of dropping telemetry into whatever directory the shell
  happens to sit in.

```bash
# >>> zuvo:task-telemetry
TT_AT="${TT_AT:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}"
TT_SESSION_ID="${TT_SESSION_ID:-<session-id>}"
TT_RETRO_SESSION_ID="${TT_RETRO_SESSION_ID:-<retro-session-id>}"
TT_TASK="${TT_TASK:--1}"                                 # int; -1 = unsubstituted sentinel
TT_TASK_NAME="${TT_TASK_NAME:-<task-name>}"
TT_SURFACE="${TT_SURFACE:-<surface>}"
TT_MODE="${TT_MODE:-<mode>}"
TT_FALLBACK_PATH="${TT_FALLBACK_PATH:-none}"
TT_WRITER_MODEL="${TT_WRITER_MODEL:-<writer-model>}"
TT_REVIEWER_ROUTE="${TT_REVIEWER_ROUTE:-<reviewer-route>}"
TT_IMPLEMENTER_STATUS="${TT_IMPLEMENTER_STATUS:-<implementer-status>}"
TT_SPEC_REVIEW="${TT_SPEC_REVIEW:-<spec-review>}"
TT_QUALITY_REVIEW="${TT_QUALITY_REVIEW:-<quality-review>}"   # FULL per-file string, never decomposed
TT_ADVERSARIAL="${TT_ADVERSARIAL:-<adversarial>}"
TT_VERIFY="${TT_VERIFY:-<verify>}"
TT_ACCEPTANCE_VERIFIED="${TT_ACCEPTANCE_VERIFIED:-[]}"   # ONE JSON array literal, never comma-split
TT_CODESIFT="${TT_CODESIFT:-<codesift>}"
TT_BACKLOG_ADDS="${TT_BACKLOG_ADDS:--1}"                 # int; -1 = unsubstituted sentinel
TT_FAILURE_STRATEGY="${TT_FAILURE_STRATEGY:-halt}"       # defaults to halt, never null
# Output root: the SAME derivation execution-state.md uses (report-output-location.md).
# NO `pwd` fallback on purpose — telemetry written into whatever directory the shell
# happens to sit in is worse than telemetry not written, so an unresolvable root
# yields an empty path and the python tail below turns that into the documented [WARN].
ZUVO_DIR="${ZUVO_OUTPUT_DIR:-}"
if [ -z "$ZUVO_DIR" ]; then
  _TT_ROOT="$(git rev-parse --show-toplevel 2>/dev/null || true)"
  if [ -n "$_TT_ROOT" ]; then ZUVO_DIR="$_TT_ROOT/zuvo"; fi
fi
TT_PATH="${ZUVO_DIR:+$ZUVO_DIR/context/task-telemetry.jsonl}"
python3 - \
  "$TT_AT" "$TT_SESSION_ID" "$TT_RETRO_SESSION_ID" "$TT_TASK" "$TT_TASK_NAME" \
  "$TT_SURFACE" "$TT_MODE" "$TT_FALLBACK_PATH" "$TT_WRITER_MODEL" "$TT_REVIEWER_ROUTE" \
  "$TT_IMPLEMENTER_STATUS" "$TT_SPEC_REVIEW" "$TT_QUALITY_REVIEW" "$TT_ADVERSARIAL" \
  "$TT_VERIFY" "$TT_ACCEPTANCE_VERIFIED" "$TT_CODESIFT" "$TT_BACKLOG_ADDS" \
  "$TT_FAILURE_STRATEGY" "$TT_PATH" <<'PY' \
  || echo "[WARN] task-telemetry append failed — continuing (diagnostic file, never a gate)" || true
import json, os, sys

# fcntl is POSIX-only; import it defensively so a platform without it degrades
# to an unlocked append instead of failing the import and losing the record.
try:
    import fcntl
except ImportError:
    fcntl = None

# Schema SSOT: shared/includes/session-state.md -> zuvo/context/task-telemetry.jsonl.
# Key list and order must match that table exactly; a test diffs the two.
K = ["at", "session-id", "retro-session-id", "task", "task-name", "surface",
     "mode", "fallback-path", "writer-model", "reviewer-route",
     "implementer-status", "spec-review", "quality-review", "adversarial",
     "verify", "acceptance-verified", "codesift", "backlog-adds",
     "failure-strategy"]

args = sys.argv[1:]
if len(args) != len(K) + 1:
    raise SystemExit("task-telemetry: expected %d argv values + path, got %d"
                     % (len(K), len(args)))
path = args[-1]
# An empty path means the output root could not be resolved (no ZUVO_OUTPUT_DIR and
# no git root). Refuse rather than invent a location -> the shell tail WARNs.
if not path:
    raise SystemExit("task-telemetry: could not resolve the zuvo output root")
rec = dict(zip(K, args[:-1]))

# Typed fields. int() on a non-numeric placeholder raises -> the shell tail WARNs.
# The -1 wrapper defaults are deliberate: they parse (so an unsubstituted record
# still lands, per the never-a-gate contract) yet are impossible values, so a
# reader can spot them. A 0 default would read as a real "task 0 / 0 adds".
rec["task"] = int(rec["task"])
rec["backlog-adds"] = int(rec["backlog-adds"])

# ONE JSON array value, never `split(",")`: an AC id or an artifact path may legally
# contain a comma, and splitting silently turns one element into two. Accepted cost
# of the [] fallback: a malformed value loses its content rather than aborting the
# whole record — this is a diagnostic, and dropping 19 fields to preserve 1 is worse.
try:
    _ac = json.loads(rec["acceptance-verified"] or "[]")
except (ValueError, TypeError):
    _ac = []
rec["acceptance-verified"] = [str(s) for s in _ac] if isinstance(_ac, list) else []
rec["failure-strategy"] = rec["failure-strategy"] or "halt"

line = json.dumps(rec, ensure_ascii=False) + "\n"

# open(...,"a") raises FileNotFoundError when the parent is missing, which would
# degrade this to "always WARN, never persists" on a fresh checkout.
os.makedirs(os.path.dirname(path) or ".", exist_ok=True)

# LOCK_EX because zuvo:execute dispatches tasks in PARALLEL BATCHES — two per-task
# appends can hit this file at the same moment. Unlocked, their bytes interleave
# inside one physical line and BOTH records are lost to a json.loads reader. The
# lock is held across write+flush+fsync, so a crash can at worst leave a truncated
# TRAILING line (readers skip it; see session-state.md "Reader contract").
# A lock failure is intentionally NOT caught: it propagates to the `|| echo` tail as
# the documented [WARN], exactly like every other failure here. Never a gate.
# Retention: unbounded by contract — see session-state.md "Retention".
# fcntl is None on a platform where it could not be imported (see the try/except
# above); the record is still persisted unlocked there, since a lost record is
# worse than a theoretically interleavable one and a single-writer platform
# cannot race with itself anyway.
with open(path, "a", encoding="utf-8") as fh:
    if fcntl is not None:
        fcntl.flock(fh.fileno(), fcntl.LOCK_EX)
    try:
        fh.write(line)
        fh.flush()
        os.fsync(fh.fileno())
    finally:
        if fcntl is not None:
            fcntl.flock(fh.fileno(), fcntl.LOCK_UN)
PY
# <<< zuvo:task-telemetry
```

### Step 10: Update Project Context + Optional CodeSift Reindex

If CodeSift is available, call `index_file(path)` for each created or modified file after the task commit. This is maintenance, not a release gate.

If CodeSift is unavailable or reindex fails:
- record `codesift=unavailable` or `codesift=index-failed` in telemetry
- continue without warning spam

Do NOT run a `search_symbols()` spot-check as a completion gate.

---

## Dependency State Contract

Each task has one of these states:

| State | Meaning |
|-------|---------|
| PENDING | Not yet started |
| IN_PROGRESS | Currently being executed |
| COMPLETED | All review gates passed, committed |
| SKIPPED | User chose to skip at the BLOCKED prompt, OR the plan task declared `**Failure:** skip-and-continue` (reason code `skipped-plan-declared`) |
| BLOCKED | Hard blocker, awaiting user decision |
| BLOCKED_BY_DEPENDENCY | A prerequisite task is BLOCKED |
| SKIPPED_BY_DEPENDENCY | A prerequisite task is SKIPPED (reason code `skipped-dependency`) |

**Propagation rules:**
- When a task transitions to BLOCKED, all dependent tasks transition to BLOCKED_BY_DEPENDENCY.
- When a task transitions to SKIPPED, all dependent tasks transition to SKIPPED_BY_DEPENDENCY **with reason code `skipped-dependency`** — never `skipped-plan-declared` and never `skipped-user`. Those two codes name *why the prerequisite itself* was skipped and belong ONLY to the task that was actually skipped for that reason; a dependent inherits the state, not the cause. Tagging a whole dependent subtree `skipped-plan-declared` would claim a plan declaration those tasks never carried and would inflate the plan-declared count in the retro/telemetry tally.
- A BLOCKED_BY_DEPENDENCY task cannot be started without explicit user override.
- If the user provides an override ("proceed despite missing dependency"), the task transitions back to PENDING and can be dispatched.
- In the final summary, BLOCKED_BY_DEPENDENCY tasks are listed separately from BLOCKED tasks.

---

## Agent Crash Recovery

If an agent dispatch fails (timeout, error, unexpected output):

1. Retry once with the same inputs
2. If it fails again and single-agent mode is allowed in the current runtime: print the mandatory `[MODE SWITCH]` notice, record `fallback-path=agent-failure`, and continue in single-agent mode for the current task
3. If it fails again and single-agent mode cannot satisfy the required gates: mark the task as BLOCKED with reason "Agent failure after retry"
4. Present to the user with the standard 3 options (context, skip, abort)

Do not retry more than once. Two failures on the same dispatch indicate a systemic issue.

---

## After All Tasks Complete

### Phase Final: Whole-feature Smoke Proofs (MANDATORY before COMPLETED)

Per-task acceptance proofs verify each task's slice in isolation. They cannot detect **structural bugs that span multiple tasks** — e.g., the 2026-04-22 codec session where R-1 (validate Set dedup) and R-2 (data loss in stripRedundantVoidCloses) crossed three different tasks (encode, strip, decode) and only manifested when the full encode → transform → decode round-trip ran. Per-task gates passed; structural bug remained.

**Phase Final closes that gap.**

1. **Read the plan's `## Whole-feature Smoke Proofs` section.** It lists one or more SMOKE-id entries, each with `Preconditions`, `Proof`, `Expected`, `Artifact`.

2. **If the section says "Not applicable"** with a justification (e.g., internal subsystem with no end-user flow), accept it and skip to Session State Close. Note `smoke=skipped reason=<text>` in final telemetry.

3. **Otherwise, for each SMOKE proof:**
   - Set up the preconditions (typically heavier than per-task: full fixture set, seeded DB, dev server, sample input file).
   - Run the proof end-to-end. This is **not** a task-level test — it exercises the entire user flow described in the spec.
   - Capture artifact to `zuvo/proofs/smoke-<flow-name>.<ext>`.
   - Compare against Expected invariants.
   - VERIFIED → next smoke. BROKEN → enter recovery loop (step 4).

4. **Smoke failure recovery.** A failed Whole-feature Smoke means tasks individually passed but the feature does not work end-to-end. Do NOT mark the plan COMPLETED. Instead:
   - Identify which AC the failing smoke maps to and which tasks claimed to satisfy that AC.
   - Re-dispatch the implementer for the most likely affected task with the smoke's observed-vs-expected output as failure context.
   - Re-run the affected task's Step 4 (spec review) onward.
   - After the task re-passes per-task gates, re-run the failed smoke.
   - Maximum 3 smoke iterations per failed SMOKE id. After 3, BLOCKED with `BLOCKED_WHOLE_FEATURE_SMOKE_FAILURE` and surface to user with the full observed-vs-expected report.

5. **Verdict:**
   - All SMOKE proofs VERIFIED (or "Not applicable" justified) → emit `[GATE: smoke-verified] <smoke-ids> artifact=<paths>` and proceed to Session State Close.
   - Any unresolved BROKEN after 3 iterations → plan does NOT transition to COMPLETED. Final summary lists the failing smoke with its observed-vs-expected.

**The plan cannot transition to `status: completed` without `[GATE: smoke-verified]` or an explicit "Not applicable" with a recorded justification.**

### Phase Final scale — size the closing gates to the diff (decide ONCE, before Final-1b)

The closing gates (test-audit, aggregate review) have a fixed cost: measured 2026-11-22, a 2-task,
~100-line plan spent 25 of its 30 minutes in Phase Final and one executor hit the wall-clock cap
inside it. The gates are not optional, but their DEPTH scales with the work. Compute once, after the
smoke proofs, with `BASE_SHA` derived as Phase Final-2 step 1 does:

```bash
git -C "$repo_root" diff --numstat ${BASE_SHA}..HEAD   # added+deleted lines and file count; ignore lockfiles/generated
```

`SMALL_PLAN` = the plan has **at most 3 tasks**, **at most 6 changed files** (tests included),
**at most 300 changed lines (added + deleted; a binary or otherwise uncountable change disqualifies)**,
and the diff carries no auth/tenant/payment/crypto/PII, DB-migration or API-contract signal. Print
`[SCALE] small-plan tasks=<n> files=<n> added=<n>` or `[SCALE] full-plan <reason>` and record it in the
telemetry. A plan that is not `SMALL_PLAN` runs every closing gate at full depth exactly as written
below. Final-1b's own fix commits grow the range, so Final-2 step 1 recomputes the same numstat after
them and switches to `[SCALE] full-plan (grew past the small-plan bounds)` when a bound is now exceeded.

### Phase Final-1b: Test Quality Gate (zuvo:test-audit → tier A)

Per-task quality review scores Q1-Q25 per file, but that is in-run self-scoring — field runs still
shipped weak tests. After smoke proofs pass and **BEFORE Phase Final-2** (so the aggregate review's
range covers the test-fix commits), run the gate from `../../shared/includes/test-quality-gate.md`.
Dispatch follows `../../shared/includes/execution-policy.md` through env-compat. Reuse existing
authorization within that policy; session restrictions take precedence. Run each required gate
and report its actual independence or an unmet requirement.

**`SMALL_PLAN` carve-out.** When `SMALL_PLAN` holds AND every file of the `TEST_SCOPE` defined below
(the range's test files plus the pre-existing tests covering touched production files) is in some
task's `Files:` list, AND each of those files ended its task's quality review with no open Q critical
gate AT ITS FINAL REVISION (a test file a later task modified after its task's review is not carved out; so the per-task review scored each one per file and passed it), the cross-vendor test-audit is
skipped: print
`[GATE: test-quality] N/A (small-plan: every test file was scored per-file by its task's quality review) tests=<n>`
and go to Phase Final-2. A test file added OUTSIDE the plan's Files lists, or any non-`SMALL_PLAN`
plan, runs the gate in full.

The gate runs with:

- `TEST_SCOPE` = every test file created/modified across the plan range — derive `BASE_SHA` exactly
  as Phase Final-2 step 1 does, then
  `git -C "$repo_root" diff --name-only ${BASE_SHA}..HEAD` filtered to
  `.test.*` / `.spec.*` / `__tests__/` / `tests/test-*.sh` / `tests/**/*.bats` — PLUS pre-existing
  test files covering production files the plan touched.
- `FIX_COMMIT_PREFIX` = `test(plan):`

The include dispatches the REAL `Skill(zuvo:test-audit …)` on that scope, fixes every file below
tier A in-run (separate `test:` commit, targeted suites re-run green vs the session baseline),
re-audits (max 2 iterations), and emits
`[GATE: test-quality] PASS|WARN|N/A worst=<tier> report=<zuvo/audits/…>` — the on-disk test-audit
report path is the proof of dispatch (same NO-SUBSTITUTION rule as Phase Final-2: an inline
Q-rescoring pass reported as this gate is INVALID). Where nested skill dispatch is unavailable, Phase
Final-2's "Nested `Skill` dispatch unavailable" handling applies here too: run the test-audit procedure inline, write
its report under `zuvo/audits/`, and mark the gate `via=inline degraded:same-model`. Below-A after the cap → WARN, each below-A
file recorded once through `backlog-add` as the include's step 5 prints it (whole-file), with
`--source execute` when a task's Files list or diff touched that test file, else
`--source drive-by:execute`, never silence. Raising a file to tier A obeys the owner's test policy
(Step 7 "Test-volume policy"): strengthen or merge into the module's existing test file, never add a test for a
defect nobody can name and never open a second test file for the same module. Record
`test_quality=<verdict>:<worst tier>:<report path>` in final telemetry, then proceed to Phase Final-2.

### Phase Final-2: End-of-Plan Aggregate Review (MANDATORY — every plan)

Per-task gates (Step 4 spec / Step 6 quality / Step 7b adversarial) review ONE task in isolation — 1–3 files, fresh-from-implementer context. They cannot see **cross-task drift**, **integration bugs between tasks**, or **cumulative design decay** across the 10–20+ tasks a `brainstorm → plan → execute` pipeline produces. Phase Final (smoke proofs) catches end-to-end behavioral breakage; this phase catches end-to-end **code quality** breakage.

Rationale: prior practice was to either (a) skip post-execute review entirely or (b) require the user to manually invoke `/zuvo:review` after merge. Both leak findings into main. The 2026-05-28 retro on `progress-v2` (16 commits, all per-task adversarials green) had `/zuvo:review` TIER 3 surface 4 RECOMMENDED + 2 NIT integration-view findings that per-task gates structurally could not see. Making this phase mandatory closes that gap.

**Skip condition:** If the user invoked execute with `--skip-final-review` in `$ARGUMENTS`, skip this phase and emit `[GATE: aggregate-review] SKIPPED (--skip-final-review)` in telemetry. Reserved for genuine hotfix/cherry-pick cases. Do NOT skip on size, "looks small", or "per-task adversarials were thorough" — those are not valid reasons. Size changes the DEPTH of the review (step 2's `--max-tier`), never whether it runs.

1. **Derive the plan range (worktree-safe — bind git to the worktree's repo, not CWD).**
   ```bash
   # repo_root was resolved in the pre-loop worktree pre-flight. If unset, resolve now —
   # NEVER let a CWD that reset to the main checkout pick the wrong tree.
   repo_root="${repo_root:-$(git rev-parse --show-toplevel)}"
   # Plan base = parent of the first commit of this execute session.
   # Prefer execution-state's recorded base SHA if present; else merge-base with default branch.
   BASE_SHA=$(awk '/^plan_base_sha:/ {print $2; exit}' zuvo/context/execution-state.md 2>/dev/null)
   if [ -z "$BASE_SHA" ]; then
     DEFAULT_BRANCH=$(git -C "$repo_root" symbolic-ref refs/remotes/origin/HEAD 2>/dev/null | sed 's|refs/remotes/origin/||')
     DEFAULT_BRANCH=${DEFAULT_BRANCH:-main}
     BASE_SHA=$(git -C "$repo_root" merge-base HEAD "$DEFAULT_BRANCH")
   fi
   HEAD_SHA=$(git -C "$repo_root" rev-parse HEAD)
   echo "Aggregate review range: ${BASE_SHA}..${HEAD_SHA} (repo_root=$repo_root)"
   ```
   `${BASE_SHA}..${HEAD_SHA}` are content-addressed SHAs: the range resolves to the SAME diff from the main checkout OR any worktree of this repo (one shared object store). So passing the explicit range to `zuvo:review` is **worktree-portable** — a CWD reset to the main checkout does NOT make review diff the wrong branch. That is why worktree isolation is never a reason to skip this gate (see step 4).
   If the range is empty (`git -C "$repo_root" log "${BASE_SHA}..${HEAD_SHA}" --oneline` returns nothing), emit `[GATE: aggregate-review] NO-OP (empty range)` and proceed to Session State Close.
   Re-run the "Phase Final scale" numstat on this range now: Final-1b's fix commits are in it, and a bound exceeded since the earlier `[SCALE]` line turns it into `[SCALE] full-plan (grew past the small-plan bounds)` for step 2.

2. **Dispatch `zuvo:review` on the full plan range — default (FIX-AUTO) mode.**
   Dispatch exactly ONE of these two calls (never both):
   ```
   # not SMALL_PLAN:
   Skill(skill="zuvo:review", args="${BASE_SHA}..${HEAD_SHA}")
   # SMALL_PLAN:
   Skill(skill="zuvo:review", args="${BASE_SHA}..${HEAD_SHA} --max-tier 1")
   ```
   **Depth scales with the plan (`SMALL_PLAN`, computed before Final-1b).** A plan that is not
   `SMALL_PLAN` takes the first form: tier auto-selection lands on TIER 2-3 (a 10–20 task plan clears the
   >500 lines / 15+ files threshold trivially). A `SMALL_PLAN` takes the second form: review's own
   tier table would otherwise promote a 20-line new script to TIER 2 on the single "new production
   file" risk signal and spend three sub-agents on it, so the cap keeps it at TIER 1 (single pass, lead
   inline, adversarial still runs). The review still runs, still applies its fixes, still writes the
   artifact — only the sub-agent fan-out is dropped. Print `[AUTO-DECISION] aggregate review tier capped at 1 (small-plan)`. Do NOT pass `--quick`, `--report-only`, or any other narrowing flag; the whole point is the cross-task pass that also **applies its localized fixes**. Default FIX-AUTO means review fixes MUST-FIX + localized/high-confidence RECOMMENDED in-loop (review's own post-fix gate — verify + adversarial re-validation — guards against over-correction) and defers only NIT + multi-file structural-refactor, which review records through `backlog-add` itself. This is deliberate: per-task gates structurally cannot see cross-task findings, so this phase is where they get **found AND fixed** — which makes a separate manual `/zuvo:review` after execute redundant rather than mandatory. (Prior behavior passed `--report-only`, which SURFACED localized RECOMMENDED but applied nothing — forcing the user to re-run review in fix mode to apply the exact fixes review had already identified. That second pass is the friction this removes; it also contradicted the review skill's own "localized RECOMMENDED → fix in-loop, never silently backlog" rule.)

   **NO-SUBSTITUTION (HARD — closes the "I'll do a lighter pass instead" drift).** Step 2 is the literal `Skill(skill="zuvo:review", …)` dispatch and NOTHING ELSE may stand in for it. Specifically forbidden as a substitute for the review-skill dispatch:
   - a single `Agent`/`Explore` "focused integration pass",
   - an inline lead-authored "cross-task read",
   - "the per-task adversarials already covered it, so a lighter aggregate is enough".
   The per-task adversarial (Step 7b) and this aggregate review are NOT interchangeable: adversarial sees one task's diff text; `zuvo:review` reads the plan + spec + the whole cross-task surface with its own sub-agent panel and FIX-AUTO loop. "4 rounds of adversarial already ran" is the exact rationalization this gate refuses — it justifies a substitute, and a substitute is not the gate. If you find yourself writing "rather than the full review skill", STOP: that sentence is the drift. The ONLY non-dispatch outcomes are the empty-range NO-OP (step 1), the genuine dispatch-error BLOCKED (step 4) and the DEGRADED inline run below — never a self-rolled lighter pass reported as PASS.

   **Nested `Skill` dispatch unavailable (HARD — a defined terminal state, not a silent choice).** Some
   hosts (Codex, Cursor, Antigravity, any harness with no `Skill` tool) cannot dispatch a skill from
   inside a skill. Measured 2026-11-22: three of three such runs either skipped the review and still
   wrote `status: completed`, or substituted a lighter pass without saying so — this rule had no
   outcome for them. It has one now, consistent with `execution-policy.md` ("an inline run is
   explicitly `degraded:same-model`"):
   - Detect it ONCE: no `Skill` tool in the toolset, or the dispatch returns "unavailable". A transient dispatch
     error on a host that does have the tool is retried once and then takes the `BLOCKED (dispatch-failed)`
     path of step 4, not this one. Record `delegation: unavailable` in `zuvo/context/execution_policy.json` only when sub-agent tools are missing too; when they exist (Codex, Cursor, Antigravity usually have them), record `skill_dispatch: unavailable` and let the inline review dispatch its TIER-2 lanes through them. With no sub-agent tools either, the lanes run inline and the review's own validity gate sets its verdict (at most `CONDITIONAL`), which the verdict mapping below carries.
   - Read `../review/SKILL.md` and run it yourself over `${BASE_SHA}..${HEAD_SHA}` exactly as written
     (same tier table, same FIX-AUTO loop, same artifact in `memory/reviews/`). It is a separate pass:
     re-read the diff as if you had not written it.
   - Emit `[GATE: aggregate-review] <verdict> must=<N> rec=<N> nit=<N> risk=<…> artifact=<path> via=inline degraded:same-model report=<memory/reviews/…path>` — the `report=` path must still exist on disk, and
     the cross-model adversarial script (the review's own pass, step 1.6 of its Phase 1) still runs; it needs no skill dispatch.
   - Add the suffix to the completion header, AFTER any AC suffix and as its own parenthesis:
     `## Execution Complete (DEGRADED-REVIEW)` or `## Execution Complete (AC-UNPROVEN: <k>) (DEGRADED-REVIEW)`
     (the AC suffix keeps its exact form), and list the gate under `### Aggregate Review` as
     "independence unmet: same-model".
   - `status: completed` is then LEGAL, because the gate ran and was honestly labelled. A run that did
     neither the dispatch nor the inline pass has not run the gate: it may not write `completed`
     (`[GATE: aggregate-review] BLOCKED (not-run: no-dispatch, inline pass not performed)`).
   The same applies to `test-quality-gate.md`'s `Skill(zuvo:test-audit …)`: inline test-audit,
   `degraded:same-model`, report still written under `zuvo/audits/`.

3. **Capture review verdict.** When the review skill returns, extract from its output:
   - `MUST-FIX` count, `RECOMMENDED` count, `NIT` count
   - `DEPLOYMENT RISK: <LOW|MEDIUM|HIGH>` line
   - Path to the saved review artifact (`memory/reviews/<date>-<feature>.md`)

4. **Localized findings are fixed in-loop; completion is still non-blocking.** Review in FIX-AUTO applies MUST-FIX + localized/high-confidence RECOMMENDED and commits them as part of this phase — the localized fixes the user would otherwise apply by re-running review by hand are already applied, so the post-execute review is redundant by construction, not a required second pass. This phase still does NOT block `status: completed`: anything review could NOT auto-apply (multi-file structural-refactor, or a MUST-FIX whose fix is non-localized / needs a design decision) is surfaced with the artifact path + the standard review NEXT STEPS menu so the user decides post-summary. Record in the Final Summary both what was **fixed** (review's applied commit) and what **remains** for the user.

   The one exception: if `Skill(zuvo:review)` itself errors (skill genuinely missing, or the dispatch mechanism fails), emit `[GATE: aggregate-review] BLOCKED (dispatch-failed: <reason>)` and continue to Session State Close — do not retry, do not silently swallow. The dispatch failure is logged so it surfaces in retros.

   **Worktree isolation is NOT a dispatch failure and NEVER a valid BLOCKED reason.** "CWD resets to the main checkout, so `zuvo:review` would diff the wrong branch" is the exact dodge this gate refuses — it is *solved*, not deferred onto the user. The range is explicit content SHAs (step 1, computed with `git -C "$repo_root"`) that resolve identically from any checkout of the same repo, so review diffs correctly wherever its CWD lands; if review needs to operate on the worktree tree itself, pass `repo_root` to it. A worktree is a `path=`/range argument, not a reason to bail (same rule as `codesift-setup.md`: "a worktree is NEVER a reason to drop analysis"). If you catch yourself writing "worktree", "isolation", or "CWD reset" as the BLOCKED reason — STOP: that sentence IS the drift. Compute the SHA range from `repo_root` and dispatch.

5. **Emit telemetry line — with dispatch proof:**
   ```
   [GATE: aggregate-review] PASS|RECOMMENDED-FOUND|MUST-FIX-FOUND must=<N> rec=<N> nit=<N> risk=<LOW|MEDIUM|HIGH> artifact=<path> via=zuvo:review report=<memory/reviews/...path> [adversarial=fresh|per-task]
   ```
   (`adversarial=per-task` only on the PASS CAP path of step 7; omit the field otherwise.)
   Verdict mapping: read the review's own VERDICT first — `INCOMPLETE` → `[GATE: aggregate-review] BLOCKED (review INCOMPLETE: <its reason>)`, no success artifact; `CONDITIONAL` (an `UNCOVERED-FIX`, a degraded gate) → `RECOMMENDED-FOUND` with the condition quoted in `### Aggregate Review`, never `PASS`. Otherwise `must>0` → `MUST-FIX-FOUND`; else `rec>0` → `RECOMMENDED-FOUND`; else `PASS`. The `via=zuvo:review` token + the `report=<path>` to the review skill's own saved artifact (`memory/reviews/<date>-<scope>.md`, which only the review skill writes) are the **proof of dispatch**. A PASS without a real `report=` path that exists on disk is a substituted gate → it is INVALID; re-emit as `[GATE: aggregate-review] BLOCKED (substituted — no zuvo:review artifact)` and actually dispatch the skill. Never print `via=explore`/`via=adversarial`, and never a bare `via=inline` — those are the substitution markers this gate forbids. The one legal inline form is the labelled `via=inline degraded:same-model` of the unavailable-dispatch rule above, and only when dispatch really was unavailable.

6. **Carry the verdict into Final Summary.** Add an `### Aggregate Review` block (see Final Summary template) listing must/rec/nit counts, deployment risk, and the artifact path. The user reads ONE place to know what `/zuvo:review` would have said.

7. **Write the content-keyed pipeline-entry artifact (REQUIRED — on success only).** After the aggregate review passes, ensure a content-keyed review artifact `memory/reviews/<base7>..<head7>-<slug>.md` exists for the whole plan range, carrying the machine-readable `range:` / `files:` / **`adversarial:`** header per `../../shared/includes/review-artifact.md`. Write it by RUNNING `~/.zuvo/write-review-artifact.sh --base <BASE_SHA> --head HEAD --slug <slug> --proof <proof> [--proof <more>] --verdict <V>` (`../../shared/includes/review-artifact.md` → "Writing the artifact"). **Never hand-write it** (Write/Edit tool, heredoc, `printf >`): the script computes the range, `files:` and the proof binding itself and refuses without a real two-provider driver proof, which a typed file would fake. If it refuses, fix the cause it names (re-run the review or the adversarial pass); never work around it. The `adversarial:` line is NOT optional here: the Completion Gate below requires it because `pg_artifact_proven` rejects an artifact whose proof path does not resolve or holds fewer than 2 `REVIEW BY:` lines — write the path of the proof file the step-2 review produced (`zuvo/proofs/<range-hash>-adversarial.txt`) — **or, when the driver refused that pass, the per-task proofs (see "PASS CAP at the aggregate gate" next).**

   **PASS CAP at the aggregate gate (driver exit 7 — EXPECTED, not a failure).** The driver caps adversarial
   passes at 3 per change per reviewer session and counts a pass when it shares at least half of the SMALLER
   file set with the files under review. Step 7b's per-task passes therefore spend that cap before this gate
   starts: one pass per task on a 3-task plan is already three, so the review's own fresh `--multi` pass is
   refused (exit 7, stderr `PASS CAP:`, "NOTHING WAS REVIEWED"). Measured 2026-11-22: 8 of 10 executor runs hit
   it and improvised ("same-session-same-commit coverage", "reused verified evidence"). The defined handling,
   which `adversarial-loop.md` exit-7 row already prescribes and this phase now follows:
   - Do NOT retry, do NOT pass a narrower scope or a re-based diff to dodge the cap, and do NOT write a
     substitute proof. The single exception (same rule as `adversarial-loop.md`'s exit-7 row and the review's
     post-fix gate): a production file of the range that appears in NO cited proof's reviewed file list gets one
     driver call on exactly those paths; a file a cited proof already reviewed is never re-submitted narrower.
     Let the review skill finish (its fresh pass is the one the cap refused; every other review
     dimension still ran).
   - Cite the proofs the driver's stderr `PASS CAP:` line lists (the counted passes, at most 3, each a
     `zuvo/context/adversarial-task-<N>.txt` or an earlier `zuvo/proofs/*` file). Each must exist and hold >= 2
     `REVIEW BY:` lines (`review-artifact-sync.sh --check` verifies). You may add the proofs of other COMPLETED
     tasks up to the header's 16-ref limit (`review-artifact.md`), preferring the tasks that changed the most
     files. A task that required a per-task adversarial gate and has no proof file is a task whose gate did not
     run — `BLOCKED_MISSING_GATE`, not a reason to cite something else — unless that task's own telemetry records
     why no proof exists (its own Step 7b hit `PASS CAP`, `single_provider_only`, `timeout`, or the task changed
     no code); such a task is simply not citable and is left out of the list. If the stderr lists no proof file, the
     cap cannot be proven: treat it as `[GATE: aggregate-review] BLOCKED (cap-reached without proofs)`.
   - Print `[ADVERSARIAL: cap-reached covered-by=<proof files>]` and put it in the Final Summary's
     `### Aggregate Review` block. The aggregate verdict then carries `adversarial=per-task` (the cross-task
     fresh pass was not possible), never `adversarial=fresh`. Per-task proofs cover each task's own diff, not
     the cross-task integration: say so in the block instead of calling it a fresh review.
   - A fix review applies at this gate (after the cap) gets no pass either, and its coverage is NOT the per-task
     proofs (they predate the fix). Run the regression test that fails before the fix and passes after it
     (`adversarial-loop.md` Step 5) and name the fix in the output; a non-behavioural fix (dead code, type
     narrowing, comment) is proven by the green suite/typecheck plus the diff; a behavioural fix with no such
     test is printed `[ADVERSARIAL: cap-reached UNCOVERED-FIX <R-n>]` under `### Aggregate Review` and left for the user to
     review, never reported as covered.

   **Artifact header (applies to both the fresh-pass and the cap-reached path).** An artifact without the `adversarial:` header grants ZERO pipeline coverage, so following this step without it re-blocks the very push it exists to unblock. Use `BASE_SHA` from step 1, but the range END is `CODE_HEAD=$(git -C "$repo_root" rev-parse HEAD)` recomputed immediately after review's last FIX-AUTO fix commit and BEFORE committing any report/backlog artifacts — step 1's `HEAD_SHA` predates review's fix commits (they would fall outside the artifact and re-block push), while a post-report HEAD makes the range self-referential; a later report commit must not rewrite this machine-readable range. Write `range: ${BASE_SHA}..${CODE_HEAD}` and list the production files the plan touched in `files:` (or `*`). This is the signal the pre-push + CI gates read (`pg_range_reviewed`) so the just-completed, reviewed work can be pushed without re-blocking. Write it **only on success** — if Phase Final-2 ended `BLOCKED`, write nothing, so an unreviewed plan never grants itself pipeline coverage. (The `zuvo:review` dispatch in step 2 already emits a `memory/reviews/` report; this step guarantees that artifact carries the `range:`/`files:` header for the full plan range.)

> **Ordering matters — CI parity runs BEFORE Session State Close (fixed 2026-08-02).**
> Close writes `status: completed` and DISARMS the stall watchdog. When it ran first, a crash
> during CI parity left a plan that looked finished, with no auto-resume — while CI parity's own
> disposition says a scoped failure is "not completable". The durable state must never claim
> completion before the last gate that can withhold it has run.

### Phase Final-3: CI parity (run what CI runs, BEFORE claiming complete)
**Regression fence.** When an acceptance criterion says something must stay UNCHANGED (a flag-off path, a pre-existing suite), declare that path set before the work and verify it is byte-identical at every verification step — see `../../shared/includes/regression-fence.md`. An "unchanged" AC asserted rather than checked is the one nobody catches.


Per-task gates and the aggregate review verify what *this plan touched*. CI verifies the **whole
repository**, with its own command set — and that is where a plan that looks complete turns red
minutes later (observed: 61 legacy-test failures and a TS rootDir error that every scoped gate
missed, because the scoped commands never ran the full suite or the app's tsconfig).

Before setting `status: completed`, for **each in-scope repository**: read the workflows triggered
by `push`/`pull_request` on the default branch (there is usually more than one — CI, typecheck,
lint are often separate files; deploy/nightly/release are NOT in scope) and run their **verification**
commands locally, exactly as written, instead of your own approximations.

```bash
grep -rlE '^\s*on:|pull_request|push' .github/workflows/*.y*ml 2>/dev/null   # candidates, then READ them
```

**Run verification steps ONLY — never the whole job.** Copy the `run:` lines whose purpose is
lint / test / build / typecheck. **Do NOT execute** any step that deploys, publishes, releases,
pushes images or tags, writes to a registry/bucket, or calls an external API with credentials —
a CI job legitimately contains those, and "run the job's steps verbatim" locally would fire them
for real. Skip steps needing secrets, service containers, or CI-only runners and record them as
`ci-parity: <step> skipped (needs <secret|service|runner>)` rather than faking a pass.

Disposition:
- **All green** → emit `[GATE: ci-parity] repo=<name> commands=<n>` and continue.
- **Failures inside the plan's changed scope** → they are yours: fix and re-verify. Not completable.
- **Failures outside the changed scope** → re-run the exact failing case in isolation to confirm it
  reproduces, then report BOTH outcomes (suite run + isolated run). A reproducible pre-existing
  failure does not block, but it MUST be disclosed as `verification debt: <cmd> <n> failing
  (pre-existing, out-of-scope)`. Never classify the plan as a product pass while any **scoped**
  suite is red.
- **No CI workflow present** → record `ci-parity: n/a (no workflow)` and continue; do not invent one.

### Session State Close

Set `status: completed` in `zuvo/context/execution-state.md`. Update `zuvo/plans/active-plan.md` to `status: completed`.

**Disarm the stall watchdog** (per `stall-recovery.md`) — clean finish, so the watchdog must never auto-resume this run again:

```bash
# >>> zuvo:stall-watchdog (disarm — clean finish)
_HB="$(git rev-parse --show-toplevel 2>/dev/null || pwd)/zuvo/context/execute.heartbeat"
[ -f "$_HB" ] && { sed -i.bak 's/^status:.*/status: done/' "$_HB" 2>/dev/null && rm -f "$_HB.bak"; } || true
# <<< zuvo:stall-watchdog
```

Then, if a watchdog cron was armed (Claude Code), read `cron_id:` from the heartbeat and `CronDelete` it — and as belt-and-suspenders, `CronList` → `CronDelete` any job whose prompt contains `[zuvo-watchdog skill=execute project=…]`. Writing `status: done` means even a missed `CronDelete` self-cleans: the next cron fire reads `DONE` and deletes itself.

The files remain on disk — they serve as a record of what was done. `zuvo:execute` will detect `status: completed` on next run and start fresh rather than attempting to resume.

### Final Summary

Print it after the drive-by step and the closing commit below, so it can name every B- or F-id and that commit. Print a completion report.

**Contract output, printed in the FINAL message verbatim (HARD — overrides the response-surface policy).** The `## Execution Complete` header (with its `(AC-UNPROVEN: <k>)` / `(DEGRADED-REVIEW)` suffixes), every `[GATE: …]` marker line including `[GATE: ac-coverage] checked=<N> unproven=<k>`, every `[AC-UNPROVEN: …]` line, and the `### Unproven Acceptance Criteria` section with its `none — all <N> …` line when `k=0`, are the contract lines that evals, graders and downstream readers match on. The router's Response Surface Policy ("formal blocks go to artifacts; finals state the outcome") compresses the prose AROUND them and never them: the full block goes to the artifacts the run already writes, and these lines are printed in the final message. The same holds for every `[ADVERSARIAL: …]`, `[POST-CAP: …]` and `[TEST-RUNNER: …]` marker line and the `### Aggregate Review` verdict and independence lines. Measured 2026-11-22: a Codex executor that weighed the surface policy dropped the `### Unproven Acceptance Criteria` section and the `none —` line while another printed them, so the same assertions passed or failed by which policy the model weighed. The rest of the summary (task table, file list, verification evidence) may be terse. **Mechanical form: END the final message with this tail, in this order, however short the message above it is** (a link to the summary file is not a substitute — a Codex run on 2026-11-22 wrote the section to the file and left it out of its final message):
```
[GATE: ac-coverage] checked=<N> unproven=<k>
### Unproven Acceptance Criteria
<k = 0: none — all <N> Coverage Matrix ACs have a COMPLETED claiming task | k > 0: one [AC-UNPROVEN: …] line per unproven AC>
```

**The header is conditional:** `<k>` IS the number of
`[AC-UNPROVEN: …]` lines the AC-coverage item of the final Completion Gate emitted (one per
unproven AC — see that item for the single definition of PROVEN), so if it emitted `k > 0` of
them, the header MUST read `## Execution Complete (AC-UNPROVEN: <k>)` (followed by ` (DEGRADED-REVIEW)` when that suffix also applies) — a bare
`## Execution Complete` is a contract violation whenever `k > 0`, because it hides that the plan
landed with an AC nothing verified.

```
## Execution Complete [(AC-UNPROVEN: <k>) — iff k > 0] [(DEGRADED-REVIEW) — iff the aggregate review ran inline]

**Plan:** [plan document path]
**Tasks:** N completed, M skipped, K blocked
**Adversarial coverage:** X / N tasks
**Mode shifts:** [none | Task N -> single-agent (reason)]

### Task Results
| # | Task | Status | CQ Score | Q Score | Notes |
|---|------|--------|----------|---------|-------|
| 1 | [name] | COMPLETED | 34/37 | 22/24 | — |
| 2 | [name] | COMPLETED | 35/37 | 21/24 | Concern: [brief] |
| 3 | [name] | SKIPPED | — | — | Blocker: [brief] |

### Files Changed
[list all files created, modified, or deleted across all tasks]

### Aggregate Review
[from Phase Final-2 — copy the [GATE: aggregate-review] telemetry verbatim:
 must=N rec=N nit=N risk=LOW|MEDIUM|HIGH artifact=memory/reviews/<date>-<feature>.md
 If MUST-FIX-FOUND or RECOMMENDED-FOUND, also print the review's NEXT STEPS line verbatim
 (`fix` | `auto-fix` | `skip`) so the user can act without re-opening the artifact.
 If SKIPPED, print `aggregate-review: SKIPPED (--skip-final-review)`.
 If BLOCKED, print `aggregate-review: BLOCKED (<reason>) — run /zuvo:review manually before merge.`]

### Recorded Findings
[Recorded: N (backlog: a, ledger: b), plus each NOT PERSISTED (<reason>) by name; for each, the
 B- or F-id the helper printed, or NOT PERSISTED (<reason>); the F-id of every process item with its
 question or work; the closing commit's hash, or none: nothing to stage, and each wrote= path it
 left out, with the reason]

### Documentation
[per documentation-mandate.md — list every doc file created/updated (path + one-line what
 changed: README section, docs/<feature>.md, API ref, CHANGELOG entry, runbook, .env.example),
 or the explicit `[DOC: N/A — <reason>]` line. A multi-task plan with no docs and no declared
 N/A is INCOMPLETE.]

### Unproven Acceptance Criteria
[AC-COVERAGE CONTRACT — one line per UNPROVEN Coverage Matrix AC, copied verbatim from the
 final Completion Gate: `[AC-UNPROVEN: <AC-id> — claimed by task(s) N,M; final states <states>]`.
 PROVEN/UNPROVEN is defined in exactly ONE place — the AC COVERAGE item of the Completion Gate
 Check — and is NOT re-derived here: an AC is PROVEN iff a claiming task ended COMPLETED *and*
 that task's `acceptance-verified=` names that AC's own id. So this section also lists ACs whose
 claiming task ended COMPLETED with no proof or with proof for a DIFFERENT AC (reported as
 `COMPLETED (no proof for this AC)`), and Coverage Matrix rows with no claiming task at all
 (reported as `claimed by task(s) none; final states UNMAPPED`) — not only the skipped/blocked ones.
 These are the ACs this run shipped with NO behavioural verification while every other gate
 reported green. The count here MUST equal the `(AC-UNPROVEN: <k>)` suffix in the header above,
 and both ARE the number of `[AC-UNPROVEN: …]` lines the gate emitted — one per unproven AC,
 so the three can never disagree.
 If none, write "none — all <N> Coverage Matrix ACs have a COMPLETED claiming task whose acceptance-verified names them",
 where `<N>` is the same `checked=<N>` value the `[GATE: ac-coverage]` marker printed — a wrong
 `<N>` is checkable against the plan's Coverage Matrix, unlike a fixed sentence.]

### Post-Cap Dispositions
[MORNING-REVIEW CONTRACT — list every `[POST-CAP: FIXED|SPEC-AMENDED|DEFERRED]` the run made
 after a review loop hit its 3-iteration cap. This is what the agent decided FOR you instead
 of waking you. One line each: task, what the reviewer blocked on, what the agent did, and
 (for SPEC-AMENDED) the old→new contract. If none fired, write "none — no review loop hit its cap".]

### Verification Evidence
[task -> command(s) -> exit code(s)]
```

### Knowledge Curation

After all tasks complete, run the knowledge curation protocol from `knowledge-curate.md`. Reflect on the full execution — all tasks, all reviewer findings, all NEEDS_CONTEXT requests, all BLOCKED resolutions.

```
WORK_TYPE = "implementation"
CALLER = "zuvo:execute"
REFERENCE = <git SHA of the last commit>
```

The curate step runs regardless of how many tasks completed. Even a partially completed execution may yield learnings.

### Drive-by findings (REQUIRED — record only, leaves a receipt)

Follow `../../shared/includes/drive-by-findings.md` with `<skill> = execute`: backlog the
security, bug, size, duplication, complexity, performance, dead-code and readability problems
noticed OUTSIDE this run's fence in files it already read (never fix them here), list every
`SEC` one in the Final Summary, then ALWAYS record the receipt
`~/.zuvo/log-drive-by --skill execute --sec <a> --bug <b> …` (all zeros is an honest outcome).

### Follow-up ideas (optional — ZERO ceremony, leaves a receipt)

Follow `../../shared/includes/followup-ideas.md` with `<skill> = execute`: append genuine new
ideas to `memory/ideas.md` at the MAIN checkout root if any surfaced, then ALWAYS record the
receipt `~/.zuvo/log-ideas --skill execute --count <N>` (N=0 is the normal, honest outcome — do
not invent ideas to inflate it). The receipt makes the un-gated step's silence auditable in
`~/.zuvo/ideas.log` without forcing ideation.

### Backlog Persistence

Every finding the run does not fix goes through `backlog-add` (`backlog-protocol.md` "Filing from a skill"; the bars, the dedupe and the confidence routing are the protocol's and are not restated here). Record each when it is classified, in the task where it arises, so that task's `backlog-adds` counts it, and a task that ends BLOCKED has recorded its findings too:
- Quality reviewer findings that were accepted but not fixed (user chose "accept as-is")
- Implementer style/preference concerns (Step 4)
- Pre-existing failures outside the task's diff (Step 7) and adversarial WARNING / INFO findings that were intentionally deferred (Step 7b)
- Any issues surfaced to the user that were deferred

A finding in a file this task edits (a file in the task's Files list or its diff), which the run defers, is a **Generic write**: `~/.zuvo/backlog-add --repo "$R" --class <C> --conf <N> --source execute --file "$F" --line <n> [--anchor "$A"] --title "$T"`. A finding in a file the run is not editing is the same call with the drive-by source: `~/.zuvo/backlog-add --repo "$R" --class <C> --conf <N> --source drive-by:execute --file "$F" --line <n> [--anchor "$A"] --title "$T"` (`drive-by-findings.md`). One call per finding; `<C>` is `CQ`, or `BUG` only when it names the input and the wrong output, or the class the finding is; in the drive-by call `<C>` is its drive-by tag, and a finding that meets no tag's condition is reported, not recorded (`drive-by-findings.md` "Categories and what qualifies"); pass `--anchor "$A"` only when the class requires one, BUG, SEC or DATA, or the finding carries one, never an invented one; a finding about the whole file cites `--line 1` with a "Whole file: …" title ("The location rule"); assign `"$R"`, `"$F"` and `"$T"` before the call, and `"$A"` only when you pass `--anchor`, as "Free text goes through a variable" in that section says; an empty value you pass is a bug, and `backlog-add` refuses a missing required field (`REFUSED missing-field:<f>`). Report the B- or F-id it prints. On a non-zero exit act on the protocol's exit table; a finding still not persisted is listed under `NOT PERSISTED (<reason>)`, never appended by hand.

Follow-up work the run will not do (SCOPE-FREEZE new work, a scope concern) and a deferred decision (a post-cap product call, a rule mismatch, a design disagreement) are process items: `~/.zuvo/backlog-add --repo "$R" --class PROCESS --conf 90 --source execute --target subject:execute-decision-<slug> --title "$T" --evidence "$E"` (**Process item**; `T` is the question or the work, `E` holds both options or positions and the reason; `<slug>` is the decision slug (`backlog-protocol.md` "Filing from a skill", **The decision slug**), printed FIRST, as `[slug: <slug>]` in the item's report line (the `[POST-CAP: DEFERRED]` line for a post-cap decision, the task's report entry otherwise), then the call is made; assign `"$R"`, `"$T"` and `"$E"` before the call, as "Free text goes through a variable" in that section says; an empty value you pass is a bug, and `backlog-add` refuses a missing required field (`REFUSED missing-field:<f>`)). Name its F-id under "Recorded Findings" in the Final Summary: the findings ledger that keeps it is not where a human triages yet.

A finding this run fixed gets no call (**Closing, not removing**); when fixing an existing open `B-<id>` on an unmerged PR branch, keep it `- [ ]` (`OPEN`) with an `IN-PR` stamp (never `- [x]`, `- [~]`, closure words, or archiving) until merged (`backlog-protocol.md` "Filing from a skill", **Closing, not removing**).

### Closing commit for backlog-add's writes (Phase Final, after the aggregate review)

After the run's last `backlog-add` call (the aggregate review's own calls in Phase Final-2, the test-quality gate, the drive-by step), make the one closing commit `chore(backlog): record findings of execute run` with exactly the `wrote=` paths the run printed (the `backlog-writes:` list in `execution-state.md`), plus those the aggregate review listed on its `Backlog writes:` line (a skill run inside another makes no closing commit of its own), as `backlog-protocol.md` "Filing from a skill", **Committing what backlog-add wrote** says, against the snapshot saved in `execution-state.md`. With no path left there is no commit: the Final Summary reads `none: nothing to stage`. Otherwise it names the commit's hash and each path left out.

### Documentation (REQUIRED — no silent skip)

Follow `documentation-mandate.md`. A multi-task plan landing with zero docs is a
defect. Decide the doc target(s) by what actually changed across the whole plan
(new feature → README/`docs/<feature>.md` + CHANGELOG; new/changed API or contract
→ API reference + CHANGELOG; new subsystem → architecture/onboarding note;
behavior/flag/env/migration → runbook + `.env.example`; bugfix-only → CHANGELOG).
For a substantial feature, dispatch `Skill(skill="zuvo:docs", args="update <target>")`
or `Skill(skill="zuvo:release-docs")` (diff-driven) — they read the real diff. Write
from the landed code, not from intent.

The ONLY valid no-docs path is an explicit `[DOC: N/A — internal-only, no
behavior/API/contract/config change]`. A bare skip is forbidden. Record what was
documented (paths) for the Final Summary `### Documentation` section.

### Retrospective (REQUIRED — no opt-out)

Follow the retrospective protocol from `retrospective.md`.
Gate check -> structured questions -> TSV emit -> markdown append.

**The "trivial session" opt-out is removed.** Every execute run produces a retro entry. If the run truly was uneventful, the entry is brief (one Friction line of `none observed (single-task, all green)`) but must still exist. The 92% retro skip rate observed in 2026-Q1 left the pipeline blind to its own failure modes — every commit-without-retro is a defect we cannot learn from. No more.

### Worktree Suggestion

If the current working directory is inside a git worktree (check `git worktree list`), suggest:

"Execution is complete. You are working in a worktree. Run `zuvo:worktree` to finish — merge, push as PR, keep, or discard."

## Completion Gate Check

Before printing the final summary, verify every item. Unfinished items = pipeline incomplete.

```
COMPLETION GATE CHECK (per task):
[ ] Spec reviewer ran (or [GATE: spec-compliance] marker printed)
[ ] Quality reviewer ran with PER-FILE scores (or [GATE: cq-critical] marker — aggregate scores forbidden)
[ ] Comment pass (Step 7a): [GATE: comment-pass] PASS run=<id> (ledger-verified), N/A (no files written) or N/A (run=<id> no audited source); every CHECK claim listed as CHECK settled:; re-run before Step 8's git add after any later write (7b fixes, anything); its comment_pass: line pasted into the retro Telemetry block
[ ] Adversarial review ran
[ ] Acceptance proof ran for each AC the task claims (or [GATE: acceptance-verified] with artifact paths)
[ ] execution-state.md rewritten immediately after commit (not batched)

COMPLETION GATE CHECK (final):
[ ] Whole-feature Smoke Proofs ran (or [GATE: smoke-verified] / explicit "Not applicable" with justification)
[ ] AC COVERAGE: every AC in the plan's Coverage Matrix has been CLASSIFIED as PROVEN or UNPROVEN and the result REPORTED. This item is satisfied by emitting the gate honestly, **not** by every AC being PROVEN — `k>0` is a legitimate terminal outcome (it surfaces as the `(AC-UNPROVEN: k)` header below), never a reason to withhold `## Execution Complete`, retry, or halt. What fails this item is not reporting: a missing `[GATE: ac-coverage]` line, a `<k>` that disagrees with the emitted `[AC-UNPROVEN: …]` lines, or an unenumerated Coverage Matrix row. **PROVEN is defined HERE, once, and every other mention of it in this skill points back to this line: an AC is PROVEN iff at least ONE of its claiming tasks ended COMPLETED *and* that task's `acceptance-verified=` value names that AC's OWN id.** Everything else is UNPROVEN — including (a) a claiming task that ended COMPLETED with a missing or empty `acceptance-verified=`, (b) a claiming task that ended COMPLETED with an `acceptance-verified=` naming only OTHER ACs, (c) all claiming tasks ending SKIPPED / SKIPPED_BY_DEPENDENCY / BLOCKED / BLOCKED_BY_DEPENDENCY, and (d) a Coverage Matrix row with NO claiming task at all. A task's overall COMPLETED status alone NEVER proves an AC. This is the SAME per-AC rule the per-task `[GATE: acceptance-verified]` gate applies to the ACs one task claims — this item is that gate's whole-plan backstop, re-asked over every Coverage Matrix row, and it is therefore never weaker than it. Enumerate every Coverage Matrix row and emit `[GATE: ac-coverage] checked=<N> unproven=<k>` on EVERY run — never silently omitted, even when `k=0` — where `<N>` is the number of Coverage Matrix rows actually enumerated (the AC count, NOT the task count: a plan may have more or fewer ACs than tasks, so deriving `<N>` from the task count is a contract violation). Print EXACTLY ONE `[AC-UNPROVEN: <AC-id> — claimed by task(s) N,M; final states <states>]` line per UNPROVEN AC — no more, no fewer — and `<k>` **is defined as the number of those lines**, so the suffix count and the emitted lines cannot drift apart; if they differ, the gate output is wrong. `<states>` reports each claiming task's ACTUAL final state so the line reads truthfully: use `COMPLETED (no proof for this AC)` for case (a)/(b) rather than any state implying the task was skipped or blocked, and for case (d) the line reads `[AC-UNPROVEN: <AC-id> — claimed by task(s) none; final states UNMAPPED]` — an unmapped Coverage Matrix row is REPORTED, never silently skipped by a vacuously-true "all claiming tasks failed" test over an empty set. ZERO such lines = closed; one or more = the Final Summary header reads `## Execution Complete (AC-UNPROVEN: <k>)`, NEVER a bare `## Execution Complete`, and each line is repeated verbatim in `### Unproven Acceptance Criteria`
[ ] Test Quality Gate ran (Phase Final-1b): [GATE: test-quality] PASS|WARN|N/A with a REAL zuvo/audits test-audit report path (the `N/A worst=… report=…` forms defined by that include count), or the one report-less form `N/A (small-plan: …)` of the SMALL_PLAN carve-out — inline Q-rescoring is a substituted gate = INVALID (except the labelled `degraded:same-model` inline test-audit of an unavailable `Skill` dispatch, which still writes its report); below-A files fixed in-run or WARN with each one recorded through backlog-add
[ ] End-of-plan aggregate review ran (or [GATE: aggregate-review] PASS|RECOMMENDED-FOUND|MUST-FIX-FOUND|SKIPPED|NO-OP|BLOCKED — never silently omitted)
[ ] Content-keyed artifact memory/reviews/<base7>..<head7>-<slug>.md written with range:/files:/**adversarial:** header for the plan range (the adversarial proof path is REQUIRED — pg_artifact_proven rejects an artifact whose proof does not resolve or holds <2 `REVIEW BY:` lines, so an artifact without it grants ZERO coverage) (on success only — pipeline-entry signal read by pre-push/CI gates)
[ ] Aggregate review was the REAL `Skill(zuvo:review)` dispatch — `[GATE: aggregate-review]` PASS/FOUND carries `via=zuvo:review` + a `report=<memory/reviews/...>` path that EXISTS on disk. A PASS via Explore/inline/adversarial substitute, or with no review artifact, is INVALID → re-run as the real dispatch (see Phase Final-2 NO-SUBSTITUTION); the one legal inline form is `via=inline degraded:same-model` with `delegation: unavailable` recorded and the review's own report on disk
[ ] If `[GATE: aggregate-review] BLOCKED`: the reason is a GENUINE skill-missing/dispatch error — NOT "worktree"/"CWD reset"/"isolation" (those are solved with `git -C $repo_root` + the explicit content-SHA range and must be dispatched, never punted to the user)
[ ] Every finding the run did not fix and every process item recorded through backlog-add, each B- or F-id in the Final Summary, or named under NOT PERSISTED (<reason>); the closing commit made, or none: nothing to stage ("Committing what backlog-add wrote")
[ ] Final summary table printed with all tasks AND all smoke proofs AND the Aggregate Review block
[ ] Knowledge curation ran
[ ] Documentation created/updated for the landed change (per documentation-mandate.md) — or explicit [DOC: N/A — <reason>]; a bare skip is INCOMPLETE
[ ] Terminal state A (terminal-state.md): processes launched = N, still alive = 0   (PIDs + how each ended)
[ ] Terminal state B: external checks triggered = N, unconcluded = 0   (run IDs + conclusions)
[ ] Terminal state C: artifacts created = N, not landed = 0   (PR/branch/tag + its state)
[ ] Drive-by findings recorded per drive-by-findings.md: the `Drive-by: N recorded (…)` line and every SEC in the final summary, and the `~/.zuvo/log-drive-by` receipt written — zeros allowed
[ ] Retrospective bash appends EXECUTED (retros.log + retros.md) — no "trivial session" opt-out, printing markdown is not enough
[ ] append-runlog wrapper invoked and exited 0
[ ] Logs evidence block printed with real `tail` output
```

**AC coverage needs NO new state — and the hole it closes exists TODAY.** Wire the check from
three sources you already have: AC → task from the plan's **Coverage Matrix** (`Primary task(s)`
column), each task's final outcome from `completed[] / skipped[] / blocked[]` in
`zuvo/context/execution-state.md` (plus the `BLOCKED_BY_DEPENDENCY` / `SKIPPED_BY_DEPENDENCY`
propagation in the Dependency State Contract), and per-task proof from the `acceptance-verified=`
field of the task's `[TELEMETRY]` block. Do NOT invent a new file, field or marker for this.
Matching an AC id against `acceptance-verified=` is an exact id match on the list's entries
(`AC1@zuvo/proofs/task-4-report.md` proves AC1 and nothing else) — never a substring test, or
`AC1` would be "proven" by an `AC10` entry.

Why it is needed: the per-task gate asserts an acceptance proof ran "for each AC **the task
claims**" — and a task that ends SKIPPED or BLOCKED claims nothing, so that gate is *vacuously*
satisfied. Nothing downstream then re-asks the whole-plan question. Both paths that produce those
states are live today, independent of any newer failure-strategy work: the user-chosen **"Skip this
task"** option at the BLOCKED prompt (Step 3), and the **async auto-BLOCKED** branch (Codex App /
Cursor, no `AskUserQuestion`) that sets BLOCKED, propagates `BLOCKED_BY_DEPENDENCY`, and keeps
executing independent tasks. Before this item, either path could reach `## Execution Complete` with
every gate green and an AC that was never behaviourally verified. The `(AC-UNPROVEN: <k>)` header
suffix exists so that outcome cannot be skimmed past.

**Why it is defined per-AC and not per-task.** A backstop that certifies an AC from its claiming
task's overall COMPLETED status would be *weaker* than the per-task gate it exists to back up, and
would wave through exactly the cases a whole-plan re-ask is for: a task claiming AC1, AC2 and AC3
that proved only AC1 (the other two ride in on the task's status), a task that reached COMPLETED
with a missing or empty `acceptance-verified=` at all, and — because "ALL claiming tasks ended in a
bad state" is vacuously TRUE over the empty set — a Coverage Matrix row that names no claiming task,
which would be silently skipped instead of reported. Per-AC matching plus the explicit `UNMAPPED`
row closes all three, and reporting a COMPLETED-without-proof task with its ACTUAL state keeps the
line honest instead of implying the work was skipped or blocked.

**Phase order is non-negotiable.** Retro append → log append → final Run: block. Past failure mode (e.g. `uptime` 2026-05-09): agent prints final summary + Run: line in chat, never executes the bash, all logs stay empty.

### Append run line via wrapper (REQUIRED)

```bash
# Field 1 is machine-stamped by the wrapper (date -u) — do NOT hand-type a
# timestamp. `printf '%b\n'` (never echo -e) expands the literal \t separators
# portably; the wrapper strips any stray Run:/-e prefix, rejects a future date,
# and refuses a non-13-field row.
RUN_LINE="<DATE>\texecute\t<project>\t<CQ>\t<Q>\t<VERDICT>\t<TASKS>\t<N>-tasks\t<NOTES>\t<BRANCH>\t<SHA7>\t<INCLUDES>\t<TIER>"
printf '%b\n' "$RUN_LINE" | ~/.zuvo/append-runlog
```

Expected stdout: `OK: appended to runs.log (retro verified for execute on <project>)`. If `RETRO_REQUIRED` exit 2 — execute the retro bash from `retrospective.md` first, never bypass with `ZUVO_SKIP_RETRO_GATE=1`.

### Final Run: block (only after wrapper succeeds)

```
Run: <ISO-8601-Z>	execute	<project>	<CQ>	<Q>	<VERDICT>	<TASKS>	<N>-tasks	<NOTES>	<BRANCH>	<SHA7>	<INCLUDES>	<TIER>
Logs: retros.log=ok retros.md=ok(<count> entries) runs.log=ok
```

If any append failed: `EXECUTE INCOMPLETE`, not a normal Run: line.

---

## Mandatory Protocols

These protocols apply to every agent dispatched during execution. They are non-negotiable.

### Verification Protocol

From `shared/includes/verification-protocol.md`: no completion claim without fresh evidence. The implementer must run tests and provide exit codes. The reviewers must read actual code, not trust reports.

### TDD Protocol

From `shared/includes/tdd-protocol.md`: no production code without a failing test first. RED-GREEN-REFACTOR. The implementer follows the plan's TDD steps in order.

### Quality Gates

From `shared/includes/quality-gates.md`:
- CQ1-CQ40 on production code (always-critical: CQ3, CQ4, CQ5, CQ6, CQ8, CQ14; conditional-critical: CQ16, CQ19-CQ24, CQ28 **and CQ30-CQ40** — the security/concurrency wave is conditional-critical too, and this list froze at CQ28 until 2026-08-02. Canonical triggers: the `Criticality` column of `gate-registry.md`, never a copy)
- Q1-Q25 on test code (critical gates: Q7, Q11, Q13, Q15, Q17)
- Any critical gate = 0 -> FAIL, regardless of total score

### Backlog Protocol

From `shared/includes/backlog-protocol.md`: every finding the run does not fix goes to `backlog-add`, and the helper's bars decide where it is kept; one it did not persist is listed under `NOT PERSISTED (<reason>)` ("Zero Silent Discards").

---

## Retry Limits Summary

| Situation | Max retries | After limit |
|-----------|-------------|-------------|
| NEEDS_CONTEXT re-dispatch | 2 | Escalate to user |
| Spec review loop | 3 iterations | Post-cap disposition: fix / amend-spec / defer — continue (no pause) |
| Quality review loop | 3 iterations | Post-cap disposition: fix / defer-false-positive — continue (no pause) |
| Adversarial review loop | 3 (same CRITICAL relooped) / 6 (new distinct CRITICAL each iteration) | Mark BLOCKED, surface findings |
| Agent crash/timeout | 1 retry | Mark BLOCKED, continue rest of plan |

---

## What You Must NOT Do

- In multi-agent mode: do not write code yourself. Dispatch agents for all implementation work. In single-agent mode: write code yourself but follow the checkpoint protocol (Execution Modes section).
- Do not silently switch from multi-agent to single-agent. Announce the mode switch and keep every gate.
- Do not skip spec review or quality review. Both are mandatory for every task.
- Do not skip adversarial review. It is mandatory for every task.
- Do not silently skip BLOCKED tasks — record them in the Final Summary with the blocker and resume command (but keep processing the rest of the plan).
- Do not proceed past a critical gate failure by pretending it passed. Apply the Post-Cap Disposition (fix / amend-spec / defer-with-default) and record it — do not fabricate a pass.
- **Do** auto-resolve reviewer↔implementer disagreements after the 3-cycle cap via the Post-Cap Autonomous Disposition (`no-pause-protocol.md`) — apply the determinate fix, amend a wrong spec, or take the safest documented default and continue. Do NOT stop and ask `fix / accept / abort` mid-run; the user reviews dispositions in the Final Summary, not at 2am.
- Do not re-order tasks in a way that violates dependency constraints.
- Do not mark a task as completed if its tests have not been verified as passing.
- Do not start the next task until `execution-state.md` has been successfully rewritten on disk.
