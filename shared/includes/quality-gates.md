# Quality Gates — Quick Reference

> Summary of CQ1-CQ40 (code quality) and Q1-Q25 (test quality) gates for agent use.

This is a condensed reference. Full details, evidence examples, and N/A rules are in `rules/cq-checklist.md` (code) and `rules/testing.md` (tests). Agents should read the full files when performing detailed evaluations. CQ23-CQ28 and Q18-Q19 were added in v1.3.0. CQ29 (import-depth) added in v1.4.0.

## CQ1-CQ40: Code Quality Gates

<!-- GATES:BEGIN kind=cq-table -->
| Gate | Domain | Check |
|------|--------|-------|
| CQ1 | Types | Unions, enums, or branded types used where plain `string`/`number` is too loose? No `==`/`!=` loose equality (JS/TS — in Python/Go `==` is the normal operator)? |
| CQ2 | Types | Explicit return types on all public functions? No implicit `any` anywhere? No `as unknown as X` casts? No `!` non-null assertions without justification? |
| CQ3 | Validation | **CRITICAL** — Input validated at every boundary? (a) required fields enforced, (b) format/range/allowlist applied, (c) runtime schema at entry point? |
| CQ4 | Security | **CRITICAL** — Auth guards paired with query-level tenant scoping? Guard alone is insufficient — `organizationId` must appear in service WHERE clauses. If any public method requires orgId, all must (or document exemptions). **For public/unauthenticated routes accepting opaque tokens, the security gate is server-side: (a) the SERVER MUST canonically validate token format and existence before any side effect, (b) the server MUST collapse "expired" / "invalid" / "not found" / "revoked" into a single opaque error (no enumeration leak), (c) rate-limit token-lookup endpoints. Optional UX: client may pre-validate format (UUID/ULID/regex) to skip a round-trip on obvious typos — this is NOT a security control and does not satisfy CQ4 on its own.** |
| CQ5 | Security | **CRITICAL** — Zero sensitive data in logs (ALL log outputs including structured logger), errors, response bodies (including stack traces gated by NODE_ENV), headers, or query params? No raw `dangerouslySetInnerHTML`? (Header like `x-modified-by: user@email.com` = violation; `stack: err.stack` in non-dev response = violation; `logger.info('User login', { email })` = violation.) |
| CQ6 | Resources | **CRITICAL** — No unbounded memory growth from external data? Pagination, streaming, or batching used? |
| CQ7 | Resources | All database queries bounded (LIMIT / cursor)? List responses return slim payloads (`select` fields)? |
| CQ8 | Errors | **CRITICAL** — Infrastructure failures handled? No empty `catch {}`. Timeouts on outbound calls. `response.ok` checked before `.json()`. `return await` inside try/catch. No infra details leaked. Frontend: `AbortSignal.timeout()` on every fetch. Node.js `execFile`/`exec` with callback: use `promisify(execFile)` or wrap in try/catch (sync throw before spawn = callback never fires = hang). |
| CQ9 | Data | Multi-table mutations wrapped in transactions? FK order respected during delete/create sequences? |
| CQ10 | Data | Nullable values guarded before access? No unsafe `.find()` without null check? No unvalidated `as Type` / `!` non-null assertion? |
| CQ11 | Structure | **File** within its type limit (service 300-450L, controller 300L, component 200L single-responsibility / 300L page-container, hook 250L, util 100L)? **Functions** within limits (public 50L, private 30L, handler 25L, $tx 60L, useEffect 20L)? No deeper than 4 nesting levels? 5 params max? **Inline sub-components or helper closures ≥50 LOC inside a parent component file = violation regardless of total file size — extract to sibling.** **Hard gate: file exceeding 2x the type limit = automatic CQ11 FAIL.** |
| CQ12 | Structure | No magic strings or numbers? No index-based mapping (`row[0]`)? Named constants in use? |
| CQ13 | Hygiene | No dead code (unreachable branches, unused exports)? No TODO without a ticket reference? No stale feature flags (>30 days since full rollout = stale)? No mixed `console.*` and structured logger in same file? **Note: commented-out old implementations and debug leftovers are dead code. Explanatory comments, API examples, and documented workarounds are NOT.** |
| CQ14 | Hygiene | **CRITICAL** — No duplicated logic? (a) block exceeding 10 lines repeated, OR (b) same structural pattern appearing 5+ times, OR (c) **block ≥3 lines repeated 4+ times across files when duplicates target the same module/action (high-fan-out: URL builders, mock factories, query-string helpers), OR (d) `vi.mock`/`jest.mock` for the same module duplicated 10+ times across the test suite — extract to `test-utils/`**? |
| CQ15 | Async | Every async call awaited or explicitly fire-and-forget with `.catch()`? `return await` used inside try/catch? No `await` inside `Promise.all()` argument list? |
| CQ16 | Data | **CONDITIONAL** — Monetary values use exact arithmetic (integer-cents, Decimal.js)? No `toFixed()` during computation? **Scope: actual currency amounts only.** Indices, ratios, scores = N/A. |
| CQ17 | Performance | No sequential `await` in loops where batch or `Promise.all` suffices? No N+1 queries? No `.find()` inside a loop? |
| CQ18 | Data | Multi-store/cross-system writes use a NAMED consistency mechanism — outbox, saga/compensation, two-phase commit, or a documented reconciliation job? The partial-failure path exists and is exercised by a test? A dual-write with no mechanism and no reconciliation = violation. |
| CQ19 | Contract | **CONDITIONAL** — API request AND response shapes validated by runtime schema? No hope-based typing? **Identity validators (`(v: unknown) => v`, bare `as T` after `await res.json()`, untyped `assertRecord`) do NOT satisfy CQ19 — they pass nothing through. Acceptable: Zod / Yup / Valibot parse, hand-written `assertObjectShape({...})` with at least one field check, typed tRPC client (note `// validated by tRPC schema` once per file).** |
| CQ20 | Contract | **CONDITIONAL** — Single canonical source per data point? No dual fields stored independently for the same concept? |
| CQ21 | Concurrency | **CONDITIONAL** — No time-of-check-to-time-of-use races? Mutations idempotent or CAS-protected? Mutating API endpoints safe to retry (idempotency key or CAS guard)? No shared mutable state? |
| CQ22 | Resources | **CONDITIONAL** — All listeners, timers, and observers cleaned up on unmount/destroy? No stale closures in callbacks? |
| CQ23 | Resources | **CONDITIONAL** — Cache entries have TTL or explicit invalidation? No stale-forever entries? Redis `SET` without `EX`/`PX` = violation. In-memory cache without eviction policy = violation. |
| CQ24 | Contract | **CONDITIONAL** — API changes are additive only (new optional fields, new endpoints)? Removing or renaming fields has a deprecation path with migration guide? Breaking changes without versioning or deprecation = violation. |
| CQ25 | Structure | New endpoint/component/service follows existing project patterns? Same naming convention, same file structure, same error handling approach as existing code? "Special snowflake" = violation. |
| CQ26 | Observability | Log statements use structured logger with context (requestId, userId, traceId), not plain `console.log` strings? Every service/controller uses the project's standard logger. |
| CQ27 | Observability | Log levels used correctly? `logger.error` reserved for unrecoverable failures and infrastructure errors, not validation failures or expected business conditions. `logger.warn` for recoverable but unexpected situations. Validation failure logged as `error` = violation. Stack trace logged as `info` = violation. |
| CQ28 | Resilience | **CONDITIONAL** — DB timeout < server timeout < client timeout (deadline shrinks with depth, not inverted)? If code defines timeouts at multiple layers, verify the hierarchy is correct. Inverted timeout hierarchy = violation. |
| CQ29 | Structure | Workspace path alias used for imports ≥3 hops deep when the alias is configured? Aliases must come from the project's actual `tsconfig.compilerOptions.paths` / `jsconfig` / `vite.config.alias` — common patterns are `@/`, `#/`, `~/` but only count those declared in the workspace config. Files mixing `../../../` with a configured alias = violation. No alias configured = N/A. |
| CQ30 | Security | **CONDITIONAL** — CSRF defence present on state-changing endpoints? `SameSite=Lax\|Strict` on the session cookie AND one of: an anti-CSRF token, framework server-side origin verification (`Origin`/`Sec-Fetch-Site` checks — Astro `checkOrigin`, SvelteKit/Next server-action origin checks), or a non-cookie bearer transport? A cookie-authenticated mutation with none of these = violation. |
| CQ31 | Security | **CONDITIONAL** — User input never reaches a dangerous sink unvalidated? (a) filesystem paths resolved + containment-checked (never `normalize`+`startsWith`), (b) subprocess arguments passed as an argv array, never an interpolated shell string, (c) no `pickle`/`yaml.load`/`unserialize` on non-first-party bytes, (d) outbound URLs allowlisted (SSRF, incl. IPv6 and redirect re-validation). Covers CWE-22/77/78/502/918 — none previously gated. |
| CQ32 | Security | **CONDITIONAL** — Supply chain controlled? Lockfile committed, no floating ranges or `latest` on a newly added dependency, and new dependencies checked against an advisory source. |
| CQ33 | Security | **CONDITIONAL** — Cryptographic material handled correctly? Tokens/IDs/nonces from a CSPRNG (`crypto.randomUUID`/`randomBytes`/`secrets`), never `Math.random()`/`Date.now()`; credential hashing via argon2id or bcrypt (cost >= 12), never a bare SHA-*; no bespoke crypto; secrets read from config, never literals in source or a client bundle. |
| CQ34 | Security | **CONDITIONAL** — Authorization complete at BOTH levels? (a) function-level: the handler asserts the caller's role/permission for THIS operation, not just that the caller is authenticated (BFLA); (b) field-level: write payloads are field-allowlisted, never a blanket spread into the ORM (mass assignment / BOPLA). CQ4 covers object/tenant scoping only. |
| CQ35 | Concurrency | **CONDITIONAL** — Cancellation propagated, not merely applied? The ambient cancellation handle (`AbortSignal` / `context.Context` / `CancellationToken` / `CoroutineScope`) is ACCEPTED as a parameter and forwarded to every downstream call — never re-created MID-CHAIN (`context.Background()` or a fresh `AbortController` deep inside a call that was handed one) and never stored in a struct/field. Creating one at an ENTRY POINT — `main`, a request handler, a CLI command, a top-level job — is correct and expected; the violation is a function that RECEIVES a handle and ignores it. Every derived handle is released (`defer cancel()`). A timeout no caller can cancel is not cancellation. |
| CQ36 | Concurrency | **CONDITIONAL** — Every spawned unit of work has a named owner that joins it, aborts it, or documents it as process-lifetime? No `go func()` / `tokio::spawn` / `Task.Run` / `GlobalScope.launch` / `asyncio.create_task` whose handle is dropped (Python: `TaskGroup`, or a module-level set + `add_done_callback`). Fan-out is bounded (`errgroup.SetLimit`, `JoinSet`, `Semaphore`), never an unbounded loop-spawn. (TS/JS: dropped async work is CQ15.) *(stack: go,rust,jvm,dotnet,python — `out-of-scope` on any other stack)* |
| CQ37 | Concurrency | **CONDITIONAL** — Shared mutable state race-free BY CONSTRUCTION (owned by one task, or behind a lock/atomic) AND proven by tooling — `go test -race`, TSan, `-ea` + `@GuardedBy`? Python: `x += 1` on a module global is NOT atomic and free-threaded 3.13+ removes the incidental GIL protection — guard with `threading.Lock`. No lock or guard copied by value (`go vet copylocks`), no `unsafe impl Send/Sync` without a written argument, no lock held across an `await`/`.await`/blocking call. A review opinion is not proof; the race detector is. *(stack: go,rust,jvm,dotnet,python — `out-of-scope` on any other stack)* |
| CQ38 | Resources | **CONDITIONAL** — Deterministic release on EVERY exit path — `defer x.Close()` placed after the error check, try-with-resources, `using`/`await using`, `with`/`async with`, or an RAII guard? HTTP bodies, rows, statements and files enumerated. No `defer` inside an unbounded loop. Cleanup only on the happy path = violation. (TS/JS listener + timer cleanup is CQ22.) *(stack: go,rust,jvm,dotnet,python — `out-of-scope` on any other stack)* |
| CQ39 | Resources | **CONDITIONAL** — Every queue, channel and fan-out bounded? An unbounded producer is CQ6 (unbounded memory) wearing a different hat: bounded channels, `SetLimit`, a semaphore, `BoundedChannelOptions`, or explicit backpressure (`writable.write()` return value honoured, `drain` awaited). Unbounded + a fast producer = OOM under load, not under test. |
| CQ40 | Hygiene | **CONDITIONAL** — The language's meta-linter is configured, pinned, and clean in CI — `golangci-lint` (errcheck/govet/staticcheck/gosec/bodyclose/contextcheck), `clippy -D warnings` + cargo-deny, typescript-eslint type-checked (or Biome/oxlint type-aware), ruff + mypy, ErrorProne + NullAway, `TreatWarningsAsErrors`. A repo that uses a linter but leaves it unpinned, unwired from the CI the repo has, or failing = 0. **A repo with NO linter at all is N/A**, not 0 (live test 2026-11-29: a one-line bug fix scored CQ40=0 because the repo has never had a linter, which no per-change evaluation can repair and which failed every fix in such a repo on a defect outside its diff). The N/A needs the usual evidence: a negative search over the linter configs of the language (`.eslintrc*`, `eslint.config.*`, `biome.json`, `ruff.toml`/`pyproject.toml [tool.ruff]`, `.golangci.*`, `.shellcheckrc`, …), the manifest's `lint` script and the CI workflows, each with its result. A linter config that exists but is not run by a CI the repo HAS is a score of 0, never N/A; a repo with a linter and no CI at all scores on the config alone and notes `ci: not-verified`. Record the repo-level absence ONCE through `backlog-add` (`CQ40-no-linter`), not once per file. Scored on the config + the CI invocation. |
<!-- GATES:END kind=cq-table -->

### Critical Gates (Static)

These are critical whenever applicable. Verify inactive feature preconditions under the CQ applicability protocol below; any active gate scored 0 is FAIL regardless of total:

**CQ3, CQ4, CQ5, CQ6, CQ8, CQ14**

### Critical Gates (Conditional)

A conditional gate is critical **only when its trigger holds**; otherwise it scores as a normal
gate. The triggers are NOT restated here — they live in the `Criticality` column of
`gate-registry.md` as `conditional:<trigger>`, one authoritative copy:

```bash
grep -oE '^\| (CQ[0-9]+) \|[^|]*\| conditional:[^|]*' shared/includes/gate-registry.md
```

Conditional CQ gates as of 2026-08-02: **CQ16, CQ19, CQ20, CQ21, CQ22, CQ23, CQ24, CQ28, and
CQ30-CQ40**. (A hand-copied trigger table lived here until 2026-08-02 and had frozen at CQ28,
so every conditional-critical gate added with the security wave was invisible to any skill
reading this file — the exact drift the registry exists to prevent, which is why this is a
pointer now and not a longer table.)

### CQ Scoring

| Result | Criteria |
|--------|---------|
| PASS | Score >= 86% of applicable AND all active critical gates = 1 |
| CONDITIONAL PASS | Score >= 79% and < 86% of applicable AND all active critical gates = 1 |
| FAIL | Any active critical gate = 0, OR score < 79% of applicable |

`applicable = 40 - count(out-of-scope) - count(N/A)` — a PERCENTAGE, never a fixed denominator.
These thresholds were absolute counts over 29 gates until 2026-08-02; the set has been 40 since
CQ30-CQ40 landed, so `>= 25/29` silently became "62% of the real set" and passed files that
should have failed. Full formula and applicability review: `../../rules/cq-checklist.md`.

### CQ Evidence Format

Every gate scored as 1 requires evidence:

```
CQ[N]=1
  Scope: [what was checked — e.g., "7 Prisma queries in order.service.ts"]
  Evidence: file:function:line — [what satisfies the gate]
  Exceptions: [deliberate exclusions with rationale, or "none"]
```

No evidence = score is 0. Vague claims ("errors handled") are not evidence.

### N/A Abuse Rule

For CQ, `count(N/A) > floor(in_scope / 3)` requires documented independent review of every
inactive feature precondition. Pending review means `INCOMPLETE`; a verified high count can
pass under the normal thresholds. Use the existing CQ auditor only when distinct from the
original scoring author; record both identities/models and the review artifact/run under the
resolved execution policy (a fresh same-model context is not independent). Self-certification
is not independent review. If no distinct reviewer is available, remain INCOMPLETE; do not
start an extra provider loop solely for this threshold.
The full evidence rules live in `../../rules/cq-checklist.md` → "Evidence decides applicability".

**N/A does NOT count as a pass.** It leaves both sides of the ratio:

```
in_scope    = 40 - count(out-of-scope)
denominator = in_scope - count(N/A)
pass_count  = count(score == 1)
```

Zero denominator is `INCOMPLETE`. Missing or unknown evidence is 0/unproven and remains in the
denominator. Code-type labels are review hints; actual features decide applicability. A missing
required protection is a failure, not an inactive feature. Every active critical gate must be 1.
Print all counts, the denominator and applicability review status with the score.

---

## Q1-Q25: Test Quality Gates

<!-- GATES:BEGIN kind=q-table -->
| Gate | Check |
|------|-------|
| Q1 | Every test name describes expected behavior (not "should work")? |
| Q2 | Tests grouped in logical describe blocks? |
| Q3 | Every mock of a state-changing dependency (send, write, charge, enqueue) asserts its call arguments (`CalledWith`), and its negative path asserts it was NOT called? Mocks of pure reads/calculations are N/A: assert the output instead — call-argument dumps for reads catch nothing the output assertion would miss. |
| Q4 | Known-data assertions use exact values (`toEqual`/`toBe`, not `toBeTruthy`)? |
| Q5 | Mocks are typed (not `as any`/`as never`)? Note: `as unknown as ServiceType` is acceptable when no mock factory exists — it avoids `as any` while preserving the target type. Score Q5=1 for `as unknown as X`, Q5=0 only for `as any` or `as never`. |
| Q6 | Mock state is fresh per test (proper `beforeEach`, no shared mutable)? |
| Q7 | **CRITICAL** — Every specified negative behavior in the accepted input domain tested? Enumerate invalid/rejection cases from the contract and implementation: where an error is expected, the error type AND message are asserted — both in one assertion, or in separate assertions or tests of the same rejection path (type in one, message in the other), never a bare "throws"; filtering, sentinel returns, or safe fallbacks assert their exact observable result. The accepted domain comes from runtime entry points, types, documented contract, and callers; an internal typed helper does not owe invented throws for out-of-domain null solely to pass Q7. Untrusted boundaries include HTTP handlers, CLI arguments, file/message deserialization, and their callees before proven runtime validation; cite the call sites and validation when claiming an internal-only domain. Test malformed inputs those boundaries can receive. If there are no feasible negative cases in the full accepted domain, Q7=1 requires an exhaustive contract/branch/caller inventory proving that absence; missing investigation is 0/unproven, never a vacuous pass. |
| Q8 | Null/undefined/empty inputs tested where applicable? |
| Q9 | Repeated setup (3+ tests) extracted to helper/factory? |
| Q10 | No magic values — test data is self-documenting? |
| Q11 | **CRITICAL** — All code branches exercised (if/else, switch, early return)? A branch is control flow in production code: members of a constant table (list, map, enum) are not branches — one in-set and one out-of-set case cover a membership check, and no test per member is owed (constants are NO-TEST-NEEDED). |
| Q12 | Symmetric: every "does X when Y" has "does NOT do X when not-Y"? **For each repeated pattern (auth guard, validation, error), verify every method has it.** |
| Q13 | **CRITICAL** — Tests import the actual production function (not a local copy)? |
| Q14 | Assertions verify behavior, not just that a mock was called? |
| Q15 | **CRITICAL** — Assertions verify content/values, not just counts or shape? |
| Q16 | Cross-cutting isolation: change to A verified not to affect B? |
| Q17 | **CRITICAL** — Assertions verify computed output, not input echo? Expected values from spec/manual calc, not copied from implementation (P-70). |
| Q18 | No flaky test signals? No `Date.now()` without fake timers, no `setTimeout` for timing, no `Math.random()` without seed, no reliance on execution order, no real network calls? |
| Q19 | Tests fully isolated? No shared mutable state between tests (global variables, module-level `let`, database rows without cleanup)? Each test can run independently in any order? |
| Q20 | **CONDITIONAL** — Test level declared and respected? The file states whether it is a small (in-process, no I/O, no sleep), medium, or large test, and stays in that level — no file mixes in-process units with real network, DB, filesystem, or `sleep`. A "unit" test that opens a socket is the flake nobody can reproduce. |
| Q21 | **CONDITIONAL** — Changed production files reach a mutation score >= 70%, or every surviving mutant is triaged as equivalent/arid with a written reason? This is the only gate that measures test STRENGTH rather than test STYLE — coverage says a line ran, a surviving mutant says nothing checked what it did. Its input is chosen by one rule — Candidates: `zuvo/audits/mutation-test-*.json`, excluding `*.report.json` and zero-byte or unparsable files, that cover every audited file: `scope` is `full`, or `scope` is a path and each audited file lies under it, or each audited file is a `files[].path` entry. Among candidates whose `commit` == HEAD (else among all), take the newest by mtime. No candidate → N/A (no mutation artifact covers these files). Read `score_triaged` from it (under `engine: hybrid` that mirrors the NATIVE half — never a blend). Three ways this gate scores `N/A` rather than passing: no candidate covers the changed files (mutation-test was never run here, or only for other files), `plan_completed` is false (truncated plan — a sample is not a score), or `commit` is not HEAD (stale, describing a different tree). Because the LLM engine runs on any supported stack, the gate is in practice ACTIVE for nearly every changed-file audit — `N/A` is the common honest answer, `out-of-scope` the rare one. Runners: StrykerJS (JS/TS), Infection (PHP), mutmut (Python), PIT (JVM), cargo-mutants (Rust), Stryker.NET / Stryker4s. |
| Q22 | **CONDITIONAL** — Every pure/validator unit has at least one property or invariant test over generated inputs, with the seed recorded (fast-check / Hypothesis / proptest / jqwik)? |
| Q23 | **CONDITIONAL** — The request/response contract is verified against a SHARED artifact — a Pact file, or an OpenAPI/JSON-Schema validated on BOTH consumer and provider — rather than a hand-written mock that only proves the mock matches itself? The test-side twin of CQ19. |
| Q24 | **CONDITIONAL** — The suite passes under RANDOMIZED order with the seed logged (`--sequence.shuffle`, `-p randomly`, `go test -shuffle=on`, `MethodOrderer.Random`)? Q18 greps for hazard tokens; this gate proves determinism by construction — it fails the suite Q18 passes when the dependency hides in a shared module-level fixture. |
| Q25 | **CONDITIONAL** — Changed lines reach >= 90% patch coverage with zero new uncovered branches, enforced server-side? Patch coverage gates the diff; project-level coverage lets a large green codebase hide an untested change. |
<!-- GATES:END kind=q-table -->

### Critical Gates

These are always critical. If any scores 0, the evaluation is capped at FIX:

**Q7, Q11, Q13, Q15, Q17**

### Q Scoring

| Result | Criteria |
|--------|---------|
| PASS | Score >= 82% of applicable, all critical gates = 1 |
| FIX | Score >= 53% and < 82% of applicable, all critical gates = 1 |
| REWRITE | Score < 53%, or any critical gate = 0 |

### Q Evidence Format

```
Self-eval: Q1=1 Q2=1 Q3=0 Q4=1 Q5=1 Q6=1 Q7=1 Q8=0 Q9=1 Q10=1 Q11=1 Q12=0 Q13=1 Q14=1 Q15=1 Q16=1 Q17=1 Q18=1 Q19=1
  Score: 84% of applicable → PASS | Critical gate: Q7=1 Q11=1 Q13=1 Q15=1 Q17=1 → PASS
```

---

## Fix-First Rule

When a gate violation is found during evaluation:

1. Can you fix it in under 5 minutes? If yes, fix it now and re-score as 1.
2. Is it a critical gate violation? If yes, fix it now regardless of time.
3. Otherwise, score as 0 and note what needs fixing. If it is not fixed in this session, record it with `~/.zuvo/backlog-add --repo "$R" --class <C> --conf <N> --source <skill> --file "$F" --line <n> [--anchor "$A"] --title "$T"` (one call per finding; `--anchor "$A"` only for BUG, SEC or DATA; `backlog-protocol.md` "Filing from a skill", **Generic write**; `<skill>` is the calling skill, `<C>` is `CQ`, or `BUG` when it names an input and the wrong output; a violation of the whole file, with no single line, uses the whole-file rule (`--line 1`, title "Whole file: …", no `--anchor` unless BUG, SEC or DATA; "The location rule", **whole-file**); assign `"$R"`, `"$F"` and `"$T"` before the call, and `"$A"` only when you pass `--anchor`, as "Free text goes through a variable" in that section says; an empty value you pass is a bug, and `backlog-add` refuses a missing required field (`REFUSED missing-field:<f>`)). The helper decides whether it reaches `memory/backlog.md` or only the findings ledger; report the B- or F-id it prints. A finding still not persisted is listed under `NOT PERSISTED (<reason>)`, never appended by hand.

Adding a WHERE clause, null guard, try/catch, or type annotation is never "out of scope."
