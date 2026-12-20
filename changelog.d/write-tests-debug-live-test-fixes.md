## write-tests and debug: the defects a live test of both skills turned up

Live test 2026-11-29 (Sonnet, Codex Sol, Gemini on small fixtures; report in `audits/2026-11-21-audit-skills/live-test-write-tests-debug.md`).

- **`verify-tests` counts a Stryker/Infection Timeout as DETECTED.** The same two timed-out mutants ended one
  run `PASS` and another `BLOCKED_INCOMPLETE`. The detail names the count; a run whose every kill is a
  timeout (two or more) is a FAIL gap, because that is a hung loop, not a test. No survivor, gap or exit 4 comes from a timeout.
- **Mutation scope for tests of unchanged code is the target's owned functions** (the manifest's
  `production_lines`, capped at 400 lines, `ignoreStatic` under perTest), announced in the detail. The
  changed-lines default measured nothing there (`1 killed`); the skill states the exception and that a
  production edit does not narrow it.
- **Test volume is a stop point.** `verify-tests` prints `volume STOP` over 1.5x test/source; write-tests
  Step 2.7 says: budget before writing, delete tests with no nameable defect after the stop, and let audit,
  adversarial and survivor findings add a test only when it names a defect.
- `verify-tests` removes its `stryker-setup-*.js` and the `.zuvo/` it caused. A survivor whose only
  killing test would protect no nameable defect is triaged `low-value` (like `equivalent`) and does not block.
- **Retro trap:** `append-runlog` accepts a retro whose SHA7 is an ancestor of HEAD and was written within
  30 minutes of it, and `append-retro` is idempotent per content (a second executor on the same commit
  appends its own row). The skills order the closing steps commit -> retro -> run line and require the
  `Logs:` line to show this run's retro. The acceptance has bounds: the retro must be at or before HEAD's commit
  time, within the window, and the HEAD commit itself no older than the window (a retro from a 3-hour-old
  HEAD does not license a run now). Parallel runs share `retros.log`: a run whose last row is another run's
  prints its own row instead of repeating an identical (no-op) write.
- write-tests: reviewer preflight runs after the Worth Gate; `--dry-run` has a completion block and no run
  line; proofs stay out of product commits; a short test-audit report is not padded to the driver's
  500-word minimum and its adversarial pass is not skipped: the driver call is made, and an exit 5 (no provider called,
  report under the minimum) is recorded as `adversarial: below-min-words` (the gate stays valid); the `agy` panel pin's quota coupling is documented.
- **debug:** terminal states `ALREADY_FIXED` and `NOT_REPRODUCIBLE_AT_HEAD` with their own completion block;
  one commit policy instead of "debug does not commit"; "fix if localized" applies only inside a printed bug
  fence; the bisect reproducer lives inside the runner's include pattern; no bare `git stash` / `pop`;
  testing.md is loaded at Phase 4.5; the adversarial output is read in full.
- **CQ40 is N/A when the repo has no linter at all** (negative search cited), and skills without a CQ
  auditor use their adversarial pass as the applicability review for an N/A count above a third.
- Evals: `evals/write-tests.evals.json` 5-9, new `evals/debug.evals.json`; contract test
  `tests/skill-suite/test-write-tests-debug-live-contract.sh`.
