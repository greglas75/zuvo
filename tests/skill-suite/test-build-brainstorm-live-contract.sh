#!/usr/bin/env bash
# test-build-brainstorm-live-contract.sh — the skill text keeps the rules the 2026-11-30 live test
# of zuvo:brainstorm and zuvo:build showed to be missing. Every row names the defect an executor
# hit when the sentence was absent. Prompt text is the product here: an executor can only follow
# a rule that is written down (e.g. Codex promoted LIGHT to STANDARD from a one-commit "hotspot").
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

B=skills/build/SKILL.md
BR=skills/brainstorm/SKILL.md
DM=shared/includes/documentation-mandate.md
TC=shared/includes/test-contract.md
SR=skills/brainstorm/agents/spec-reviewer.md
EC=shared/includes/env-compat.md

# --- build
has $B 'Below 50 commits the repo is too young to have hotspots' \
  'D1: hotspot needs history; a one-commit repo promoted LIGHT to STANDARD/DEEP in 3 runs'
has $B 'A bulk-import or initial commit never counts' \
  'D1: the seed commit is not churn'
has $B 'Fix it now only when it is on a line this build changes' \
  'D2: "fix pre-existing now" contradicted the scope fence; 6 of 8 runs changed unrequested behaviour'
lacks $B 'If the issue is in a file you are already editing, fix it now.' \
  'D2: the old unconditional fix-it rule is gone'
has $B '#### 3.4b Test volume' \
  'D3: test volume had no binding stop (9 of 10 builds over 1.5x, up to 12x)'
has $B '**No commit while a test this build added has no nameable bug.**' \
  'D3: the stop must block the commit, not advise'
has $B 'Table rows first.' \
  'D3: a new case is a table row, not a new test per branch side'
has $B 'A Q7/Q11 gap is closed by adding table rows' \
  'D3: the test-audit gate pushed volume up a second time'
has $B '**Never create a' \
  'D4: build must not invent CHANGELOG.md (3 runs did): the prohibition itself'
has $B '`CHANGELOG.md` the repo does not have**' \
  'D4: build must not invent CHANGELOG.md (3 runs did)'
has $B 'never end a turn on the plan' \
  'D6: a headless host ended its turn after the plan; no commit'
has $B 'run the two auditor prompts below inline' \
  'D6: auditors run inline when dispatch is unavailable (a run waited for an agent never started)'
has $B 'Codex, Cursor and Antigravity single-agent mode' \
  'D6: single-agent fallback named only Codex/Cursor'
has $B 'Compute the range base as the `BUILD_BASE` SHA' \
  'D9: merge-base equals HEAD on the default branch, so the review range was empty (4 runs)'
has $B 'APs: [one line per user-observable behavior' \
  'L1: the LIGHT plan template had no AP line'
has $B 'one report per build' \
  'L2: per-AP artifact files vs one report'
has $B 'CQ40 in a repo with no linter at all is `N/A`' \
  'L4: a repo with no linter failed the CQ gate on code the change never touched'
has $B 'Append only to an existing `knowledge/` directory' \
  'L5: knowledge curation created and committed knowledge/*.jsonl in repos with none'
has $B 'LIGHT tier: one adversarial pass' \
  'L7: two adversarial rounds on a 5-line change'
has $B "Match the repo's commit style" \
  'L11: commit prefix vs repo style'

# --- brainstorm
has $BR 'One concern is one that a single `zuvo:build` run can implement: 1-5 production files, however the request is worded' \
  'D5: a vague request became a 10-file programme'
has $BR 'A WARNING that asks for behaviour the request did not ask for' \
  'D5: adversarial WARNINGs grew specs from 3 to 6 modules'
has $BR '"No new flag: revert the commit" is a valid answer' \
  'D7: all three b1 specs invented a runtime kill switch'
lacks $BR 'Must include: kill switch mechanism' \
  'D7: the forced kill switch is gone'
has $BR '### Step 3c: Commit the spec' \
  'D8: spec commit was silent (2 of 11 runs left it uncommitted)'
has $BR '`<VERDICT>`, first match wins: `BLOCKED`' \
  'D10: run-line verdict vocabulary (PASS/WARN/REVIEWED differed for the same outcome)'
has $BR 'partial:<n>/<m>' \
  'D10: adversarial_review values were free text'
has $BR 'in UTC' \
  'L3: filename date (local) vs created_at (UTC)'
has $BR 'ONCE, just before writing the spec' \
  'L13: model warning printed as the first line of the final message'

# --- shared includes
has $DM 'Never create a changelog the repo does not have.' \
  'D4: the documentation floor said "update CHANGELOG" and runs invented one'
has $TC 'one table-test row may cover several branches' \
  'D3: "each branch needs a test on each side" drove one test per branch side'
has $EC 'Sub-agent spawning is NOT guaranteed' \
  'L8: Antigravity was listed as "no spawning" while agy dispatched in some runs and waited in others'
has $EC 'A non-interactive turn that ends is a run that ends.' \
  'D6: headless turns ended on "dispatching"'

lacks $SR 'Is there a kill switch mechanism' \
  'D7: the spec reviewer must not flag the absence of a new kill switch'
lacks $DM 'even the smallest change updates the project'"'"'s CHANGELOG' \
  'D4: the documentation floor must not demand a changelog the repo lacks'
has $BR '" -- docs/specs/<file>' \
  'D8: the spec commit names its path, so a user-staged file is not swept in'
has $B 'OR the inline pass ran (`independence: none (inline)`) with its score printed' \
  'D6: an inline auditor is not reported as an independent agent'

has $BR 'items moved to `Out of Scope` because the request did not ask for them do not count' \
  'D10: a residual CRITICAL or open warning gives WARN; scope-fenced warnings do not penalise scope discipline'
lacks $SR '- Is fallback behavior specified (what happens when feature is disabled)?' \
  'D7: the C11 fallback question must not presume a toggle exists'
has $B 'fix if it is on a line this build changes or caused (or the requested behaviour needs it)' \
  'D2: a WARNING fix stays inside the scope fence'

exit $fail
