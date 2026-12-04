---
name: debug
description: "Systematic bug investigation with a five-phase framework: reproduce, narrow, diagnose, fix, verify. Supports automated regression bisect via --regression flag. Produces a structured debug report with root cause analysis, regression test, and CQ/Q self-evaluations."
category: Core
codesift_tools:
  always:
    - analyze_project
    - index_status
    - index_folder
    - index_file
    - plan_turn
    - search_text              # error messages, log strings
    - search_symbols           # find suspect functions
    - get_symbol
    - get_symbols
    - get_file_outline
    - find_references          # who calls this — narrow Phase 2
    - trace_call_chain         # KEY — Phase 3 diagnose flow
    - search_conversations     # have we seen this error before?
    - find_conversations_for_symbol  # past discussions about this fn
    - search_patterns          # known anti-pattern matches
  by_stack:
    typescript: [get_type_info, resolve_constant_value]
    javascript: []
    python: [python_audit, analyze_async_correctness, resolve_constant_value]
    php: [php_project_audit, php_security_scan, resolve_php_namespace]
    kotlin: [analyze_sealed_hierarchy, find_extension_functions, trace_flow_chain, trace_suspend_chain, trace_compose_tree, analyze_compose_recomposition, trace_hilt_graph, trace_room_schema, analyze_kmp_declarations, extract_kotlin_serialization_contract]
    nestjs: [nest_audit]
    nextjs: [framework_audit, nextjs_route_map]
    astro: [astro_audit, astro_actions_audit, astro_hydration_audit, astro_middleware, astro_sessions]
    hono: [analyze_hono_app, audit_hono_security]
    express: []
    fastify: []
    react: [react_quickstart, analyze_hooks, analyze_renders, analyze_context_graph]
    django: [analyze_django_settings, effective_django_view_security, taint_trace]
    fastapi: [trace_fastapi_depends, get_pydantic_models]
    flask: [find_framework_wiring]
    jest: []
    yii: [resolve_php_service, trace_php_event, find_php_views]
    prisma: [analyze_prisma_schema]
    drizzle: []
    sql: [sql_audit]
    postgres: [migration_lint]
---

# zuvo:debug — Structured Bug Investigation

A disciplined five-phase process for turning a bug report, error message, or unexpected behavior into a confirmed root cause, verified fix, and permanent regression test.

**Scope:** Any bug, error, or unexpected behavior that needs investigation.
**Out of scope:** Code quality sweeps (use `zuvo:code-audit`), general review (use `zuvo:review`), performance problems without a specific bug (use `zuvo:performance-audit`).

## Argument Parsing

Parse `$ARGUMENTS` to determine the starting phase:

| Input | Starting point |
|-------|---------------|
| _(empty)_ | Ask the user: "Describe the issue. Share the error message, stack trace, or explain what is happening." |
| Error message or stack trace | Phase 1.5 (Minimal Reproduction) -- verify the error is reproducible before narrowing |
| Code snippet or file reference | Phase 3 (Diagnose) -- read the code, trace the execution path |
| Description like "why does X" or "X is broken" | Phase 1 (Reproduce) -- gather context before proceeding |
| `--regression` flag, or words like "bisect", "regression", "this used to work" | Phase R (Regression Bisect) -- automated git bisect to find the breaking commit |

---

## Environment Compatibility

Dispatch follows `../../shared/includes/execution-policy.md` through env-compat. Reuse existing
authorization within that policy; session restrictions take precedence. Run each required gate
and report its actual independence or an unmet requirement.

Read `../../shared/includes/env-compat.md` for agent dispatch patterns, path resolution, and progress tracking across all supported platforms.

## CodeSift Integration

Read `../../shared/includes/codesift-setup.md` for the full initialization sequence.

**Key tools for debugging:**

| Phase | Task | CodeSift tool | Fallback |
|-------|------|--------------|----------|
| 2 | Identify recent symbol-level changes | `changed_symbols(repo, since="HEAD~5")` | `git log --oneline` + `git diff` |
| 2 | Compact change summary | `diff_outline(repo, since="HEAD~5")` | `git diff --stat` |
| 2 | Blast radius of recent changes | `impact_analysis(repo, since="HEAD~5", depth=2)` | Grep for imports of changed files |
| 3 | Trace callers/callees of buggy function | `trace_call_chain(repo, symbol_name, direction, depth=3)` | Repeated Grep for function name |
| 3 | Understand buggy function with imports and siblings | `get_context_bundle(repo, symbol_name)` | Read the entire file |
| 3 | Find where an error is thrown | `search_text(repo, query="error message", regex=true)` | Grep |
| 3 | Read multiple functions along the call path | `get_symbols(repo, symbol_ids=[...])` | Multiple Read calls |
| 3 | File structure around the bug | `get_file_outline(repo, file_path)` | Read the file |
| Any | Batch 3+ lookups | `codebase_retrieval(repo, queries=[...])` | Sequential Grep/Read |

## Mandatory File Loading

### PHASE 0 — Bootstrap (always, before reading error/file)

```
  1. ../../shared/includes/codesift-setup.md      -- [READ | MISSING -> STOP]
```

This is the ONLY file loaded before reading the error report or target file.

### PHASE 0.5 — Classify (read error/file, determine bug category)

After CodeSift setup, read the error, stack trace, or target file. Classify bug category:
- **logic:** wrong output, off-by-one, condition error, missing branch
- **async:** race condition, unhandled rejection, deadlock, timeout
- **data:** wrong query, missing join, constraint violation, data corruption
- **integration:** API contract mismatch, version incompatibility, env config error
- **test-failure:** existing test broke, flaky test, test infrastructure issue

Print: `[CLASSIFIED] Bug category: {logic|async|data|integration|test-failure}`

### PHASE 1 — Conditional Load (based on bug category)

| Include | logic | async | data | integration | test-failure |
|---------|-------|-------|------|-------------|-------------|
| `../../rules/cq-patterns.md` | Full | CQ15,CQ21 focus | CQ6,7,9 focus | CQ8,CQ19 focus | **SKIP** |
| `../../rules/cq-checklist.md` | Full | CQ15,CQ21 focus | CQ6,7,9 focus | CQ8,CQ19 focus | **SKIP** |
| `../../rules/testing.md` | Phase 4.5 only | Phase 4.5 only | Phase 4.5 only | Phase 4.5 only | Full |

`testing.md` is not needed to investigate a logic, async, data or integration bug, so it is not loaded at
this point; Phase 4.5 reads it when the regression test is written and scored (Q1-Q25), for EVERY
category. Only `test-failure` bugs load it up front, because the investigation itself is about tests.
Print it as `SKIP (loaded at Phase 4.5)` here, never as a permanent skip.

Print loaded files:
```
PHASE 1 — LOADED:
  [list with READ/SKIP status per file]
```

### Optional Files (loaded if available)

```
  ../../shared/includes/knowledge-prime.md   -- [READ | MISSING -> degraded]
```

### DEFERRED — Load at completion

```
  ../../shared/includes/run-logger.md        -- [READ at final step]
  ../../shared/includes/retrospective.md     -- [READ at final step]
  ../../shared/includes/knowledge-curate.md  -- [READ at final step | MISSING -> degraded]
```

**If PHASE 0 file missing:** Run self-evaluation using the embedded minimal checklist below. Note "DEGRADED — codesift-setup.md unavailable" in the debug report.

**Minimal checklist (fallback only):**
1. Error path tested? (Q7)
2. All branches exercised? (Q11)
3. Test imports real production code? (Q13)
4. Assertions verify values, not just shape? (Q15)
5. Expected values from spec, not copied from implementation? (Q17)
6. Boundary validation present? (CQ3)
7. Auth guard paired with query filter? (CQ4)
8. Infrastructure errors handled with timeout? (CQ8)
9. No duplicated logic blocks? (CQ14)

---

## Framework: Five Phases

```
Phase 1:   REPRODUCE    -- Understand expected vs. actual behavior
Phase 1.5: MINIMAL REPRO -- Verify a stack trace is current and reproducible
Phase 2:   NARROW       -- Establish baseline, reduce the search space
Phase 3:   DIAGNOSE     -- Trace the code path, form and test hypotheses
Phase 4:   FIX + VERIFY -- Implement fix, regression test, quality gates

Phase R:   REGRESSION BISECT -- Alternative path for "this used to work" bugs
           Replaces Phases 1-3 with automated git bisect, then joins Phase 4.
```

**Terminal states.** A run ends in exactly one of:

| State | Meaning | Production change | Run-line VERDICT |
|-------|---------|-------------------|------------------|
| `FIXED` | root cause found, fixed, verified (Phase 4 / R.5) | yes | PASS / WARN / FAIL |
| `ALREADY_FIXED` | the reported failure reproduces on the reported revision but NOT at HEAD, and the commit that fixed it is identified | none | PASS |
| `NOT_REPRODUCIBLE_AT_HEAD` | the reported failure does not reproduce at HEAD and no fixing commit is found (or no reported revision exists to compare) | none | WARN |
| `BLOCKED` / `ABORTED` | cannot continue (no runner, user gone) | none | BLOCKED / ABORTED |

The two middle states exist because a bug report is often older than HEAD (live test 2026-11-29: both
executors reproduced the exact `TypeError` on the reported revision, found HEAD already fixed it, and had
to shoehorn "nothing to fix" into a `PASS` with an invented `Existing fix:` line). They have their own
completion block ("Completion", below). The state name goes into the run line's NOTES (the VERDICT
column keeps its fixed vocabulary).
---

## Phase 0: Knowledge Prime

Run the knowledge prime protocol from `knowledge-prime.md`:
```
WORK_TYPE = "research"
WORK_KEYWORDS = <keywords from the bug description, error messages, affected files>
WORK_FILES = <files mentioned in the bug report, if any>
```

Known gotchas from prior sessions may directly identify the root cause.

---

## Phase 1: Reproduce

Establish a clear, reproducible failure. Gather from the user if not provided:

- **Expected behavior:** What should happen?
- **Actual behavior:** What happens instead?
- **Reproduction steps:** Exact sequence to trigger the bug
- **Scope:** Does it happen always, intermittently, for all users, or under specific conditions?
- **Timeline:** When did it start? Was there a recent deploy, config change, or dependency update?

If reproduction is inconsistent, flag as a potential race condition, environment-dependent issue, or test-order dependency.

## Phase 1.5: Minimal Reproduction

A stack trace proves an error occurred at some point. It does not prove the error is reproducible right now. Before narrowing:

1. Run the failing test or hit the failing endpoint. Can you trigger the same error?
2. **If yes:** Proceed to Phase 2 with confirmed reproduction.
3. **If no:** The trace may be from a different state (stale data, previous deploy, changed config). Go back to Phase 1: gather expected vs actual, steps, scope. When Phase 1 has the exact input and the report names a revision (a tag, a commit, a deploy SHA, "since v2.3"), run the SAME reproduction against that revision too (a detached `git worktree add --detach <tmp> <rev>`, never a checkout of the working tree) and decide the terminal state:
   - fails on the reported revision, passes at HEAD -> find the fixing commit (`git log --oneline <rev>..HEAD -- <files>`, `git log -S'<symbol>'`, or the Phase R bisect run forwards) and end as **`ALREADY_FIXED`**. Do not edit production code. If the deployed build is older than the fixing commit, say so: that is the user's remedy, not a code change.
   - passes on both, or no revision to compare -> after two honest attempts (the exact input, plus the nearest variant the report implies) end as **`NOT_REPRODUCIBLE_AT_HEAD`** and name what was tried and what would be needed to continue (the failing input, the environment, the build). Never guess a fix for a failure that cannot be shown.
   - A regression test for an `ALREADY_FIXED` bug is optional and needs the same bar as any test: add ONE only when no existing test covers the behaviour, and show it FAILS on the parent of the fixing commit (the detached worktree again) before reporting it. A test that cannot be shown to fail there is not written. A guard test that is added goes through Phase 4.5 (Q self-eval) and Phase 4.6b (adversarial review of the test diff) like any regression test, and its Q score fills the `Q` field of the `Run:` line.
4. **If intermittent:** Run 3 times to confirm flakiness, then proceed with a flaky flag.

Skip this phase only when the failure is self-evident (type error visible in code, compilation failure).

## Phase 2: Narrow

### 2.0 Baseline Check

Before changing anything, determine whether this is a new regression or a pre-existing problem.

1. Run existing tests for the affected area. Are any already failing?
2. Check recent commits to the affected files: `git log --oneline -10 -- [affected-files]`
3. If CodeSift is available: `changed_symbols(repo, since="HEAD~5")` to see symbol-level changes near the bug. `diff_outline(repo, since="HEAD~5")` for a compact summary.
4. Record the current test state as a baseline.

Output:
```
BASELINE: [N] passing, [M] failing in affected area
REGRESSION: YES (commit [hash]) | NO (pre-existing) | UNKNOWN
```

### 2.1 Reduce the Search Space

Work through these in order, stopping when the failure point is identified:

1. **Error message and stack trace** -- Read the full trace, not just the last line. The root cause is usually earlier in the chain.
2. **Logs around the failure time** -- What happened immediately before the error?
3. **Recent changes** -- Commits, deploys, dependency updates, config changes in the relevant window.
4. **Environment comparison** -- If it works in one environment but not another, find the difference.
5. **Binary search** -- If the code path is long, identify the midpoint and determine whether the bug is upstream or downstream.

## Phase 3: Diagnose

Trace the execution path from input to failure.

1. **Entry point** -- Where does the triggering action enter the system?
2. **Trace forward** -- Follow data through each function and service until the point of failure. If CodeSift is available, use `trace_call_chain(repo, symbol_name, direction="callees", depth=3)` from the entry point. Use `get_context_bundle(repo, symbol_name)` to understand the buggy function with its imports and neighbors.
3. **Form hypotheses (max 3)** -- List 2-3 possible root causes, ordered by likelihood.
4. **Test each hypothesis** -- For each: what evidence would confirm or rule it out? Gather that evidence. If 2 hypotheses fail, pivot: re-read the code path from scratch, add logging, or widen the search scope. Do not keep guessing in the same direction.
5. **Root cause** -- Identify the specific line, condition, or assumption that fails. Distinguish root cause from symptoms.

### Error-Type Playbooks

| Error type | Most common root causes |
|------------|------------------------|
| `undefined` or `null` | Missing null guard, wrong property key, async timing issue |
| Wrong value | Off-by-one, unit mismatch, stale cached data |
| Permission denied | Auth context not propagated, RBAC misconfigured, missing query filter |
| Timeout | N+1 query, missing database index, unbounded loop |
| Flaky / intermittent | Race condition, shared global state, test-order dependency |
| Works in dev, fails in prod | Missing env variable, production data edge case, timezone difference |

### Stack-Specific Diagnostic Sequences

**API / Backend:**
1. Reproduce with curl or the test runner against the endpoint
2. Check request validation -- does the schema reject the input, or does it let bad data through?
3. Check auth context at the point of failure
4. Check the database query -- does it return expected data? Run EXPLAIN for slow queries.
5. Check error handling -- does the catch block swallow, transform, or propagate correctly?

**Frontend / UI:**
1. Check browser console for errors, network tab for failed requests
2. Determine if API data is correct -- if yes, the bug is in rendering or state management
3. Trace component prop flow to the failing component
4. Check event handlers -- does the user action trigger the expected dispatch or callback?
5. Check SSR hydration mismatch if applicable

**Database / Performance:**
1. Identify the slow or failing query from logs or ORM debug mode
2. Run EXPLAIN ANALYZE -- missing index? full table scan? cartesian join?
3. Check for N+1 patterns (same query executed in a loop)
4. Check connection pool exhaustion or timeout settings
5. Check if dataset size has grown beyond what the query handles efficiently

**Async / Flaky:**
1. Run the failing test 5 times. How often does it fail?
2. Check for shared mutable state between tests (globals, singletons, database rows)
3. Check timing assumptions (setTimeout, sleep, waitFor with insufficient duration)
4. Check execution-order dependency (does the test rely on another test running first?)
5. Check resource cleanup (ports, connections, file handles released properly?)

---

## Phase 4: Fix and Verify

### 4.1 Implement the Fix

**Draw the bug fence first and print it:** `[FENCE] <files / functions>`. The fence is the function(s) the
root cause lives in, the regression test, and (when the fix needs it) the direct call-site that passes the
bad value. Every production edit of this run is inside the fence. Anything the investigation or a reviewer
finds outside it, however small or obviously right, is recorded with `backlog-add` (see "Backlog
Persistence") and NOT fixed: "while I was there" edits turned a one-line bug into a behaviour change in
two executors (a second bug fixed in the same CSV function; new throwing behaviour added to a money
helper). A second real bug the fix exposes is a second ticket unless the user asks for it.

**Red first (when the fix changes behaviour):** write the regression test (the content of 4.5) and run it
to see it FAIL on the unfixed code BEFORE the first production edit; 4.5 then scores and finishes it. A
test written after the fix cannot show it would have caught the bug.

1. **Apply the minimal fix** -- Address the root cause only. Do not refactor adjacent code or fix unrelated issues.
2. **Explain why** -- Connect the fix to the diagnosed root cause. Add a code comment if the fix is non-obvious.
3. **Check side effects** -- Does the fix alter behavior for other callers? Does it change the function's contract?
4. **Consider edge cases** -- Does the fix hold for null, empty, concurrent, and high-load scenarios?

### 4.2 Run Targeted Tests

Run only the tests covering the affected area:
```
[test-runner] [affected-test-files]
```
If any fail, the fix is incomplete or introduced a new problem. Iterate.

### 4.3 Run Full Suite

```
[test-runner]
```
Compare with the Phase 2.0 baseline. No new failures should appear. If new failures exist, the fix has side effects. Investigate before proceeding.

### 4.4 Confirm Original Reproduction is Resolved

Re-run the exact reproduction from Phase 1 or Phase 1.5. If the bug still occurs, the root cause diagnosis was wrong. Return to Phase 3.

Read `../../shared/includes/verification-protocol.md` -- no completion claims without fresh evidence.

### 4.5 Write Regression Test

Write a test that:
1. Recreates the exact condition that triggered the bug
2. Asserts the correct behavior (the bug no longer occurs)
3. Would have caught this bug if it had existed before the original code was written

Add the cases to the module's existing test file (a new file only when the module has none); the tests
cover the bug and its direct boundary, not a tour of the function (`test-scope.md`: each test names the
defect it catches). A fix that changes behaviour must show the regression test FAILING on the pre-fix
code (red first, the order 4.1 sets: the test is written and seen failing before the production edit),
then passing.

Run Q1-Q25 self-evaluation on the regression test. Read `../../rules/testing.md` now (it is skipped in
the Phase 1 table for non-test bugs precisely because this is where it is needed) for the full protocol.

Condensed reference: `../../shared/includes/quality-gates.md`

- Score each gate individually (1/0, N/A counts as 1 but needs justification)
- Critical gates: Q7, Q11, Q13, Q15, Q17 -- any = 0 means fix the test
- Threshold: >= 16 PASS, 9-15 FIX (address worst gaps), < 9 REWRITE

### 4.6 CQ Self-Evaluation (on production code changes)

Run CQ1-CQ40 on each modified production file. Read `../../rules/cq-checklist.md` for the full protocol.

- Static critical gates: CQ3, CQ4, CQ5, CQ6, CQ8, CQ14 -- any = 0 means FAIL
- Conditional gates: CQ16 (money), CQ19 (API boundary), CQ20 (dual fields), CQ21 (concurrency), CQ22 (subscriptions), CQ23-CQ28 -- activated by code context
- Threshold: >= 24 PASS, 22-23 CONDITIONAL PASS, < 22 FAIL
- Provide file:function:line evidence for every critical gate scored as 1
- **CQ40 is N/A when the repo has no linter at all** (negative search over the linter configs, the `lint`
  script and CI, cited per `cq-checklist.md`). A bug fix cannot add repository tooling, and scoring 0 failed
  every fix in a lint-less repo by formula (live test: WARN on a clean one-line fix for that reason alone).
  A linter that exists but is not run in CI is 0.
- **N/A count above `floor(in_scope / 3)` needs the applicability review, and debug has one reviewer:** the
  adversarial pass of 4.6b. Put the N/A list (gate, inactive precondition, evidence) into that pass's
  `--context`, record the reviewer's accepted/rejected gate IDs, and compute the score on the accepted set.
  No distinct reviewer available (the pass is `skipped`/`BLOCKED`) -> print `CQ: INCOMPLETE (applicability
  review unavailable)` and the verdict is WARN, never PASS; do not invent a second review loop. Small pure
  modules legitimately have many N/A gates: the review confirms that, it does not punish it.

### 4.6b Adversarial Review (MANDATORY — do NOT skip)

```bash
# Scoped review patch on stdout — the git index is NEVER touched (no staging).
# PATH args = the files this fix touched (production fix + regression test).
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
  _prc=0; _patch=$("$HOME/.zuvo/build-review-patch" "<fixed-file>" "<regression-test-file>") || _prc=$?
  if [ "$_prc" -eq 3 ]; then echo "adversarial review: skipped (no changes)"
  elif [ "$_prc" -ne 0 ]; then echo "BLOCKED: build-review-patch failed (rc=$_prc). Adversarial review did NOT run; do NOT proceed to commit and do NOT report this skill complete" >&2; false
  else printf '%s\n' "$_patch" | ~/.zuvo/adversarial-review --mode code; fi
else
  ~/.zuvo/adversarial-review --mode code --files "<changed files>"
fi
```

**Record the verdicts** after triage: every finding is fixed, rejected (a false positive) or deferred — record each by its `ID:` in ONE call, `~/.zuvo/adversarial-review --record-disposition ID-1 fixed --record-disposition ID-2 rejected …`, per `../../shared/includes/adversarial-loop.md` Step 4.9 (the review lists its IDs on stderr).

If `adversarial-review` is not in PATH: `~/.zuvo/adversarial-review` (stable; the versioned cache path breaks after any release)

Wait for complete output and read ALL of it: never pipe the review through `tail`/`head`/`sed -n` and
never triage from a truncated capture (a finding after line 120 was lost to `| tail -120`). Run it with the
output captured to a file and read the file. Handle findings by severity:
- **CRITICAL** — confirm it first: two or more lanes in its `.agreement` group, or your own check (a failing test, a reproduced input, the cited code read and the defect traced). Confirmed AND inside the bug fence (4.1) → fix immediately. A confirmed CRITICAL OUTSIDE the fence is not fixed in this run: record it with `backlog-add` and put it first in the report under `Needs the owner's decision` (a fix there is a second ticket, or the user's explicit go-ahead). A single-lane CRITICAL you cannot confirm is triaged as a WARNING and reported as `[CRITICAL→WARNING single-lane]` (`adversarial-loop.md` Step 4).
- **WARNING** — fix if localized (< 10 lines) AND inside the bug fence (4.1). A localized finding outside the fence is recorded, not fixed. Otherwise record it with `~/.zuvo/backlog-add --repo "$R" --class <C> --conf <N> --source debug --file "$F" --line <n> [--anchor "$A"] --title "$T"` (`backlog-protocol.md` "Filing from a skill", **Adversarial review**; pass `--anchor "$A"` only when the class requires one, BUG, SEC or DATA, or the finding carries one, never an invented one; assign `"$R"`, `"$F"` and `"$T"` before the call, and `"$A"` only when you pass `--anchor`, as "Free text goes through a variable" in that section says; an empty value you pass is a bug, and `backlog-add` refuses a missing required field (`REFUSED missing-field:<f>`)). Report the B- or F-id it prints; a finding still not persisted is listed under `NOT PERSISTED (<reason>)`, never appended by hand.
- **INFO** — known concerns (max 3, one line each).

Do NOT discard findings based on confidence alone. Confidence measures how sure the reviewer is, not how important the issue is. A CRITICAL with low confidence means "verify this — if true, it's serious."

"Pre-existing" is NOT a reason to skip a finding. If the issue is inside the bug fence, fix it now. If not (including a file you are already editing, outside the fenced function), call `backlog-add` for each pre-existing finding: `~/.zuvo/backlog-add --repo "$R" --class <C> --conf <N> --source drive-by:debug --file "$F" --line <n> [--anchor "$A"] --title "$T"` (`drive-by-findings.md`; `backlog-protocol.md` "Filing from a skill", **Adversarial review**; `<C>` is the drive-by tag the finding qualifies for; the anchor as for the WARNING command above; assign `"$R"`, `"$F"` and `"$T"` before the call, and `"$A"` only when you pass `--anchor`, as "Free text goes through a variable" in that section says; an empty value you pass is a bug, and `backlog-add` refuses a missing required field (`REFUSED missing-field:<f>`)). The helper's bars may keep it in the backlog, keep it in the ledger only, or discard it, so report what it printed. Each one it kept counts, under its tag, in the `Drive-by: N recorded (…)` line and the `~/.zuvo/log-drive-by` receipt of "Backlog Persistence" below. The adversarial review found a real problem — don't dismiss it just because it existed before your changes.

### 4.7 Defense-in-Depth

After confirming the fix works, add validation at multiple layers to prevent the same class of bug from recurring:

| Layer | What to add | Example |
|-------|------------|---------|
| Entry validation | Guard at the function or endpoint boundary | Null check, schema validation, type narrowing |
| Business logic | Assertion or invariant within the core logic | Guard clause, exhaustive switch, pre/post-condition |
| Environment guard | Runtime check for assumptions about external state | Config validation at startup, connection health check |
| Debug instrumentation | Logging or metric that makes this failure class visible in production | Structured log with correlation ID at the failure point |

Guards go only where they are inside the bug fence (4.1) and on the failing path: a guard that makes a
function THROW where it used to return a value is a behaviour change the user did not ask for, so it needs
a named defect and the user's consent, otherwise it is filed with `backlog-add` (`--source drive-by:debug`).
Not every layer applies to every bug. Add guards where they make sense. The goal is that if a similar bug occurs in the future, it fails loudly and early rather than silently propagating.

---

## Phase R: Regression Bisect

An alternative flow for bugs that are confirmed regressions. Replaces Phases 1-3 with automated `git bisect`, then joins Phase 4 for the fix and verification.

### When to Use

- The user says "this used to work", "regression", or explicitly passes `--regression`
- The bug is a behavioral change from a previously working state
- A test can be written that reproduces the failure deterministically

### When NOT to Use (fall back to standard Phases 1-4)

- The bug is not a regression (new feature, never worked correctly)
- No test can reproduce it (flaky, environment-dependent, requires manual UI interaction)
- The change is very recent (last 1-2 commits) -- just read the diff with `git show`
- The tree is dirty and a detached worktree is impractical (build state that cannot be reproduced there): do not bisect; report `BLOCKED (bisect needs a clean tree or a worktree)` and let the user commit or park their changes (never stash for them)

### R.1 Write a Minimal Reproducer Test

Write a small, focused test that captures the regression:

1. The test must FAIL on current HEAD (it reproduces the bug)
2. Save it where the project's test runner will actually collect it: **inside the runner's include
   pattern**, not at the repo root by default (vitest/jest `include`/`testMatch`, pytest `testpaths`, the
   project's own test glob; read the config). Name it with the project's test suffix and the `__bisect_`
   prefix, e.g. `src/__bisect_test.test.ts`, `tests/__bisect_test.py`. A file outside the include is
   silently not run, the "failing" check passes for the wrong reason, and executors worked around it with
   a private runner config. The temporary file is deleted after the bisect (R.6) or renamed (R.5).
3. Determine the test command based on the project's runner, using the path from step 2:
   - Vitest: `npx vitest run <path> --reporter=verbose`
   - Jest: `npx jest <path> --verbose`
   - Pytest: `python -m pytest <path> -x -q`
   - Shell: `bash <path>`
4. Run the test once on HEAD to confirm it fails (it must FAIL, not "no tests found")

### R.2 Determine Good and Bad Commit Range

- **Bad commit:** Current HEAD (confirmed failing in R.1)
- **Good commit:** Determined by one of:
  - User-provided commit hash or tag ("it worked in v2.3")
  - Auto-detection: test against HEAD~10, HEAD~20, HEAD~30. Use the first commit where the test passes.
  - If the user is unsure: show `git log --oneline -30` and ask them to identify the last known-good point.
- **Capture the bad SHA first** (`BAD=$(git rev-parse HEAD)`), then **verify the good commit** in a throwaway
  detached worktree, never by checking out the working tree. Keep that worktree for R.3:
  ```
  BAD=$(git rev-parse HEAD)
  git worktree add --detach "$BISECT_DIR" <good-commit>
  [copy the reproducer into the same relative path, install deps if the project needs them, run the test command there -- must exit 0]
  ```
- If the test also fails on the "good" commit, this is not a regression. Fall back to standard debug flow (Phase 1).

### R.3 Run Git Bisect

**Never stash.** The stash stack is shared by every worktree and session of the repo: a `pop` after a
stash that did NOT happen pops someone else's entry onto your tree, and a name-matched pop still races
with another session pushing in between (live test 2026-11-29: the harness planted an owner entry
exactly to catch this). A stash also removes the untracked reproducer the bisect needs. The bisect runs
in the detached worktree from R.2, so the user's tree is never touched and nothing is stashed or popped.

```
git -C "$BISECT_DIR" bisect start "$BAD" <good-commit>
git -C "$BISECT_DIR" bisect run <test-command>
```
(the reproducer sits untracked in `$BISECT_DIR`, so it survives every checkout the bisect makes)

The bisect will output the first bad commit when complete.

**Guardrails:**
- If bisect exceeds 20 steps: the range is too wide or the test is flaky. Abort with `git bisect reset` and fall back to manual debugging.
- If the test is flaky (inconsistent results on the same commit): abort and address flakiness first.
- If bisect encounters merge conflicts during checkout: abort and use manual `git bisect good/bad` stepping, skipping problematic commits with `git bisect skip`.

### R.4 Analyze the Breaking Commit

Once bisect identifies the first bad commit:

1. Read the full diff: `git show <first-bad-commit>`
2. Identify the specific change that caused the regression
3. Reset bisect: `git -C "$BISECT_DIR" bisect reset`
4. Nothing to restore: the user's tree was never touched (R.3)

### R.5 Fix and Verify

The exact breaking commit is now known, making the root cause typically clear from the diff.

1. Apply a targeted fix informed by knowing which change broke things
2. Rename the reproducer test from `__bisect_test.*` to a permanent name (e.g., `regression-[description].test.ts`), or fold its cases into the module's existing test file when one exists (`test-scope.md`: one test file per module)
3. Run the same verification as Phase 4: targeted tests, full suite, original reproduction, CQ self-eval on production changes, Q self-eval on regression test

### R.6 Cleanup

Always execute, even if bisect was aborted:

```
git -C "$BISECT_DIR" bisect reset 2>/dev/null
git worktree remove --force "$BISECT_DIR" 2>/dev/null
rm -f <the reproducer path from R.1, if it was not renamed to a permanent test>
```

---

## Backlog Persistence

If debugging reveals unrelated issues, do not fix them during the debug session. Follow
`../../shared/includes/drive-by-findings.md` with `<skill> = debug`: backlog the security, bug,
size, duplication, complexity, performance, dead-code and readability problems noticed OUTSIDE
the bug's fence in files the investigation read (each one `backlog-add` call with
`--source drive-by:debug`, which dedupes and picks the backlog or the findings ledger:
`drive-by-findings.md` step 1), list every `SEC` one in the Debug Report, then ALWAYS record the
receipt `~/.zuvo/log-drive-by --skill debug --sec <a> --bug <b> …` (all zeros is an honest
outcome). The counts include the pre-existing adversarial findings 4.6b filed with
`--source drive-by:debug`.

## Commit policy (one rule)

Whether debug commits depends on policy, not on the skill: it used to say "debug does not commit" while
the global instructions said "commit finished work", and the same task ended committed in one run and
uncommitted in the next.

- **Auto-commit applies** when the user asked for the commit, or the user's global/repo instructions
  (CLAUDE.md) authorise committing finished work, or the run was given `--auto-commit`. Then, after
  Phase 4 verification passes, make **ONE commit** containing the production fix and its regression test
  (explicit paths, never `git add -A`; message `fix: <issue summary>` in the repo's style, explaining
  WHY). Evidence files (`zuvo/`, `memory/`, proofs, bisect leftovers) are never part of it.
- **Otherwise** leave the fix and test uncommitted and say so (`Committed: no (policy)`).
- `ALREADY_FIXED` / `NOT_REPRODUCIBLE_AT_HEAD` change no production code: nothing to commit unless a guard
  test was added under the rule above, which is then its own commit.
- `backlog-add`'s writes are staged by the closing commit of `backlog-protocol.md` "Filing from a
  skill", **Committing what backlog-add wrote**, when auto-commit applies (a separate commit, after the
  fix commit); otherwise the report lists the `wrote=` paths, unstaged, for the user's own commit.
- Order of the closing steps: commit(s) -> retro -> run line (`run-logger.md` "Order relative to the
  run's last commit"), so the retro's SHA7 is the commit the run line reports.

---

## Output: Standard Debug Report

````
## Debug Report: [issue summary]

### Reproduction
- **Expected:** [what should happen]
- **Actual:** [what happens instead]
- **Steps:** [how to reproduce]
- **Scope:** [always / intermittent / specific conditions]
- **Baseline:** [N] passing, [M] failing before fix

### Diagnosis

| # | Hypothesis | Evidence | Verdict |
|---|-----------|----------|---------|
| 1 | [most likely cause] | [file:line, log output, test result] | CONFIRMED / RULED OUT |
| 2 | [alternative cause] | [evidence] | CONFIRMED / RULED OUT |

**Confidence:** HIGH / MEDIUM / LOW -- [reasoning]

### Root Cause
[1-3 sentences explaining WHY the bug occurs, not just where]
File: [file:line]

### Fix Applied
```[language]
// Before:
[broken code]

// After:
[fixed code]
```

### Defense-in-Depth
[Guards added at which layers, or "N/A -- fix is self-guarding"]

### Verification
- Targeted tests: PASS ([N] tests)
- Full suite: PASS (no new failures vs baseline)
- Original reproduction: RESOLVED
- CQ self-eval: [score]/[applicable]
- Regression test Q self-eval: [score]/[applicable]

### Side Effects
[Any other paths affected, or "None -- change is isolated to [scope]"]

### Regression Test
```[language]
it('should [describe the bug scenario]', () => {
  // Reproduce the bug condition
  // Assert correct behavior
});
```
````

## Output: Regression Bisect Report

````
## Debug Report: [issue summary] (Regression Bisect)

### Regression Detection
- **Symptom:** [what stopped working]
- **Reproducer test:** __bisect_test.ts -> renamed to [final-test-name]
- **Good commit:** [hash] ([date] -- [message])
- **Bad commit:** HEAD ([hash])
- **Bisect steps:** [N] steps across [M] commits

### Breaking Commit
- **Commit:** [hash] -- [message]
- **Author:** [author] ([date])
- **Files changed:** [list]
- **Root cause:** [1-3 sentences -- what in this commit broke the behavior]

### Fix Applied
```[language]
// Before (from breaking commit):
[code that caused regression]

// After (fix):
[fixed code]
```

### Defense-in-Depth
[Guards added at which layers]

### Verification
- Targeted tests: PASS ([N] tests)
- Full suite: PASS (no new failures)
- Original reproduction: RESOLVED
- CQ self-eval: [score]/[applicable of 40 in scope]
- Regression test Q self-eval: [score]/[applicable of 25]
````

---

## Knowledge Curation

After the fix is verified, run the knowledge curation protocol from `knowledge-curate.md`:
```
WORK_TYPE = "research"
CALLER = "zuvo:debug"
REFERENCE = <git SHA of the fix commit>
```

Debugging often uncovers gotchas and codebase-facts that are highly valuable for future sessions.

---

## Retrospective (REQUIRED)

Follow the retrospective protocol from `retrospective.md`.
Gate check -> structured questions -> TSV emit -> markdown append.
If gate check skips: print "RETRO: skipped (trivial session)" and proceed to completion.
Write the retro AFTER the run's last commit (the fix commit, the backlog closing commit) and before the
run line (`run-logger.md` "Order relative to the run's last commit"); it carries this run's real
answers even when another executor already wrote a retro for the same commit.

---

## Completion Gate Check

Before printing the final output block, verify every item. Unfinished items = pipeline incomplete.

```
COMPLETION GATE CHECK
[ ] Bug category classified and printed: [logic/async/data/integration/test-failure]
[ ] Root cause identified at specific file:line (not just symptom)
[ ] Original reproduction confirmed RESOLVED
[ ] Regression test written with Q self-eval (>=16), red first shown (FIXED); or terminal state ALREADY_FIXED / NOT_REPRODUCIBLE_AT_HEAD with its own block
[ ] CQ self-eval on modified production files
[ ] Adversarial review ran on the scoped diff of the fix files (read in full), or `skipped (no changes)`
[ ] Every production edit is inside the printed `[FENCE]`; everything else recorded, not fixed
[ ] Commit policy applied: one fix+test commit, or `Committed: no (policy)`; evidence files not in it
[ ] Deferred adversarial findings recorded through backlog-add, each B- or F-id reported, or "none"
[ ] Drive-by findings recorded per drive-by-findings.md: the `Drive-by: N recorded (…)` line and every SEC in the final summary, and the `~/.zuvo/log-drive-by` receipt written — zeros allowed
[ ] Retro written for THIS run (after the last commit); `Logs:` line shows its row, not another run's
[ ] Run: line printed and appended to log
```

(For `ALREADY_FIXED` / `NOT_REPRODUCIBLE_AT_HEAD`, the items about a fix, the fence, CQ and the regression
test read "N/A (no production change)", each with its reason; the reproduction evidence replaces them.)

## Completion

After Phase 4 or Phase R verification passes:

```
DEBUG COMPLETE
----------------------------------------------------
Issue: [summary]
Mode: standard | regression-bisect
Root cause: [1-line explanation]
Breaking commit: [hash -- message] (regression mode only)
Files fixed: [list]
Regression test: [test file path]
Verification: targeted PASS | full suite PASS | repro RESOLVED
CQ: [score]/[applicable] | Q: [score]/[applicable]
Confidence: HIGH / MEDIUM / LOW
Recorded: [N (backlog: a, ledger: b) | "none"] [plus each NOT PERSISTED (<reason>) by name]
Backlog files written (unstaged): [wrote= paths | "none"]

Run: <ISO-8601-Z>\tdebug\t<project>\t<CQ>\t<Q>\t<VERDICT>\t-\t<DURATION>\t<NOTES>\t<BRANCH>\t<SHA7>\t<INCLUDES>\t<TIER>


Committed: [sha7 fix commit | no (policy)]

Next steps:
  zuvo:review [fixed-files]  -- verify fix quality
----------------------------------------------------
```

For a run that ends in `ALREADY_FIXED` or `NOT_REPRODUCIBLE_AT_HEAD`, print THIS block instead (no
`Files fixed`, no CQ/Q, no commit line unless a guard test was committed):

```
DEBUG COMPLETE (<ALREADY_FIXED | NOT_REPRODUCIBLE_AT_HEAD>)
----------------------------------------------------
Issue: [summary]
State: ALREADY_FIXED | NOT_REPRODUCIBLE_AT_HEAD
Reported revision: [rev/tag/deploy SHA | "none given"]
Reproduced on reported revision: [yes: command + the error | no | n/a]
At HEAD ([sha7]): [command + result, the exact input tried; variants tried]
Fixing commit: [hash -- message (date) | none found]
Production change: none
Existing test covering it: [path::name | none]
Guard test added: [path::name, shown failing on <parent sha7>; Q self-eval N/<applicable> | none]
Committed: [sha7 of the guard-test commit | no (policy) | n/a, nothing changed]
What would settle it: [NOT_REPRODUCIBLE only: the input / environment / build needed | "n/a"]
Remedy for the reporter: [e.g. deploy a build containing <hash> | "none"]
Recorded: [N (backlog: a, ledger: b) | "none"] [plus each NOT PERSISTED (<reason>) by name]
Backlog files written (unstaged): [wrote= paths | "none"]

Run: <ISO-8601-Z>\tdebug\t<project>\t-\t<Q of the guard test | ->\t<PASS for ALREADY_FIXED | WARN for NOT_REPRODUCIBLE_AT_HEAD>\t-\t<DURATION>\t<NOTES, starting with the state name>\t<BRANCH>\t<SHA7>\t<INCLUDES>\t<TIER>
----------------------------------------------------
```

**Append via wrapper (REQUIRED).** Never `>>` directly to `~/.zuvo/runs.log` — the wrapper is the gate that verifies a retro entry exists for this run. Order: retro bash executed → wrapper invoked → completion claimed.

```bash
printf '%b\n' "$RUN_LINE" | ~/.zuvo/append-runlog
```


Expected stdout: `OK: appended to runs.log (retro verified for <skill> on <project>)`. If exit 2 with `RETRO_REQUIRED` — go execute the retro bash from `retrospective.md` first; never bypass with `ZUVO_SKIP_RETRO_GATE=1`. After the wrapper succeeds, print a `Logs:` evidence line (`tail -1 ~/.zuvo/retros.log`, `grep -c "^<!-- RETRO -->" ~/.zuvo/retros.md`, `tail -1 ~/.zuvo/runs.log`) before claiming completion. **The `Logs:` line must show THIS run's retro** (this run's SHA7 and today's date in the `tail -1` row, the friction fields just given): a row written by another executor or an earlier run proves nothing, and a run that printed someone else's retro as its own had never written one. Parallel runs share the file, so when the last row is another run's, print THIS run's own row instead (`tail -50 ~/.zuvo/retros.log`, the row with this run's SHA7); only when no such row exists write the retro (it appends) and print the line again. `append-retro` is idempotent for an identical row, so repeating the write cannot fix a `tail -1` that shows someone else. Printing the markdown retro section without executing the bash leaves all three log files empty.

VERDICT: PASS / WARN / FAIL / BLOCKED / ABORTED only.
CQ: from Phase 4.6 CQ self-eval on production fix (`N/<applicable>`, 40-gate set).
Q: from Phase 4.5 Q self-eval on regression test (`N/<applicable>`, 25-gate set).
TASKS: `-` (debug does not track task count).
DURATION: mode label (e.g., `standard`, `regression-bisect`).
NOTES: 1-line root cause summary (max 80 chars).


---

## Tips for Better Input

- **Share the full stack trace**, not just the last line. The root error is usually deeper in the chain.
- **"This used to work"** -- use `zuvo:debug --regression` for automated git bisect.
- **"Only in prod"** -- likely a missing env variable, production data edge case, or timezone issue.
- **"Random / flaky"** -- likely a race condition, shared mutable state, or test-order dependency.
