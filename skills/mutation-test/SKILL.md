---
name: mutation-test
description: >
  Mutation testing with two engines. Uses the project's NATIVE mutation runner
  (StrykerJS / Infection / mutmut / PIT / cargo-mutants) when one is configured —
  installing it on explicit consent when it is not — for a reproducible, comparable
  score; and an LLM-guided engine for the mutation classes native mutators cannot
  express: error-path removal, state mutation, async hazards, and security guard
  removal. Generates mutations, executes them against the relevant tests, and FIXES
  the tests whose gaps let a mutation survive — surviving mutants are closed in-run,
  not handed to another skill. Emits the cross-tool
  stryker-mutator.io/report.schema.json report alongside its own artifact.
  Default scope is the CHANGED LINES of the branch, never unchanged files.
  Flags: [path] (scope), full, --whole-files, --max N, --category,
  --runner auto|native|llm|hybrid, --break N, --no-install, --dry-run, --quick, --report-only.
category: Testing
codesift_tools:
  always:
    - analyze_project
    - index_status
    - index_folder
    - index_file
    - plan_turn
    - search_symbols           # find functions to mutate
    - get_symbol
    - get_symbols
    - get_file_outline
    - find_references          # which tests cover this fn
    - search_patterns          # mutation candidates (boundary, null returns, async)
    - search_text
    - audit_scan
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

# zuvo:mutation-test -- LLM-Guided Mutation Testing

Intelligent mutation testing that targets meaningful behavioral gaps rather than random code changes. For each production file, the LLM generates mutations in 7 categories (boundary, logic, null, error, state, async, security), runs only the tests that cover that file, and closes the gaps it finds: every survivor is triaged
as a real gap or an equivalent mutant, and each real gap gets the missing assertion added and
re-probed in the same run.

**Scope:** Production files that have associated test files. Measures how well existing tests detect real behavioral changes.
**When to use:** After writing tests, before releases, when mutation score is unknown, when test suite feels shallow despite high line coverage.
**Out of scope:** Writing a test suite from scratch (use `zuvo:write-tests`), fixing systematic test
anti-patterns across many files (use `zuvo:fix-tests`), auditing test quality without execution (use
`zuvo:test-audit`), code quality review (use `zuvo:review`). Adding the single missing assertion that
a surviving mutant exposes is IN scope — that is the point of finding it.

## Argument Parsing

Parse `$ARGUMENTS` as: `[path | full | continue] [--whole-files] [--max N] [--category CATEGORY] [--runner MODE] [--break N] [--no-install] [--dry-run] [--quick] [--report-only]`

| Flag | Env equivalent | Effect |
|------|----------------|--------|
| `[path]` | — | Scope to a specific directory or file — still narrowed to its CHANGED lines |
| `--whole-files` | — | Mutate the scoped files whole, changed lines or not. **Only when the user typed the literal flag.** Prose ("whole src/", "all of x.ts") does not count; never set by the agent or by a calling skill to "add context" or "include dependencies" |
| `continue` | — | Resume an interrupted run from its checkpoint (Phase 3.0). Re-runs nothing already resolved. |
| `full` | — | Select all production files that have test coverage; lines are still the changed lines unless `--whole-files` |
| `--max N` | — | Max total LLM mutations to execute (default: 50). Does not bound the native runner, which mutates exhaustively by design. |
| `--category CATEGORY` | — | Only generate LLM mutations of this category: `BOUNDARY`, `LOGIC`, `NULL`, `ERROR`, `STATE`, `ASYNC`, `SECURITY` |
| `--runner MODE` | `ZUVO_MUTATION_RUNNER` | `auto` (default) / `native` / `llm` / `hybrid` — see 0.1d |
| `--break N` | `ZUVO_MUTATION_BREAK` | Fail the run when the final `score_triaged` is below N% (4.2c — evaluated after the 4.2b fix loop, not at 4.1). The flag overrides the env value; both are recorded with their source. |
| `--no-install` | `ZUVO_MUTATION_NO_INSTALL=1` or `ZUVO_NO_INSTALL=1` | Never offer to install a mutation runner (disables the 0.1c consent gate). Detection still runs. |
| `--dry-run` | — | Print the plan and **write NOTHING**: no `zuvo/` file (no `execution_policy.json`, state, report), no retro, no run-log line. Suppresses 0.1c. Native engine: the scope only (4.4), never an LLM plan. LLM engine: the 2.3 plan. |
| `--quick` | — | Max 3 LLM mutations per file, max 20 total |
| `--report-only` | — | Report the score; do NOT fix surviving gaps (skips 4.2b) and do not commit. The only way to skip the fix loop. |

Flags can be combined: `zuvo:mutation-test src/services/ --max 30 --category SECURITY`

Default (no arguments): **the CHANGED LINES of the CHANGED production files** — not the whole
project, and not whole files. Scope = the hunks of `git diff -U0 $(git merge-base HEAD
<default-branch>)` against the working tree (committed + uncommitted) **plus** untracked files
(`git ls-files --others --exclude-standard`); an added or untracked file is all new, so it is taken
whole. Restricted to production files that have tests. Then
`--max 50 --runner auto`. If that set is empty, say so and stop; do NOT silently widen to everything.

**Unchanged files are never mutated by default** — not as an "unchanged dependency used by the
regression", not as context for a changed file. A `[path]` or a caller's file list is intersected
with the changed lines too; mutating unchanged code takes the literal `--whole-files`
from the USER (`full` widens the file list, not the lines). Static mutants are ignored (`ignoreStatic: true`, see 3.2b; the LLM engine follows it, 2.2).

**A prose request for whole files runs the default scope — and says so, without asking.** "Whole
src/", "all of pricing.ts" is not the flag. Run changed-lines and print, before executing:
`scope: changed-lines <M> lines in <F> files — whole-files would be <N> lines in <G> files; rerun with --whole-files`.
(`<N>`, `<G>`: one read-only `stryker-scoped-config.sh --whole-files --no-write`; counting is not mutating.)

**Confirm before a long run.** A run whose estimate (1.3b `BUDGET`, or 3.2b's native estimate)
exceeds **~30 minutes** is not started without the user's go-ahead: print the scope (files, line
ranges, mutated vs changed lines) and the estimate, and ask. With no one to ask, shrink the scope
or stop with the estimate — never start it unattended.

**Why changed LINES, not changed files.** 2026-10-02: a whole-file `--files-from` campaign mutated
**33,367 lines** (204 files, 97 of them untouched by the branch) for a branch that changed **2,880**,
and ran 15+ hours; static mutants were 71–83% of it. 2026-08-28: unscoped runs reached 258 minutes to
answer a question about one module. A default that costs hours when the user meant "check what I just
changed" is a defect in the default.

**Callers must pass a scope.** `zuvo:write-tests` probes mutation per file (`--mutate <file>`,
via `shared/includes/test-mutation-probes.md`) and is unaffected. `zuvo:refactor` does BOTH: the
same per-file probe in Phase 2.5 against the pre-refactor lock, and — since contract v7 — a real
dispatch of this skill in Phase 3.6 Step 2, scoped to the tests it created or touched. `zuvo:review`
dispatches it in its FIX mode (Phase 4 step 4). Any skill invoking this one must name its file set;
an unscoped invocation from another skill is a bug in that skill.

## Mandatory File Loading

First resolve `../../shared/includes/execution-policy.md` and
`../../shared/includes/evidence-reuse.md`. Reuse the parent policy and verified evidence for
a nested stage. Load only the rules needed now, with the read-once receipt protocol.

Load the applicable definitions using the read-once protocol. Defer logging/retro includes until completion.

```
CORE FILES LOADED:
  1. ../../rules/testing.md                -- READ/MISSING
  2. ../../rules/testing.md (M1-M5 + Assertion Strength + Self-Eval Evidence) -- READ/MISSING
  3. ../../shared/includes/env-compat.md   -- READ/MISSING
  4. ../../shared/includes/run-logger.md   -- READ/MISSING
  5. ../../shared/includes/retrospective.md   -- READ/MISSING
  6. ../../shared/includes/report-output-location.md -- READ/MISSING (canonical $ZUVO_DIR for 4.3b)
  7. ../../shared/includes/terminal-state.md -- READ/MISSING (HARD: no completion over a live runner)
```

**If any file is missing:** Proceed in degraded mode. Note "DEGRADED -- [file] unavailable" in the final report.

## Environment Compatibility

Dispatch follows the resolved execution policy. Record actual independence and any unavailable gate; session restrictions take precedence.

Read `../../shared/includes/env-compat.md` for agent dispatch patterns, path resolution, and progress tracking across all supported platforms.

## CodeSift Integration

Read `../../shared/includes/codesift-setup.md` for the full initialization sequence.

**Key tools for this skill:**

| Phase | Task | CodeSift tool | Fallback |
|-------|------|--------------|----------|
| 0 | Find production files | `get_file_tree(repo, file_pattern=<detected_ext>)` | `Glob` with detected extension |
| 0 | Find test files | `get_file_tree(repo, name_pattern=<detected_test_pattern>)` | `Glob` with detected test pattern |
| 0 | Understand file structure | `get_file_outline(repo, file_path)` | `Read` the file |
| 0 | Detect complexity hotspots | `analyze_complexity(repo, top_n=20)` | Line count heuristic |
| 2 | Read production code for mutation targeting | `get_symbol(repo, symbol_id)` | `Read` the file |
| 2 | Batch-read multiple functions | `get_symbols(repo, symbol_ids=[...])` | Multiple `Read` calls |
| 2 | Find references to identify test coverage | `find_references(repo, symbol_name)` | `Grep` for imports |

---

## Phase 0: Discovery

Detect the project's test infrastructure and build the production-to-test file map.

### 0.1 Framework Detection

Detect the test framework and runner from config files:

| Signal | Framework | Runner command |
|--------|-----------|----------------|
| `jest.config.*` or `"jest"` in package.json | Jest | `npx jest` |
| `vitest.config.*` or `"vitest"` in package.json | Vitest | `npx vitest run` |
| `pytest.ini`, `pyproject.toml [tool.pytest]`, `conftest.py` | Pytest | `pytest` |
| `phpunit.xml` / `phpunit.xml.dist`, and no Pest signal (Pest projects ship `phpunit.xml` too: the Pest row wins) | PHPUnit | `vendor/bin/phpunit` |
| `tests/Pest.php` or `pestphp/pest` in composer.json require-dev | Pest | `vendor/bin/pest` (Infection: `--test-framework=pest`) |
| `codeception.yml` | Codeception | `vendor/bin/codecept run` (Infection: `--test-framework=codeception`) |
| `_test.go` files | Go testing | `go test` |
| `*_spec.rb` files | RSpec | `bundle exec rspec` |
| `*.test.rs` or `#[cfg(test)]` | Rust | `cargo test` |

If the framework cannot be detected: ask the user for the test runner command; with no one to ask, stop with `BLOCKED_NO_TEST_RUNNER`.

### 0.1b Native mutation runner — DETECTION (read-only)

Every stack this skill supports has a maintained mutation runner. A project that already
configured one has a reproducible score this skill must READ rather than re-derive; the
LLM engine measuring a repo that ships `stryker.conf.json` with its own hand-rolled
mutants was the gap this step closes.

**Detection touches nothing.** It reads config files and manifests. No install, no write,
no command execution beyond a `--version` probe.

| Stack | Runner | Config signals (any one) | Scoped run | Machine-readable report |
|-------|--------|--------------------------|------------|--------------------------|
| TS / JS | StrykerJS ≥ 10 | `stryker.conf.{json,js,mjs,cjs}`, `stryker` key in `package.json`, `@stryker-mutator/core` in devDependencies | `npx stryker run --incremental --mutate <files>` | `--reporters json` |
| PHP | Infection ≥ 0.35 | `infection.json`, `infection.json5`, `infection.json.dist`, `infection/infection` in `composer.json` require-dev | `vendor/bin/infection --threads=max -- <paths>` (POSITIONAL — `--filter` is deprecated since 0.34) | `logs.json` key in `infection.json` (there is no `--logger-json` CLI flag) |
| Python | mutmut ≥ 3.7 | `[tool.mutmut]` in `pyproject.toml`, `[mutmut]` in `setup.cfg` | `mutmut run` — **whole project only**, see the mutmut note below | `mutmut results` |
| JVM (Java, Kotlin) | PIT ≥ 1.25 | pitest plugin in `pom.xml` / `build.gradle{,.kts}` | `mvn test-compile org.pitest:pitest-maven:mutationCoverage` (the `test-compile` phase is required — a bare goal has no compiled classes to mutate) or `./gradlew pitest` | `outputFormats=XML` |
| Rust | cargo-mutants ≥ 27 | `.cargo/mutants.toml`, or `cargo mutants --version` succeeds | `cargo mutants -f <file>` | `--json` (`mutants.out/`) |
| .NET / Scala | Stryker.NET / Stryker4s | `stryker-config.{json,yaml}` | per tool docs | Stryker JSON |

**mutmut 3.x cannot scope a run from the CLI.** `--paths-to-mutate` was a mutmut 2.x flag and was
REMOVED in 3.x — the error message still suggests it, which is how it survives in documentation
that was never re-tested. In 3.x the mutated paths come only from `[tool.mutmut] paths_to_mutate`
in `pyproject.toml` / `setup.cfg`. Consequences, and they are not cosmetic:

- A scoped native run on Python means **editing the project's mutmut config**, which is a write
  outside test files and therefore belongs to the 0.1c consent gate — not to a per-file loop.
  Until that is wired, treat Python native runs as **whole-project only**: run `mutmut run` as the
  project configures it, and take the score for the whole project rather than claiming a per-file
  number the tool cannot produce.
- `test-mutation-probes.md`'s per-file native path is therefore **unavailable for mutmut**. That
  include says so explicitly; a Python project falls back to the hand-picked probes there.
- **On the farm, Python does not use mutmut at all.** The hand-picked probes (2.3, the
  content-anchored `{file,line,col,length,original,replacement}` plan) go straight to
  `tf-ablate`, which detects pytest (or `--runner pytest`), runs each mutant in its own
  process against only the `test_*.py` files that mention the module, and does a control
  run first — so a per-file number IS available there, and it is a measured one. Repos wired
  this way keep the plan as a tracked file (`tests/mutation/*.json`) and a profile that
  hands it over (`rt --keep-artifacts --env ABLATE_PLAN=… mutation` in Helper, `mutation-py`
  in data-lab; proven 2026-09-08: Helper 3/3 killed in 32 s). mutmut's in-process harness
  is exactly what data-lab's `scripts/run_tests_isolated.py` exists to avoid.
- **PHP on the farm runs Infection on the `php-8.4.23-pcov` runtime** (tgm-collect profile
  `mutation`, `--only-covering-test-cases`, `INFECTION_FILTER` for scope); the static farm PHP
  has no coverage driver, and the profile already selects the right one — do not switch PHP
  binaries by hand. Its `logs.json` comes back through `--keep-artifacts` + `rt --artifacts`.

**Shell-quote every interpolated path.** These run commands are templates with `<file>`
placeholders, and a repository controls its own filenames — a path holding a space, a quote or a
`;` becomes argument injection the moment a template is pasted into a shell. Quote the
substitution (`--mutate '<file>'`) or pass the file list as separate argv entries; never build
the command by string concatenation and hand it to `bash -c`.

Versions are MINIMUMS, not pins — an older configured runner is still used, with its
version recorded. A runner present but BELOW the minimum is used and flagged
`native_runner.state: detected (below-minimum <ver>)`; do not silently upgrade a project's
tooling to satisfy a floor written here.

Record on the run and in the 4.3b artifact:

```
native_runner: { name, version, config_path, state }
state ∈ detected | installed | absent | declined | unsupported_stack | failed
```

### 0.1c Consent-gated install (skipped by `--no-install`, either no-install env var, and `--dry-run`)

> Mirrors the DD-3 consent gate in `skills/infra-audit/SKILL.md` — offer, consent, log with
> the uninstall command, degrade loudly on decline. The wording is deliberately parallel so
> the two can later be extracted into one shared include; they are not shared today, and
> unifying them is a separate change to a separate skill.
>
> `ZUVO_MUTATION_NO_INSTALL=1` is this skill's own switch. `ZUVO_NO_INSTALL=1` is honoured
> as a broader user policy, but **only this skill reads it today** — do not describe it to a
> user as a machine-wide guarantee.

Fires only when ALL hold: no runner detected, the stack HAS one, none of the suppressors above
is set, **and the engine is not `llm`**. `--runner llm` says the run will not touch a native
runner at all — prompting to install one it has already declined to use is a prompt for nothing,
and a consent prompt that appears when it cannot matter is how consent stops being read.
**One prompt per run — never per file.**

This is the only step in this skill that writes outside test files, so it is fenced
harder than anything else here:

1. **Print both commands before asking.** The exact install command AND the exact
   uninstall command, verbatim, so the consent is informed and reversible in one line.
2. **Dev scope only, and use the project's OWN package manager.** Never a runtime dependency,
   never `-g`/global for a project-scoped manager. Detect the manager from its lockfile
   (`pnpm-lock.yaml` → pnpm, `yarn.lock` → yarn, `package-lock.json` → npm) and use the matching
   row — running `npm i` in a pnpm or yarn workspace writes a competing `package-lock.json` and a
   nested `node_modules`, which is a lasting mess left behind by a tool that was only measuring:

   | Manager | Install | Uninstall |
   |---------|---------|-----------|
   | npm | `npm i -D @stryker-mutator/core @stryker-mutator/<jest\|vitest\|mocha>-runner` (pick the plugin matching the framework detected in 0.1) | `npm rm @stryker-mutator/core @stryker-mutator/<…>-runner` |
   | pnpm | `pnpm add -D @stryker-mutator/core @stryker-mutator/<…>-runner` | `pnpm remove @stryker-mutator/core @stryker-mutator/<…>-runner` |
   | yarn | `yarn add --dev @stryker-mutator/core @stryker-mutator/<…>-runner` | `yarn remove @stryker-mutator/core @stryker-mutator/<…>-runner` |
   | composer | `composer require --dev infection/infection` | `composer remove --dev infection/infection` |
   | uv | `uv add --dev mutmut` | `uv remove --dev mutmut` |
   | pip | `pip install mutmut` | `pip uninstall -y mutmut` |
   | cargo | `cargo install cargo-mutants` — **user-global toolchain, NOT the project's `Cargo.toml`.** Say that in the prompt. | `cargo uninstall cargo-mutants` |

3. **JVM is MANUAL and is never installed.** PIT is a build-plugin edit to `pom.xml` /
   `build.gradle.kts` — a change to how the project builds, not a dev dependency. Print
   the exact snippet, do NOT edit the build file, and record
   `state: absent (manual wiring required)`. A skill that edits a build file to measure
   test quality has exceeded its mandate.
4. **Config:** generate a MINIMAL config only when none exists, only for the consented
   tool, and only enough to run — no opinionated thresholds, no ignore-lists.
5. **Everything written is reported.** `installed_this_run[]` in the 4.3b artifact carries
   `{tool, version, command, uninstall, files_touched[]}`, and the completion block prints
   the uninstall line. A manifest or lockfile modified without appearing there is a bug.
6. **Failure and decline are loud, never silent.** Declined → `state: declined`. Install
   command exits non-zero → `state: failed` with its stderr. Both fall back to the LLM
   engine and label the run `native: skipped (<reason>)`. A run that wanted native and got
   LLM must never report as if it had a native score.

**Consent is a human decision and must stay one.** `--no-install` only ever makes a run
*more* conservative, so an agent may set it freely; there is deliberately no flag that
grants consent, because a flag an agent can type is not consent
(`no-agent-typable-bypass`). Non-interactive hosts therefore take the `declined` path.

### 0.1d Engine selection (`--runner`)

| Mode | Behaviour |
|------|-----------|
| `auto` (default) | Native if detected or installed; otherwise LLM. |
| `native` | Native only. Unavailable → **ABORT** with `BLOCKED_NO_NATIVE_RUNNER` naming why. Never silently falls back — that is the whole point of asking for it. |
| `llm` | The LLM engine only. This is the guaranteed floor and is unchanged from previous versions. |
| `hybrid` | Native for the score, PLUS LLM mutations restricted to `ERROR`, `STATE`, `ASYNC`, `SECURITY` — the classes syntactic mutators do not generate. Report both numbers separately; **never average them**, they measure different mutant populations over the same code. |

Two invariants hold in every mode:

- **Phase 4.2b still runs.** A native survivor is triaged and closed in-run exactly like an
  LLM survivor. A native runner's HTML report is a hand-off, and handing off is the drift
  this skill exists to stop.
- **The LLM engine is never removed.** It is the fallback for `absent`, `declined`,
  `failed`, and `unsupported_stack`, and it is the only engine for the four categories
  above.

### 0.2 File Mapping

Build a map of production files to their test files. **Discovery patterns are language-aware** — use the detected framework from 0.1:

| Language | Production ext | Test patterns |
|----------|---------------|---------------|
| TypeScript/JavaScript | `*.ts`, `*.tsx`, `*.js`, `*.jsx` | `*.test.*`, `*.spec.*`, `__tests__/*` |
| Python | `*.py` | `test_*`, `*_test.py`, `tests/` |
| PHP | `*.php` | `*Test.php`, `tests/` |
| Go | `*.go` (non-test) | `*_test.go` |
| Ruby | `*.rb` | `*_spec.rb`, `spec/` |
| Rust | `*.rs` (non-test) | `#[cfg(test)]` blocks, `tests/` |

For each detected language:
1. Scan for all test files using the language-specific patterns
2. For each test file, identify the production file it covers:
   - By import/require statements in the test
   - By naming convention (`foo.ts` -> `foo.test.ts`, `foo.py` -> `test_foo.py`)
   - By directory convention (`src/foo.ts` -> `__tests__/foo.test.ts`)
3. Build the map: `{ production_file: [test_file_1, test_file_2, ...] }`
4. Exclude production files with no test coverage (nothing to validate mutations against)

If no language matches or discovery produces 0 files: ask the user for the file patterns.

### 0.3 Prioritization

Order files for mutation testing by priority:

1. **Critical paths first:** Files matching keywords: `auth`, `login`, `session`, `token`, `payment`, `billing`, `charge`, `transaction`, `password`, `encrypt`, `decrypt`, `sanitize`, `validate`, `permission`, `role`, `access`
2. **High complexity:** Files with the most functions, branches, or cyclomatic complexity
3. **Recent changes:** Files with commits in the last 30 days (active development = higher risk)
4. **Everything else:** Alphabetical

If `--category SECURITY` is set, promote files matching security-related keywords to the top.

Output:
```
DISCOVERY
  Framework: [name] | Runner: [command]
  Native runner: [name vX.Y | none] ([detected <path> | installed | absent | declined | failed | unsupported_stack])
  Engine: [auto->native | auto->llm | native | llm | hybrid]
  Production files with tests: [N]
  Files excluded (no tests): [N]
  Priority order: [top 5 files listed]
  Scope: [changed lines vs <base> | path ∩ changed lines | whole files (--whole-files) | full]
  Lines: [N] files, [N] line ranges, [mutated] mutated / [changed] changed; whole-files would be [N] lines in [N] files
  Max mutations: [N]
```

If `--quick`: reduce max mutations per file to 3, total to 20.

---

## Phase 1: Baseline

Establish that all tests pass before introducing mutations.

### 1.1 Run Full Test Suite

Execute the detected test runner command against the scoped files:

```bash
# Examples:
npx jest --passWithNoTests          # Jest
npx vitest run                      # Vitest
pytest                              # Pytest
go test ./...                       # Go
```

### 1.2 Validate Baseline

- **All tests pass:** Record the total execution time. Proceed to Phase 2.
- **Any test fails:** STOP immediately. Do not proceed with mutation testing.

If tests fail:
```
BASELINE FAILED
  [N] test(s) failing
  Cannot run mutation testing against a failing test suite.
  Suggestion: run zuvo:fix-tests to repair failing tests first.
```

### 1.3 The mutant loop: `tf-ablate` on the farm, `mutation-survivor-reprobe.sh --plan` off it — never hand-rolled

**Do not write the loop. Two executors ship it** — pick by availability (record it in `tier2_runner`),
never a third of your own. **On the farm** `tf-ablate` is on the PATH of every farm job:
it takes the plan from 2.3 (a JSON list of `{file, line, col, length, original, replacement}`
— the content-anchored shape 2.3b already produces — or a Stryker report), builds N sandboxes
(one per farm worker; the working tree is never mutated), applies one mutant per sandbox at a
time, runs ONLY the tests related to the mutated file (`jest --findRelatedTests` /
`vitest related`), restores, and writes a Stryker-vocabulary report with a score:

    rt --light --keep-artifacts tf-ablate <plan.json> --out reports/mutation/tf-ablate-tier1.json   # tier 1
    rt --artifacts <runid1>                       # → tf-artifacts/<runid1>/reports/mutation/tf-ablate-tier1.json
    rt --light --keep-artifacts tf-ablate tf-artifacts/<runid1>/reports/mutation/tf-ablate-tier1.json \
       --only-survived --full --out reports/mutation/tf-ablate-tier2.json                         # tier 2
    rt --artifacts <runid2>
    # monorepo: run from the workspace Stryker ran in — `rt --light --keep-artifacts --cwd apps/x tf-ablate ../../tf-artifacts/...`

Tier 2 is the same tool with `--full`: every tier-1 survivor gets the WHOLE suite, still in
parallel sandboxes under one reservation. Transport is git-shaped in both directions and
this is where runs silently die: the farm mirror is `git ls-files` (tracked + unignored), so
a plan under `zuvo/` never arrives (the client refuses it by name), and a report written on
the farm under the gitignored `reports/mutation/` never comes back on its own — a green run
keeps artifacts only with `--keep-artifacts`, `rt --artifacts <runid>` pulls them into the
unignored `tf-artifacts/`, and the farm rescues them by NAME (`mutation.json`,
`tf-ablate*.json` — any other `--out` is lost). Feed the next tier from `tf-artifacts/`,
never from `reports/mutation/`. Runbook: `~/DEV/i9-farma/docs/mutation-on-the-farm.md`.

**Why this replaced "wrap the loop in `rt --light bash -c`" (2026-09-07).** The wrapped loop
was still `for m in plan: apply; jest --runInBand <full suite>; restore` — one node process,
220 mutants x 150 s = 9 hours, heap dying at 4 GB on module registries while 9 GB of the
job's budget sat unused; seven mutants recorded as errors, and the farm saw a green run
because the loop wrote its verdicts to files. A wrapper around the wrong loop is still the
wrong loop. The old costing paragraph below is kept for the numbers it measured:

**Wrap the LOOP, not each mutant.** The wrapper's cost is a fixed per-invocation charge
(mirror sync + queue), and Tier 1 makes N short invocations — so wrapping each one multiplies
the charge by N, while wrapping the loop pays it once. `tf-ablate` IS that single wrapped loop.

Per-mutant `rt` calls are the wrong lesson, and so is a free-for-all on the workstation
(2026-08-29: 109 local test processes, load 34, laptop suspended). Hence one executor per environment, below.

Measured 2026-08-10 on the same single test file:

| Invocation | Wall clock |
|---|---|
| `npx vitest run <file>` | **1.4 s** (2.2 s cold) |
| `rt npx vitest run <file>` | **103.4 s** |

~50-75x: a 10-mutant plan that takes ~20 s locally cannot finish one mutant through the wrapper.
Wrap the LOOP once instead. Never report a wrapper timeout as a test-quality result.

**Off the farm** (the plugin is used by people without one). The LLM engine may run on this host
when ALL hold: (a) `tf-ablate`/`rt` is unavailable — not on PATH, `rt` exit 21 (off the tailnet),
(b) the execution policy's `local_fallback` permits workstation
test runs — a project or session rule against them wins, then stop and say so; (c) the scope is
the changed lines (a run over ~30 min still needs the user's go-ahead). The loop is one script:

    bash "$ZUVO_BASE/scripts/mutation-survivor-reprobe.sh" --plan <plan.json> --out <results.json> \
      --test-cmd '<mapped tests>' --timeout <3*PER_RUN, min 10>   # --test-cmd wins over any "test_cmd" in the plan

`plan.json` is the 2.3b plan with the replacement text under `mutated` (`{"mutants":[{"id","file","original","mutated"}]}`;
`replacement` is accepted as its alias; a native survivor's `original` is the source text at its Stryker location). One process: it
computes the changed-lines scope itself (`--diff <base>`, `--scope-file`; `--whole-files` only on the
user's flag) and SKIPS a mutant outside it, runs the baseline once per test command, then applies
each mutant, runs the tests, restores and hash-verifies it, and writes verdicts plus the score to
`--out`. Exit 3 = not every mutant got a verdict (ERROR, failed baseline, unrestored file): that is
an incomplete plan (3.3), never a score. A test timeout is ERROR there too: re-run it with a larger `--timeout`. It is Tier 1; Tier 2 is the same call over the survivors
only with `--test-cmd '<full suite>'` and a `--timeout` sized for the suite. Record `tier2_runner` as `local`, and which of (a) held.

**Tier 2 is the opposite case.** A Tier 2 pass is ONE long full-suite run — the shape the `rt`
rule was written for — budgeted separately in 1.3b (`TIER2_RUNS * BASELINE_TIME`). Measured
2026-08-17 on `rs_be`: 4 local passes **1578 s** vs **142–264 s** per pass on the farm.

**Route Tier 2 by `BASELINE_TIME`, measured in 1.2, not by habit:**

- `BASELINE_TIME >= 120s` → run Tier 2 through `rt` (`rt --light` when the suite needs no
  services). The one-time mirror/queue charge is amortised across a run that long, and it
  takes the heaviest load off the workstation that is also running the Tier 1 loop.
- `BASELINE_TIME < 120s` → keep Tier 2 local. Below that the wrapper's fixed cost is a
  large fraction of the run and the farm wins nothing.

Record which side the run took and why: `tier2_runner: "rt (baseline 187s)"` or
`tier2_runner: "local (baseline 41s)"`. A Tier 2 result whose runner is unstated cannot be
compared against the next run's.

**Three rules that do not relax when Tier 2 goes to the farm:**

1. **Restoration stays local and unconditional.** The farm run is read-only with respect to
   the working tree: `rt` ships the tree as it stands (mutation applied) and the verdict comes
   back, but the `cp` restore in 3.2 step 4 and the hash verify in step 5 happen here, on this
   machine, exactly as before. Never let a remote step own the restore.
2. **A wrapper failure is not a mutation result.** `rt` exiting non-zero for a queue timeout,
   an evicted run, or an unreachable host means the mutation was **not measured** — it is
   neither killed nor survived. Follow the execution policy: keep queued work attached on the required runner. A pending run is
   `NOT_EXECUTED`, not a terminal refusal or a result to score around.
3. **`TEST_RAN` discipline applies to the farm too.** A farm run that is evicted or never
   scheduled exits 0 having run nothing, and "0 failures" from a suite that did not execute
   reads as a SURVIVED mutation — the single most expensive misread this skill can make. Require
   a summary line proving the suite executed before recording any Tier 2 verdict.

**Off-tailnet, `rt` refuses with exit 21** rather than running locally. That is a routing
failure, not a test result: take the off-farm path above only when its conditions hold, otherwise
wait/reconnect per `execution-policy.md`. Never infer permission from a timeout.

### 1.3b Calculate Timeouts — budget per-invocation cost, not suite time

**Measure the real per-invocation cost first.** Run the mapped tests for the first
target file ONCE, unmutated, and record wall clock as `PER_RUN`. That number carries
runner startup, transform and setup — which dominate a short targeted run and are
paid again for every mutation. The full-suite baseline time does NOT predict it.

**Sanity-check `PER_RUN` against the runner's own reported time before budgeting anything on
it.** Every runner prints its own duration (`Time: 4.2 s`, `Duration 3.81s`). If your wall
clock is more than ~3x that number, the runner is not slow — it has **finished and is hanging**,
holding an open handle (a timer, a socket, a DB pool, a watcher) that keeps the process alive
after the results are in:

```
PER_RUN wall clock        62s
runner's own "Time:"       4s     → 15x. Not a slow suite. A hanging process.
```

That gap goes straight into the budget and multiplies by `MUTATION_COUNT`: a 4-second suite
budgeted at 62 seconds per mutation turns a 30-mutant plan from 3 minutes into 31, and the plan
then gets cut to fit a budget that was measuring a leak. Re-measure with the runner's force-exit
flag (`jest --forceExit`, `vitest run --no-watch`, `pytest -p no:cacheprovider`) and budget on
THAT number; record both, because the gap is also a real defect in the suite worth reporting:

```
Per-run cost:  4s  (wall 62s before --forceExit — open handles, see note)
```

Do not simply adopt the runner's printed time without the flag: the wall clock is what the loop
actually pays, so the fix is to stop the hang, not to look away from it.

```
PER_RUN        = measured wall clock of one unmutated targeted run
TIER2_RUNS     = expected survivors (unknown up front — budget 30% of MUTATION_COUNT)
BUDGET         = MUTATION_COUNT * PER_RUN * 1.5          # tier 1, +50% slack
               + TIER2_RUNS * BASELINE_TIME * 1.5        # tier 2 full-suite passes
Per-file timeout = max(10s, 3 * PER_RUN)
```

The loop spends `N * (startup + short run)`, not three suite runs, so the budget scales with
the plan size (a flat 60 s floor once dropped 7 of 10 mutants on invocation overhead).

**`BUDGET` over ~30 minutes → ask the user before starting** (see Argument Parsing). Report the
estimate with the scope, not after the run.

**If `BUDGET` looks unreasonable, shrink the PLAN, not the budget** — lower `--max`
or use `--quick`, and say which. Silently truncating a plan produces a mutation score
computed over a sample the report presents as the whole plan.

Output:
```
BASELINE
  Tests: [N] passing | [N] suites
  Baseline time: [N]s        (full suite, once)
  Per-run cost:  [N]s        (one targeted run — what each mutation actually costs)
  Runner time:   [N]s        (the runner's OWN printed duration — if wall >> this, see above)
  Runner:        rt (farm) | local (reprobe --plan)   (the whole loop in ONE invocation — see 1.3)
  Plan:          [N] mutations -> budget [N]s
```

---

## Phase 2: Mutation Generation

For each production file (in priority order from Phase 0), generate intelligent mutations.

### 2.1 Read Production Code

Read the full production file. Identify:
- Functions, methods, and their signatures
- Conditional branches (if/else, switch, ternary)
- Guard clauses and validation
- Error handling (try/catch, throw, reject)
- State mutations and assignments
- Async operations (await, Promise, callback)
- Security-relevant code (auth checks, sanitization, access control)

### 2.2 Generate Mutations

For each file, generate 5-10 mutations across these categories:

| Category | Tag | Mutation type | Example |
|----------|-----|--------------|---------|
| Boundary | `BOUNDARY` | Off-by-one, `<` vs `<=`, `>=` vs `>`, `+1`/`-1` on limits | `i < arr.length` -> `i <= arr.length` |
| Logic | `LOGIC` | `true` -> `false`, `&&` -> `\|\|`, negate condition | `if (isValid)` -> `if (!isValid)` |
| Null/empty | `NULL` | Return `null` instead of value, empty array instead of data | `return users` -> `return []` |
| Error path | `ERROR` | Remove try/catch, swap error types, skip validation | Remove `if (!input) throw` guard |
| State | `STATE` | Remove state update, swap assignment values | `count += 1` -> `count += 0` |
| Async | `ASYNC` | Remove `await`, swap resolve/reject | `await save()` -> `save()` (fire-and-forget) |
| Security | `SECURITY` | Remove auth check, skip validation, remove sanitization | Remove `if (!user.isAdmin) return 403` |

**Mutation quality rules:**
- Each mutation must change observable behavior (not just cosmetic)
- Skip trivial mutations: comments, whitespace, logging-only statements, console.log
- Skip mutations in generated code, type definitions, and pure configuration
- **Skip static mutants** (`ignoreStatic`, as in native): none in code that runs once at import — a
  module-level initialiser (`const X = {…}`, eager top-level assignment, static class field). A
  function body inside it is not static. Killing one takes a test per table entry; a changed
  constant is covered through the behaviour that reads it
- Each mutation targets one specific behavioral change
- Prefer mutations at decision points (branches, guards, returns)
- **Mutate only inside the scope's changed lines** (an added file counts whole). A mutation on an
  unchanged line of a changed file is out of scope unless the user typed `--whole-files`

**If `--category` is set:** Only generate mutations of the specified category.

### 2.3 Mutation Plan

For each mutation, record:
- `MUT-NNN`: Sequential ID
- `file`: Production file path
- `line`: Line number
- `category`: One of BOUNDARY, LOGIC, NULL, ERROR, STATE, ASYNC, SECURITY
- `original`: Original code (1-3 lines)
- `mutated`: Mutated code (1-3 lines)
- `rationale`: Why a test should catch this (1 sentence)
- `test_files`: Which test file(s) to run

Cap at `--max` total mutations (default 50). If more mutations are possible, prioritize by:
1. SECURITY mutations (most important to catch)
2. ERROR mutations (error paths are commonly under-tested)
3. BOUNDARY mutations (off-by-one errors are common and subtle)
4. LOGIC, NULL, STATE, ASYNC (remaining categories)

### 2.3b Anchor every mutation to CONTENT, not to a line number

`line` is a hint that expires. It is recorded before Phase 3 runs, and by the time a mutation is
applied — or re-applied on resume — the file may have moved underneath it: Phase 4.2b writes tests
and can touch production code, a fix commit lands between passes, or a resumed run meets a file
edited since the plan was made. Applying `mutated` at a stale line number does not fail loudly; it
corrupts a DIFFERENT statement and the run then measures a mutation nobody designed.

So each mutation carries an anchor that survives movement:

- `symbol`: the enclosing function/method/class name (from CodeSift `get_file_outline`, or the
  nearest preceding definition line when unavailable).
- `original_norm`: `original` with leading/trailing whitespace stripped per line and internal runs
  of whitespace collapsed to one space. This is what you MATCH on — never the raw text, because
  a formatter run would otherwise invalidate every anchor in the plan.
- `occurrence`: 1-based index of `original_norm` **within `symbol`**, for the case where the same
  statement appears more than once in one function.
- `file_sha`: `git hash-object <file>` at plan time.

**Resolve before applying, every time:**

1. If `git hash-object <file>` still equals `file_sha`, the plan is current — apply at `line`.
2. Otherwise re-locate: find `symbol`, then the `occurrence`-th match of `original_norm` inside it.
   Exactly one match → apply there and record `anchor: relocated(<old-line> → <new-line>)`.
3. Zero matches, or more than one after the occurrence filter → **SKIP this mutation** and record
   `anchor: lost (<reason>)`. A skipped mutation is `not_run`, and per Phase 3.3 a plan that did
   not run in full is not a score — it must be reported as such, never averaged away.

**If `--dry-run` and the engine is `llm`:** print the mutation plan and STOP — no test command runs
(1.2's baseline is skipped: a suite can write caches or coverage), nothing executed,
nothing written (4.4). The native engine never reaches 2.3: its dry run is the scope in 4.4.

---

## Phase 3: Mutation Execution

For each mutation in the plan, apply it, run tests, and record the result.

### 3.0 Checkpoint — write it after EVERY mutation, not at the end

A mutation run is a long loop of expensive, individually-meaningful results, and until now it kept
all of them in context only. Anything that ended the run — an API error, a 137, a timeout, the user
stopping it — threw away every mutation already executed and left the next attempt to redo the lot.
Worse, Phase 3.1 restores the file from a temp copy after each mutation, so a run killed mid-apply
can leave a MUTATED file on disk with nothing on record saying so.

State file: `zuvo/context/mutation-<target-hash>.json` (`<target-hash>` = first 8 of the SHA-1 of
the scope argument, so concurrent runs on different scopes do not collide).

```json
{
  "version": 1,
  "scope": "src/services/",
  "baseline": { "passed": 412, "failed": 0, "sha7": "a1b2c3d" },
  "applied_to": null,
  "report_stem": null,
  "mutations": [
    { "id": "MUT-001", "file": "src/x.ts", "symbol": "calcTax", "line": 88,
      "original_norm": "if (n > 0) {", "occurrence": 1, "file_sha": "e4f5…",
      "status": "killed|survived|fixed|not_run|lost", "anchor": "exact|relocated(88→91)|lost(<reason>)" }
  ]
}
```

**BEFORE anything else — including on a FRESH run — load any existing state file for this scope and
honour its `applied_to`.** Writing a new plan first would overwrite the only record that a previous
run died with a mutation on disk, and that mutated file then stays in the working tree, silently
poisoning every later baseline in a way that looks like a real regression. `continue` is not the
only path into a crashed run; the far more likely one is a user who re-runs the same command.

Write it at three moments, and the middle one is the one that matters:

1. **After the plan is generated** — the full list at `status: not_run`, and `report_stem: null`
   (a fresh plan never inherits a report name; only `continue` reuses one, see 4.3b). Only after
   the recovery above has run and `applied_to` is back to `null`.
2. **`applied_to: "<file>"` BEFORE writing a mutation, back to `null` AFTER restoring it.** This is
   the crash-safety record: a non-null `applied_to` on startup means the previous run died with a
   mutation on disk. Restore that file from its temp copy (or `git checkout` it if the copy is gone
   and the file is tracked and otherwise clean) BEFORE doing anything else, and say so.
3. **After each mutation resolves** — its `status`, immediately, not batched at the end.

**`continue` mode:** load the state file, restore any `applied_to` leftover, then execute only
mutations whose `status` is `not_run`, re-resolving each anchor per 2.3b (the tree has moved since
the plan — that is why you are resuming). Print what you skipped and why:

```
[MUTATION] resumed from checkpoint: 31/50 already resolved (24 killed, 5 survived, 2 fixed)
[MUTATION] restored a mutated file left by the interrupted run: src/x.ts
[MUTATION] 19 remaining
```

If no state file exists for the scope, say so and start fresh — never silently treat `continue` as
a new full run, because the score of a partial resume and the score of a fresh run are different
numbers and only one of them answers the question that was asked.

### 3.1 Safety Protocol

Before starting execution:

1. **Require cleanliness only where it actually matters: the files that will be MUTATED.**
   `git status --porcelain -- <each production file in scope>` must be empty. Those are the only
   files where the post-run hash check cannot tell a leftover mutant from an edit of yours, which
   is the entire hazard this step exists for.
   - Dirty scoped file → `BLOCKED_DIRTY_TREE`, naming it. Do not mutate it.
   - **Uncommitted changes ANYWHERE ELSE are not a blocker.** Record their sha256 with the rest of
     the pre-run snapshot and proceed. Demanding a globally clean tree blocked runs on the
     pipeline's OWN output — the test file `zuvo:write-tests` had just written and
     `memory/coverage.md` — which is a gate firing on the work it was invoked to measure.
   - **Never stop to ask permission to commit.** If this run authored those files, the auto-commit
     policy already covers them; if they are the user's, they are none of this skill's business.
     A question here costs a whole turn and the answer is always the same.
2. **Restoration strategy (temp copy — NOT stash):**
   - For each production file being mutated, copy the original to a temp location: `cp [file] /tmp/zuvo-mutation-[hash]-[filename]`
   - After each mutation: restore from the temp copy: `cp /tmp/zuvo-mutation-[hash]-[filename] [file]`
   - After ALL mutations complete (or on error): verify every original is restored, then delete temp copies
   - **Do NOT use `git stash`** (pop consumes the stash on first iteration)
   - **Do NOT use `git checkout -- [file]`** (destructive to local changes)
3. NEVER commit a mutated file. NEVER leave a mutation in place after execution.
4. **Logs and scratch** (runner output, per-mutant logs, a batch `--out`) go under `$ZUVO_DIR/context/`
   or a temp dir — never the repo root. Delete per-mutant logs once the report is written.

### 3.2 Execution Loop

**This loop is executed by `tf-ablate` on the farm or `reprobe --plan` off it, not by you**
(1.3). Your job is the plan in (2.3 → a JSON list, content-anchored) and reading the reports back:
`verdict` ∈ `KILLED | SURVIVED | TIMEOUT | NO_COVERAGE | ERROR` maps onto the RECORD table
below (`TIMEOUT` counts as killed; `ERROR` is *not measured* — a crash is never a survivor;
tf-ablate's `NO_COVERAGE` means the mapped tests from 0.2 do not import the file — fix the map
and re-run it). The steps are spelled out so the report can be audited. Never reimplement them
as a shell loop of your own: that is the 9-hour, 4-GB-heap failure 1.3 describes.

For each mutation `MUT-NNN`:

```
1. APPLY: Write the mutated code to the production file
2. RUN (two-tier strategy):
   TIER 1 — Run mapped test files first (fast, targeted):
   - Jest: npx jest [test_file_1] [test_file_2] --no-coverage
   - Vitest: npx vitest run [test_file_1] [test_file_2]
   - Pytest: pytest [test_file_1] [test_file_2] -x
   - Go: go test [package] -run [test_pattern]
   
   TIER 2 — If TIER 1 passes (mutation survived), run the FULL test suite:
   - This catches integration tests, black-box tests, and indirect callers
   - If full suite fails -> mutation KILLED (integration test caught it)
   - If full suite passes -> mutation truly SURVIVED

   --quick mode: skip TIER 2 (only mapped tests). Mark survivors as
   "SURVIVED (mapped tests only)" with a warning that score may be optimistic.

3. RECORD result:
   - Test FAILED (tier 1) -> mutation KILLED (good: direct test caught it)
   - Test FAILED (tier 2) -> mutation KILLED-INDIRECT (good: integration test caught it)
   - Test PASSED (both tiers) -> mutation SURVIVED (bad: no test caught it)
   - Test TIMEOUT (>per-file timeout) -> mutation TIMEOUT (counts as killed)
   - Test ERROR (crash/compile error) -> mutation ERROR (not killed, not measured, outside the score)
4. RESTORE: Copy original from temp location back to production file
5. VERIFY: Diff check to confirm restoration is clean
```

**Error recovery:** If restoration fails for any reason:
1. Compare the file's current hash with the original's and the mutant's. Original: nothing to do.
   Our mutant: copy from temp file, `cp /tmp/zuvo-mutation-[hash]-[filename] [file]`. A third value
   is a MISMATCH (below): a concurrent edit is never overwritten.
2. If temp file missing: `git checkout HEAD -- [file]` — the skill's OWN undo of its OWN mutant, so
   no consent is needed; it is valid only for a scoped file, which 3.1.1 required clean at start
   (HEAD is its original). Anything else — another file, or a post-run hash that differs for a
   reason other than our mutant — is a MISMATCH: stop and report, never restore blind (3.2b.4).
3. If both fail, STOP execution and alert the user

**Progress tracking:** After every 10 mutations, print a progress line:
```
PROGRESS: [N]/[total] mutations executed | [killed] killed | [survived] survived
```

### 3.2b Native runner execution (`--runner native` / `hybrid` / `auto` when one is available)

The native runner replaces the 3.2 loop for the mutants it generates; it does not replace
any rule around that loop. Run it scoped to the SAME file set built in 0.2, and inherit
every constraint below without exception:

1. **ON THE FARM, in an isolated checkout — reversed 2026-08-29 by measurement.** This rule
   used to say "local, always", and following it is what produced the incident below. A native
   run is the single heaviest thing this repo starts: one long-lived process re-running the
   suite once per mutant, 730 mutants and ~24 minutes in the case that broke.

   What actually happened when it ran locally: the worktree's `node_modules` was shared with
   another worktree, the other run moved underneath it, and Stryker died ten minutes in on
   vanished dependencies (`mutation-testing-report-schema`, `balanced-match`) — a crash that
   looks like a test failure and is not. At the same moment the laptop carried 109 local test
   processes at 421% CPU and load 34, macOS was putting it to sleep with `Dark Wake Thermal
   Emergency`, and the farm sat idle with ~18 free slots.

   The old justification was 1.3's per-invocation wrapper overhead — real, and it does not
   apply here. 1.3 measures a wrapper charge paid PER SHORT CALL; a native run pays it ONCE
   across twenty-plus minutes, where it rounds to nothing. Send it to the farm:

       rt bash ./.stryker-scoped-<tag>.watchdog.sh --idle-timeout 600 -- npx stryker run ./.stryker-scoped-<tag>.conf.json
                                            # the helper's run_command, from the repo root; or the project's own native runner

   **Generate `<config>` with the helper — do NOT hand-roll it and do NOT rely on `--mutate`.**

       bash "$ZUVO_BASE/scripts/stryker-scoped-config.sh"             # the branch's changed lines
       bash "$ZUVO_BASE/scripts/stryker-scoped-config.sh" \
         --files-from <list>               # the 0.2 scope set, INTERSECTED with the diff

   The default emits one Stryker line range (`file:start-end`) per diff hunk and takes an added
   file whole. A `--file`/`--files-from` list is intersected with the diff: unchanged files are
   DROPPED and named on stderr, changed ones narrowed to their hunks. `--whole-files` is the
   opt-out and is passed only when the user typed that flag. Copy the helper's one-line stderr
   summary (files, line ranges, mutated vs changed lines) into the report, and every
   `dropped_file=<reason>:<path>` stdout line: a `glob-path` drop is a CHANGED file the native run
   cannot reach, so its changed lines go to the LLM engine (`hybrid`) — never silently uncovered.

   It prints `config_path`, `report_path`, `temp_dir`, `test_runner`, `coverage_analysis`,
   `ignore_static`, `scope_mode`, `diff_base`, `file_count`, `mutate_count`, `mutated_lines`,
   `changed_lines`, `dropped_count` (+ `dropped_file=` lines) and a ready `run_command`. `mutate_count` is a check, not decoration: Stryker
   reports an empty mutate set as a **successful run with a 100% score**, so the helper exits 3
   instead of writing one — and a typo in a hand-built scope is indistinguishable from a perfect
   suite unless the count is read.

   **The helper also prints, BEFORE `run_command`, which Vitest config and which tests the run
   admits** (vitest runner only) — copy them into the report:

   - `vitest_config` (repo-relative, or `none`) and `vitest_root`: the config NEAREST the scoped
     files (walking up to the repo root), never a root `test.projects` aggregator for a scope inside
     one workspace. `--vitest-config <path>` overrides it (a missing path exits **1**; an
     aggregator passed there exits 2).
   - `vitest_include_source=explicit|colocated|workspace-include`, `vitest_include_count`, and one
     `vitest_include=<glob>` per glob. Covering tests come from `--test-file <p>` / `--tests-from
     <list>`, else every scoped file's co-located tests (`foo.test.*`, `foo.spec.*`,
     `__tests__/foo.*`), else the config's own include with `WARNING covering_tests=workspace-include`
     on stderr — the campaign then runs the workspace's whole suite; say so in the report. This is
     all-or-nothing: ONE scoped file without a co-located test (each is printed as
     `vitest_missing_tests=<file>`) gives up the narrowing for all of them — split the campaign or
     pass `--test-file` for that file instead.
   - The run uses a generated `.stryker-scoped-<tag>.vitest.config.mts` (in the repo tree: Stryker
     never copies its temp dir into the sandbox) whose include REPLACES the workspace's.

   **The helper exits 5 when no single Vitest config fits the scope.** No file is written; stdout
   carries only the group lines. Either the files belong
   to 2+ configs (one `vitest_group=<config> -> <file>,<file>` line each) or the only config is a
   multi-project aggregator (`vitest_aggregator=<config>`, then one `vitest_group=<workspace dir> ->
   <files>` each). Run ONE campaign per group — `--file` the group's files, plus `--vitest-config`
   for an aggregator's workspace — and report each group's score separately; never fall back to the
   root config.

   **A project whose TypeScript has no `parseConfigFileTextToJson` (TypeScript 7) runs in place.**
   Stryker's sandbox tsconfig preprocessor calls that function and dies before the first mutant
   (`ts.parseConfigFileTextToJson is not a function`). The helper detects it and writes `inPlace:
   true` plus a `tsconfigFile` that does not exist, printing `in_place=true` and the reason (with no
   TypeScript installed yet, the major declared in the root `package.json` decides). Use the
   config as written; do not hand-build one. `--in-place` / `--no-in-place` override the detection. In
   place, Stryker instruments the scoped files in the working tree: do not edit them during the run.
   `run_command` then passes `--in-place-files`, and the watchdog restores any file a killed run left
   instrumented (named on stderr). Keep that flag when running the command through `rt`.

   **`run_command` runs Stryker under `stryker-run-watchdog.sh`** (copied into the repo as
   `.stryker-scoped-<tag>.watchdog.sh`; the scoper's `--no-progress-timeout <s>` becomes the
   watchdog's `--idle-timeout <s>`). Stryker bounds one mutant and the
   initial run (`dryRunTimeoutMinutes`, from `--dry-run-timeout-min`, default 5) but nothing bounds
   the mutation phase. The watchdog's clock starts at launch and restarts on every output line except
   a heartbeat whose `tested` counter did not move (the silent initial run is covered by
   `dryRunTimeoutMinutes`, which the helper warns must stay shorter). When nothing moves for
   `--no-progress-timeout` seconds (default 600), it kills the whole
   process group and exits 124 with `ERROR: stryker made no progress for <s>s (last: <line>)`.
   124 is a hung campaign, never a pass and never a score: report it as NO VERDICT with the last
   line, and re-run smaller (one file, or `--no-progress-timeout` raised if mutants are genuinely
   slow). 125 is the watchdog refusing to start (usage, bash < 4, no process group). Any other code
   is Stryker's own. The watchdog forwards Stryker's stdout AND stderr on its stdout; only its own
   `ERROR:` line goes to stderr. It needs bash >= 4 (macOS `/bin/bash` 3.2 gets 125). Run the
   helper's `run_command` as printed (locally), or through `rt` from the
   repo root as `rt bash ./.stryker-scoped-<tag>.watchdog.sh --idle-timeout <s> -- npx stryker run
   ./.stryker-scoped-<tag>.conf.json` (the config names every in-repo path repo-relative, so it runs
   unchanged on the farm mirror; `report_path` is printed absolute for reading it here; a `--report`
   or `--out` OUTSIDE the repo stays absolute and works only on this machine) — the watchdog, the config and the
   generated Vitest config are
   copied into the repo for exactly that reason. In a repo that ignores `.stryker-scoped-*`, `rt`
   would not ship them, so the helper names them `zuvo-mutation-<tag>.*` (same suffixes; the report
   keeps its ignored name): use the names in `run_command` for the `rt` form too, then run the
   printed `cleanup_command` (a local `run_command` removes them itself). These
   `.stryker-scoped-<tag>.*` / `zuvo-mutation-<tag>.*` files (`<tag>` is generated per run; use the paths the helper prints —
   there is no `--tag`) are run artifacts: never stage them (commit explicit paths only) and delete
   them once the report is read.

   "Scoped Stryker config" is the most re-invented artifact in this fleet's retro log (~30 names
   for one thing), because it is six decisions that each fail SILENTLY:

   - **`--mutate` alone does not scope the run.** Stryker still loads the project config, which
     routinely carries a repo-wide `mutate` array, its own reporters, its own `tempDirName`. The
     CLI flag merges over one key; the rest still applies.
   - **`.stryker-tmp` is shared by every run in the repo.** Two scoped runs on one box corrupt
     each other's sandbox, and it surfaces as dependencies vanishing mid-run
     (`Cannot find module 'balanced-match'`) — which reads as a test failure and is not. This is
     the same incident rule 1 above was reversed for; the config is the other half of the fix.
   - **Static (module-level) mutants are IGNORED: `ignoreStatic: true`.** Per-test coverage cannot
     attribute code that ran at import time, so under `perTest` they are mismarked SURVIVED, and
     running them honestly costs the whole suite per mutant (71–83% of the 2026-10-02 campaign's
     time). Stryker accepts `ignoreStatic` only with `coverageAnalysis: perTest`, so that pair is
     the helper's default; report the `Ignored` count, never fold it into the score.
     `--include-static` (user request only) restores the old `coverageAnalysis: off`. Neither
     setting makes 4.2's re-probe optional, which is unconditional for every native survivor — a
     project's own config, an incremental run, or a test filter can each produce a survivor the
     tests would in fact kill.
   - **The report must land outside the sandbox**, or a farm run discards the only copy of the
     measurement along with its checkout.
   - **next/jest and vitest need different wiring**, and the wrong one fails at startup with an
     error naming the test framework rather than the config.
   - **The scope is changed LINES, never unchanged files** — see "Why changed LINES" under
     Argument Parsing. Stryker keeps only mutants whose whole node lies inside a range, so a
     mutant spanning a changed line and unchanged ones (a whole block) is out of scope by design.
     A changed file whose path holds glob characters (`app/[id]/page.tsx`) cannot take a range at
     all: the helper drops it loudly (`dropped_file=glob-path:…`) — see above.

   Two consequences that are not optional:
   - **The farm gives it the isolation the laptop cannot.** A farm run ships the tree as it
     stands into its own checkout, so a concurrent worktree cannot pull dependencies out from
     under it. That is not a nicety here — it is the failure that was observed.
   - **Rule 4's tree verification still happens on THIS machine**, against the pre-run hash,
     exactly as before. A farm run is read-only with respect to your working tree, which makes
     that check simpler, not harder.

   Record `tier2_runner: "rt (native)"`. Off the farm the 1.3 conditions apply (no `rt`, exit 21,
   and `local_fallback` permits): run `run_command` as printed, record
   `tier2_runner: "local (native)"` with the reason in the report. (`TF_ALLOW_LOCAL=1` is only this
   fleet's hook override for it.)
2. **Budget it in 1.3b terms.** A native run is one long invocation, so its timeout budget is
   `BASELINE_TIME`-scaled like a Tier 2 pass, never `MUTATION_COUNT * PER_RUN`. The
   confirmation gate is a separate, wall-clock question: estimate the run as the LARGER of that
   budget and `~2 mutants per mutated_line × PER_RUN ÷ concurrency`, and **over ~30 minutes the
   user confirms first.** If the budget cannot hold one full native pass, shrink the SCOPE —
   never the budget, and never report a killed native run as a score.
3. **Reap it.** `terminal-state.md` governs: record the PID at launch, and on EVERY exit
   path — completion, budget abort, user interrupt — `wait` for it or terminate it and say
   how. `runners.launched` must equal `runners.reaped`. This is the shape that once left a
   Jest process alive for 679 minutes, and a native runner is strictly more likely to
   produce it.
4. **Take a full backup BEFORE it starts, and NEVER auto-restore afterwards.**
   - **Before:** the 3.1 per-file temp copies are not enough — a whole-project runner can mutate
     files outside the 0.2 scope, and those have no temp copy at all. Snapshot the **whole tree**
     instead: `git stash create` (a commit object, not a stash entry — nothing to pop, nothing to
     consume) and record the SHA, or `cp -a` the working tree to a temp dir when the project is
     not a git repo. Record the pre-run sha256 of every scoped file too.
   - **After (every path, including abort):** re-hash. Clean the runner's own debris first —
     `.stryker-tmp/`, `mutants.out/`, `.mutmut-cache/`, generated HTML reports — then compare.
   - **On mismatch: STOP. Do not restore anything automatically.** A native run is long-lived, and
     a hash mismatch cannot distinguish a leftover mutant from the user saving a file in their
     editor, a formatter, or a `git pull` that landed mid-run. Overwriting from an hours-old
     snapshot would destroy real work to tidy up after a measurement. Emit `BLOCKED_DIRTY_TREE`
     naming each differing file and the exact recovery command
     (`git restore --source=<stash-sha> -- <file>`), and let the human choose. Do not score, do
     not `git checkout --`, do not `git stash pop`.
5. **A crashed runner is not a result — and neither is a partial one.** Require ALL of: exit code
   0, a report file that exists and parses, a non-zero count of TESTED mutants (`Ignored` static
   mutants do not count), AND coverage of every scoped file from 0.2. A file whose mutants are
   all `Ignored` is reported `static-only — not measured` and its changed lines go to the LLM
   engine; it never reads as a 100% file. A runner killed by OOM/SIGKILL/disk-full can leave a well-formed report over a
   fraction of the scope; scoring that yields a reproducible-looking number computed on whichever
   subset happened to finish, which `--break` and the grade would then treat as the whole. Any
   condition unmet → `native_runner.state: failed`, fall back per 0.1d, and label it.

**Read the report in the runner's OWN format — not all of them emit JSON.** 0.1b's last column
names the format per runner: Stryker and cargo-mutants produce JSON, PIT produces XML, Infection
writes JSON only when `logs.json` is configured, mutmut reports as text. Parse the format that
runner actually produces and map it inward; expecting JSON universally would mark healthy Java and
Python runs `failed` and fall back to the LLM engine for no reason.

Map its mutants into this skill's records: each becomes a survivor or a kill with its own
`mutatorName` preserved (do not re-label them into the seven LLM categories — they are a different
taxonomy and flattening them destroys the distinction `hybrid` exists to make). Survivors then
enter 4.2 triage and 4.2b gap-closing unchanged.

### 3.3 Early Termination — a truncated plan is NOT a score

Stop execution early if:
- Budget exceeded (1.3b)
- 5 consecutive restore failures
- User interrupts

**"Report results for mutations completed so far" was the whole bug.** A run that
executed 3 of 10 mutants and then printed a mutation score presented a sample as the
answer — the number looked like every complete run's number, with nothing marking it
as covering under a third of the plan. Reported by a user on 2026-08-10 after exactly
that: 7 of 10 dropped on the budget, a score printed anyway.

On early termination:

0. **Reap the runner BEFORE writing anything.** The abort path is where the 679-minute Jest
   process came from (safety rule 5): the loop stopped issuing mutations while a Tier 2 pass it
   had already launched was still running, and nothing went back for it. For every PID recorded
   this run, `kill -0` it; if alive, terminate it and record how. Then restore the mutated file,
   then write the partial report. A `PARTIAL` report published over a still-running suite is
   describing a tree that is still changing underneath it.

1. **`result` is `PARTIAL`, never PASS/WARN/FAIL.** A grade over an unfinished plan is
   not a grade. The JSON sets `"result": "PARTIAL"` and `"plan_completed": false`.
2. **Lead with what is missing**, before any number:
   ```
   MUTATION RUN INCOMPLETE — <executed>/<planned> mutants executed
     stopped by: <budget | restore-failures | user-interrupt>
     not executed: MUT-004..MUT-010 (7)
     measured per-run cost: <N>s   budget was: <N>s
     partial score over the <executed> that ran: <N>% — NOT the file's mutation score
   ```
3. **Downstream must refuse it.** `test-audit` scoring Q21 treats
   `plan_completed: false` the same as stale data: `N/A (mutation run incomplete —
   <executed>/<planned>)`. A partial score must never satisfy a coverage gate.
4. **Name the fix, since it is nearly always the budget and not the tests.** If the
   stop was `budget`, print the per-run cost next to it — a wrapped/remote runner shows
   up immediately as a per-run cost 50x the local one (see 1.3).

---

## Phase 4: Analysis & Report

### 4.1 Score Calculation

**Per-file mutation score:**
```
score = killed / (killed + survived) * 100
```

- TIMEOUT counts as killed (the farm's `tf-ablate`; the local `reprobe` reports a timeout as ERROR — raise `--timeout`).
- ERROR (crash or compile error; schema `RuntimeError`/`CompileError`) is not measured: out of both
  numerator and denominator, and named in the report.
- **`NoCoverage`** (a native mutant no test executes) counts as SURVIVED — undetected, against the
  score, exactly as in Stryker's own `mutationScore` — and enters 4.2 triage like any survivor.

**Overall mutation score:** Sum of all killed / sum of all (killed + survived).

**Under `--runner hybrid` this formula is WRONG and must not be used.** Native and LLM mutants
are two different populations over the same code — the native runner enumerates its mutators
exhaustively, the LLM engine samples up to `--max` deliberately-chosen ones — so pooling them
produces a number whose value depends on the ratio between two sample sizes, not on the tests.
0.1d says "never average them"; this is where that is enforced rather than merely asserted.

In `hybrid`, compute and report TWO scores, each over its own population:

```
score_native = killed_native / (killed_native + survived_native) * 100
score_llm    = killed_llm    / (killed_llm    + survived_llm)    * 100
```

- Grade, verdict, and `--break` (4.2c) require **BOTH halves to clear the bar** — the hybrid
  verdict is the WORSE of the two, never the native one alone. Gating on `score_native` by itself
  would be the failure hybrid exists to prevent: the LLM half is the only engine generating the
  error-path, state, async and security-guard mutants, so a suite that ignores exactly those
  would pass on an inflated native number while the mutants that matter survived unexamined.
- Both numbers are reported, separately labelled. They are never combined into a third figure —
  "worse of the two" is a selection, not an average.
- A `hybrid` run whose native half failed (`native_runner.state: failed`) is not a hybrid run: it
  degrades to `engine: llm`, `score_llm` becomes the graded score, and the report says so.

In `native` and `llm` modes there is one population and the single formula above is correct.

**Grade:**
| Score | Grade |
|-------|-------|
| >= 80% | A |
| >= 60% and < 80% | B |
| >= 40% and < 60% | C |
| < 40% | D |

Bands are stated as explicit inequalities, not as `60-79%`: a real score of 79.6% falls in no band under the
hyphenated form, and rounding it into one silently changes the grade.

**Verdict mapping (for run log):**
| Score | Verdict |
|-------|---------|
| >= 80% | PASS |
| >= 60% and < 80% | WARN |
| < 60% | FAIL |

### 4.2 Survived Mutation Analysis

For each SURVIVED mutation, analyze:
1. **What changed:** The specific mutation applied
2. **Why it matters:** What behavioral gap this reveals
3. **Which test file:** The test file(s) that should have caught it
4. **Suggested test:** under `--report-only` only: a 1-3 line description of the test to add (not
   full code). Otherwise 4.2b writes the test in this run, so the report names the fix, not a suggestion

**A NATIVE runner's survivor is a candidate, not a finding — re-probe it physically first.**
A survivor from the LLM engine was already produced by executing the mutation, so it needs no
re-probe. A survivor from Stryker/PIT/Infection may be an artifact of the run's own settings:
under `coverageAnalysis: perTest` a module-level ("static") mutant is reported SURVIVED because
per-test coverage cannot attribute code that executed at import time — the tests may kill it
perfectly well. Settle it by running it, not by reasoning about the report:

```bash
bash "$ZUVO_BASE/scripts/mutation-survivor-reprobe.sh" \
  --label MUT-007 --file <production file> \
  --original '<exact current text>' --mutated '<mutated text>' \
  --test-cmd '<the mapped tests for that file>'
# exit 0 = KILLED (run artifact, drop it) · 1 = SURVIVED (real gap) · 3 = ERROR (no verdict)
```

It is content-anchored (2.3b), refuses an ambiguous or missing anchor, refuses a dirty target
file, restores on every exit path including signals, and verifies the restore by hash before
reporting. A timeout returns ERROR, never KILLED — a suite that never finished says nothing
about whether it would have caught the mutant, and reading its non-zero exit as a kill
manufactures coverage out of an infrastructure failure.

Record `reprobe: killed|survived|error|n/a (llm engine)` per native survivor. A native survivor
that has not been re-probed may not enter triage below, may not be counted as a `gap`, and may
not appear in 4.2b's fix loop. This step is what the retro log's largest single burn
(140 turns in one session) was spent inventing from scratch.

**How each outcome folds into the score** (state it, or two runs of the same code report
different numbers):

| `reprobe` | Effect on `score_triaged` | Rationale |
|---|---|---|
| `killed` | counts as **KILLED** (numerator and denominator) | the physical re-run proved the suite kills it; the report's SURVIVED was the artifact |
| `survived` | stays a survivor, enters triage as `gap` or `equivalent` | confirmed by execution |
| `error` | **excluded from both** — and named in the report | no verdict exists; counting it either way invents one |
| `n/a (llm engine)` | unchanged — the LLM engine already executed it | no native report to correct |

Carry the counts in the 4.3b artifact as `reprobe: { killed, survived, error }` alongside
`score_raw`, so a reader can see how much of the triaged score came from correcting the native
report rather than from the tests changing.

**Triage each survivor as `gap` or `equivalent` — this is not optional.** An
*equivalent mutant* changes the source without changing any observable behavior, so no
test can kill it and counting it against the score punishes the suite for something it
cannot fix. Establish equivalence by tracing how the mutated value is consumed, and
record that trace as the reason — never assert it from intuition.

Measured example (translation-qa `resync-units.ts`, 2026-08-09): dropping the
`s.entryId !== null` guard survived. `segByEntryId` is only ever `.set()` and
`.get(<numeric id>)` — never iterated, never `.keys()` — so a null-keyed entry is
unreachable and the mutation is `equivalent`. In the same run, flipping
`count > bestCount` to `>=` also survived and IS a `gap`: it changes which unit wins a
tie, and the test file's own header names "a wrong primary-unit pick silently scatters a
proofreader's work" as the top risk. Raw score 75%, triaged 86% — the difference decides
whether Q21 passes.

`score_triaged` (below) is the number downstream consumers read. A gate that reads the
raw score punishes suites for unkillable mutants, and a gate people cannot satisfy is a
gate people learn to ignore.

### 4.2b Close the gaps IN THIS RUN (default — not a hand-off)

**For every survivor triaged `gap`, strengthen the test here and prove the fix.** Do not
end the run by naming the gap and pointing at another skill.

The finding is already localized to one assertion in one test file; handing it to another
skill means re-running discovery and hoping the next run targets the same mutation
(`no-silent-backlog-deferral`). `write-tests` closes its own probe gaps in-run the same way.

**Ordering is a safety property, not a preference.** Phase 3 must be fully complete
first: every mutation reverted, every production file verified byte-identical against
its temp copy. Only then does this step touch anything, and it touches **test files
only**. Production code is never edited by this skill — that guarantee is unchanged
(see Safety Guarantees 2).

Per `gap` survivor:

```
1. Add the missing assertion to the covering test file. Smallest change that
   would fail on the mutated behaviour — not a rewrite of the test.
2. Run the mapped tests unmutated. They must still PASS (a fix that breaks the
   green suite is reverted, not shipped).
3. Re-apply THAT ONE mutation, run the mapped tests, revert, verify byte-identical.
   The mutation must now be KILLED.
4. If it still survives after 2 attempts: stop attempting, leave the test change
   ONLY if step 2 stayed green, and record the survivor as `gap-unfixed` with what
   was tried. Two attempts, then honesty — not a third guess.
```

Record per survivor: `fixed` (killed on re-probe), `gap-unfixed` (cap reached), or
`equivalent` (never entered this loop).

`--report-only` skips this step entirely — for when you want the number and nothing
else. It is the ONLY way to skip it; "the fix looked big" is not one, and if a fix
genuinely spans several files it is a `gap-unfixed` with that stated as the reason.

**Commit the fixes — tests only, one commit.** In a git repo, unless `--report-only` or `--dry-run`:
once the fix loop is done and the mapped tests are green, commit the strengthened test files as ONE
commit (none, `commit_fix: null`, when the execution policy forbids committing) with the message
`test: close mutation survivors in <scope>` (`<scope>` is 4.3b's filename slug, so no `/`). Stage explicit paths and commit them with `git commit --only -- <paths>` (a plain commit also takes
whatever else is staged) — never `git add -A`, never a production file, a `zuvo/` artifact or a
`.stryker-*` file; check `git show --name-only` lists only those test files before recording the sha. No test change, no commit. A test file that already had uncommitted edits of its own at the start
is not committed by this skill (3.1.1): report it and leave the strengthened file in the tree. A hook failure gets a NEW commit after the fix:
never `--no-verify` or `--amend`. Record the sha in `commit_fix` (`null` otherwise), so a caller
knows the tree is clean when this skill returns.

**Two states, never mixed.** Re-run the score after this step. The AS-FOUND result is the headline:
the 4.3c `report.json` keeps every mutant's measured status (a survivor stays `Survived`) and notes
a closed one in `statusReason` (`closed in this run by <test name>`). The post-fix state lives in
the zuvo JSON (`score_triaged`, with `score_triaged_before` beside it) and is printed next to the
as-found score, never instead of it. Gates and `--break` read the final `score_triaged` (4.2c).

### 4.2c Break threshold (`--break N` / `ZUVO_MUTATION_BREAK`)

Evaluated HERE and nowhere earlier. `score_triaged` is not final until 4.2b has run, so a
break checked at 4.1 would fail runs on a number the run was about to improve — the
phase-boundary rule: enforce a field after the phase that fills it, not before.

No threshold set → this step is a no-op; say nothing.

**Skip this step entirely when `result == PARTIAL` (3.3).** A break check is a grade, and 3.3 is
explicit that a truncated plan gets `PARTIAL`, never PASS/WARN/FAIL. Without this guard a run can
emit `"result": "PARTIAL"` and `VERDICT: FAIL` in the same artifact — failing a suite on a score
computed over the three mutants that happened to fit in the budget. Print instead:

```
MUTATION BREAK: not evaluated — plan incomplete (<executed>/<planned>, stopped by <reason>)
  a threshold cannot grade a sample. Re-run with a larger budget or a smaller --max.
```

and leave the verdict as `PARTIAL`. The threshold was not met and was not missed; it was not asked.

```
if result == PARTIAL:  skip (see above)
elif score_triaged < N:
    1. write the 4.3 report AND both 4.3b artifacts FIRST   # never lose the evidence
    2. run 4.3a terminal-state gate                          # never leave a runner alive
    3. print MUTATION BREAK instead of MUTATION TEST COMPLETE
    4. run-log VERDICT = FAIL
```

```
MUTATION BREAK — score_triaged <N>% is below the configured threshold <N>%
  threshold source: <env ZUVO_MUTATION_BREAK | flag --break | default>
  gap-unfixed survivors: <N>   equivalent: <N>
  report: <path>
```

**Record where the threshold came from.** `break_threshold: {value, source}` in the
artifact. A threshold is a bar someone set; an agent that picks its own N and then clears
it has measured nothing, and the `source` field is what makes that visible rather than
invisible (`no-agent-typable-bypass`). An agent MAY lower N or omit it — that only makes
the run report more — but a run whose `source` is `flag` when a stricter env value existed
must say so.

### 4.3a Terminal-state gate (before ANY completion banner)

Print this with the evidence filled in. It is not a checkbox that is always ticked:

```
[ ] Terminal state A (terminal-state.md): runners launched = N, still alive = 0   (PIDs + how each ended)
[ ] Terminal state B: external checks triggered = N, unconcluded = 0   (run IDs + conclusions)
[ ] Terminal state C: artifacts created = N, not landed = 0   (PR/branch/tag + its state)
```

Any non-zero count means `MUTATION TEST INCOMPLETE` naming what is outstanding, never the banner
below. Shape A is the one this skill produces most: a Tier 2 full suite launched for a surviving
mutant and left running. Measured 2026-08-16/17 — a Jest process stayed alive **679 minutes**
after the task reported done, burning cores against the global worker cap for eleven hours.

### 4.3 Report Output

```
MUTATION TEST COMPLETE
===============================================
Project: [name]
Date: [ISO-8601 date]
Engine: [native <name> v<ver> | llm | hybrid]  ([detected <path> | installed | absent | declined | failed | unsupported_stack])
Score:  [N]% as found, [N]% after fixes  [under hybrid ONLY: native [N]% | llm [N]% — both graded, the verdict is the lower]
Installed this run: [none | <tool> — remove with: <uninstall command>]
Files tested: [N]
Mutations generated: [N]
Mutations killed: [N] ([X]%) as found
Mutations survived: [N] ([Y]%) as found

MUTATION SCORE (as found): [N]% -- Grade [A/B/C/D]   | after this run's fixes: [N]% -- Grade [A-D] ([+D] pts)
===============================================

## Per-File Scores

| File | Mutations | Killed found/final | Survived found/final | Score found/final | Grade (final) |
|------|-----------|--------------------|----------------------|-------------------|---------------|
| [path] | [N] | [N]/[N] | [N]/[N] | [N]%/[N]% | [A-D] |

## Survived Mutations (tests need strengthening)

### MUT-001: [file:line] -- [CATEGORY]
  Mutation: [original] -> [mutated]
  Expected: test should fail because [reason]
  Gap: [test_file] missing [what kind of test]
  Suggest: [1-line test description]

### MUT-002: [file:line] -- [CATEGORY]
  ...

## Mutation Categories

| Category | Generated | Killed | Survived | Kill Rate |
|----------|-----------|--------|----------|-----------|
| BOUNDARY | [N] | [N] | [N] | [N]% |
| LOGIC | [N] | [N] | [N] | [N]% |
| NULL | [N] | [N] | [N] | [N]% |
| ERROR | [N] | [N] | [N] | [N]% |
| STATE | [N] | [N] | [N] | [N]% |
| ASYNC | [N] | [N] | [N] | [N]% |
| SECURITY | [N] | [N] | [N] | [N]% |

## Recommended Next Steps

- [only if any `gap-unfixed` remains] zuvo:write-tests [file] -- the gap needed more than
  an assertion; name the mutation ID so the next run targets it
- [only if score is still low AFTER 4.2b] zuvo:fix-tests -- systematic anti-patterns, not
  single missing assertions (those were already fixed in this run)
- zuvo:mutation-test [file] --category [weakest] -- widen coverage to a category not sampled
Omit this whole heading when every gap was fixed and nothing is left — an empty next-steps list
is the honest output of a run that finished its own work.

Run: <ISO-8601-Z>	mutation-test	<project>	<score>%	<killed>/<total>	<VERDICT>	-	<N>-files	<NOTES>	<BRANCH>	<SHA7>	<INCLUDES>	<TIER>
```

### 4.3b Machine-readable artifact (REQUIRED — not optional, and not for humans)

All three files share ONE stem, allocated by a helper — never pick the name by hand. Shell
variables do not survive between Bash calls, so every snippet below re-derives `ZUVO_DIR` and reads
the stem from the 3.0 state file's `report_stem`, never from an earlier `$STEM`. `SET_STEM` is the
one write to that field (an empty value stores `null`), through a same-directory temp file and
`os.replace`, so a run killed mid-write never leaves the crash-safety state half written; it creates a minimal `{"version": 1}` state
file when none exists, because a `--runner native` run may never write 3.0 state. **Prefix EVERY
snippet in this section with this four-line header:**

```bash
ZUVO_DIR="${ZUVO_OUTPUT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)/zuvo}"
STATE="$ZUVO_DIR/context/mutation-<target-hash>.json"
GET_STEM='import json,sys; print(json.load(open(sys.argv[1])).get("report_stem") or "")'
SET_STEM='import json,os,sys; p=sys.argv[1]; os.makedirs(os.path.dirname(p),exist_ok=True); d=json.load(open(p)) if os.path.exists(p) else {"version":1}; d["report_stem"]=sys.argv[2] or None; t=p+".%d.tmp"%os.getpid(); f=open(t,"w"); json.dump(d,f,indent=2); f.close(); os.replace(t,p)'
```

**Allocate** (header first):

```bash
mkdir -p "$ZUVO_DIR/audits"
[ -x ~/.zuvo/alloc-report-stem ] || { echo "STOP: ~/.zuvo/alloc-report-stem missing — run zuvo's scripts/install.sh"; exit 2; }
STEM=""
if [ "<run mode>" = continue ]; then   # reuse ONLY on continue, and only a stem that is still ours
  STEM=$(python3 -c "$GET_STEM" "$STATE" 2>/dev/null)
  case "$STEM" in *..*) STEM="" ;; "$ZUVO_DIR/audits/"*) [ -f "$STEM.md" ] || STEM="" ;; *) STEM="" ;; esac
fi
# <scope> inside a QUOTED heredoc: a branch name or path holding `$(`, `"` or `'` stays data. Only a
# line equal to the delimiter could end it early — impossible in a branch name (no newlines in refs).
SCOPE=$(cat <<'ZUVO_SCOPE_END_9F3A'
<scope>
ZUVO_SCOPE_END_9F3A
)
if [ -z "$STEM" ]; then
  STEM=$(~/.zuvo/alloc-report-stem --dir "$ZUVO_DIR/audits" --prefix mutation-test --scope "$SCOPE") || { echo "STOP: alloc-report-stem failed (rc $?)"; exit 2; }
fi
python3 -c "$SET_STEM" "$STATE" "$STEM" || { echo "STOP: cannot record report_stem"; exit 2; }
echo "STEM=$STEM"
```

**`<scope>`** names the FILE only: the `[path]` argument as given; `full` for `full`; for the
default changed-lines run `branch-<branch>`, or `head-<sha7>` when HEAD is detached; `continue`
reads `scope` from the 3.0 state file and derives the filename scope from it the same way. The JSON's `scope` field stays the verbatim `[path]` or
`full`, and is `changed` for the default changed-lines run — that run has no path, so Q21 selects its
artifact by the `files[].path` entries; the JSON's `report_stem` field carries the stem's basename.

Write, using the `STEM=` path printed above:

- `$STEM.md` — the block above (the helper created it empty as its claim; overwrite it)
- `$STEM.json` — the zuvo contract below
- `$STEM.report.json` — the CROSS-TOOL report (4.3c)

Once all three are written, the stem is spent — a later `continue` must not reopen a finished
report (header first):

```bash
python3 -c "$SET_STEM" "$STATE" ""
```

The stem is `mutation-test-<date>-<scope slug>`, where `<date>` is the user's LOCAL day (the JSON
`timestamp` stays UTC), with `-2` … `-99` when ANY of the three files already exists for that
name, so a second same-day run — or a parallel one — never overwrites the first.

- **Release an unused claim.** A run that stops after allocating but before its report is written
  frees the name — but only when EVERY existing sibling is empty, so a partly written report is
  never deleted:

  ```bash
  # header first; the same guard as the continue path, so no rm ever leaves the audits dir
  STEM=$(python3 -c "$GET_STEM" "$STATE" 2>/dev/null)
  case "$STEM" in *..*) STEM="" ;; "$ZUVO_DIR/audits/"*) ;; *) STEM="" ;; esac
  if [ -n "$STEM" ] && [ ! -s "$STEM.md" ] && [ ! -s "$STEM.json" ] && [ ! -s "$STEM.report.json" ]; then
    rm -f "$STEM.md" "$STEM.json" "$STEM.report.json" && python3 -c "$SET_STEM" "$STATE" ""
  fi
  ```

  A killed run cannot do this; its claim stays, and `continue` picks it up through `report_stem`.
- **No fallback name.** If the helper is missing or fails (rc 1: 99 stems taken; rc 2: bad input
  or an unusable dir), STOP: print the report in chat, say the artifacts were not written and why.
  A hand-picked name is the overwrite this helper exists to prevent.

**This is Q21's input.** `gate-registry.md` Q21 (changed production files reach a mutation score
>= 70%) reads this artifact: move the file, or rename `score_triaged` / `plan_completed` /
`commit`, and the Q21 row must change with it — nothing mechanical enforces the pairing.

```json
{
  "version": "1.0",
  "skill": "mutation-test",
  "timestamp": "<ISO-8601>",
  "project": "<basename of git root>",
  "commit": "<HEAD sha7 — the code these numbers describe>",
  "scope": "<[path] as given, 'full', or 'changed' for the default changed-lines run>",
  "report_stem": "<basename of $STEM, e.g. mutation-test-2026-10-10-branch-main-2>",
  "tier2_ran": true,
  "tier2_runner": "local",
  "engine": "hybrid",
  "native_runner": {
    "name": "stryker",
    "version": "10.0.0",
    "config_path": "stryker.conf.json",
    "state": "detected"
  },
  "installed_this_run": [],
  "break_threshold": { "value": 70, "source": "env" },
  "baseline_time_s": 41.2,
  "runners": { "launched": 4, "reaped": 4, "terminated_at_abort": 0 },
  "fix_loop_ran": true,
  "result": "COMPLETE",
  "plan_completed": true,
  "mutations_planned": 8,
  "mutations_executed": 8,
  "per_run_cost_s": 1.4,
  "score_raw": 75,
  "score_triaged_before": 86,
  "score_triaged": 100,
  "scores_by_engine": {
    "native": { "score_triaged": 100, "killed": 41, "survived_gap": 0, "survived_equivalent": 2 },
    "llm":    { "score_triaged": 92,  "killed": 11, "survived_gap": 1, "survived_equivalent": 0 }
  },
  "tests_strengthened": ["__tests__/.../resync-units.test.ts"],
  "commit_fix": "a1b2c3d",
  "totals": { "generated": 8, "killed": 6, "survived_gap": 0, "survived_equivalent": 1, "gap_unfixed": 0 },
  "files": [
    {
      "path": "lib/services/proofreading/grouping/resync-units.ts",
      "killed": 6,
      "survived_gap": 1,
      "survived_equivalent": 1,
      "score_triaged": 86
    }
  ],
  "survivors": [
    {
      "id": "MUT-004",
      "file": "lib/services/proofreading/grouping/resync-units.ts",
      "line": 208,
      "category": "BOUNDARY",
      "triage": "gap",
      "outcome": "fixed",
      "reason": "ties pick the last unit instead of the first; no test constructs a tie",
      "fix": "added a two-unit tie case asserting the first-seen unit wins; re-probed KILLED"
    },
    {
      "id": "MUT-006",
      "file": "lib/services/proofreading/grouping/resync-units.ts",
      "line": 161,
      "category": "NULL",
      "triage": "equivalent",
      "reason": "segByEntryId is only .set()/.get(numeric); a null key is unreachable"
    }
  ]
}
```

Field notes, each earning its place:

- **`score_triaged` is the number consumers read.** `score_raw` is kept for comparison, not
  for gating — see 4.2.
- **`commit`** — these numbers describe one tree. A consumer reading a JSON whose `commit`
  is not the current HEAD must treat it as STALE and say so, not silently score against it.
  This is the same rule the review artifacts use, for the same reason.
- **`tier2_ran`** — `false` under `--quick`, where survivors were never checked against the
  full suite. A consumer must not treat a `--quick` score as equivalent coverage; label it.
- **`survived_equivalent`** must carry a `reason` naming how the value is consumed. Without
  it, "equivalent" becomes the escape hatch that turns any inconvenient survivor into a
  free pass.
- **`score_triaged_before` vs `score_triaged`** — the run improves the thing it measures, so
  the final number alone would hide its own effect. `before` is the score as found;
  `score_triaged` is after 4.2b. A consumer gating on quality reads `score_triaged`; a
  consumer asking "how good were the tests when we arrived" reads `before`.
- **`fix_loop_ran`** — `false` under `--report-only`, where `before` == `score_triaged` by
  construction. `gap_unfixed` counts survivors the loop tried and could not kill within its
  2-attempt cap; those are the only ones that belong in Recommended Next Steps.
- **`plan_completed` / `mutations_planned` vs `mutations_executed`** — the field a consumer
  checks BEFORE reading any score. `false` means the plan was truncated (3.3) and the score
  covers a sample; `result` is then `PARTIAL` and no gate may accept it. Without this a
  3-of-10 run is indistinguishable from a 10-of-10 run in the JSON.
- **`per_run_cost_s`** — the measured cost of one targeted run. It is in the artifact because
  it is the single number that explains a truncated plan: a value ~50x the local baseline
  means the Tier 1 loop was routed through a remote/offload wrapper, which 1.3 forbids.
  Diagnosing that from a bare "timeout" took a user a whole run.
- **`tier2_runner`** — `local` or `rt`, with the `BASELINE_TIME` that decided it (1.3). Two
  Tier 2 results measured on different runners are not comparable wall-clock, and a survivor
  confirmed by an evicted farm run is not a survivor at all.
- **`runners`** — `launched` must equal `reaped` (safety rule 5). This field exists because the
  count was invisible: a run that left a full suite alive for 679 minutes produced a report
  indistinguishable from a clean one. `reaped < launched` makes the artifact self-invalidating.
- **`engine` + `native_runner`** — WHICH engine produced these mutants, and whether the number
  is reproducible by anyone else. A score from a configured StrykerJS can be re-derived by a
  colleague running `npx stryker run`; a score from the LLM engine cannot, because the mutant
  population is regenerated each time. Two scores are comparable only when their `engine` and
  `native_runner.name` match. `state` also records the honest reason for an LLM fallback —
  `declined` and `failed` are different facts and neither may be reported as `absent`.
- **`installed_this_run`** — every tool this run added to the project, with the command that
  removes it again. This is the ONLY field in the artifact that describes a write outside test
  files, which is exactly why it is mandatory and why the completion block repeats it: a
  manifest or lockfile changed by a measurement skill must never be something the user
  discovers from `git status`.
- **`scores_by_engine`** — present ONLY under `engine: hybrid`, `null` otherwise. It exists because
  `score_triaged` is a single field and hybrid has two populations that must not be pooled (4.1):
  without somewhere else to put the second number, the schema itself would force the averaging
  0.1d forbids. Under hybrid, `score_triaged` at the top level MIRRORS the LOWER of the two halves
  (4.1: both are graded) and never a blend of them.
- **`break_threshold`** — `{value, source}` where source is `env` / `flag` / `default`. The value
  alone is not enough: an agent that sets its own bar and then clears it has proved nothing, and
  only the source makes that legible. `null` when no threshold was configured.

### 4.3c Cross-tool report (`*.report.json`) — the comparability artifact

The zuvo JSON above is zuvo's own shape and nothing else reads it. The mutation-testing
ecosystem has ONE shared format, `http://stryker-mutator.io/report.schema.json` (JSON Schema
draft-07), and its `framework.name` examples name Stryker, Stryker4s, Stryker.NET, Infection
PHP and Pitest — five tools across five stacks. Emitting it is what makes a zuvo score
comparable with a score produced by any of them, and what lets an existing mutation-report
viewer open our output.

Required roots: `schemaVersion`, `thresholds{high,low}`, `files{}`. Also emit `framework`
(`{name: "zuvo:mutation-test", version: <zuvo version>}`) and `performance`. `<zuvo version>` is
the contents of `$ZUVO_BASE/VERSION` (the `version` of the plugin's `package.json`) — never a
branch name, a guess, or the native runner's own version. The report is AS FOUND (4.2b).

```json
{
  "schemaVersion": "1",
  "thresholds": { "high": 80, "low": 60 },
  "projectRoot": "<abs path to git root>",
  "framework": { "name": "zuvo:mutation-test", "version": "<zuvo version>" },
  "files": {
    "lib/services/proofreading/grouping/resync-units.ts": {
      "language": "typescript",
      "source": "<full file source>",
      "mutants": [
        { "id": "MUT-004", "mutatorName": "zuvo:BOUNDARY", "replacement": "count >= bestCount",
          "location": { "start": { "line": 208, "column": 9 }, "end": { "line": 208, "column": 28 } },
          "status": "Survived", "statusReason": "closed in this run by 'picks the first unit on a tie'" }
      ]
    }
  }
}
```

Three rules that make it honest rather than decorative:

1. **Map, do not invent.** `status` is a closed enum of EIGHT values — `Killed`, `Survived`,
   `NoCoverage`, `CompileError`, `RuntimeError`, `Timeout`, `Ignored`, `Pending`. Map this
   skill's outcomes onto it exactly:

   | This skill | Schema status | Why |
   |------------|---------------|-----|
   | killed / killed-indirect | `Killed` | — |
   | survived (`gap`), also one closed by 4.2b | `Survived` | as found; a closed one carries `statusReason` |
   | native `NoCoverage` | `NoCoverage` | kept; counts as undetected (4.1) |
   | survived (`equivalent`) | `Survived` | as found; `statusReason` names the equivalence. The exclusion lives in the zuvo JSON's triaged score, never in this file. |
   | TIMEOUT | `Timeout` | counted as killed in 4.1, but the schema keeps it distinct |
   | mutation did not compile | `CompileError` | not measured, outside the score (4.1) |
   | mutation crashed the runner at test time (ERROR) | `RuntimeError` | not killed, not measured, outside the score (4.1); distinct from `CompileError` |
   | `not_run` from a truncated plan (3.3) | `Pending` | the honest status for a mutant the budget never reached — do NOT omit it, or the report silently shrinks the denominator |
2. **`mutatorName` is namespaced by origin.** LLM mutants carry `zuvo:<CATEGORY>`; native
   mutants keep the runner's own name verbatim (`BooleanLiteral`, `ArithmeticOperator`, …). A
   reader must be able to tell which engine produced a mutant, and a flattened taxonomy destroys
   exactly the distinction `hybrid` exists to make.
3. **A native run's report is MERGED, not re-derived.** When the native runner already wrote a
   conforming report, read it and merge this run's LLM mutants into its `files` map — do not
   regenerate its entries from our own records. Re-deriving would silently replace the runner's
   ground truth with our transcription of it.

`thresholds.low`/`high` come from the 4.1 grade bands (60 / 80), NOT from `--break` — the break
threshold is a run verdict, the schema thresholds are report colouring, and conflating them makes
the report lie about the project's standard.

### Retrospective (REQUIRED — skipped under `--dry-run`, which writes nothing)

Follow the retrospective protocol from `retrospective.md`.
Gate check → structured questions → TSV emit → markdown append.
If gate check skips: print "RETRO: skipped (trivial session)" and proceed.

**Append via wrapper (REQUIRED).** Never `>>` directly to `~/.zuvo/runs.log` — the wrapper is the gate that verifies a retro entry exists for this run. Order: retro bash executed → wrapper invoked → completion claimed.

```bash
printf '%b\n' "$RUN_LINE" | ~/.zuvo/append-runlog
```

Expected stdout: `OK: appended to runs.log (retro verified for <skill> on <project>)`. If exit 2 with `RETRO_REQUIRED` — go execute the retro bash from `retrospective.md` first; never bypass with `ZUVO_SKIP_RETRO_GATE=1`. After the wrapper succeeds, print a `Logs:` evidence line (`tail -1 ~/.zuvo/retros.log`, `grep -c "^<!-- RETRO -->" ~/.zuvo/retros.md`, `tail -1 ~/.zuvo/runs.log`) before claiming completion. Printing the markdown retro section without executing the bash leaves all three log files empty.

VERDICT: PASS (>= 80%), WARN (>= 60% and < 80%), FAIL (< 60%). A configured `--break N` that
the run misses forces FAIL regardless of band (4.2c) — the threshold is a stricter bar someone
chose, so it may only lower the verdict, never raise it.
CQ_SCORE field: `<score>%` (the overall mutation score — the final, after-fixes `score_triaged`, as the verdict is).
Q_SCORE field: `<killed>/<total>` (killed count / total mutations).
TASKS: `<N>` — the count of test files strengthened by the 4.2b fix loop; `-` under
`--report-only` or when every survivor was equivalent. It used to be hardcoded `-`
("no file modifications"), which stopped being true the moment the fix loop existed.
DURATION: `<N>-files` (number of production files tested).
NOTES: `mutation-test [scope] [grade]` (max 80 chars).

### 4.4 Dry-Run Report

`--dry-run` prints this and writes NOTHING — no `zuvo/` file, no `execution_policy.json`
(`execution-policy.md`'s entry record is skipped too), no state, retro, run-log line or report, and
no config file. Resolve the engine as usual (0.1d), then:

- **native:** the scope, not mutants. Run `bash "$ZUVO_BASE/scripts/stryker-scoped-config.sh" --no-write`
  (add `--files-from` for a path scope) and print its `scope_mode`, `diff_base`, files, line ranges,
  `mutated_lines` vs `changed_lines` and `dropped_file=` lines. The mutant count is not known without a
  Stryker run; say so (an estimate: ~2 mutants per mutated line, 3.2b.2). Never print an LLM plan.
- **llm:** the 2.3 plan. **hybrid:** both. A non-Stryker native runner has no read-only scope helper: print the changed file list and line ranges from `git diff -U0` instead.

```
MUTATION TEST PLAN (DRY RUN) — nothing was written
Project: [name]   Engine: [native <name> | llm | hybrid]
Scope: [changed lines vs <base> | ...]  [mutated] mutated / [changed] changed lines in [N] files
[native: dropped files; mutant count estimate]
[llm: each MUT-NNN with category, file:line, original -> mutated, rationale]

To execute: zuvo:mutation-test [same args without --dry-run]
```

---

## Safety Guarantees

These are non-negotiable:

1. **Never commit mutations.** All mutations are temporary. Original code is always restored.
2. **A MUTATION never modifies a test file** — and this skill never edits production code
   *(one carve-out: the 0.1c consent-gated write to a dependency manifest / lockfile / runner
   config, spelled out in Guarantee 7. Stated here because 4.2b sends readers to this
   guarantee in isolation, where an unqualified absolute would be a lie)*. Mutations apply only to production code —
   mutating a test to make it pass would invert the entire measurement. The 4.2b fix loop
   DOES edit test files, deliberately and separately: it runs only after Phase 3 has
   reverted every mutation and verified production byte-identical, and it never touches
   production. Stating both halves because "never modify test files" read alone would
   forbid the step that closes the gaps this skill exists to find.
3. **Always verify restoration.** After each mutation, confirm the original file is intact.
4. **Timeout protection.** No single mutation test can run longer than the 1.3b per-file timeout, `max(10s, 3 * PER_RUN)`.
5. **Clean state on exit — files AND processes.** If the skill is interrupted, restore through the Phase 3.1 temp-copy path — `cp /tmp/zuvo-mutation-[hash]-[filename] [file]` for every file still mutated, then delete the temp copies. Do **not** reach for `git stash pop` or `git checkout -- [file]`: §3.1 forbids both (pop consumes the stash on the first iteration; a bare `checkout --` discards uncommitted work that is not this skill's to destroy). `git checkout HEAD -- [file]` is the last resort named in §3.2 error recovery: the skill's own undo of its own mutant on a scoped file that Phase 3.1 verified clean at start, so it needs no consent. Touching anything of the user's (another file, an edit that is not our mutant) still does.

   **And reap every runner you started** — see `../../shared/includes/terminal-state.md`. This rule
   used to cover files only, and a Tier 2 full suite launched by an aborted run stayed alive for
   **679 minutes** after the skill reported done (measured 2026-08-17): the loop stopped issuing
   mutations on the budget and never went back for the process it had already started. Record each
   runner's PID at launch, and on EVERY exit path — completion, budget abort, restore-failure abort,
   user interrupt — either `wait` for it or terminate it (`kill -TERM`, then `-KILL` after a grace
   period) and say so in the report. Never `pkill -f jest`/`vitest`: this is a workstation running
   ~40 repos and a name match kills other people's runs.
6. **No side effects.** Mutations that would affect databases, external APIs, or file system state outside the project are not generated.
7. **The consent gate is the ONLY write outside test files, and it is never implicit.** 0.1c is
   the single step that may add a dev dependency, a lockfile entry, or a runner config. It
   requires an explicit human yes for that run, prints the uninstall command before asking, and
   records everything in `installed_this_run[]`. There is deliberately **no flag that grants
   consent** — a flag an agent can type is not consent, so a non-interactive host declines and
   runs the LLM engine. `--no-install` and either no-install env var suppress the offer
   entirely. Build files (`pom.xml`, `build.gradle*`) are never edited under any consent: the
   JVM path prints its snippet and stops.
8. **A native runner mutates the tree itself, so the tree is verified after it.** The 3.1
   temp-copy protocol only covers mutations this skill wrote. Every scoped production file is
   sha256-compared against its pre-run hash after the native runner exits, on every path
   including abort. A mismatch is `BLOCKED_DIRTY_TREE` — report, do not score, do not restore (3.2b.4).
