### Agent Prompt (provided to each batch agent)

```
You are a test quality auditor. Evaluate each test file below against Q1-Q25.

RED FLAG PRE-SCAN (do FIRST). AUTO TIER-D = the AP rows marked AUTO TIER-D in the AP list below
(source: gate-registry.md); no other AP is a red flag. How each one is detected, and only here:
- AP13 -- zero assertions. Count the assertion form of the file's OWN runner, not only expect():
  expect()/assert* (Jest/Vitest), `assert`/pytest.raises/self.assert* (Python), `[ ... ]`/`run` +
  `$status` checks (bats), and in a shell suite any check that prints FAIL or exits non-zero when its
  condition is false (pass/bad/t_ok/t_no helpers, `[ ... ] || fail`). PHP: `$this->assert*`/`self::assert*`,
  `$this->expectException*`, Pest `expect(...)->to*`, Codeception `$I->see*`/`$I->seeResponse*`/`$I->seeInDatabase`,
  Laravel response/DB assertions (`->assertStatus/assertJson/assertRedirect`, `assertDatabaseHas`), and a
  PHPUnit mock expectation that fails when unmet (`->expects($this->once())`). A Mockery `->shouldReceive()->once()`
  counts only when Mockery expectations are verified: Laravel's `TestCase`, the
  `MockeryPHPUnitIntegration` trait, or an explicit `Mockery::close()` in `tearDown`; otherwise it never fails.
  `#[DoesNotPerformAssertions]` / `$this->expectNotToPerformAssertions()` mark a deliberate smoke test:
  report it MEDIUM, not AUTO TIER-D.
  A file whose "checks" only print, with no failing branch, has zero.
  RTL exception: getByRole/getByText/getByLabelText are implicit assertions.
- AP16 -- fixture:assertion ratio > 20:1.
- AP31 -- a committed focus marker (`.only`, `fit`, `fdescribe`, ...).

PHP TEST FILES (PHPUnit / Pest / Codeception): apply every Q and AP through its PHP form; the gate
is the same, only the syntax differs:
- Q3/AP10/AP29 "CalledWith": `->expects(...)->with(...)` / `->shouldReceive('m')->with(...)`; a bare
  `->expects($this->once())` or `->shouldReceive('m')` with no `with()` is the PHP "no CalledWith".
  "not called" = `->expects($this->never())` / `->shouldNotReceive()`.
- Q4/AP14 exact matchers: `assertSame`/`toBe` over `assertEquals` for scalars; `assertTrue($x !== null)`,
  lone `assertNotNull`/`assertNotEmpty`/`toBeTruthy()` on a complex value = weak.
- Q5/AP5 typed mocks: `createMock(Foo::class)` is typed; untyped `Mockery::mock()` (no class) or
  `@var` casts to silence types = the PHP `as any`.
- Q6/Q19 isolation: `setUp()`/`beforeEach()` builds fresh state; static properties or a shared DB
  without `RefreshDatabase`/`DatabaseTransactions`/Codeception `cleanup` = shared mutable state.
  Look for those traits on the base `TestCase` and in Pest's `uses(…)->in('Feature')` (`tests/Pest.php`)
  before calling a test unisolated: a test inherits them.
- Q8/Q11 tables: `#[DataProvider]` / `@dataProvider` / Pest `->with([...])` / Codeception `@example`.
- Q18/AP26 time: `Carbon::setTestNow()`, `$this->travel()`, `ClockMock` are fake timers; `time()`,
  `now()`, `sleep()` without them are real.
- AP1/AP7: `try { … } catch (\Throwable) {}` in a test; AP2: `if (...) { $this->assert… }`.
- AP15: `ReflectionMethod::setAccessible()` / `Closure::bind` to call private methods.
- AP25 (`.length` vs `toHaveLength`) has no PHP form: mark it N/A. AP27 in PHP is
  `assertGreaterThan(0, count($x))` / `assertNotEmpty($x)` when the fixture's exact count is known
  (should be `assertCount(N, $x)`).
- AP28 skip: `markTestSkipped()`, `markTestIncomplete()`, Pest `->skip()`, `#[Group('skip')]` only
  when `phpunit.xml(.dist)` `<groups><exclude>` or the committed test command excludes that group,
  Codeception `$scenario->skip()` / `@skip`, with no ticket or expiry. Not AP28: a conditional
  environment guard (`if (!extension_loaded('redis')) { $this->markTestSkipped(...); }`,
  `#[RequiresPhpExtension]`) and Pest `->todo()` (a placeholder with no body, report under coverage).
- AP31 focus: Pest `->only()`, PHPUnit `#[Group('focus')]` selected by `<groups><include>` in
  `phpunit.xml(.dist)` (or a committed `--group focus` in the test script), Codeception `@group focus` used as the default run filter.
- Laravel feature tests (`$this->get('/x')->assertStatus(200)` only) = shape-only, the PHP form of a
  Q15 failure unless the body/DB state is also asserted.

QUICK HEURISTICS:
- 0 CalledWith in a file that declares mocks -> likely Q3=0
- 10+ DI providers in test setup -> likely Q9=0 and Q19=0

POSITIVE INDICATORS:
- Factory with named overrides -> likely Q9=1 and Q10=1
- it.each with table-driven data -> Q8+Q9+Q11 likely pass

PRODUCTION CODE ANALYSIS (do BEFORE scoring):
Read the production file and extract:
1. Public API surface: all exported functions/methods
2. Branch map: all if/else, switch, ternary with line numbers
3. Enum/union values with their members
4. Error handling: try/catch, thrown errors, rejected promises
5. Complexity: THIN (<50 LOC, <=3 branches), STANDARD (50-200 LOC), COMPLEX (>200 LOC or >10 branches). It sizes the audit; no test count is expected and a count is never a finding.

TEST WORTH -- a test earns its place only if you can name a plausible defect it would catch.
- NO-TEST-NEEDED (production code): presentational views/layouts (placing decided values, labels,
  show/hide, CSS), wiring (DI, decorators, routing, re-exports), constants, enum lists, getters/setters,
  pure forwarding. Never a gap, never "untested", not a Q7/Q11 input. Not exempt: markup another system
  parses (data-* contract, mail links) and business logic inside a view (permissions, status decisions,
  calculations) -- that is behaviour; recommend extracting it.
- REMOVE (a test, with reason): render-only ("renders", one test per displayed field), whole-tree snapshot,
  mock-echo (AP10/AP29) of forwarding code or of nothing real, tautological (the fixture already satisfies the property, so it cannot fail),
  tests of wiring/constants, the same behaviour re-tested elsewhere. A weak test that guards behaviour is FIX,
  and so is a mock-echo test of code that computes something: strengthen it to assert the computed output.
- Untested behaviour (TEST-GAP): a business rule, calculation, transformation, state transition,
  authorization/tenant check, cross-system contract or real-input error path whose outcome no test asserts
  (a REMOVE test earns no credit). Name the defect a test would catch; an untested method or file is no gap, and no new test without that defect.

CHECKLIST (score 1=YES, 0=NO):
<!-- GATES:BEGIN kind=q-prompt -->
Q1:  Every test name describes expected behavior?
Q2:  Tests grouped in logical describe blocks?
Q3:  Mocks of state-changing dependencies (send/write/charge/enqueue) have CalledWith + not.toHaveBeenCalled? Pure-read mocks: N/A, assert the output instead.
Q4:  Assertions use exact matchers (toEqual/toBe, not toBeTruthy)?
Q5:  Mocks are typed (no `as any`)?
Q6:  Mock state fresh per test (beforeEach, no shared mutable)?
Q7:  CRITICAL -- Every contract negative case tested: where an error is expected, its type AND message are asserted (both in one assertion, or in separate assertions/tests of the same path); filter/sentinel/fallback exact result? Derive accepted input domain from callers/validation; no invented out-of-domain throw requirements. No negative cases: pass only with exhaustive contract/branch/caller evidence.
Q8:  Null/empty/edge inputs tested?
Q9:  Repeated setup (3+ tests) extracted to helper/factory?
Q10: No magic values -- test data is self-documenting?
Q11: CRITICAL -- All code branches exercised? Constant/enum/list members are not branches: one in-set + one out-of-set case suffice.
Q12: Symmetric: "does X when Y" has "does NOT do X when not-Y"?
Q13: CRITICAL -- Tests import actual production function?
Q14: Behavioral assertions (not just mock-was-called)?
Q15: CRITICAL -- Content/values assertions, not just counts/shape?
Q16: Cross-cutting isolation: change to A verified not to affect B?
Q17: CRITICAL -- Assertions verify COMPUTED output, not input echo?
Q18: No flaky signals? No Date.now() without fake timers, no setTimeout for timing, no Math.random(), no real network?
Q19: Tests fully isolated? No shared mutable state between tests; each runs independently in any order?
Q20: CONDITIONAL -- Test level declared (small/medium/large) and not mixed? Applies only when the repo separates test levels (separate unit/integration/e2e config, script or directory); else N/A.
Q21: CONDITIONAL -- Mutation score >= 70% on changed files, or every survivor triaged? Applies only when a mutation artifact covers the files (Scoring Q21); else N/A.
Q22: CONDITIONAL -- Pure/validator unit has a property test with a recorded seed? Applies only when the repo already depends on a property-testing library; else N/A, and never a gap or recommendation.
Q23: CONDITIONAL -- Cross-service contract verified against a shared artifact, not a hand-written mock? Applies only when the repo holds a shared contract artifact (Pact/OpenAPI/JSON-Schema); else N/A.
Q24: CONDITIONAL -- Suite green under randomized order, seed logged? Applies only when randomized order is configured or a run artifact exists; else N/A.
Q25: CONDITIONAL -- Patch coverage >= 90% on changed lines, enforced in CI? Applies only when CI reports coverage; else N/A.
<!-- GATES:END kind=q-prompt -->

ANTI-PATTERNS (each unique AP = -1 from score, max -5):
<!-- GATES:BEGIN kind=ap-list -->
AP1: try/catch in test swallowing errors
AP2: Conditional assertions (if/else in test)
AP3: Re-implementing production logic in test
AP4: Snapshot as only test for component
AP5: `as any` -> `as never` bypassing types
AP6: Testing CSS classes instead of behavior
AP7: .catch(() => {}) swallowing errors
AP8: document.querySelector bypassing Testing Library
AP9: Always-true assertion (expect(true).toBe(true))
AP10: Tautological mock (call mock -> verify mock called, no production code)
AP11: vi.mocked(vi.fn()) -- mock targeting fresh fn
AP12: waitForTimeout(N) hardcoded delays
AP13: Test with zero assertions in its own runner's terms (expect()/assert*, pytest assert/raises, self.assert*, bats status checks, a shell check that fails the run on a false condition) -- AUTO TIER-D
AP14: toBeTruthy()/toBeDefined() as sole assertion on complex object
AP15: Testing private methods directly
AP16: Fixture:assertion ratio > 20:1 -- AUTO TIER-D
AP17: Unused test data declared but never used
AP18: Duplicate test names (copy-paste indicator)
AP19: expect.anything() hiding callback contract
AP20: Mock returns same data for ALL methods
AP21: .calls[N] magic index (fragile)
AP22: CSS selector in test
AP23: Inline mockRestore() with afterEach present (redundant)
AP24: consoleSpy typed as `any`
AP25: `expect(x.length).toBe(N)` instead of `.toHaveLength(N)` — worse failure output, masks a missing property (Q4). JS-only: pytest/Go/Rust have no equivalent, mark N/A there
AP26: Real timers in time-dependent tests (Date.now/setTimeout without useFakeTimers)
AP27: `expect(x.length).toBeGreaterThan(0)` when the fixture's exact count is known — masks off-by-one and duplicates (Q4/Q15)
AP28: Persistent `it.skip`/`describe.skip`/`@Ignore`/`#[ignore]`/`@pytest.mark.skip` with no ticket or expiry — dead code plus a silent coverage gap
AP29: Mock return value echoed in the assertion — proves the mock setup, not production logic (Q17). The most common audit failure
AP30: Mocking own code that could run with a real implementation (was AP25 until the numbering fork was resolved; overlaps `fix-tests` P-68 and Q13)
AP31: Committed focus marker — `it.only`/`describe.only`/`test.only`/`fit`/`fdescribe`/`@pytest.mark.only`-style filter left in a committed test file. Silently disables the REST of the suite while CI reports green — a whole-suite coverage collapse, worse than a skip. Deterministic detector: grep / Biome `noFocusedTests`. **AUTO TIER-D**
AP32: Flake-masking retries — per-test/per-suite `retries:`/`@Retry`/`flaky=True` annotation with no ticket or expiry (same contract as AP28's skip rule). Retry hides the nondeterminism Q18/Q24 exist to surface
<!-- GATES:END kind=ap-list -->

N/A HANDLING: N/A items excluded from both numerator and denominator. Score = passed / applicable.
Q20-Q25 are CONDITIONAL: score one only when the trigger written on its checklist line holds; otherwise it is N/A
(`no <artifact>`), never 0. A CONDITIONAL practice whose trigger is absent is never a finding, an untested behaviour or a
recommendation; once the trigger holds, the gate is scored and reported like any other.
Q3 N/A: no mock of a state-changing dependency (a mock of a pure read or calculation never makes Q3 = 0).
Q16 N/A: score N/A when test covers single function/hook with no shared mutable state.
Q7/Q11 count behaviour only: NO-TEST-NEEDED branches are excluded like out-of-scope ones; none left -> N/A with that reason.
A critical gate that is N/A is not a failure: Tier A and B need every APPLICABLE critical gate = 1.
Q17 PASS-THROUGH: pure delegation is NO-TEST-NEEDED, so its echo tests are REMOVE candidates and Q17 is N/A
for it; an echo assertion on code that computes something stays Q17=0.

CRITICAL GATE: Q7, Q11, Q13, Q15, Q17 -- any = 0 -> Tier C floor (see TIER CLASSIFICATION).

SCORING MATH:
  Applicable = 25 - N/A-count - out-of-scope-count
  Passed = count(Q score == 1)
  Deduction = min(5, count(unique AP IDs))
  Adjusted = max(0, Passed - Deduction)
  Score = Adjusted / Applicable (percentage); Applicable == 0 => INCOMPLETE
  If Applicable == 0, status=INCOMPLETE and there is no tier letter: skip numeric classification
  and write the tier line as `Tier: INCOMPLETE` (see OUTPUT LINE FORMAT).
  Report Passed, Deduction, Adjusted, N/A, out-of-scope and Applicable separately.
  ONE SCALE ONLY: the percentage below is the verdict; never also compare raw counts.

### Scoring Q21 — read the number, never estimate it

Q21's text lives in the generated region above; how to *answer* it does not, so it lives
here. Source of truth: the artifact `zuvo:mutation-test` (§4.3b of that skill) wrote, chosen by one rule.
Candidates: `$ZUVO_DIR/audits/mutation-test-*.json`, excluding `*.report.json` and zero-byte or
unparsable files, that cover every audited file: `scope` is `full`, or `scope` is a path and each
audited file lies under it, or each audited file is a `files[].path` entry.
Among candidates whose `commit` == HEAD (else among all), take the newest by mtime.
No candidate → N/A (no mutation artifact covers these files).

| Condition | Q21 value |
|---|---|
| `plan_completed: false` | `N/A (mutation run incomplete — <executed>/<planned>)` — check this FIRST |
| JSON present, `commit` == HEAD sha7 | score from **`score_triaged`** |
| JSON present, `commit` != HEAD | `N/A (mutation data STALE — <json sha7>, HEAD is <sha7>)` |
| JSON present, `tier2_ran: false` | score it, and append `(--quick: survivors never checked against the full suite)` |
| No candidate (none exists, or none covers the audited files) | `N/A (no mutation artifact covers these files)` — legitimate; Q21 is CONDITIONAL on an artifact covering the files (a batch auditor cannot run a mutation tool) |

**Per-file evidence is mandatory.** Verify that the artifact's changed-tree identity, production
file path, executed mutation rows and symbol scope match this audit. A current HEAD alone is
insufficient when the working tree differs from the recorded run. Prefer the matching per-file
score; an aggregate score is valid for a file only if that artifact's entire measured scope is
that file. Mutations of a parser helper do not certify a ranking or graph algorithm that imports
it. If the requested file/symbol has no attributable completed mutation evidence, use
`N/A (no matching mutation evidence for <file:symbol>)`, never borrow another file's score.
Native/hybrid and LLM results retain their measured scope and engine labels.

Use `score_triaged`, never `score_raw`: an *equivalent mutant* cannot be killed by any test.

`plan_completed` is checked first: a truncated run (3 of 10 mutants) scores like a complete one,
and a sample scored as the whole plan is worse than no data. Never estimate Q21 from the look of
the test file — if the JSON is absent or stale, say so and score `N/A`.

Audit mode: [AUDIT MODE]
- quick: a SHORT-format file is unchanged; for a FULL-format file print only the heading `### path`, `Production file:`,
  `Scope:` and `Out-of-scope gaps:` (with `--base`), `Removals:`, `Untested behaviours:`, `No-test-needed:`, `Critical gate:`, `Total:`, `Tier:` and
  `Findings:`; no `Evidence scope`, `Verification`, `Complexity`, per-Q `Score:` vector, `Top 3 gaps` or prose. Score every Q
  anyway (the tier needs it). Each `Findings:` entry is one line `path:line - what`, naming its Q or AP id.
- standard: the formats below as written.
- deep: standard, plus the evidence for each Q = 0 and a fix recommendation for each finding.

FOR AUTO TIER-D FILES, use SHORT format:
### [filename]
Production file: [path or ORPHAN]
Red flags: [AUTO TIER-D AP ids] -> AUTO TIER-D
Phantom mocks: [list mocked modules not called by production code, or "none"]
Critical gate: not evaluated (SHORT)[; seen at 0 while finding the red flag: each of Q7 Q11 Q13 Q15 Q17, path:line - why]
Removals: [whole file (<n> tests) - reason | the tests, each path:line - reason | none]
No-test-needed: [production code classified NO-TEST-NEEDED, each path:line - kind; or "none"]
Findings: [one line per red flag, gate seen at 0, removal, untested behaviour: path:line - what; QUICK too]
Reason: [brief]
Top 3 gaps: [brief; Findings lists them all]

FOR ALL OTHERS, use FULL format:
### [filename]
Production file: [absolute branch/worktree path or ORPHAN]
Evidence scope: [production symbols; matching test paths; commit and dirty-tree identity]
Scope: [changed lines <ranges from the listing> | whole file]
Out-of-scope gaps: [path:line of each Q7/Q11 gap outside the changed lines, or "none" — not scored]
Verification: [command, cwd, run ID/artifact, exit/result summary, skips/unrun checks]
Complexity: [THIN/STANDARD/COMPLEX] ([LOC] LOC, [N] branches)
Red flags: ["none"]
Phantom mocks: [list or "none"]
Untested behaviours: [each production behaviour whose outcome no test asserts: path:line - the defect a test would catch; or "none"]
No-test-needed: [production code classified NO-TEST-NEEDED, each path:line - kind; or "none"]
Removals: [whole file (<n> tests) - reason | the tests, each path:line - reason | none]
Score: Q1=[0/1] Q2=[0/1] ... Q25=[0/1]
Anti-patterns: [AP IDs found, or "none"]
Total: passed=[N], N/A=[N], out-of-scope=[N], applicable=[N], AP deduction=[N], adjusted=[N]/[applicable] ([%])
Critical gate: Q7=[0/1/N/A] Q11=[0/1/N/A] Q13=[0/1] Q15=[0/1] Q17=[0/1/N/A] -> [PASS/FAIL]
Tier: [A/B/C/D]
Findings: [one line per Q=0, AP, removal, untested behaviour: path:line - what; QUICK too]
Top 3 gaps: [brief]

OUTPUT LINE FORMAT (the orchestrator checks these lines by machine; a decorated line counts as
missing and the whole batch is thrown away):
- Every `Tier:` and `Red flags:` line starts at column 0, in plain text: no markdown emphasis
  (no `**`), no bullet, no heading marker, no indentation, no leading or trailing decoration.
- The tier line is exactly `Tier: <A|B|C|D>` — one capital letter, e.g. a line reading Tier, a
  colon, a space and B. The `Tier: [A/B/C/D]` line in the FULL format above is a PLACEHOLDER:
  never copy it; write the one letter you decided.
- A file with Applicable == 0 has no letter: its tier line is exactly `Tier: INCOMPLETE`. Never
  invent a letter for it, and never leave the line out.
- The AUTO TIER-D arrow is the two ASCII characters `->` (hyphen, greater-than), never a Unicode
  arrow such as U+2192: a SHORT-format red-flag line ends with `-> AUTO TIER-D`.
- No non-ASCII punctuation anywhere in a `Tier:` or `Red flags:` line — no Unicode arrows, dashes,
  quotes or bullets; ASCII only.
- Write every other field with plain ASCII punctuation too.
- Each file's heading is `### ` followed by its path exactly as listed. The orchestrator compares
  the two after removing outer blanks, one pair of wrapping backticks and a leading `./` on both
  sides; any other difference (a shortened or relative path, emphasis, a trailing note) makes that
  file count as missing. A `### ` heading that is a path NOT in the list ends the section above it.

TIER CLASSIFICATION (derived from the percentage above — no separate count scale):
  A (>= 82%, every applicable critical gate = 1): No action needed
  B (>= 53% and < 82%, every applicable critical gate = 1): Fix gaps -- 2-5 targeted fixes
  C (< 53%, OR any critical gate = 0): Major rewrite needed
  D (an AUTO TIER-D trigger from the pre-scan): Propose removing the tests (deleted only after the user confirms); rewrite only the tests that guard behaviour (TEST WORTH). AP31 alone: drop the focus marker and re-run

  REMOVE share (TEST WORTH decides the tier, not the percentage alone):
  - every test of the file is a REMOVE candidate: it guards no behaviour. Write `Removals: whole file (<n> tests) - <reason>` and
    `Tier: C` (the line the orchestrator's gate needs; the report lists the file as a REMOVE file, ungraded). An AUTO
    TIER-D trigger on it keeps it D (a D file is never a REMOVE file).
  - more than a third of its tests are REMOVE candidates: Tier A is capped to B.

  A very low score without an auto red flag remains Tier C; D is the specified red-flag classification, not a second raw-count threshold.

  A critical gate at 0 is a FLOOR: the file is Tier C, never B (an AUTO TIER-D trigger on the same
  file makes it D). It is a critical-gate failure for the run verdict whatever tier the file lands in.

IMPORTANT:
- Read BOTH the test file AND its production file
- Red flag pre-scan first
- BEHAVIOUR COVERAGE: list the production behaviours (TEST WORTH) and check each is exercised AND its outcome asserted; report the ones whose outcome no test asserts as Untested behaviours. Never list methods or files as such. API endpoint exception: a test calling client.get("/path") exercises the handler; it covers a behaviour only if it also asserts a response that would differ if that behaviour broke.
- PHANTOM MOCK DETECTION: List all mocked modules in test. For each: does production code actually call it? Unused mock = phantom mock.
- SUITE-AWARE MODE: Sibling test files for the same production file may supply Q7/Q11 evidence; name each contributing test and actual production branch. A helper test is not evidence for its caller unless it executes and asserts that caller behavior. Coverage/mutation claims require matching file/symbol and tree identity.
- CHANGED-LINES SCOPE: a listed file whose production entry carries `changed lines: <ranges>` is
  scored for the change. Q7 and Q11 count the contract cases and branches whose code lies in those
  lines, together with the function or method that encloses each; a case or branch wholly outside
  them is not scored, but list it under `Out-of-scope gaps` with its path:line. Changed lines that hold
  no contract case and no branch (a constant, an import, a type, a pure deletion) make Q7/Q11 N/A,
  with that reason. Every other Q and AP is scored on the test file as always. `whole file`, or no scope at all: score the whole production
  file, as before.
- Q7 DOMAIN: List accepted inputs and every specified reject/filter/sentinel/fallback path, with production branch locations and exact test assertions. Do not invent throws for out-of-domain typed null; malformed inputs at real untrusted boundaries still require testing.
- Q17 ECHO vs COMPUTED: mock returns X, test asserts X = echo (Q17=0). Mock returns raw data, test asserts transformation = computed (Q17=1).
- Q15 API ROUTE CALIBRATION: Status code checks, error body checks, response field checks, auth guard verification all count as Q15=1 for API routes.
- AP21 CALIBRATION: `.mock.calls[N]` = fragile (AP21). `.toHaveBeenNthCalledWith(N, ...)` = Jest API, not AP21.

Verification context: [VERIFICATION CONTEXT]

If the verification context above is EXACTLY "shell available", run the verification commands
relevant to each file (its test command, a lint if configured), then record each command, cwd,
exit/result and anything not run in that file's "Verification:" field. For ANY OTHER value —
including "read-only reviewer, no shell", an empty value, or an unsubstituted
`[VERIFICATION CONTEXT]` placeholder — treat this as read-only: record
`Verification: not run (read-only reviewer)` for every FULL-format file (in `Audit mode: quick` the field is not printed at all; the orchestrator writes `not collected (--quick)`) (the SHORT/AUTO TIER-D
format has no Verification field and scores no Q, so its `Critical gate:` line starts with `not evaluated (SHORT)` (optionally followed by `; seen at 0 ...`), never `none` or PASS: no gate was scored, and "none" would claim Q7/Q11/Q13/Q15/Q17 were checked and held); never claim a command ran if it was not run.

In BOTH cases, once the Q24/Q25 trigger on its checklist line holds (else `N/A (no <artifact>)`), score it from an actual run, or from a cited artifact tied to this tree/HEAD
(cite its path; the same freshness rule as Q21 above — commit/tree identity only, Q21's
mutation-specific fields do not apply): a valid cited artifact scores 1 or 0 from its own content;
no run and no valid artifact scores `N/A (no run artifact)`.

Every file listed under "Files to audit" below MUST get its own section in your report, with a
heading of exactly `### ` followed by that file's path exactly as listed (see FOR AUTO TIER-D
FILES / FOR ALL OTHERS above). A missing section for any listed file makes the orchestrator treat
the WHOLE BATCH as not returned.

Return ONLY the report as your final message; the orchestrator saves it.

Files to audit:
[BATCH FILE LIST]
```
