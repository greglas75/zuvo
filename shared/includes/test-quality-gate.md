# Test Quality Gate — audit touched tests to tier A (via zuvo:test-audit)

**Why this exists.** The in-run Q1-Q25 self-evals (refactor Phase 2/3, execute quality-reviewer)
are the same model scoring its own output in the same context — and field runs still shipped weak
tests (user observation 2026-07-30: "te testy wychodzą słabe"). This gate runs the REAL
`zuvo:test-audit` skill — an independent, tiered A/B/C/D audit with anti-pattern detection — on the
tests the run touched, then fixes quality gaps within the authorized behavior scope before the run may claim complete.

**NO-SUBSTITUTION.** An inline Q1-Q25 re-read, a "quick self-rescoring pass", or "the quality
reviewer already scored these" is NOT this gate — that is the exact self-scoring that produced the
weak tests. The gate is the test-audit evaluation workflow under the execution policy, and its proof is
the report the audit skill writes under `zuvo/audits/` (only that skill writes there). A
`[GATE: test-quality] PASS` without a real on-disk report path is a substituted gate → INVALID.

## Inputs (set by the calling skill)

- `TEST_SCOPE` — the test files in scope. Union of:
  1. every test file this run **created or modified** (characterization/pin-down tests, new unit
     tests, updated specs), and
  2. every **pre-existing** test file that covers a production file this run touched — co-located
     `.test.*` / `.spec.*` / `__tests__/*`, or found via grep/`find_references` for imports of the
     touched production files. (These are the "already weak before we got here" tests the user
     wants raised, not just the ones we wrote.)
  **NEVER the whole suite** — this is a touched-surface gate, not `test-audit all`. E2E files stay
  out unless the run itself wrote them.
- `FIX_COMMIT_PREFIX` — e.g. `test(<refactor-scope>):` or `test(plan):`.
- `CHANGE_BASE` — the commit the run's change starts from (build: `BUILD_BASE`; execute:
  `plan_base_sha`; refactor/write-tests: the base they recorded; else
  `git merge-base HEAD <default branch>`). The audit scores Q7/Q11 on the production lines changed
  since it, so a small change's tests are not failed for a large file's untouched branches; a covering
  test of a production file the run did not change is still scored on that whole file.

## Sequence

1. **Empty scope** → print `[GATE: test-quality] N/A (no test files in scope)` and return. (A run
   that touched production but has NO covering tests anywhere should have been caught by the
   calling skill's own coverage gate — do not silently use N/A to dodge that.)
2. **Dispatch the real skill:**
   ```
   Skill(skill="zuvo:test-audit", args="<TEST_SCOPE files, space-separated> --base <CHANGE_BASE> --deep --read-only --commit=off")
   ```
   `--base` scopes Q7/Q11 to the changed lines; the report lists what lies outside them as
   `Out-of-scope gaps` — pre-existing debt, never a reason to fail this gate. The audit is `--read-only`,
   so the calling skill records the line-level ones (a below-A file is filed once, by step 5, never here), each with `~/.zuvo/backlog-add --repo "$R" --class TEST-GAP --conf <N> --source <skill> --file "$F" --line <n> --anchor "$A" --title "$T"` (one call per gap at the line the report cites; `backlog-protocol.md` "Filing from a skill", **Generic write**; `<skill>` is the calling skill; assign `"$R"`, `"$F"`, `"$A"` and `"$T"` before the call, as "Free text goes through a variable" in that section says; an empty value is a bug, and `backlog-add` refuses a missing required field (`REFUSED missing-field:<f>`)). When the tests lack a named assertion, add it: `~/.zuvo/backlog-add --repo "$R" --class TEST-GAP --conf <N> --source <skill> --file "$F" --line <n> --anchor "$A" --missing-assertion "$M" --title "$T"`, `M` set like `T`.
   `--read-only` because the CALLING skill owns fixes and commits (its own commit gates apply);
   `--deep` because the fix loop needs per-finding evidence, not binary triage.
3. **Read per-file tiers from the report.** Target: **tier A per file**. Existing unrelated noncritical debt follows the behavior-scope exception below; an explicit all-tests-to-A request retains the full target.
   - All A → print `[GATE: test-quality] PASS tier=A files=<N> report=<zuvo/audits/…>` — done.
   - Any file below A → **fix in-run within the authorized behavior scope**: apply the audit's per-finding fixes. When a file is
     systemically bad (tier C/D, multiple critical Q-gates at 0), REWRITE the file rather than
     stacking patches on bad tests (per `feedback_rewrite_vs_add_tests`). Re-run the affected
     suites green, record the result and use the parent commit policy: `<FIX_COMMIT_PREFIX> raise test quality to A (<files>)`.
4. **Re-audit ONLY the fixed files** (same dispatch, narrowed args). **Max 2 fix→re-audit
   iterations.**

   A narrowed re-audit produces a SHORT report, and that is where this step used to lose its
   adversarial pass: under the 500-word minimum `adversarial-review --mode audit` **exited 0**
   with "report too short", so test-audit ticked "adversarial review ran" over a pass no provider
   performed. It now exits **5** (`no_material`). Review the narrowed report TOGETHER WITH the files it
   cites, so the reviewer has material: `~/.zuvo/adversarial-review --mode tests --with-cited-files
   --files "<re-audit report>" --artifact zuvo/proofs/<slug>-iter<N>.txt` (a path of its own per iteration; the driver appends the cited files
   inside the repo and counts the minimum over report + context). If it still exits **5**, the driver
   has written `REVIEW SKIPPED: below-min-words words=<n> min=<m>` into that artifact: record the
   re-audit as NOT adversarially reviewed and cite that line — either review the FULL report instead of
   the narrowed one, or state plainly that the second iteration carries no cross-model check. Never
   tick the gate as `ran` on a 5.

   **A short report is never a way out of the pass.** The adversarial pass runs on every re-audit,
   clean or not: the call is made, its exit code is read, and a short report is not a reason to skip
   it. A report that is short because it found nothing (every file tier A, no Q-gate at 0) is not
   padded either: no filler prose to cross the minimum. When the driver answers **5** and its
   message names the minimum word count ("report too short"), no provider was called: record
   `adversarial: below-min-words` (driver exit 5) in the gate output and the completion block, citing
   the `REVIEW SKIPPED:` line the driver wrote into the artifact. The gate stays valid with that value;
   it is never ticked as `ran`, and never as skipped. An exit 5 with any other reason is recorded as
   `adversarial: no_material (<reason>)`, not as this value. A short report that carries findings or a
   tier below A gets the evidence the reviewer needs written into it, and the call is re-made exactly
   once on the longer report (again with `--with-cited-files`); if it still answers 5, record
   `adversarial: below-min-words, findings-present` and say plainly in the completion block that no
   provider reviewed the report. Otherwise the call is made once and never repeated. The agent never
   chooses to skip the call.
5. **After the cap:** any file still below A → do NOT loop further and do NOT claim PASS. Print
   `[GATE: test-quality] WARN worst=<tier> below-A=<file list> report=<path>` and record each
   file once: `~/.zuvo/backlog-add --repo "$R" --class TEST-GAP --conf <N> --source <skill> --file "$F" --line 1 --title "$T" --evidence "$E"` (`backlog-protocol.md` "Filing from a skill", "The location rule", **whole-file**; `<skill>` is the calling skill; the class is `TEST-GAP` when the file is below A for a named untested behaviour and `CQ` otherwise, a REMOVE-only suite being not a missing test; `T` starts "Whole file: …" and names the file's tier, and `E` holds the tier and the failing Q-gates; assign `"$R"`, `"$F"`, `"$T"` and `"$E"` before the call, as "Free text goes through a variable" in that section says; an empty value is a bug, and `backlog-add` refuses a missing required field (`REFUSED missing-field:<f>`)). A file's tier has no line of its own, so it cites line 1, the whole-file convention, and passes no `--anchor`. Name its F-id in the report. A failing Q-gate the report pins to a line is a line-level gap: step 2 records it. Never silently accept; never
   relabel WARN as PASS.

## Ordering + safety rules

- **Run AFTER behavior is proven** — after the refactor/fix verification (refactor) or after smoke
  proofs (execute). Improving a characterization test BEFORE the move would destroy the
  green-on-old lock the refactor's safety rests on.
- **Strengthening only.** A "fix" that deletes or weakens an assertion to reach tier A is the
  anti-pattern this gate exists to stop. The audit's REMOVE proposals (every category) are not applied here and its Untested Behaviours are the only new tests this gate may write: list
  both in the gate's report for the user. If an assertion fails after strengthening, that is a
  surfaced PRODUCTION finding → route it to the calling skill's remediation path (refactor Phase
  3.5 / execute implementer re-dispatch), not a test edit.
- **This gate edits test files only.** Production files are out of its reach by construction.
- **Suites green after every iteration** (targeted scope, compared against the session baseline —
  pre-existing reds stay pre-existing).
- **Telemetry:** record `test_quality=<PASS|WARN|N/A>:<worst tier>:<report path>` in the run's
  contract/telemetry so retros can see the gate ran and what it found.

---

## Capability and evidence handoff

Follow `execution-policy.md` for dispatch and honest independence; a session restriction takes
precedence over this include. An inline run is explicitly `degraded:same-model`, never strict PASS.
The audit still reads the actual test and production source, applies all Q/AP checks and writes
a report. A report-only review without the test source does not satisfy this step.

When nested, the parent supplies its current scope, baseline, snapshot, coverage, mutation results
and policy per `evidence-reuse.md`. Run test-audit's evaluation/report stages with those inputs;
do not repeat bootstrap, project discovery, parent telemetry or an already-current quality audit.
A changed input or unresolved critical gap requires a new relevant assessment. Standalone audit
and an explicit request to raise all covering tests to A retain their full scope.

In preserve_behavior mode, noncritical pre-existing debt outside the changed behavior is reported
separately. Do not expand a small extraction into an unrelated test rewrite. Critical gaps in the
changed behavior block readiness. A cap ends retries, not the requirement: unresolved critical
findings remain BLOCKED. `WARN` must never be presented as all checks passed.
