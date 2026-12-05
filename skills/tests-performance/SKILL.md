---
name: tests-performance
description: >
  Test suite performance audit and optimization. Measures baseline timing,
  audits runner configuration against TP1-TP17 checklist, identifies the
  slowest tests, and produces an impact-ranked action plan. Modes: full
  audit (default), baseline (measure only), verify (compare to saved
  baseline), --no-run (config audit only), --path <dir> (monorepo scope).
  Runners: Vitest, Jest, pytest, PHPUnit, Pest, Codeception.
category: Testing
codesift_tools:
  always:
    - analyze_project
    - index_status
    - index_folder
    - index_file
    - plan_turn
    - get_file_tree            # find test runner config (vitest/jest/pytest)
    - get_file_outline
    - search_text              # config patterns
    - search_patterns          # TP-checklist anti-patterns
    - analyze_complexity       # slow test correlation
  by_stack: {}                 # test perf is runner-config-focused, not framework-specific
---

# zuvo:tests-performance — Test Suite Performance Audit

Measurement-driven optimization of the test suite. Establishes a baseline, audits the runner configuration, identifies slow tests, and ranks fixes by expected impact.

**Scope:** Test suite speed and runner configuration. Reducing wall-clock time of the test suite.
**Out of scope:** Test quality (use `zuvo:test-audit`), flaky/intermittent test investigation (use `zuvo:debug` — it
owns reproduction and bisect; `zuvo:fix-tests` repairs known anti-patterns, it does not diagnose nondeterminism), CI
pipeline optimization (use `zuvo:ci-audit`), systematic test anti-patterns (use `zuvo:fix-tests`).

**This skill does not write.** It measures, scores and proposes exact config diffs; applying them is the user's call.
Phase 5 re-measures after *they* have been applied.

## Core Principles

1. **Measure before and after.** No measurement means no improvement claim.
2. **Config changes before code changes.** A 5-minute config fix often outperforms a 2-hour test rewrite.
3. **Rank by impact, not effort.** Present changes in expected-speedup order.
4. **Runner-specific, not generic.** Jest advice for Vitest projects causes harm.
5. **Recommended values are hypotheses.** Impact ranges are starting points -- always verify with before/after measurement.

---

## Argument Parsing

| Argument | Behavior |
|----------|----------|
| _(empty)_ | Full audit: baseline + config audit + slow scan + action plan |
| `baseline` | Phase 1 only: measure and save baseline |
| `verify` | Phase 5 only: re-measure and compare to saved baseline |
| `--no-run` | Skip test execution: Phase 2 (config audit), Phase 3.2 (pattern scan) and Phase 4, with **no Phase 3.1** — per-file slow-test ranking reads the baseline JSON that only Phase 1 produces. Report the action plan without measured impact, and print `TP Score` with `baseline: none (--no-run)` |
| `--path <dir>` | Scope runner detection and test execution to a specific directory |

---

## Mandatory File Loading

### PHASE 0 — Bootstrap (before measuring anything)

```
  1. ../../shared/includes/codesift-setup.md      -- [READ | MISSING -> WARN]
  2. ../../shared/includes/env-compat.md          -- [READ | MISSING -> WARN]
  3. ../../shared/includes/php-stack.md           -- [READ when the project is PHP (`composer.json`, or `*.php` outside `vendor/`) | SKIP] (§11 tests, §12 tooling)
```

`retrospective.md` and `run-logger.md` are END-of-run includes — they are loaded at completion, not here.

## Environment Compatibility

Read `../../shared/includes/env-compat.md` for progress tracking and user interaction patterns.

## Run Logging

Read `../../shared/includes/run-logger.md` for log format and file path resolution.
Read `../../shared/includes/retrospective.md` for log format and file path resolution.

## CodeSift Integration

Read `../../shared/includes/codesift-setup.md` for initialization.

**Key tools for this skill:**

| Phase | Task | CodeSift tool | Fallback |
|-------|------|--------------|----------|
| 3 | Test file inventory | `get_file_tree(repo, name_pattern="*.test.*")`; PHP: `"*Test.php"`, `"*Cest.php"` | `find` + `wc -l` |
| 3 | Test structure per file | `get_file_outline(repo, file_path)` | Read the file |
| 3 | Batch-read setup blocks | `get_symbols(repo, symbol_ids=[...])` | Multiple Read calls |
| 3 | Detect slow patterns | `search_text(repo, query="setTimeout|sleep|waitFor", regex=true, file_pattern="*.test.*")` | Grep |
| 3 | Heavy setup detection | `search_text(repo, query="beforeEach.*prisma|beforeAll.*seed", regex=true, file_pattern="*.test.*")` | Grep |
| 3 | Trace expensive setup calls | `trace_call_chain(repo, symbol_name=<setup_fn>, direction="callees", depth=2)` | Skip |

---

## Phase 0: Detect Runner

One runner per audit. If the project uses multiple runners, run this skill once per runner.

### Detection Priority

1. If `--path <dir>` provided, scope detection to that directory only
2. Check the directory containing the nearest `package.json` or `composer.json` to cwd
3. Fall back to nearest config file to the search root
4. If multiple runners at the same depth, list them and ask which to audit

### Runner Signals

| Signal | Runner |
|--------|--------|
| `vitest.config.*` or `vitest.workspace.*` | Vitest |
| `jest.config.*` or `jest` key in `package.json` | Jest |
| `pytest.ini`, `setup.cfg`, or `[tool.pytest]` in `pyproject.toml` | pytest |
| `tests/Pest.php` or `pestphp/pest` in `composer.json` `require-dev` | Pest (reads `phpunit.xml(.dist)`) |
| `phpunit.xml`, `phpunit.xml.dist` (and no Pest) | PHPUnit |
| `codeception.yml`, `codeception.dist.yml` | Codeception |

```bash
# Detection script (scope-aware)
SEARCH_ROOT="${path_arg:-.}"
find "$SEARCH_ROOT" -maxdepth 5 -not -path "*/node_modules/*" -not -path "*/.git/*" -not -path "*/vendor/*" \
  \( -name "vitest.config.*" -o -name "jest.config.*" -o -name "pytest.ini" \
     -o -name "phpunit.xml" -o -name "phpunit.xml.dist" -o -name "Pest.php" \
     -o -name "codeception.yml" -o -name "codeception.dist.yml" \) 2>/dev/null
```

Laravel's `php artisan test` wraps PHPUnit/Pest: audit the underlying runner and its `phpunit.xml`.

If multiple configs found, warn: `WARNING: N runner configs found. Use --path <dir> to target a specific package.`

### Read Config File

Read the detected config file fully. Extract current values for all TP items. Record which settings are explicitly set versus defaulted.

---

## Phase 1: Baseline Measurement

**Skip if `--no-run` was specified.**

### Run Suite (3x Normal, 2x for Slow Suites)

Run the full test suite 3 times. The first run warms caches; use the median of all 3.

**Slow suite escape hatch:** If the first run exceeds 60 seconds, run exactly 2 total (1 warmup + 1 measured). Mark baseline as `runs: 2`. Never accept a single run.

| Runner | Command | Per-file timing |
|--------|---------|----------------|
| Vitest | `rt --light npx vitest run --reporter=json` | JSON includes per-file duration |
| Jest | `rt --light npx jest --json` | JSON includes testResults[].perfStats |
| pytest | `python -m pytest --durations=0 -q` | --durations=0 lists all test times |
| PHPUnit | `rt --light env XDEBUG_MODE=off vendor/bin/phpunit --no-coverage --log-junit "memory/tests-performance.run$N.junit.xml"` | JUnit XML: `<testsuite file=… time=…>` per class/file, `<testcase time=…>` per test |
| Pest | `rt --light env XDEBUG_MODE=off vendor/bin/pest --no-coverage --log-junit "memory/tests-performance.run$N.junit.xml"` | same JUnit XML |
| Codeception | `rt --light env XDEBUG_MODE=off vendor/bin/codecept run --xml` | JUnit XML in `tests/_output/report.xml` (or the configured `output` dir): copy it to `memory/tests-performance.run$N.junit.xml` after each run (check its mtime is newer than the run's start), since the next run overwrites it |

**PHP database guard (before the first run).** A Laravel suite with `RefreshDatabase` /
`DatabaseMigrations` runs `migrate:fresh` against whatever `phpunit.xml` `<php><env>` and `.env.testing`
/ `.env` point at; Symfony/Yii2 fixtures purge tables the same way. Resolve the
`DB_CONNECTION` / `DB_DATABASE` / `DATABASE_URL` the test process will actually open: `phpunit.xml`
`<env … force="true">` wins, then variables already set in the shell, then plain `<env>` / `<server>`
entries, then the framework's env files (Laravel `.env.testing` when `APP_ENV=testing`, else `.env`;
Symfony `.env.test.local`, `.env.test`, `.env`); Laravel's cached `bootstrap/cache/config.php` overrides all of them, so if it exists treat
the value as unresolved. Run the suite only when it is sqlite `:memory:`, a sqlite file that only
the test config names (never the `.env` database, e.g. `database/database.sqlite`), a database whose
name says test (`*_test`, `testing`) on a local or throwaway server, or a throwaway container.
Anything else — or a value you cannot resolve — STOP and ask; never baseline against a database
that might hold real data.

PHP baseline needs `vendor/`. If it is absent, do not run `composer install` on your own (it runs
plugins and scripts): ask once, or fall back to `--no-run` and say the baseline was not measured.
Measure with coverage off and Xdebug off (`XDEBUG_MODE=off`) unless the project's normal run uses them —
record which, since Xdebug alone can double the time.

`$N` is the run number (1-3). Run the command as `for N in 1 2 3; do …; done`. Before run 1, create `memory/` and delete old
`memory/tests-performance.run*.junit.xml`, so a stale file is never read as this run's result.
Redirect stderr to `memory/tests-performance.stderr.log` for diagnostic review.

### Baseline Summary

```
BASELINE
-----
  Median total time: X.Xs (min: X.Xs, max: X.Xs, stddev: X.Xs)
  Stability: STABLE | UNSTABLE (stddev > 15% of median)
  Test count: N
  Per-test avg: X.Xms
  Top 5 slowest files:
    1. path/to/slow.test.ts -- X.Xs (N tests)
    2. ...
-----
```

If stddev exceeds 15% of median, mark as UNSTABLE with warning.

### Save Baseline

Save to `memory/tests-performance-baseline.<runner>.json` in the project root. If `memory/` does not exist, create it.
PHP runners produce JUnit XML, one file per run (`memory/tests-performance.run<N>.junit.xml`).
Convert them into the same baseline JSON: total time per run from the outermost element that
carries `time` (`<testsuites>` or the root `<testsuite>`), the median across runs, and per-file
durations from each `<testsuite file=… time=…>` — or, when no suite has `file`, the sum of
`<testcase time>` grouped by the testcase's `file` (median per file). Phase 3.1 and Phase 5 read that JSON, never the XML.

**If argument is `baseline`: stop here. Print baseline summary and exit.**

---

## Phase 2: Config Audit (TP1-TP17)

Read the runner config file. Score each TP item as 1 (optimal), 0 (suboptimal), or N/A.

### TP Checklist

| TP | Item | What optimal looks like |
|----|------|------------------------|
| TP1 | Transform efficiency | Jest: @swc/jest or esbuild-jest. Vitest: native (always 1). pytest: N/A. |
| TP2 | Default environment | `node` globally, `jsdom` only per-file where needed |
| TP3 | DOM engine (Vitest only) | happy-dom instead of jsdom for DOM tests |
| TP4 | Worker/concurrency strategy | Jest: maxWorkers 50%. Vitest: pool threads + maxConcurrency 20. pytest: xdist + -n auto. |
| TP5 | Test isolation (Vitest only) | isolate: false if tests are side-effect-free |
| TP6 | Test timeout | Effective timeout at or below 10 seconds |
| TP7 | Suite split | Separate configs or markers for unit/integration/e2e |
| TP8 | Coverage thresholds [GOV] | Thresholds set (governance, not speed) |
| TP9 | Cache enabled | Cache enabled and persisted across runs |
| TP10 | Fail-fast [CI] | bail: 1 in CI only (economics, not speed) |
| TP11 | Collection scope | testMatch or testpaths restricted to source directories |
| TP12 | Dependency pre-bundling | Vitest: deps.optimizer enabled. Jest: transformIgnorePatterns tuned. |
| TP13 | Module path aliases | Path aliases consistent between app and test configs |
| TP14 | Coverage tool | v8 (fast) over istanbul (accurate but slower) |
| TP15 | Console noise | No uncontrolled console.log in tests (spy + suppress) |
| TP16 | Memory degradation | No memory leaks across runs (stable heap after 3 runs) |
| TP17 | Type-check separation | Type checking runs separately from test execution |

### PHP forms (PHPUnit / Pest / Codeception)

Read `phpunit.xml(.dist)` (attributes on `<phpunit>`, `<php><env/ini/></php>`, `<testsuites>`,
`<source>`/`<coverage>`), `tests/Pest.php`, `codeception.yml` + suite `*.suite.yml`. Score each TP by
its PHP form; never mark one N/A only because the Jest/Vitest key is absent.

| TP | PHP optimal |
|----|-------------|
| TP1 | Xdebug not active for plain runs (`XDEBUG_MODE=off`, or the extension not loaded in CI); a loaded Xdebug in `develop`/`debug` mode is 0 |
| TP2 | Test env in `<php><env>`: Laravel `DB_CONNECTION=sqlite` + `DB_DATABASE=:memory:` for suites that allow it, `CACHE_STORE=array` (`CACHE_DRIVER=array` before Laravel 11; accept either), `SESSION_DRIVER=array`, `QUEUE_CONNECTION=sync`, `MAIL_MAILER=array`, **`BCRYPT_ROUNDS=4`** (default 12 makes every hashed-password factory slow) |
| TP3 | N/A |
| TP4 | Parallel: `brianium/paratest` / `php artisan test --parallel` / `pest --parallel`; Codeception has no built-in parallel — split by `--group`/shards in CI |
| TP5 | `processIsolation="false"` (default); `processIsolation="true"` or `@runInSeparateProcess`/`#[RunInSeparateProcess]` on many tests = 0 (each forks a PHP process) |
| TP6 | `enforceTimeLimit="true"` + `defaultTimeLimit` with `phpunit/php-invoker` installed; without php-invoker PHPUnit cannot time out a test: score 0 only if the suite has hung in CI, else N/A |
| TP7 | `<testsuites>` split (Unit / Feature / Integration), or Codeception suites (`unit`, `functional`, `acceptance`) run separately |
| TP8 | Pest `--min=`, a coverage gate in CI, or Infection `minMsi` |
| TP9 | `cacheDirectory=".phpunit.cache"` (PHPUnit 10+; `cacheResult` before) persisted in CI, `executionOrder="defects"` for reruns |
| TP10 | `stopOnFailure="true"` / `--stop-on-failure` in CI only |
| TP11 | `<testsuite><directory>` limited to `tests/…`; `vendor/` never collected |
| TP12 | N/A (or `opcache.enable_cli=1` in the test `<ini>`: marginal) |
| TP13 | N/A — PSR-4 `autoload-dev` is the only path mapping |
| TP14 | PCOV for coverage runs; Xdebug coverage is several times slower |
| TP15 | `beStrictAboutOutputDuringTests="true"`; no `dump()`/`var_dump()`/`echo` left in tests |
| TP16 | `memory_limit` not raised to hide growth; no static caches/singletons accumulating across tests |
| TP17 | PHPStan/Psalm run as their own step, not inside the test bootstrap |

### Scoring Rules

- TP8 [GOV] and TP10 [CI] are governance/economics items, NOT performance items. Score them in the report but exclude from the weighted performance score and action plan impact estimates.
- TP5 (isolate: false) has HIGH risk. Score as N/A if uncertain about side effects. Never recommend without a guard-rail protocol.
- For each scored item, record: current value, optimal value, expected impact range, and required change.

---

## Phase 3: Slow Test Scan

Identify the slowest tests and classify why they are slow.

### 3.1 Per-File Analysis

From baseline JSON data, extract the top 10 slowest files. For each:

1. Read the test file
2. Count tests and compute per-test average
3. Classify the slow cause:

| Classification | Signal | Typical fix |
|---------------|--------|-------------|
| SETUP_HEAVY | beforeEach with DB seed, API calls, heavy object construction | Shared fixtures, lighter setup |
| REAL_TIMERS | setTimeout, setInterval, Date.now without fakes | vi.useFakeTimers() or jest.useFakeTimers() |
| DOM_HEAVY | Multiple render() calls per describe block | Single render with targeted assertions |
| LARGE_FIXTURES | Inline fixture objects exceeding 50 lines | Extract to factory function |
| SEQUENTIAL_ASYNC | Multiple sequential await calls that could parallelize | Promise.all where safe |
| RECOMPUTATION | Same expensive computation repeated across tests | beforeAll with cached result |

PHP signals for the same classes:
- SETUP_HEAVY: `RefreshDatabase` running every migration per process (→ `php artisan schema:dump`,
  `LazilyRefreshDatabase`, `DatabaseTransactions`); `Artisan::call('migrate:fresh')`/`db:seed` in
  `setUp()`; factories building whole graphs (`->has()->has()`) for a test that needs one row;
  Codeception `cleanup: false` with a full dump reload (`populate: true`, `cleanup: true` per test).
- REAL_TIMERS: `sleep()`/`usleep()`, real HTTP calls without `Http::fake()`/a mock client, queues not
  `sync`/`Queue::fake()`, time without `Carbon::setTestNow()`/`$this->travel()`.
- RECOMPUTATION: expensive fixtures rebuilt in `setUp()` where `setUpBeforeClass()` would hold them;
  `Hash::make()` with production bcrypt rounds.
- process forks: `#[RunInSeparateProcess]` / `@runInSeparateProcess` (also a TP5 finding).

### 3.2 Pattern Scan

Scan all test files for slow patterns:

Always pass an explicit search root and exclude dependency/build trees — a bare `grep -r … --include="*.test.*"`
walks `node_modules`, whose vendored specs outnumber the project's own and turn every count into noise.

```bash
SCAN_ROOT="${path_arg:-.}"
EXCL=(--exclude-dir=node_modules --exclude-dir=.git --exclude-dir=dist --exclude-dir=build
      --exclude-dir=coverage --exclude-dir=.next --exclude-dir=vendor --exclude-dir=.venv)

# Real timers in test files
grep -rn "${EXCL[@]}" --include="*.test.*" "setTimeout\|sleep\|waitFor" "$SCAN_ROOT" | wc -l

# Heavy setup
grep -rn "${EXCL[@]}" --include="*.test.*" "beforeEach.*prisma\|beforeAll.*seed\|beforeEach.*render" "$SCAN_ROOT" | wc -l

# Explicit waits
grep -rn "${EXCL[@]}" --include="*.test.*" "waitForTimeout\|sleep(" "$SCAN_ROOT" | wc -l

# PHP (composer.json present)
PHP_INC=(--include="*Test.php" --include="*Cest.php")
grep -rn "${EXCL[@]}" "${PHP_INC[@]}" "sleep(\|usleep(" "$SCAN_ROOT" | wc -l
grep -rn "${EXCL[@]}" "${PHP_INC[@]}" "RefreshDatabase\|migrate:fresh\|db:seed" "$SCAN_ROOT" | wc -l
grep -rn "${EXCL[@]}" "${PHP_INC[@]}" "RunInSeparateProcess\|runInSeparateProcess" "$SCAN_ROOT" | wc -l
grep -n "processIsolation=\"true\"\|BCRYPT_ROUNDS" "$SCAN_ROOT"/phpunit.xml* 2>/dev/null
```

---

## Phase 4: Action Plan

Rank all findings by expected impact. Separate config changes from code changes.

### Impact Ranking

```
ACTION PLAN (ranked by expected impact)
-----
  #  Type    TP   Change                          Impact
  1  config  TP1  Switch to @swc/jest              40-70% faster transforms
  2  config  TP4  Set pool: 'threads'              10-30% total suite
  3  config  TP12 Enable deps.optimizer            30-50% collection phase
  4  config  TP2  Set env: 'node' globally         20-40% on non-DOM files
  5  code    --   Extract shared setup in auth/    ~3s saved (top-5 slow file)
  ...

  Excluded from ranking (governance/economics):
    TP8  Coverage thresholds: not set (no speed impact)
    TP10 Fail-fast: not set (only helps on red suites)
-----
```

### Rollout Sequence

For config changes, propose a safe rollout order:

1. Changes with zero risk of breaking tests (TP1, TP9, TP11, TP12)
2. Changes that need verification (TP2, TP4, TP7)
3. Changes with side-effect risk (TP5 -- requires isolation audit first)

For each change, provide the exact config diff:

```
TP4 (worker strategy):
  Current:  pool: 'forks' (default)
  Proposed: pool: 'threads', poolOptions: { threads: { maxThreads: 8 } }
  File:     vitest.config.ts
  Risk:     Low (threads is default in Vitest 2.x+)
```

---

## Phase 5: Verify

**Only runs when argument is `verify` or after applying changes from Phase 4.**

Re-run the test suite with the same protocol as Phase 1 (3 runs, median). Load the saved baseline from `memory/tests-performance-baseline.<runner>.json`.

Compare:

```
VERIFICATION
-----
  Baseline:  X.Xs (N tests)
  Current:   Y.Ys (N tests)
  Delta:     -Z.Zs (P% faster)
  Stability: [STABLE | UNSTABLE]

  Per-change impact (if individual changes were applied):
    TP1 (@swc/jest):     X.Xs -> Y.Ys (-Z%)
    TP4 (threads):       X.Xs -> Y.Ys (-Z%)
-----
```

If the current time is slower than baseline, warn: `REGRESSION: Suite is X% slower than baseline. Revert recent changes and investigate.`

---

## Completion Report

```
TESTS-PERFORMANCE COMPLETE
-----
  Runner:      [runner] ([config path])
  Baseline:    X.Xs (N tests)
  TP Score:    [N]/15 performance items optimal ([M] suboptimal, [K] N/A) | governance: TP8 [set|not set], TP10 [set|not set]
  Slow tests:  [N] files classified
  Action plan: [N] items ([M] config, [K] code)
  Top impact:  [description of #1 change] -> expected [P]% improvement
  Run: <ISO-8601-Z>	tests-performance	<project>	-	<Q>	<VERDICT>	<TASKS>	<DURATION>	<NOTES>	<BRANCH>	<SHA7>	<INCLUDES>	<TIER>
-----
```


### Retrospective (REQUIRED)

Follow the retrospective protocol from `retrospective.md`.
Gate check → structured questions → TSV emit → markdown append.
If gate check skips: print "RETRO: skipped (trivial session)" and proceed.

**Append via wrapper (REQUIRED).** Never `>>` directly to `~/.zuvo/runs.log` — the wrapper is the gate that verifies a retro entry exists for this run. Order: retro bash executed → wrapper invoked → completion claimed.

```bash
printf '%b\n' "$RUN_LINE" | ~/.zuvo/append-runlog
```

Expected stdout: `OK: appended to runs.log (retro verified for <skill> on <project>)`. If exit 2 with `RETRO_REQUIRED` — go execute the retro bash from `retrospective.md` first; never bypass with `ZUVO_SKIP_RETRO_GATE=1`. After the wrapper succeeds, print a `Logs:` evidence line (`tail -1 ~/.zuvo/retros.log`, `grep -c "^<!-- RETRO -->" ~/.zuvo/retros.md`, `tail -1 ~/.zuvo/runs.log`) before claiming completion. Printing the markdown retro section without executing the bash leaves all three log files empty.

`<DURATION>`: use `full` (full audit) or `baseline` (baseline-only run).
`<Q>`: performance TP score as `N/15` (TP8 and TP10 are excluded — see Scoring Rules), or `-` for baseline-only.
`<TASKS>`: number of action plan items.
`<INCLUDES>`: the include list per `run-logger.md` field 12, or `-`.
`<TIER>`: `-` — this skill does not tier.

All 13 fields are mandatory (`run-logger.md`: "tab count must be exactly 12"); write `-` for anything with no value
rather than dropping the field.
