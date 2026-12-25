---
name: test-audit
description: "Batch audit of test files against Q1-Q25 quality gates and AP1-AP32 anti-patterns. Flags orphan tests, phantom mocks, tests worth removing (render-only, mock-echo, snapshot, tautological) and untested behaviours that name the defect a test would catch. Tiered output (A/B/C/D) with critical gate enforcement and optional post-audit fix workflow. Flags: zuvo:test-audit all | [path] | [file] | --deep | --quick | --include-e2e | --details | --commit=ask|auto|off"
category: Code/Test audits
codesift_tools:
  always:
    - analyze_project
    - index_status
    - index_folder
    - index_file
    - plan_turn
    - get_file_tree            # discover *.test.* / *.spec.* / __tests__/
    - get_file_outline
    - search_text
    - search_symbols           # production behaviours (to check which are tested)
    - get_symbol
    - get_symbols
    - find_references          # orphan-test detection and test-to-behaviour pairing (no AP id — the
                               #   pre-scan's ORPHAN signal, not an anti-pattern)
    - find_dead_code           # AP17 unused test data declared but never referenced
    - find_clones              # AP18 duplicate test names / copy-pasted test bodies
    - search_patterns
    - audit_scan
    - scan_secrets             # hardcoded credentials in fixtures (no AP id — a security finding,
                               #   reported separately from the AP deduction)
  by_stack:
    typescript: [get_type_info]
    javascript: []
    python: [python_audit, analyze_async_correctness]
    php: [php_project_audit, php_security_scan, resolve_php_namespace]
    kotlin: [analyze_sealed_hierarchy, find_extension_functions, trace_flow_chain, trace_suspend_chain, trace_compose_tree, analyze_compose_recomposition, trace_hilt_graph, trace_room_schema, analyze_kmp_declarations, extract_kotlin_serialization_contract]
    nestjs: [nest_audit]
    nextjs: [framework_audit, nextjs_route_map]
    astro: [astro_audit, astro_actions_audit, astro_hydration_audit]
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

# zuvo:test-audit — Test Quality Triage

Systematic evaluation of unit and integration test files through the Q1-Q25 binary checklist and AP anti-pattern catalog. Each test file is paired with its production source, scored against behavioral coverage standards, and assigned a tier.

**Scope:** Unit and integration tests only. E2E tests (`*/e2e/*`, `*.e2e.*`) are excluded by default. Use `--include-e2e` to include them.

**When to use:** After mass test writing, when test quality is uncertain, before releases, when test failures are hard to diagnose, periodic health check.
**Out of scope:** Single-file code review (use `zuvo:review`), writing new tests (use `zuvo:write-tests`), fixing systematic anti-patterns across many files (use `zuvo:fix-tests`).

## Argument Parsing

| Argument | Effect |
|----------|--------|
| `all` | Audit every test file in the project |
| `[path]` | Audit test files under a specific directory |
| `[file]` | Audit a single test file with full evidence (forces deep mode) |
| `[file file2 …]` | Audit exactly the listed test files (space-separated, forces deep mode) — the form the Test Quality Gate (`../../shared/includes/test-quality-gate.md`, called from build/refactor/execute/write-tests/write-e2e) uses to scope to touched files |
| `--deep` | Collect evidence and fix recommendations for every file |
| `--quick` | Binary Q verdicts, no prose or fixes; every finding is one line `path:line - what` (an untested behaviour names its defect) |
| `--include-e2e` | Include E2E test files in scope |
| `--details` | Save per-file reports to `zuvo/audits/test-audit-details/` |
| `--commit=ask\|auto\|off` | Commit behavior after fix workflow (default: `ask`; `--quick` implies `off`) |
| `--base <ref>` | Score Q7/Q11 against the production lines changed since `<ref>` (the Test Quality Gate passes the run's base); branches outside are listed as `Out-of-scope gaps`, not scored. Without it, the whole production file |
| `--read-only` | Report only: skip Phases 4-6 (coverage.md/backlog.md writes) and Phase 7; no repo mutation beyond the `zuvo/audits/` report |

Default with no arguments: `all --quick`, so `--commit=off` (the `--quick` row below); a non-quick run defaults to `--commit=ask`.

**Audit mode** (`MODE`, passed to every batch auditor and to the run line's TIER field): first match wins: `deep` for `--deep`, a single
`[file]` or a file-list scope (an explicit scope beats `--quick`); else `quick` for `--quick` (and the >50-file auto-switch);
else `standard`.

**Dispatch is already authorized — do not ask, and do not substitute.** Invoking this skill IS the
request for the gates it mandates. A session-level instruction like "do not use the Agent tool unless
the user asked" does NOT apply here: the user asked, by invoking this skill. Reading it as a
prohibition and recording a self-scored result is the substituted gate this step forbids — it
happened twice in the field (2026-08-07, 2026-08-08), the second time invented as
`WARN:substituted-inline`, a value no vocabulary defines. If the harness genuinely has no dispatch
capability (Cursor, Antigravity — NOT Codex, which dispatches mechanical workers), follow the ONE documented exception in
`test-quality-gate.md`; otherwise dispatch.


| Mode | Scope | Depth | Commit | Notes |
|------|-------|-------|--------|-------|
| `all` | Entire project | Standard | `--commit=ask` | Default |
| `[path]` | Directory | Standard | `--commit=ask` | Scoped |
| `[file]` | Single file | Deep | `--commit=ask` | Full evidence |
| `[file file2 …]` | Listed files only | Deep | `--commit=ask` | File-list scope (Test Quality Gate callers pass `--read-only --commit=off`) |
| `--deep` | Any scope | Full evidence + fixes | Per flag | Thorough |
| `--quick` | Any scope | Binary verdicts + `path:line` per finding | `--commit=off` | Fast triage |
| `--include-e2e` | + E2E files | Standard | Per flag | Expanded scope |
| `--details` | Any scope | + per-file reports | Per flag | Save individual files |

## Mandatory File Loading

First resolve `../../shared/includes/execution-policy.md` and
`../../shared/includes/evidence-reuse.md`. Reuse the parent policy and verified evidence for
a nested stage. Load only the rules needed now, with the read-once receipt protocol.

Load the applicable definitions using the read-once protocol. Defer logging/retro includes until completion.

```
CORE FILES LOADED:
   1. ../../rules/testing.md              -- READ/MISSING
   2. ../../shared/includes/test-edge-cases.md   -- READ/MISSING
   3. ../../shared/includes/env-compat.md -- READ/MISSING
   4. ../../shared/includes/run-logger.md -- READ/MISSING
   5. ../../shared/includes/retrospective.md -- READ/MISSING
   6. ../../shared/includes/no-pause-protocol.md -- READ/MISSING (HARD: no mid-batch pauses)
   7. ../../shared/includes/test-quality-gate.md -- READ/MISSING (carries the dispatch-authorization rule)
   8. ../../shared/includes/test-metrics.md -- READ/MISSING (frozen quality/cost/speed formulas — cite TIER_DIST/ECHO_COUNT, never restate)
   9. ../../shared/includes/test-audit-batch-prompt.md -- READ/MISSING (the Phase 1 batch agent prompt template)
  10. ../../shared/includes/audit-postamble.md -- READ/MISSING (verdict rule + closing order)
  11. ../../shared/includes/php-stack.md -- READ when the project is PHP (`composer.json`, or `*.php` outside `vendor/`) / SKIP (§11 tests, §2 exclusions)
```


**If any file is missing:** Stop. The quality gate definitions are required for scoring. A conditional file (`php-stack.md`) is required only when its condition holds (the project is PHP); skipped on a non-PHP project, it is not "missing".

## Environment Compatibility

Read `../../shared/includes/env-compat.md` for agent dispatch patterns, path resolution, and progress tracking.

## MANDATORY TOOL CALLS — Test Audit Validity Gate

**INVALID if any tool below is skipped when trigger holds.** "DEFERRED", "N/A", "--quick mode" NOT valid reasons.

| Tool | Trigger | Skip allowed? |
|------|---------|---------------|
| `find_dead_code` | Always | **NO** — AP17 unused test data |
| `find_clones` | Always | **NO** — AP18 duplicate test names / copy-pasted bodies |
| `find_references` | Always | **NO** — orphan tests + test-to-behaviour pairing (no AP id) |
| `search_patterns` | Always | **NO** — Q-checklist anti-patterns |
| `audit_scan` | Always | **NO** — compound check |
| `scan_secrets` | Always | **NO** — hardcoded credentials in fixtures (security, not an AP) |
| Stack-specific tools | Framework/language detected | **NO** when matches |

Forbidden: `find_dead_code: skipped`, `codesift: unavailable` (when the tool is available/deferred), `retrospective: skipped` — all REJECTED. An unreachable CodeSift is allowed as `codesift: degraded <reason>` (Degraded Mode below); skipping an available tool is not.

POSTAMBLE: closing order: `../../shared/includes/audit-postamble.md` §2. Every Q-fail/AP finding needs `path/to/file.ext:LINE` (verify-audit gate).

```
Mandatory-tools-acknowledgment: I will run find_dead_code + find_clones + find_references + search_patterns + audit_scan + scan_secrets + stack-specific tools for this test audit. Every finding will cite a `path/to/file.ext:LINE` resolving in the current tree.
```

---

## CodeSift Integration

**Use the deterministic preload helper FIRST.** Run `~/.zuvo/compute-preload test-audit "$PWD"` before any ToolSearch. Copy `[CodeSift matching trace]` verbatim, issue printed `ToolSearch(query="select:...")` (on a host without ToolSearch, call the listed tools directly). Math gate enforced.

Read `../../shared/includes/codesift-setup.md` for the full initialization sequence.

### CodeSift Optimizations

| Task | CodeSift | Fallback |
|------|----------|----------|
| Find test files | `get_file_tree(repo, name_pattern="*.test.*")`; PHP: `name_pattern="*Test.php"` and `"*Cest.php"` | `find` command |
| Understand test structure | `get_file_outline(repo, file_path)` | `Read` each file |
| Batch-read test cases | `get_symbols(repo, symbol_ids=[...])` | Multiple `Read` calls |
| Find production file for test | `search_symbols(repo, query, kind="function")` | Path-based heuristic |
| Verify test imports | `find_references(repo, symbol_name)` | `Grep` for imports |

### Degraded Mode (CodeSift unavailable)

All steps fall back to `find`/`Read`/`Grep`/`Glob`. Production file pairing then relies on path conventions.

---

## Phase 0: Discovery and Pairing

### 0.0 Backlog snapshot

Skipped under `--read-only` run directly: it makes no `backlog-add` call, so there is no snapshot and no commit. Once, at the run's original start, before any `backlog-add` call: `R='<absolute repo root>'; git -C "$R" status --porcelain -uall -- memory/`, `R` being the root of the checkout under audit (a linked worktree's own root), assigned in the same shell call. Print the output verbatim under a `backlog-snapshot:` heading as a fenced block (an empty snapshot is an empty block; never collapse it onto one line). This skill has no resume path of its own: a run that cannot find a printed snapshot (a restart in a fresh context) takes no new one, and if the snapshot command fails the run stages nothing at the end and lists its `wrote=` paths, as the failed-snapshot rule says (`backlog-protocol.md` "Filing from a skill", **Committing what backlog-add wrote**).

### 0.1 Locate Test Files

When CodeSift is available: `get_file_tree(repo, name_pattern="*.test.*")` with path filters excluding `node_modules`, `.next`, `e2e` (unless `--include-e2e`).
PHP project (`composer.json`): also `name_pattern="*Test.php"` (PHPUnit, Pest) and `"*Cest.php"`
(Codeception), excluding `vendor/` and the other `php-stack.md` §2 paths. Codeception `acceptance`
suites and Laravel Dusk (`tests/Browser/`) count as E2E: excluded unless `--include-e2e`.

When unavailable:

```bash
find . \( -name "*.test.ts" -o -name "*.test.tsx" -o -name "*.spec.ts" -o -name "*.spec.tsx" \
  -o -name "test_*.py" -o -name "*_test.py" -o -name "*Test.php" -o -name "*Cest.php" \) \
  ! -path "*/node_modules/*" ! -path "*/.next/*" ! -path "*/__pycache__/*" ! -path "*/e2e/*" \
  ! -path "*/vendor/*" ! -path "*/tests/Browser/*" ! -path "*/tests/acceptance/*" | sort
```

A PHP `*Test.php` file must contain a test class (`extends TestCase`, `extends \Codeception\Test\Unit`)
or Pest calls (`it(`/`test(`); skip abstract base classes (`abstract class …TestCase`).

If count exceeds 50 and `--deep` was not explicitly requested, auto-switch to `--quick`. Explicit `--deep` always takes precedence.

### 0.2 Pair with Production Files

For each test, identify its production counterpart:
- `__tests__/api/projects/[id]/route.test.ts` -> `app/api/projects/[id]/route.ts`
- `tests/unit/services/bar.test.ts` -> `lib/services/bar.ts`
- PHP, by the PSR-4 maps in `composer.json` (`autoload-dev` for tests, `autoload` for source):
  `tests/Unit/Services/InvoiceServiceTest.php` (`Tests\Unit\Services\InvoiceServiceTest`) ->
  `app/Services/InvoiceService.php` (`App\Services\InvoiceService`); Yii2/Codeception
  `tests/unit/models/UserTest.php` -> `models/User.php`. Feature/functional tests
  (`tests/Feature/`, `tests/functional/`, `*Cest.php`) exercise routes: pair them with the
  controller the route resolves to, or audit them unpaired — never flag them ORPHAN.

If production file not found: flag as ORPHAN (test without source).

With `--base <ref>`, take each paired production file's scope now:
`~/.zuvo/test-audit-batch ranges --base <ref> <production path>` prints `L<a>-<b>,…` (the lines changed
since `<ref>`) or `whole` (a file new since `<ref>`, or one that did not change). It is the third field of
the file's `batch-N.files` line. An ORPHAN has no scope.

When CodeSift is available, use `search_symbols` or `find_references` for more reliable pairing in non-standard project layouts.

### 0.3 Pre-Batch Grouping

Before splitting into batches, group test files by production file. If multiple test files target the same production code (`foo.test.ts` + `foo.errors.test.ts`), they MUST go into the same batch so suite-aware Q7/Q11 scoring works correctly.

### 0.4 Batch Output Directory

```bash
mkdir -p zuvo/audits/.test-audit-batch
```

The orchestrator owns every file here: on the `model-run` route (Phase 1a) it writes each batch's
report through `model-run --out`; on the in-harness route (Phase 1b/1c) it saves each batch agent's
returned report through the 1d save gate. Cleaned up after the final report.

---

## Phase 1: Batch Evaluation

Phase 1 branches on the host (`env-compat.md` → Agent Dispatch). On a **Claude or Codex** host
every batch is audited by the routed cross-vendor reviewer — the other vendor's model, run as an
isolated CLI subprocess through `~/.zuvo/model-run` (1a) — with a labelled in-harness fallback for a
batch that route could not finish (1b). On **Cursor, Antigravity and Kimi** the in-harness Agent
dispatch is unchanged (1c). No auditor writes under `zuvo/audits/.test-audit-batch/` itself; every
file there is the orchestrator's.

**Agent Prompt (provided to each batch auditor):** the orchestrator passes the FENCED BODY ONLY from
`../../shared/includes/test-audit-batch-prompt.md` (loaded above under Mandatory File Loading) —
the text between that include's opening and closing ``` fences, never the `### Agent Prompt`
heading or the fences themselves. Before dispatch, the orchestrator substitutes ALL THREE placeholders:
`[BATCH FILE LIST]` with this batch's file list, `[AUDIT MODE]` with the run's `MODE` (quick, standard or
deep: the batch auditor shortens or deepens its report by it; on 1a the setup call below writes it), and
`[VERIFICATION CONTEXT]` with the value of the route the batch runs on — `read-only reviewer, no shell`
for a `model-run` subprocess (1a), `shell available` for an in-harness Agent (1b, 1c).

### 1a. Claude and Codex hosts (`platform=claude` or `platform=codex`) — batches through `model-run`

Split grouped files into batches of 5 (a subprocess reviewer reads every file itself, and five keep
one batch inside its 480 s client budget), numbered 1..N. A Phase 0.3 group is never split: when
its paired test files do not fit into the current batch they move together into the next one, so a
batch holding one group of more than 5 files exceeds 5.

The shell of this route is one installed script, `~/.zuvo/test-audit-batch` (source:
`scripts/zuvo-home/test-audit-batch`), called once for the setup and once per group. Both calls are
single commands, valid as written in the harness's own shell — `bash`, or `zsh` (the Claude `Bash`
tool on macOS is `/bin/zsh`) — with no shell emulation to set up: the script runs under its own
`bash`. Never wrap a call in `bash -c`: that changes `$PPID`, which each call passes as `--owner`
and which is the run lock's owner. The script needs `perl` (present on macOS and Linux) to give each
batch its own process group.

**Setup — one Bash call before the first group.**

```bash
NBATCH=3   # the number of batches of this run
MODE=quick # the run's MODE: quick, standard or deep (see Argument Parsing)
RUN_TOKEN= # empty for a new run; the run's token when this setup is re-run inside the same run
~/.zuvo/test-audit-batch setup --owner "$PPID" --nbatch "$NBATCH" --mode "$MODE" --token "$RUN_TOKEN"
```

The call's contract:

- exit `0` — the lock is held and the prompts are written; the last stdout line is
  `RUN_TOKEN=<token>`: the orchestrator copies that value into the `RUN_TOKEN=` line of every group
  call of this run;
- exit `3` — `STOP:` on stderr with the reason (not an install root, a live foreign lock, a lock an
  earlier run of this session left, an undecidable owner, a contended lock, a `.lock` that is not a
  lock link (an older layout), a bad `NBATCH`, a prompt that could not be set aside, a same-run re-run with a different mode);
  nothing of another run was touched;
- exit `1` — no git repository, or the batch directory cannot be made; exit `2` — a malformed call.

What the call does: it checks that `ZUVO_BASE` is an install root (an existing directory holding
`scripts/reviewer-model-route.sh`), takes the run lock `zuvo/audits/.test-audit-batch/.lock`, clears
this skill's batch files (no file of an earlier run may be read as this run's result; a re-run
inside the same run keeps its own, below), then writes and validates
`zuvo/audits/.test-audit-batch/batch-N.prompt` for every batch: the include's fenced body with the
`Verification context: [VERIFICATION CONTEXT]` field set to `read-only reviewer, no shell`, the
`Audit mode: [AUDIT MODE]` line set to `--mode` and the
`[BATCH FILE LIST]` placeholder line removed. A prompt whose write fails, that comes out empty,
still carries a placeholder, or lacks the include's `OUTPUT LINE FORMAT` rule is set aside as
`batch-N.prompt.invalid` (with a `prompt-invalid:` line on stderr); the group call then records
`prompt-invalid` for that batch and it takes the fallback (1b). A prompt that cannot be set aside
(the move fails) would stay in place for a group call to run: the setup STOPs instead (exit 3),
naming it.
A same-run re-run with a different mode than the run's first setup also STOPs (exit 3): the batch results it keeps were gathered at the first mode.

The lock is a symbolic link created with `ln -s`, which is atomic and fails when the name exists;
its target is the owner record `<pid> <epoch> <run token>`, so the lock and its owner appear in one
step. The pid is the harness process that runs the calls (`--owner "$PPID"`, the parent of each
call's shell — the same process for every call of one run). An owner counts as ALIVE when `ps`
shows that pid AND the process is older than the lock (a pid reused by a newer process is not the
owner) — `ps`, never `kill -0`, which fails with EPERM on another user's live process. A `ps` that
shows no process at all — not even the script's own shell (a sandbox, `hidepid`) — cannot tell a
gone owner from a live one: the setup then STOPs (exit 3) with the command that clears the lock,
never reclaims a lock whose owner may still be running. A live owner means another run
is using this checkout's batch directory: the setup prints `STOP:` and exits 3 without touching its
files. When that owner is THIS harness process under another run token, an earlier run of this
same session ended without releasing the lock: the `STOP:` line says so and names the command that
clears it. A lock whose owner is gone is stale: the setup takes the reclaim mutex
`zuvo/audits/.test-audit-batch/.lock.reclaim` (`mkdir`, atomic), re-reads the lock, moves it aside
to `.lock.stale.<token>` only if it is still the stale record it read, releases the mutex, and tries
again — so of two runs reclaiming at once exactly one wins. A reclaim mutex older than 120 s (its
mtime, read with GNU `stat -c %Y` or BSD `stat -f %m`) was left by a run that died inside the
reclaim: a setup removes it, once, and retries — no person has to. A setup re-run inside the SAME
run (its `RUN_TOKEN=` line set to the run's token, same harness process) keeps the lock AND the
results of batches 1..`NBATCH` already written (`batch-N.md`, `.rc`, `.status`, …): it rebuilds
only the prompts and drops the files of batches past `NBATCH`, so the orchestrator re-runs only
the groups whose batches are not DONE (a group call clears its own batches' results before it runs
them). A setup with a new token clears every batch file. Every
group call checks that the lock still names this harness process and this run token. On Codex the
owner pid is `$PPID` of the exec shell, which is unverified; if Codex runs each call under a fresh
parent, the group calls STOP on the foreign-owner check rather than run unprotected. The lock is
released with the batch directory in Phase 3; when a run STOPs for any other reason than a live
foreign lock, the orchestrator releases it with
`~/.zuvo/test-audit-batch release --owner "$PPID" --token <RUN_TOKEN>` (exit 0 released, 3 the lock
is another run's and was left alone).

**Then the orchestrator writes `zuvo/audits/.test-audit-batch/batch-N.files`** for every batch —
one line per test file, two TAB-separated fields: `<absolute test path>` TAB
`<absolute production path, or ORPHAN>`, plus, with `--base`, a third: the scope `ranges` printed
(never beside ORPHAN). Absolute paths, because the client runs in a neutral
directory, not in the repository. A path holding a TAB or a newline cannot be listed: the group
call refuses a listing whose every line is not two or three fields — field 1 an absolute path, field
2 an absolute path or `ORPHAN`, field 3 (beside a production path only) `whole` or `L<a>-<b>[,…]` — records `listing-invalid` for that batch with a `listing-invalid:`
line on stderr, and never runs it. Field 1 is the test path, and the report heading for that file is
`### ` followed by field 1 exactly — the heading the DONE gate below looks for. The group call
renders `batch-N.list` from it for the reviewer (`<test path> (production: <production path>)`,
with `; changed lines: 12-30, 88-91` or `; whole file` inside the parentheses when there is a scope, one
line per file), and `model-run` concatenates `--prompt-file` and `--append-file` byte for byte,
in order: the fenced body ends with `Files to audit:` followed by the placeholder, so the listing
lands exactly where the placeholder stood.

**Groups:** `P` batches at a time — `${ZUVO_TEST_AUDIT_PARALLEL:-2}`, default 2, read as a decimal
number with leading zeros stripped (`05` is 5); a value that is empty, not a whole number, or below
1 falls back to 2, and anything above 4 — including any number of more than three digits, which is
never evaluated — is capped at 4. Issue **ONE Bash call
per GROUP**, each with `timeout: 600000` (the Claude `Bash` tool; on Codex, `exec_command` with
`timeout_ms: 600000`): the call starts at most `P` background `model-run` jobs, waits for them, and
runs the DONE gate. Its batches run side by side, so the call lasts one 480 s client budget plus
start-up. Never put a second group into the same call — two 480 s batches back to back overrun
the 600 s ceiling and the harness kills the call. The call's own wait is bounded at `BOUND=560` s,
inside that ceiling. Each batch's `model-run` runs in its own process group (perl `setpgrp`, then
`exec`, its pid recorded in `batch-N.pgid`); a batch still running at `BOUND` has that group
terminated — TERM, then KILL after `GRACE=25` s, which covers the 22 s `model-run` may take to stop
its client and remove its temp files after a TERM — and once reaped it is marked `timeout-orphan` in
`batch-N.orphan`, unless its `batch-N.rc` already holds one of model-run's own exits (it finished as
the bound expired, and that exit stands). `BOUND` + `GRACE` is 585 s, 15 s inside the ceiling. No
writer of this group outlives the call. `NBATCH` and `FIRST` must be positive whole numbers with
`FIRST` no larger than `NBATCH`, or the call STOPs. The first call has `FIRST=1`; the call's last
line is `NEXT_FIRST=<n>` — the next call's `FIRST`, copied as printed (it is this call's last batch
plus one, so `P` is never recomputed) — or `NEXT_FIRST=none` after the group holding batch `NBATCH`.
A call that exits 2 after a `STOP:` line ends the run (see the table).

```bash
NBATCH=3   # the number of batches of this run
FIRST=1    # this group's first batch: 1, then the NEXT_FIRST= the previous call printed - each group is its own call
RUN_TOKEN= # the RUN_TOKEN= value the setup call printed
~/.zuvo/test-audit-batch group --owner "$PPID" --nbatch "$NBATCH" --first "$FIRST" --token "$RUN_TOKEN"
```

The call's contract:

- exit `0` — stdout holds one `batch-N DONE rc=<rc> <status line>` or `batch-N FAILED rc=<rc> <status line>`
  per batch of the group, then `NEXT_FIRST=<n>` or `NEXT_FIRST=none`;
- exit `2` — a batch ended with model-run's usage error: `STOP:` and that batch's `batch-N.status`
  on stdout; the run ends;
- exit `3` — `STOP:` on stderr before anything ran: a bad `NBATCH` or `FIRST`, no `perl`, or this
  run does not hold the lock;
- exit `1` — no git repository.

Each batch is run as `model-run --route --mode audit --access read` with the repository root as
`--read-root`, the batch's prompt and rendered listing, `--timeout 480`, `--out` on `batch-N.md`,
and the script's own `--require` / `--reject` patterns. `--require` accepts an answer with a real
`Tier: A|B|C|D` line, a `Tier: INCOMPLETE` line (a file with nothing applicable) or an AUTO TIER-D
red-flag line (a batch may be ALL AUTO TIER-D files, which have no `Tier:` line); `--reject` refuses
any answer carrying either template line of the prompt verbatim — an echo of the prompt, not an audit.
`model-run --route` runs only a genuine cross-vendor reviewer (`routing_status=ok`); any other route
exits 1 without running anything, and `--out` is written only on exit 0. `batch-N.status` may hold
`model-run: note: …` lines; the status is the line starting `model-run: status=` (always the last).

**DONE gate.** A batch is DONE only when its `batch-N.rc` is `0` AND `batch-N.files` lists at least
one test path AND, for EVERY listed path, `batch-N.md` has the heading `### <field 1>` and, inside
that section, a column-0 `Tier: <A|B|C|D>` line, a `Tier: INCOMPLETE` line, or a
`Red flags: … -> AUTO TIER-D` line. A heading and a listed path are compared after the same
normalisation on both sides — outer blanks removed, one pair of wrapping backticks removed, a leading
`./` removed — so `` ### `<path>` `` still names its file; any other difference does not. A section
runs to the next heading that is another LISTED path: a `### ` line of the reviewer's own inside a
section (`### Notes`) does not end it, while a `### ` heading that is one path-shaped word (no blank,
a `/` in it) and is not listed does — a verdict under some other file's heading never counts for the
listed file above it. Each listed path is judged on its own section only. Every other outcome is a
failed batch; the call quarantines its `batch-N.md`, if any, as `batch-N.md.incomplete` (outside
Phase 2's `batch-*.md` glob) and prints `FAILED`:

| `batch-N.rc` | Meaning | Action |
|---|---|---|
| `0`, gate passes | a usable audit of every listed file | DONE |
| `0`, gate fails | a file's section or verdict line is missing, or the listing is empty | quarantine, fallback (1b) |
| `1` | unavailable — route not ok, CLI missing or too old | fallback (1b) |
| `2` | usage — the command itself is malformed | STOP: the call prints `STOP:` and `batch-N.status` and exits 2; the run ends here — it would fail the same way for every batch, and a fallback would hide it |
| `3` | no usable answer — empty, auth, `--require` miss, `--reject` hit | fallback (1b) |
| `4` | the client ran and failed | fallback (1b) |
| `124` | timeout | fallback (1b) |
| `timeout-orphan` | still running at the call's `BOUND`; its process group was killed | fallback (1b) |
| `prompt-invalid` | the setup could not build a valid prompt | fallback (1b) |
| `listing-invalid` | `batch-N.files` is missing, empty, or not two TAB fields of absolute paths per line | fallback (1b) |
| `no-rc` | the job died before recording an exit — never a success | fallback (1b) |

Do not re-run `model-run` for a failed batch: a non-ok route stays non-ok, and a retry is not a
fallback.

**Header line.** For every batch the orchestrator records one line, and the Phase 2 report carries
them in its header, right under `Verification:`:
`Batch auditor: <client>/<model> route=<lane> status=<status> batch=<N>` — on this route taken from
the batch's `model-run: status=` line (e.g. `Batch auditor: codex/gpt-6-sol route=cross-vendor status=ok batch=1`),
from 1b's labels on a fallback, or `status=INCOMPLETE` for a batch neither produced. When every batch fails with the
same `rc=4` client error, print `[BATCH ROUTE: broken <error>]` once under the header instead of a per-batch cause.

### 1b. Fallback for a failed batch — in-harness Agent, labelled degraded

A batch 1a could not finish is re-dispatched ONCE as an in-harness Agent whose model comes from the
router, never from this file: run `$ZUVO_BASE/scripts/reviewer-model-route.sh --fallback` (no
override flags, a 5 s timeout, the six-key parser rules of `test-reviewer-routing.md` → Reviewer-model
resolution). `routing_status=routing-failed`, or an answer that fails the parser → no agent, the batch
is INCOMPLETE. Otherwise dispatch with `model:` set to its `reviewer_model` and label the batch
`route=<reviewer_lane>` with `status=in-family-fallback (degraded)` for `in-family-fallback`,
`status=in-family-fallback (degraded, writer unknown)` for `unknown-writer-model`, and
`status=in-family-fallback (degraded, same model)` for `same-model-fallback`. A fallback batch is
never reported as cross-vendor or as `status=ok`. Its header line is
`Batch auditor: <client>/<reviewer_model> route=<reviewer_lane> status=<label> batch=<N>`, where
`<client>` is the harness that ran the in-harness agent (`claude` or `codex`).

```
Agent: Test Quality Auditor — fallback (per failed batch)
  model: <reviewer_model from reviewer-model-route.sh --fallback>
  type: "general-purpose"  # read-only: no Edit/Write; may run read-only verification commands (tests, lint) — never modifies the repo (Explore lacks mcp__codesift__*)
  instructions: the fenced-body prompt, [AUDIT MODE] = MODE, [VERIFICATION CONTEXT] = shell available, [BATCH FILE LIST] = batch-N.files rendered one line per file as "<test path> (production: <production path>)", the scope inside the parentheses as in 1a
  input: batch file list with paired production files, CODESIFT_AVAILABLE
```

On a Codex host the fallback is a Codex sub-agent with that `reviewer_model`. Where the host cannot
dispatch one (`env-compat.md` → Codex: record unavailable dispatch as a degradation), the
orchestrator audits the batch inline and labels it `route=same-model-fallback status=in-family-fallback (degraded, same model)`.

The returned report goes through the 1d save gate. A fallback that fails too — no agent, a dispatch
error, or a return missing a file's section or verdict line — leaves the batch INCOMPLETE: no batch file, a
`status=INCOMPLETE` header line, and Phase 2's incomplete-batch rule (step 4 logs the gap, step 5
counts it INCOMPLETE).

### 1c. Cursor, Antigravity and Kimi hosts — in-harness Agent (unchanged)

Split grouped files into batches of 8-10. For each batch, spawn a Task agent or process inline.

Each Task agent dispatch:
```
Agent: Test Quality Auditor (per batch)
  model: "sonnet"
  type: "general-purpose"  # read-only: no Edit/Write; may run read-only verification commands (tests, lint) — never modifies the repo (Explore lacks mcp__codesift__*)
  instructions: evaluate test files against Q1-Q25 and AP anti-patterns (see the Agent Prompt in `../../shared/includes/test-audit-batch-prompt.md`)
  input: batch file list with paired production files, CODESIFT_AVAILABLE
```

This path substitutes `[AUDIT MODE]` with `MODE`, `[VERIFICATION CONTEXT]` with `shell available` and
`[BATCH FILE LIST]` with the batch's file list. Its header line is `Batch auditor: <host>/<model> route=in-harness status=in-harness batch=<N>`
(`status=INCOMPLETE` for a batch the 1d gate did not save).

### 1d. Saving an in-harness report (1b, 1c)

The batch agent returns its report as its final message. The orchestrator saves that returned
report to `zuvo/audits/.test-audit-batch/batch-{N}.md` only if, for every test file in the batch,
it contains a `### [filename]` section (the include's own FULL/SHORT format heading, path as listed
in the batch) AND, inside that section, a column-0 `Tier: <A|B|C|D>` line, a `Tier: INCOMPLETE`
line, or a `Red flags: … -> AUTO TIER-D` line; a return missing any file's section or verdict line
is not saved, and that batch then counts as a missing batch file under
Phase 2's incomplete-batch rule (step 4 logs the gap, step 5 counts it INCOMPLETE). This is the
per-file check of 1a's DONE gate, run by the same code — headings compared after the same
normalisation, sections ended the same way:

```bash
N=1   # the batch
~/.zuvo/test-audit-batch save --batch "$N"
```

Before the call the orchestrator writes two files under `zuvo/audits/.test-audit-batch/`:
`batch-N.files`, one line per test file of the batch — `<test path as listed to the agent>` TAB
`<production path, or ORPHAN>` (1b already has it from 1a) — and `batch-N.returned`, the agent's
report exactly as returned. Exit 0 prints `batch-N SAVED`: the report is now `batch-N.md`. Exit 1
prints `batch-N NOT-SAVED: <why>`: the report was moved to `batch-N.md.incomplete`, outside Phase 2's
glob, and the batch is INCOMPLETE. The orchestrator never writes `batch-N.md` itself: any other
outcome of the call — the script missing (exit 127: `./scripts/install.sh` was not run on this
machine), a usage error (exit 2) — also leaves the batch INCOMPLETE, never saved unchecked.

---

## Phase 2: Aggregate Results

Read all batch files from `zuvo/audits/.test-audit-batch/`:

1. Glob for `zuvo/audits/.test-audit-batch/batch-*.md`
2. Parse summary tables for tier counts
3. Parse per-file blocks for detailed analysis
4. If any batch file is missing (agent failure), log the gap
5. Count INCOMPLETE files separately — every file whose tier line is `Tier: INCOMPLETE` (nothing applicable to score), and every file of a batch that has no batch file; exclude them from numeric tier averages and passing totals, and report them as INCOMPLETE files. A file with nothing applicable to score changes the run VERDICT only when nothing at all is scoreable (the coverage gate, `../../shared/includes/audit-postamble.md` §1 row 3). A file of a batch with no batch file is unevaluated, not unscorable: retry that batch, and if it is still missing the coverage gate FAILs (row 3: `INCOMPLETE`), unless a tripped critical gate already gives `FAIL`
6. **REMOVE files and the headline (the one rule).** A `Tier: C` file whose `Removals:` line is `whole file (<n> tests)` (every test proposed for removal) is a **REMOVE file** (a file with an AUTO TIER-D trigger stays D, and an ORPHAN stays ORPHAN, never a REMOVE file; `<n>` feeds the headline count): it has no tier — it gets its own row in the tier table and joins no tier count or average (its coverage row is the one in Phase 4). The VERDICT stays §1's (gates and critical findings): REMOVE alone never trips a gate. Whenever any test is proposed for removal, the headline carries `VERDICT: <value> (<N> tests proposed for removal in <M> files, <K> REMOVE files)`.

Build the summary report:

```markdown
# Test Quality Audit Report

Date: [date]
VERDICT: [PASS|WARN|FAIL|INCOMPLETE] ([N] tests proposed for removal in [M] files, [K] REMOVE files — omit the bracket when 0)
Project: [name]
Status: [PASS | WARN | FAIL | INCOMPLETE]
Files audited: [N]
Total tests: [count from test runner]
Checkout: [absolute branch/worktree path]
Tree: [branch, commit, dirty-tree identity if applicable]
Verification: [commands + cwd + run IDs/artifacts + exit/result summaries; skips and unrun checks; `not collected (--quick)` in quick mode]
Batch auditor: [one line per batch, as Phase 1 records it: <client>/<model> route=<lane> status=<status> batch=<N>]
Evidence map: [per production file/symbol → test branch citations → matching coverage/mutation artifact scope; `not collected (--quick)` in quick mode]

## Summary by Tier

| Tier | Count | % | Action |
|------|-------|---|--------|
| A (>=82% of applicable) | [N] | [%] | No action |
| B (>= 53% and < 82% of applicable) | [N] | [%] | Fix gaps |
| C (<53% of applicable OR any critical gate = 0) | [N] | [%] | Major rewrite |
| D (AUTO TIER-D trigger) | [N] | [%] | Propose removal (user confirms); rewrite only tests that guard behaviour |
| REMOVE file (every test REMOVE, ungraded) | [N] | [%] | Removal proposal (user confirms) |
| INCOMPLETE (no tier) | [N] | [%] | Finish missing evaluation |
| ORPHAN | [N] | [%] | Verify; propose removal (user confirms) |

## Critical Gate Failures

| File | Score | Failed Qs | Top Gap |
|------|-------|-----------|---------|

## Red Flag Summary (Auto Tier-D)

| File | Red Flag | Details |
|------|----------|---------|

## Untested Behaviours

| File | Behaviour (path:line) | Defect a test would catch |
|------|----------------------|---------------------------|

## Removal Proposals (REMOVE, never auto-deleted)

| File | Test (path:line) | Reason |
|------|------------------|--------|

## No-Test-Needed (never a gap)

| Production file (path:line) | Kind (presentational / wiring / constants / forwarding) |
|-----------------------------|----------------------------------------------------------|

## Top Failed Questions (across all files)

| Question | Fail count | % of files | Pattern |
|----------|-----------|------------|---------|

## Anti-pattern Hot Spots

| Anti-pattern | Files affected | Instances |
|-------------|---------------|-----------|

## Tier D -- Rewrite Queue
## Tier C -- Major Fix Queue
## Tier B -- Targeted Fix Queue
## Tier A -- No Action
```

Save to: `zuvo/audits/test-quality-audit-[date].md` — at the **project root** (`zuvo/` resolves via `git rev-parse --show-toplevel`; override `$ZUVO_OUTPUT_DIR`. See `../../shared/includes/report-output-location.md`).
If `--details` flag: also save per-file reports to `zuvo/audits/test-audit-details/`

## Phase 3: Cleanup Batch Files

```bash
rm -rf zuvo/audits/.test-audit-batch
```

## Phase 3b: Adversarial Review on Audit Report (MANDATORY — do NOT skip)

After the audit report is generated, run cross-model validation to catch Q-score inflation and coverage theater. Runs on ALL audits (not just --deep). Point `--files` at the report you just wrote — never the literal placeholder (it matches nothing and burns a pass).

```bash
REPORT="${ZUVO_OUTPUT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)/zuvo}/audits/test-quality-audit-$(date +%F).md"   # the report this run wrote (Phase 3), at the project root
if [ -f "$REPORT" ]; then ~/.zuvo/adversarial-review --mode tests --files "$REPORT"; else echo "adversarial: report not found — write it first" >&2; fi
```

**Record the verdicts** after triage: every finding is fixed, rejected (a false positive) or deferred — record each by its `ID:` in ONE call, `~/.zuvo/adversarial-review --record-disposition ID-1 fixed --record-disposition ID-2 rejected …`, per `../../shared/includes/adversarial-loop.md` Step 4.9 (the review lists its IDs on stderr). Write an ID you build as `"${P}:unknown"` and pass one you hold as `"$id"`: zsh reads `$P:unknown` (quoted or not) as a `:u` modifier, mangles it, and the disposition is silently dropped. Do not print the final summary before this call's exit code is recorded.

A `PASS` beside any tier below A (Tier B, or Tier C with no critical gate = 0) or a REMOVE file is by design (`audit-postamble.md` §1 decides by gates, Phase 2 step 6 reports REMOVE): a finding that only contests that pairing is rejected. A critical gate = 0 makes the verdict FAIL, so it never sits beside a PASS.

If `adversarial-review` is not in PATH: `~/.zuvo/adversarial-review` (stable; the versioned cache path breaks after any release)

**A short report never skips the pass (exit 5 = `no_material`; "report too short" = below the minimum word count).** The
adversarial call is made on every audit report, clean or not. A report of one or two small files that
found nothing (all tier A, no Q-gate at 0, no out-of-scope gap) can be under the 500-word minimum;
`adversarial-review` then exits **5**, its message names the minimum, and no provider is called. Do not
pad the report (extra prose, repeated tables, filler per-file narrative) to cross the minimum, do not
re-run the call on an unchanged report, and do not skip it (a report that cites files is reviewed with `--with-cited-files`, which counts the cited files toward the minimum). Record `adversarial: below-min-words`
(driver exit 5, citing the `REVIEW SKIPPED:` line the driver wrote into the artifact) in the report and the completion block. The gate line stays valid with that value:
tick it as `below-min-words`, never as "ran". An exit 5 whose message names another reason is
recorded as `adversarial: no_material (<reason>)`. A short report that carries a finding or a tier
below A gets the evidence the reviewer needs written into it, which normally lifts it over the minimum
honestly, and the call is re-made exactly once on the longer report; if it still exits 5, record
`adversarial: below-min-words, findings-present` and the completion block says plainly that no
provider reviewed the report.

Wait for complete output. Verify each actionable finding against the actual source/test branches
and artifact scope before changing scores. Record rejected false positives with source evidence;
severity alone does not establish validity. Then, for confirmed findings:
- **CRITICAL** (passing Q-score contradicted by evidence) → fix in report before delivery
- **WARNING** (coverage theater not flagged) → correct affected evidence, scores and tier; record unresolved gaps explicitly
- **INFO** → ignore

Apply validated corrections to the audit report, including per-file scores, aggregate counts and
evidence attribution, before delivery. Do not start a recursive review loop of report corrections
unless the user requested one. The existing mandatory review is one bounded review of the report;
record its findings and dispositions. Link the actual branch/worktree files so reviewers can open
the source that was audited.

## Phase 4: Coverage Registry Update

Under `--read-only`: skip Phases 4-6 entirely and present the report (Phase 7 fix workflow is also off).

Read `memory/coverage.md`. If it does not exist, create it now.

For each audited test file, find its production file row in coverage.md:

| Audit Tier | Coverage Status | Rationale |
|-----------|----------------|-----------|
| A (>=82% of applicable, critical gates PASS) | COVERED | Tests are solid |
| B (>=53% and <82% of applicable, critical gates PASS) | PARTIAL-QUALITY | Has tests but quality issues |
| C (<53% of applicable OR any critical gate = 0) | PARTIAL-QUALITY | Major quality gaps |
| D (AUTO TIER-D trigger) | PARTIAL | Effectively untested |
| INCOMPLETE (no tier) | Leave existing row unchanged; add no row | Evaluation unavailable; never register as COVERED |
| REMOVE file | PARTIAL (only when the row is better than PARTIAL) | No test guards behaviour, so a COVERED row is downgraded (a wholly NO-TEST-NEEDED production file is left unchanged, below) |
| ORPHAN | No row (no production file to map) | |

Only downgrade coverage status, never upgrade. A production file that is wholly NO-TEST-NEEDED is not mapped by tier: leave an existing row unchanged and do not add a missing one. For a mixed file, map by the tier of its test-worthy behaviours. Any other production file not yet in coverage.md is added.

Output: `COVERAGE UPDATE: [N] rows updated ([N] downgraded, [N] confirmed, [N] new)`

## Phase 5: Backlog Persistence

Every finding this audit records goes through `backlog-add`, one call per finding (`backlog-protocol.md` "Filing from a skill"; the bars, the dedupe and the confidence routing are the protocol's and are not restated here). Under `--read-only` this phase does not run: the calling skill records the findings (`test-quality-gate.md`).

**What to record:**
- **Tier C/D files:** call `backlog-add` for every finding (the protocol's bars decide where each lands), a **Generic write**: `~/.zuvo/backlog-add --repo "$R" --class <C> --conf <N> --source test-audit --file "$F" --line <n> [--anchor "$A"] --title "$T"`. `<C>` is `TEST-GAP` (an untested behaviour; the title names the defect a test would catch), `MUTATION` (a surviving mutant) or `CQ` (a Q-gate or AP finding; a REMOVE proposal is a `CQ` "Remove: …"), and `BUG` only when it names the input and the wrong output (a BUG needs `--anchor "$A"`). A Q-gate failure with no line of its own is a whole-file finding: `--line 1`, a "Whole file: …" title, no `--anchor` ("The location rule"). When the report names the assertion the tests lack for a production line this run changed (the audit ran with `--base`), add it, with `F` and `n` that production file and line: `~/.zuvo/backlog-add --repo "$R" --class TEST-GAP --conf <N> --source test-audit --file "$F" --line <n> --anchor "$A" --missing-assertion "$M" --title "$T"`.
- **Critical gate failures** (Q7/Q11/Q13/Q15/Q17=0, a Tier C floor; an AUTO TIER-D file stays D): one call per gate whatever the final tier, the gate named in the title. A Tier B file has none, so it files nothing.
- **AUTO TIER-D triggers** (the batch prompt's pre-scan): always submitted, the same call with `--severity high`.

Assign `"$R"`, `"$F"` and `"$T"` before each call, `"$A"` only when you pass `--anchor`, and `"$M"` only when you pass `--missing-assertion`, as "Free text goes through a variable" in that section says; an empty value you pass is a bug, and `backlog-add` refuses a missing required field (`REFUSED missing-field:<f>`). Report the B- or F-id each call prints. Where each lands is the protocol's bar table (`backlog-protocol.md`): on a plain audit (no `--base`) only a `BUG` reaches the backlog (a B-id); `CQ`, `MUTATION` and every `TEST-GAP` without `--missing-assertion` print an F-id and stay in the findings ledger (`class-report-only`). That is a recorded finding, not a `NOT PERSISTED` case: list those F-ids in the report. On a non-zero exit act on the protocol's exit table; a finding still not persisted is listed under `NOT PERSISTED (<reason>)`, never appended by hand.

**Resolved entries** (**Closing, not removing**): a finding fixed before Phase 5 gets no call. Phase 5 files before Phase 7 fixes anything, so a finding Phase 5 recorded and Phase 7 then fixes is closed there (Phase 7, Verify), never left open and never removed. An open entry from an earlier audit is closed, never removed, only when this run re-read its cited test lines and found the defect fixed: a Tier A score does not prove any one defect is gone.

## Phase 6: Persistence Verification

Before presenting the report, verify all writes completed:

```
PERSISTENCE VERIFICATION
  coverage.md updated: [N] rows ([N] downgraded, [N] confirmed, [N] new)
  Recorded: [N] (backlog: [a], ledger: [b]), plus each NOT PERSISTED (<reason>) by name
  batch files cleaned: [yes/no]
```

If any step is incomplete, go back and finish it before continuing.

## Phase 7: Post-Audit Fix Workflow

After presenting the report, the user may request fixes:

1. **Fix** -- rewrite test files following the quality rules, only as the report names: strengthen tests that guard behaviour; add a test only for a listed Untested Behaviour; never for NO-TEST-NEEDED code or to lift a score. Business logic found inside a view is a prerequisite, not a test to add: list its extraction (this workflow edits no production code) and keep any existing test of it, the regression test going on the extracted unit later. REMOVE items are shown as one list and deleted only after the user confirms it (no `--commit` value deletes a test); a test file left empty by that deletion is deleted in the same confirmed removal
2. **Test** -- run the test suite to confirm all tests pass
3. **Verify** -- for each fixed file:
   - Only test files modified (no production code changes)
   - Full test suite green
   - All modified test files <= 400 lines
   - Q1-Q25 self-eval on each fixed file that still has tests
   - Tier improvement confirmed (D->C+, C->B+, B->A); a confirmed REMOVE needs no tier
4. **Commit** -- behavior per `--commit` flag (ask/auto/off). After the code commit, each B-id Phase 5 printed for a finding the fix resolved is closed with that commit's `<sha7>`, as `backlog-protocol.md` "Filing from a skill", **Closing, not removing**, says (an F-id is a ledger record with no entry to close). With no code commit (a declined `ask`, `--commit=off`) there is no `<sha7>`: the entry stays open and the summary names it as fixed and not yet committed
5. **Re-audit** -- optionally re-run on fixed files to verify improvement

## Closing Commit for backlog-add's Writes

The closing commit is the last action of whichever comes last. With no fix workflow it is made when the run ends after the report is presented. Phase 7 starts only when the user asks for fixes after the report, so if they do, Phase 7 ends with its own closing commit, for the paths it wrote and any the first one left uncommitted. Each follows `backlog-protocol.md` "Filing from a skill", **Committing what backlog-add wrote**, against the snapshot Phase 0.0 printed (none found: stage nothing and list the `wrote=` paths). `--commit` governs the commit question of Phase 7 step 4 (the REMOVE confirmation is separate and never skipped), and the closing commit follows its answer: `--commit=auto` makes it; `--commit=ask` makes it when the code commit was approved; a declined `ask`, `--commit=off`, and an `ask` that was never asked (no fix workflow) make no commit and list the `wrote=` paths. It is never a second pause. Under `--read-only` run directly there are no `backlog-add` calls, so no snapshot and no commit: `Backlog commit: none: nothing to stage` (read-only). When another skill runs this audit, make no commit and print one line in the report, `Backlog writes: <path>, …` (or `Backlog writes: none`): that skill's closing commit carries them. Print the result as `closing commit: <hash>`, `none: nothing to stage`, or `not committed (<reason>): <paths>`, only after the commit step has run, in the final summary and never inside the report presented earlier.

## Next-Action Routing

| Finding | Action | Command |
|---------|--------|---------|
| Tier D file with AP31 only (committed `.only`/`fit`) | Remove the focus marker, re-run the suite, re-audit: not a rewrite | the file itself |
| Tier D file (AP13/AP16 trigger) or Tier C file (critical Q gate = 0, or < 53%) | Rewrite the tests that guard behaviour; the REMOVE list goes to the user, deleted only on confirmation (Phase 7) | `zuvo:write-tests [path]` |
| REMOVE file (every test REMOVE) | Removal proposal only, deleted on confirmation (Phase 7) | none |
| Same AP across 10+ files | Batch fix | `zuvo:fix-tests --pattern [AP-ID]` |
| Q7=0 (a contract negative case untested) | Add that negative-case test | `zuvo:write-tests [path]` |
| Untested behaviour (named defect) | Write that test only | `zuvo:write-tests [path]` |
| Test infra issues (runner config) | Optimize runner | `zuvo:tests-performance` |

## Completion Gate Check

Before printing the final output block, verify every item. Unfinished items = pipeline incomplete.

```
COMPLETION GATE CHECK
[ ] Red flag pre-scan ran on every batch
[ ] Phantom mock detection ran: unused mocks listed
[ ] Untested behaviours (with the defect), Removals and No-test-needed listed per file
[ ] Adversarial pass recorded: `ran`, or `adversarial: below-min-words` (driver exit 5: call made, no provider called, report not padded, never ticked as ran), or `adversarial: below-min-words, findings-present`, or `adversarial: no_material (<reason>)` (exit 5 for another reason)
[ ] Coverage registry updated: memory/coverage.md rows written, or N/A under --read-only
[ ] Findings recorded through backlog-add (Phase 5), each B- or F-id reported or named under NOT PERSISTED (<reason>), or N/A under --read-only; the closing commit made, or none: nothing to stage, or not committed with the paths listed, or the `Backlog writes:` line printed (run by another skill)
[ ] Report saved to zuvo/audits/
[ ] Final summary prints the commit line: `closing commit: …`, or under --read-only `Backlog commit: none: nothing to stage (read-only)`
[ ] Run: line printed and appended to log
```

## TEST AUDIT COMPLETE

### Retrospective (REQUIRED)

Follow the retrospective protocol from `retrospective.md`.
Gate check → structured questions → TSV emit → markdown append.
If gate check skips: print "RETRO: skipped (trivial session)" and proceed.

### Validity Gate (REQUIRED — print after the retrospective, before the Run line)

```
VALIDITY GATE
  triggers_held: language=<X> framework=<X> test_runner=<X>
  required_tool_calls:
    find_dead_code: [<N> orphan helpers | NOT_CALLED — VIOLATES_TRIGGER]
    find_clones: [<N> dup tests | NOT_CALLED — VIOLATES_TRIGGER]
    find_references: [<N> ref-checks | NOT_CALLED — VIOLATES_TRIGGER]
    search_patterns: [<N> hits | NOT_CALLED — VIOLATES_TRIGGER]
    audit_scan: [<N> findings | NOT_CALLED — VIOLATES_TRIGGER]
    scan_secrets: [<N> hits | NOT_CALLED — VIOLATES_TRIGGER]
    stack_specific: [<result> | not_required | NOT_CALLED — VIOLATES_TRIGGER]
  postamble:
    retros_log_appended: [yes(bytes_added=N) | NOT_APPENDED]
    retros_md_appended: [yes(entry_count=N) | NOT_APPENDED]
    verify_audit_pass: [yes(<verified>/<total>) | NOT_RUN | REJECTED]
  gate_status: [PASS | FAIL — <which gates missing>]
```

`gate_status = FAIL` → `../../shared/includes/audit-postamble.md` §1 (a `FAIL` already reached stays `FAIL`, otherwise row 3 `INCOMPLETE`); append `[VALIDITY GATE FAIL]` to NOTES and, if the VERDICT changed, rewrite it in the report header and JSON.

### Run line — VERDICT per `../../shared/includes/audit-postamble.md` §1, closing order §2

A file with Q7, Q11, Q13, Q15 or Q17 = 0 trips that critical gate (§1 row 1), and `<N-critical>` counts those failures. A per-file `Tier: INCOMPLETE` is not a run verdict. An AUTO TIER-D file is reported in the SHORT format, which scores no Q: its line reads `Critical gate: not evaluated (SHORT)`, so the bare line trips nothing and certifies nothing, and the report never writes `Critical gate: none` or PASS for it. A SHORT file that lists a gate as seen at 0 (the `; seen at 0 ...` suffix, with `path:line`) has evidence for that gate: it trips it like any FULL-format failure, counts toward `<N-critical>`, and §1 computes the verdict over those tripped gates and the scored FULL-format files. A line that reads `none` or PASS is a prompt violation: treat the file as `not evaluated (SHORT)` and do not count it as a held gate.

Append via the retro-gated wrapper, never `>> runs.log`:

```bash
printf '%b\n' "$RUN_LINE" | ~/.zuvo/append-runlog
```

The 13 TAB fields are `run-logger.md` "Format"; test-audit writes them in ONE form (never bare numbers, never a file count in field 8):

```
Run: 2026-11-22T15:32:55Z\ttest-audit\tshop-core\t2-critical\t7-total\tFAIL\t-\t25-dimensions\t<NOTES>\tmain\ta3f7b2c\tAUTO\tQUICK
```

Field 4 = `<N>-critical` (tripped critical gates, per Run line rule above), 5 = `<N>-total` (all findings), 8 = always `25-dimensions` (the Q1-Q25 count), 12 = `AUTO` (the wrapper fills INCLUDES), 13 = `MODE` upper-cased (`QUICK`, `STANDARD` or `DEEP`).
---

## Execution Notes

- Batch auditors, QUICK and DEEP alike: on Claude and Codex hosts the routed cross-vendor reviewer through
  `model-run` (Phase 1a), batches of 5 in groups of `${ZUVO_TEST_AUDIT_PARALLEL:-2}`, one Bash call per group;
  a failed batch falls back to an in-harness Agent labelled `in-family-fallback (degraded)` (Phase 1b)
- Cursor and Antigravity process in-harness batches sequentially; Kimi dispatches its sub-agents (Phase 1c)
- Run the project's test suite first to confirm baseline passes. Auto-detect runner from config files.
- Duration, 50 files: in-harness (1c) QUICK ~2 min, DEEP ~10 min; `model-run` route (1a) 10 batches = 5 groups at `P=2`, ~4-6 min typical, ceiling 5 groups × (560 + 25) s = 2925 s ≈ 49 min (a group lasts at most `BOUND` + `GRACE`).
