#!/usr/bin/env bash
# test-write-tests-debug-live-contract.sh — the skill text keeps the rules the 2026-11-29 live test
# of zuvo:write-tests and zuvo:debug showed to be missing. Every row names the defect an executor
# hit when the sentence was absent; it fails on the old text (the strings are new) and fails again
# if someone reverts the rule. Prompt text is the product here: an executor can only follow a rule
# that is written down, and these ones decided PASS vs BLOCKED_INCOMPLETE for identical evidence.
# bash 3.2-compatible.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
fail=0
pass() { printf 'PASS: %s\n' "$1"; }
bad()  { printf 'FAIL: %s\n' "$1"; fail=1; }

# has <file> <fixed string> <defect the executor hit without it>
has() {
  if grep -qF -- "$2" "$ROOT/$1"; then pass "$3"; else bad "$3 (missing in $1: $2)"; fi
}
# lacks <file> <fixed string> <why the old sentence is a defect>
lacks() {
  [ -r "$ROOT/$1" ] || { bad "$3 (cannot read $1)"; return; }
  if grep -qF -- "$2" "$ROOT/$1"; then bad "$3 (still in $1: $2)"; else pass "$3"; fi
}

WT=skills/write-tests/SKILL.md
DB=skills/debug/SKILL.md

# --- write-tests
has $WT 'A mutant that timed out is DETECTED.' \
  'Timeout counts as killed: identical evidence ended PASS for one executor and BLOCKED_INCOMPLETE for another'
has $WT 'the write-tests exception to the changed-lines default' \
  'mutation scope for unchanged code is stated: a changed-lines scope over an empty diff measured "1 killed"'
has $WT 'production edit made to shrink' \
  'a production edit cannot narrow the mutation scope (gaming the vacuous scope)'
has $WT '### Step 2.7: Test volume' \
  'volume has its own step: suites ran 2x-7x the source with only a "smell" to stop them'
has $WT 'new tests have exactly one entry ticket: a named defect' \
  'audit, adversarial and survivor rounds cannot add tests that name no defect (76 tests for 46 lines)'
has $WT 'Survivor chasing stops at equivalent and low-value mutants' \
  'survivor chasing has a stop: a survivor is not a reason for a test'
has $WT 'WRITE-TESTS DRY RUN COMPLETE' \
  'dry run has a completion block: it was invisible in telemetry'
has $WT '**Proofs stay out of product commits.**' \
  'verification evidence was committed into product history'
has $WT 'last commit (closing backlog commit' \
  'closing order commit -> retro -> run line: a commit after the retro forced a second identical retro'
has $WT '**The `Logs:` line must show THIS run' \
  'a Logs: line quoting another run retro was accepted as evidence'
has $WT '7b. **Worth Gate pre-pass (before the preflight and the baseline).**' \
  'reviewer preflight ran before the Worth Gate and was wasted on a queue with nothing to test'
has $WT 'item is the exception: the audit names the uncovered behaviour' \
  'a blind-audit FIX item cannot be closed by "recorded, no test": the panel reads only files, so the verdict stays fix:<n> and Step 4 never opens'
has $WT 'never dropped from the frozen contract' \
  'a boundary row dropped at the volume step leaves an uncovered owned row that Step 2.5 turns into BLOCKED_INCOMPLETE'
has $WT 'print THIS run'"'"'s own row instead' \
  'tail -1 of the shared retros.log shows a concurrent run, and re-appending an identical row is a no-op: the gate had no way to pass'
lacks $WT 'any count over a handful' \
  'the scope-failure sentence rejected every valid owned-function run (any count over 5 mutants)'
lacks $WT 'excluded from the score' \
  'old wording that excluded timeouts from the verdict is gone'

# --- debug
has $DB '`ALREADY_FIXED`' \
  'ALREADY_FIXED is a terminal state: an old bug report was shoehorned into FIXED/PASS with an invented line'
has $DB '`NOT_REPRODUCIBLE_AT_HEAD`' \
  'NOT_REPRODUCIBLE_AT_HEAD is a terminal state'
has $DB 'DEBUG COMPLETE (<ALREADY_FIXED | NOT_REPRODUCIBLE_AT_HEAD>)' \
  'the non-fix terminal states have their own completion block'
has $DB '## Commit policy (one rule)' \
  'one commit rule: debug committed in 2 runs and not in 3 depending on which instruction the executor followed'
lacks $DB 'Debug does not commit, so it stages nothing' \
  'the unconditional "debug does not commit" is gone'
has $DB '`[FENCE]' \
  'a bug fence exists: localized fixes outside it changed behaviour beyond the bug'
has $DB 'AND inside the bug fence (4.1)' \
  '"fix if localized" applies only inside the fence'
has $DB '**inside the runner'"'"'s include' \
  'bisect reproducer goes inside the runner include: a reproducer at the repo root was never collected'
has $DB '**Never stash.**' \
  'a stash/pop pair on the shared stack (or a pop by name) takes another session'"'"'s entry; the bisect uses the detached worktree'
has $DB 'CQ40 is N/A when the repo has no linter at all' \
  'CQ40 scored 0 for every lint-less repo, so a clean one-line fix was WARN by formula'
has $DB 'Committed: [sha7 of the guard-test commit' \
  'the ALREADY_FIXED block had no commit line though a guard test may be committed'
has skills/test-audit/SKILL.md 'adversarial: below-min-words' \
  'a short audit report had no legal completion (exit 5, no padding allowed, no skipping): it records below-min-words'
has $DB 'debug has one reviewer' \
  'N/A over a third of the gates had a dangling "independent applicability review" with no step to run it'
has $DB 'never pipe the review through `tail`' \
  'a review truncated with | tail -120 lost a finding'
has $DB 'Phase 4.5 only' \
  'testing.md was marked SKIP in the Phase 1 table while Phase 4.5 required it'
lacks $DB 'Adversarial review ran on staged diff' \
  'the gate line no longer demands a staged diff (the helper never stages)'
lacks $DB 'CQ self-eval: [score]/29' \
  'the bisect report no longer prints the stale /29 denominator'

# --- shared
has shared/includes/test-quality-gate.md '**A short report is never a way out of the pass.**' \
  'a short clean audit report cannot reach 500 words: it records below-min-words, and the pass is still made'
has shared/includes/test-quality-gate.md 'adversarial: below-min-words' \
  'the gate records the driver exit 5 as below-min-words and stays valid'
has skills/test-audit/SKILL.md '[ ] Adversarial pass recorded: `ran`, or `adversarial: below-min-words`' \
  'the completion checklist itself accepts below-min-words (a prose mention elsewhere is not enough)'
has shared/includes/test-quality-gate.md 'adversarial: below-min-words, findings-present' \
  'a short report with findings records that no provider reviewed it, apart from a clean one'
# A short report must not bypass cross-model review by being short (CRITICAL finding on #438).
for f in shared/includes/test-quality-gate.md skills/test-audit/SKILL.md changelog.d/write-tests-debug-live-test-fixes.md; do
  lacks "$f" 'skipped (clean short report' 'a clean short report no longer skips its adversarial pass'
  lacks "$f" 'the pass is skipped, not padded' 'a short report is not skipped to avoid padding'
  lacks "$f" 'clean test-audit report skips' 'the changelog no longer says a short report skips adversarial'
  lacks "$f" 'adversarial: not run (report below the minimum' 'the old not-run completion for short reports is gone'
done
has shared/includes/test-reviewer-routing.md '**Quota coupling (the `agy` pin).**' \
  'the panel pins agy, so one exhausted quota degraded every later file with no stated behaviour'
has shared/includes/run-logger.md "Order relative to the run's last commit" \
  'the retro SHA7 trap is documented where the retro is written'
has rules/cq-checklist.md 'A skill with no CQ auditor of its own' \
  'skills without a CQ auditor have a defined applicability reviewer'

[ "$fail" -eq 0 ] && echo "ALL PASS" || echo "FAILED"
exit "$fail"
