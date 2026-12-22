## Phase 4: Completion

### Commits (recorded — committing happened in Phase 3.5)

Phase 3.5 has already committed: the pure refactor (`REFACTOR_SHA`), and — when fix-now bugs existed — a separate `fix(…)` commit. Record BOTH SHAs in the contract and the Post-Completion Summary. If no bugs surfaced, there is just the one refactor commit.

In no-commit mode (the flag, or `commit_execution` set after the Phase 0 write probe): Phase 3.5 showed both diffs + proposed messages instead of committing; record those and the diff path, and stop at stage `EXECUTION_COMPLETE`.

**Telemetry vs commits:** Phase 4's run telemetry (CONTRACT, review artifact, retro, doc notes) is local and never staged into the refactor/fix commits. The `wrote=` paths `backlog-add` prints follow `backlog-protocol.md` "Filing from a skill", **Committing what backlog-add wrote**: never in a refactor, fix or per-file commit, one closing commit after the run's last call when the run commits (none when no path remains: the Post-Completion Summary reads `none: nothing to stage`), and a list in the Post-Completion Summary in no-commit mode. Refactor's own facts: in batch mode each entry keeps its `wrote=` paths on its queue line (`refactor-reference.md` step 8), so a resumed batch still finds them, and the closing commit comes after the last queue entry and, when refactor runs the aggregate review, after that review, carrying the paths the review listed on its `Backlog writes:` line too (a review run inside refactor makes no closing commit of its own). If the repo tracks the other telemetry paths, a separate `chore(refactor): telemetry` commit MAY carry them, never a `wrote=` path; the `commits` array still lists only the production refactor/fix commits. Expected final `git status`: clean, or dirty only with untracked/ignored telemetry paths, the `wrote=` paths the closing commit left out because the snapshot listed them (someone else's edits), and, in no-commit mode, every `wrote=` path; the Post-Completion Summary names each of those `wrote=` paths. That is the intended end state, not an unfinished run.

### Update Contract State

Apply `change-assessment.md` first. `cq_after` is the refactor-delta assessment; retain the full
post-audit unchanged in its linked artifact. Verified baseline debt requires WARN and explicit
disclosure, never an overall code-quality PASS. New/unproven failures still block.

Mark contract (when it commits) with `~/.zuvo/refactor-contract stage COMPLETE`; the CLI refuses it unless `check` exits 0. Set `"cq_after": { "score": "18/18", "critical_failures": [] }` (the delta shape in `change-assessment.md` when baseline debt remains) and `"commits": ["abc1234"]`.

**Record applicability separately from compliance.** N/A is excluded from both numerator and
denominator; never count an unevaluated gate as passing:

```json
"cq_after": { "status": "PASS", "score": "17/17", "in_scope": 29, "na": 12,
  "critical_failures": [], "applicability_review": { "status": "PASS",
  "scorer": "<original scorer identity and model>",
  "reviewer": "<independent reviewer identity and model>", "artifact": "<existing review path>" } }
```

Every N/A needs precondition/source/search evidence. When its count exceeds `floor(in_scope / 3)`,
record the independent applicability review's actual identity, result and artifact before PASS.
Unknown evidence remains 0/unproven. Use the normal percentage and active-critical-gate rules in
`../../../shared/includes/gate-registry.md`; completed WARN differs from INCOMPLETE.

### CodeSift Index Update

After committing: `index_file(path=<changed-file>)` for every changed file.

**A linked worktree gets indexed — it is not an exception.** Auto-indexing refuses linked worktrees
and silently defers to the parent checkout, so an unindexed worktree means every later query
answers about the PARENT's copy of your files (one run fell back to `grep`/`cat` and spent 13% of
its tokens on it).
`../../../shared/includes/codesift-setup.md` is the source of truth here; if this file and step 2 of
that include ever disagree again, **step 2 wins**.

Procedure, in order:

1. **Blob-identity short-circuit — check this first.** If every file in scope is blob-identical to
   the indexed HEAD (`git rev-parse "HEAD:$f"` matches what the index was built from), the existing
   index is already correct for your content. Skip `index_folder`, use `index_file` per changed file,
   and say so. Indexing on top of an already-correct index is pure cost.
2. Otherwise resolve identity and index the tree once:
   `TARGET_REPO=$(git -C <scope> rev-parse --show-toplevel)` → if the index root differs,
   `index_folder(path=$TARGET_REPO)` **once**, then `index_file(path=<changed-file>)` per changed file.
3. **Cost escape.** `index_folder` on a large worktree is not free: measured 125 s on one run (both
   mandated tools then hit their 90 s timeout, so ~5 minutes bought nothing) and a 300 s MCP wedge
   that killed 4 follow-up calls on another. If it is slow, wedged, or times out, stop and record
   `degraded:<the exact restriction>` — that string must cover **slow/wedged/timed-out**, not only
   "index_folder failed".
4. **The narrow, real exception stays.** If the TARGET REPO's own instruction files forbid indexing
   worktrees, honour that and record `degraded:<the exact restriction>`. What is retracted is the
   false claim that *our* files forbid it.

When you skip indexing for any of these reasons, the run still has real evidence — local complexity,
cycle checks, and the test suite — so say which of those carried the verification.

### Backlog Persistence (FULL mode)

Read `../../../shared/includes/backlog-protocol.md` "Filing from a skill". Record ONLY the items Phase 3.5 deferred — fixes needing files outside the scope fence, and behavior decisions the user declined — and the agents' `DEFERRED` and `BACKLOG ITEMS` lines. **Mechanical bugs were already fixed in Phase 3.5; they do NOT belong in the backlog**, and a finding this run fixed gets no call (`backlog-protocol.md` "Filing from a skill", **Closing, not removing**). One `backlog-add` call per distinct finding (same file, line and defect): a finding that both Phase 3.5 deferred and an agent's `DEFERRED` line reported is one call, its finders joined in `E`, and the report lists each B- or F-id once (`backlog-protocol.md` "Filing from a skill", **Generic write**): the helper dedupes and decides whether it reaches `memory/backlog.md` or only the findings ledger; report the B- or F-id it prints, act on a non-zero exit as the protocol's exit table says, and list a finding still not persisted under `NOT PERSISTED (<reason>)`.

`DEFERRED` items: `~/.zuvo/backlog-add --repo "$R" --class <C> --conf <N> --source refactor --file "$F" --line <n> [--anchor "$A"] --severity <level> --evidence "$E" --title "$T"` — Phase 3.5's out-of-fence fixes and every CQ Auditor `DEFERRED` line Phase 3.5 did not fix; `<C>` is the line's class (`CQ`, or `BUG` only when it names the input and the wrong output), `<level>` its `severity:` field, and `E` its `evidence:` with the finder prefixed (`cq-auditor: …`, `adversarial: …`, `orchestrator: …`): the finder is who found it, a different thing from `--source`, which stays `refactor`. Pass `--anchor "$A"` when the class requires one (BUG) or the line carries one, otherwise drop the flag; never invent one. Re-locate the cited line before the call, and give a BUG line with `anchor: -` its anchor, as "Moved lines and missing anchors" below says. A whole-file CQ item cites `--line 1`, a title starting "Whole file: …" and no `--anchor`; a whole-file BUG is filed at the line that shows the defect, with its anchor (`backlog-protocol.md` "Filing from a skill", "The location rule", **whole-file**). Assign `"$R"`, `"$F"`, `"$E"` and `"$T"` before the call, and `"$A"` only when you pass `--anchor`, as "Free text goes through a variable" in that section says; an empty value you pass is a bug, and `backlog-add` refuses a missing required field (`REFUSED missing-field:<f>`).

`BACKLOG ITEMS`: `~/.zuvo/backlog-add --repo "$R" --class <C> --conf <N> --source drive-by:refactor --file "$F" --line <n> [--anchor "$A"] --severity <level> --evidence "$E" --title "$T"` — every agent's `BACKLOG ITEMS` line, outside the fence, `<C>` its drive-by tag (`drive-by-findings.md`), `<level>` its `severity:` field; pass `--anchor "$A"` only when the class requires one (`SEC`, `BUG`) or the line carries one, otherwise drop the flag, never invent one; a `SEC` or `BUG` line without an anchor, and every moved line, is handled as "Moved lines and missing anchors" below says; assign `"$R"`, `"$F"`, `"$E"` and `"$T"` before the call, and `"$A"` only when you pass `--anchor`, as "Free text goes through a variable" in that section says; an empty value you pass is a bug, and `backlog-add` refuses a missing required field (`REFUSED missing-field:<f>`).

**Moved lines and missing anchors.** Phase 3.5's commits can move the line an agent cited. Before each `DEFERRED` or `BACKLOG ITEMS` call, read the cited line as the agent saw it (`git show <audited sha>:<file>`, the commit holding the content the agent read) and re-locate that text in the working tree; `--line` is its CURRENT line. A line with `anchor: -`, or a `SEC` or `BUG` line with no anchor, gets its anchor here: a substring of that line of at least 8 non-space characters, with no ` | ` and no backtick. When the text is gone from the working tree, a class with no anchor requirement is filed by the whole-file rule (`backlog-protocol.md` "Filing from a skill", "The location rule", **whole-file**), and a `BUG` or `SEC` is listed under `NOT PERSISTED (cited line gone after Phase 3.5)` with its file and defect.

A behavior decision the user declined is a process item: `~/.zuvo/backlog-add --repo "$R" --class PROCESS --conf 90 --source refactor --target subject:refactor-decision-<slug> --title "$T" --evidence "$E"` (`backlog-protocol.md` "Filing from a skill", **Process item**; `<slug>` is the decision slug (`backlog-protocol.md` "Filing from a skill", **The decision slug**), written into this decision's report entry; `T` is the question and `E` holds both options; assign `"$R"`, `"$T"` and `"$E"` before the call, as "Free text goes through a variable" in that section says; an empty value is a bug, and `backlog-add` refuses a missing required field (`REFUSED missing-field:<f>`)). Name its F-id in the Post-Completion Summary under that decision: the findings ledger, where it is kept, is not where a human triages yet.

**Transactional / concurrency residuals need an atomicity boundary line.** A deferred item like
"read-modify-write race in `applyCredit`" is unactionable months later — the next person re-derives
the whole analysis. When the deferral is an out-of-fence data race, add ONE short line to its `E` naming: (a) the
operations that must share a transaction, (b) the current race window (what interleaving loses or
duplicates data), and (c) the migration/constraint/RPC that would close it (unique index, `SELECT
… FOR UPDATE`, atomic RPC). `backlog-add` cuts `--evidence` at 600 characters, so a longer analysis
goes in the run report and `E` carries a pointer to it. That keeps the fix cheap to pick up without dragging schema work into
a behavior-preserving refactor.

### Content-keyed review artifact (on success only)

A refactor that completed its in-skill review layer (CQ post-audit + blind audit + adversarial)
has ALREADY reviewed the production files it changed. Record that so the pipeline-entry gates
do not demand a redundant standalone review: write `memory/reviews/<base7>..<head7>-<slug>.md`
with the `range:`/`files:` header per `../../../shared/includes/review-artifact.md`, listing the
production files this refactor touched (range head = the refactor/fix commit). Write it by RUNNING
`~/.zuvo/write-review-artifact.sh --base <BASE> --head HEAD --slug <slug> --proof <adversarial proof>`; never hand-write it
(the script derives the range and `files:` and refuses without a real two-provider driver proof). Coverage is
content-keyed (by blob), so this only vouches for the exact reviewed content. Skip in no-commit
mode (nothing committed to vouch for).

### Aggregate Review Hand-off (single FULL mode)

A single refactor is fully reviewed by its in-skill layer (CQ post-audit + independent blind audit + adversarial). That layer is scoped to ONE contract's scope fence. When several refactors run back-to-back as separate invocations (a refactor sweep — the common real-world case), nothing reviews their **combined** blast radius: a symbol renamed in refactor A and consumed by refactor B's new module, two extractions that now duplicate each other, a re-export chain broken across several commits.

Do NOT auto-run `zuvo:review` after every single refactor — that is redundant ceremony the in-skill layer already covers. Instead, **detect a series and hand off once.** At completion:

1. Determine the session merge-base from the worktree's own repo: `repo_root=$(git rev-parse --show-toplevel); MERGE_BASE=$(git -C "$repo_root" merge-base HEAD <main-branch>)`. The `<MERGE_BASE>..HEAD` range is content-SHA-portable across worktrees, so the surfaced command diffs correctly from any checkout — a worktree/CWD reset is never a reason to drop the hand-off.
2. Scan `zuvo/contracts/refactor-*.json` for sibling contracts with `stage == "COMPLETE"` whose commits are ahead of `MERGE_BASE` on the current branch (i.e., landed this session, not yet reviewed together).
3. If 2 or more sibling refactor commits exist (including this one), surface:

```
AGGREGATE REVIEW RECOMMENDED
  N refactor commits this session not yet reviewed together: <sha7 list>
  Run: zuvo:review <MERGE_BASE>..HEAD   (cross-refactor integration check)
```

Print this in the Post-Completion Summary. If this refactor was invoked under an orchestrator running a known sweep, the orchestrator SHOULD run that single `zuvo:review` once after the LAST refactor — not after each one. (In `batch <file>` mode the series is known, so this becomes the MANDATORY aggregate review in Batch Completion, not a recommendation.)

### Knowledge Curation

Run `knowledge-curate.md`: `WORK_TYPE = "implementation"`, `CALLER = "zuvo:refactor"`, `REFERENCE = <commit SHA>`.

### Documentation (REQUIRED — no silent skip)

Follow `documentation-mandate.md`. A pure internal refactor with no behavior/API/contract
change is the COMMON case here — but it must still be DECLARED, not silently skipped:
`[DOC: N/A — internal-only refactor, no behavior/API/contract change]`. If the refactor
DID change public surface (moved a module, renamed an exported symbol, split a package,
changed an import path others use) → update the architecture/onboarding note + CHANGELOG.
Record the doc paths (or the N/A line) for the Post-Completion Summary.

### Drive-by findings (REQUIRED — record only, leaves a receipt)

Follow `../../../shared/includes/drive-by-findings.md` with `<skill> = refactor`: backlog the
security, bug, size, duplication, complexity, performance, dead-code and readability problems
noticed OUTSIDE this run's fence in files it already read (never fix them here), list every
`SEC` one in the Post-Completion Summary, then ALWAYS record the receipt
`~/.zuvo/log-drive-by --skill refactor --sec <a> --bug <b> …` (all zeros is an honest outcome).

### Follow-up ideas (optional — ZERO ceremony, leaves a receipt)

Follow `../../../shared/includes/followup-ideas.md` with `<skill> = refactor`: append genuine new
ideas to `memory/ideas.md` at the MAIN checkout root if any surfaced, then ALWAYS record the
receipt `~/.zuvo/log-ideas --skill refactor --count <N>` (N=0 is the normal, honest outcome — do
not invent ideas to inflate it). The receipt makes the un-gated step's silence auditable in
`~/.zuvo/ideas.log` without forcing ideation.

### Closing commit for backlog-add's writes

After the run's last `backlog-add` call (Backlog Persistence above, Phase 3.6's gates, the
`zuvo:write-tests` runs Phase 3.6 Step 0 dispatched, the aggregate review when refactor runs it, and
the drive-by step), a run that commits makes the one closing commit
`chore(backlog): record findings of refactor run`, as **Telemetry vs commits** above and
`backlog-protocol.md` "Filing from a skill", **Committing what backlog-add wrote** say, against the
`backlog-snapshot:` in the CONTRACT (batch mode: the queue file, once after the last entry). Its
paths are the `wrote=` paths this run printed (single mode keeps each one in the CONTRACT under
`backlog-writes:` as it is printed, so a resumed run still has them; batch mode keeps them on the
queue lines) plus every path on the `Backlog writes:` line of a skill it ran (review, write-tests),
which make no closing commit of their own. With no path left there is no commit; in no-commit mode
it stages nothing and lists the paths. The Post-Completion Summary's `Backlog commit:` line holds the
result.

### Verification and quality status

Keep actual command success separate from assessment completeness. Persist current CQ and
per-file statuses in `cq_after`; do not hide INCOMPLETE behind a descriptive `clean` string.
Use `refactor-contract check` and its real exit code. Completed WARN assessments retain their
warnings; an unmet mandatory assessment blocks COMPLETE even if all tests and build passed.

### Retrospective (REQUIRED)

Follow the retrospective protocol from `retrospective.md`.
Gate check -> structured questions -> TSV emit -> markdown append.
If gate check skips: print "RETRO: skipped (trivial session)" and proceed to output.

## Completion Gate Check

**A refactor is BLOCKED until proven COMPLETE — and proof is an ARTIFACT, not a self-assessment.** Each gate below leaves evidence: a file, a telemetry row, a log line. "I did it" / "dependency impact = 0, so I skipped the scanner" / "I went with the condensed flow" without the artifact = it did NOT happen = verdict is `BLOCKED`. This gate runs AFTER the code change, so **if you already committed the code, that commit is provisional** — the run is not finished, and you may not present it as done, until every item below has its artifact. Skipping a HARD GATE because the change "looks small/safe" is exactly the failure this gate exists to catch: triviality is an output of the gates, not an excuse to skip them.

```
COMPLETION GATE CHECK
[ ] Refactor type classified and printed: [RENAME/EXTRACT/SPLIT/INLINE/RESTRUCTURE]
[ ] CQ pre-audit printed on target file (all gates before changes)
[ ] Coverage gate: `units_total`/`units_covered` printed; if gap > 0, characterization tests were written for EVERY uncovered moved unit and ran green on the PRE-refactor code (build/type-check/static-resolution do NOT satisfy this item)
[ ] Characterization LOCK recorded: `prove.characterization` written into the CONTRACT the moment the suite went green on the PRE-refactor code — BEFORE the first move edit, in every test mode (WRITE_NEW/CHARACTERIZE_GAP/RUN_EXISTING), never backfilled at commit time (the refactor-safety-gate hook blocks on a missing value)
[ ] Baseline test suite ran green before first change
[ ] After each change: tests ran and green (not just at the end)
[ ] CQ post-audit printed — score must not regress
[ ] Independent CQ Auditor (blind audit) RAN — telemetry is clean:strict or clean:degraded, NOT skipped/not_run (HARD GATE; if it could not be dispatched the verdict is BLOCKED, never PASS/WARN — CodeSift being unavailable does NOT excuse skipping it)
[ ] Adversarial review ran on final diff
[ ] Comment pass (Phase 3.5 0b before the refactor commit, 3d before a fix commit): [GATE: comment-pass] PASS run=<id> (ledger-verified), N/A (no files written) or N/A (run=<id> no audited source) for each; every CHECK claim listed as CHECK settled:; re-run before every git add that follows a later write; its comment_pass: line pasted into the retro Telemetry block
[ ] Bug remediation (Phase 3.5): every introduced/worsened bug and every `behavior_scope` defect fixed + tested IN THIS RUN as a separate fix commit; nothing parked by size; a pre-existing bug in moved code is pinned, reported and filed unless the request asked for the fix. If bugs were fixed, the run has 2 commits (refactor, then fix)
[ ] Regression red DEMONSTRATED (only when fix-now items were applied): the new regression assertions were actually RUN against the pre-fix code with the failing output captured — not inferred from the old assertion's flip — and `prove.regression_red` recorded in the CONTRACT (the gate blocks the fix commit without it)
[ ] Effectiveness (v5, SPLIT_FILE/GOD_CLASS/SIMPLIFY only): `prove.complexity_before` recorded in
    Phase 1 (before any edit) and `prove.complexity_reduced` recorded in Phase 3.7 with the
    matching baseline number — verdict `reduced` (maxfn ≥10% smaller), `already-small` (baseline
    ≤50), or `essential:reason=<shape>` with the completion block saying the file REMAINS complex.
    A halved file with an intact worst function is a relocation, not a refactor
[ ] Per-module coverage (Phase 3.6 Step 0): every path in `modules_created` has its behaviour tested (a direct import, or `covered-via-facade:<ids>` through the frozen characterization suite), was tested in-run via `zuvo:write-tests`, or is recorded through backlog-add (Phase 3.6 Step 0, item 3) with an out-of-fence/user-declined reason; `prove.split_coverage = "<created>/<covered>:<disposition>"` recorded (`"N/A"` only when the refactor created no files)
[ ] Test Quality Gate (Phase 3.6) ran: `[GATE: test-quality] PASS|WARN|N/A` printed with a REAL `zuvo/audits/` test-audit report path (inline Q-rescoring is a substituted gate = INVALID); below-A files fixed in-run as a `test:` commit or WARN with each one recorded through backlog-add (test-quality-gate.md step 5); `prove.test_quality` recorded
[ ] Mutation gate (Phase 3.6 Step 2) ran: the REAL `zuvo:mutation-test` dispatched over the tests this refactor created or touched (including Step 0's new specs), survivors CLOSED in-run — never `--report-only` — and `prove.mutation = "<PASS|WARN>:<score_triaged>%(<engine>):<artifact path>"` recorded from the artifact, or one of the closed codes `N/A:no-test-runner`, `N/A:plan-only`, `not_run:no-native-runner`, `not_run:no-consent` (Phase 3.6 Step 2). Phase 2.5's probes do NOT satisfy this item
[ ] Aggregate review hand-off evaluated: if 2+ sibling refactor commits this session, the `zuvo:review <range>` line is surfaced (per Aggregate Review Hand-off)
[ ] Documentation updated if public surface changed, else explicit [DOC: N/A — internal-only] (per documentation-mandate.md)
[ ] Drive-by findings recorded per drive-by-findings.md: the `Drive-by: N recorded (…)` line and every SEC in the final summary, and the `~/.zuvo/log-drive-by` receipt written — zeros allowed
[ ] Closing commit for backlog-add's writes made after the drive-by step: its hash, `none: nothing to stage`, or (no-commit mode) the listed `wrote=` paths
[ ] Terminal state A (terminal-state.md): processes launched = N, still alive = 0   (PIDs + how each ended)
[ ] Terminal state B: external checks triggered = N, unconcluded = 0   (run IDs + conclusions)
[ ] Terminal state C: artifacts created = N, not landed = 0   (PR/branch/tag + its state)
[ ] Run: line printed and appended to log
```

**Do not conflate three different things** — the verifier separates them, and so must you:
- **SAFETY gates** — blind-audit (Independent CQ Auditor), adversarial review, characterization coverage. These prove the refactor did not break behavior. **Never skippable, never reducible by user scope, never "looks small so I skipped it."** Skipping one = the code is *unsafe* = `BLOCKED`. **Running a gate and then parking introduced/worsened or unproven findings is the same failure** — an adversarial pass that surfaces 8 bugs and backlogs them (instead of fixing introduced regressions and authorized existing bugs in Phase 3.5) is `BLOCKED(unsafe)`, not done. The gate's value is the remediation, not the ceremony of having run it.
- **BUILD SCOPE** — targeted package type-check/tests vs full `turbo build/test --force`. The user *may* legitimately narrow this ("just type-check + targeted tests"), but only if you **declare it**: `[SCOPE: user-reduced — targeted type-check+tests; full build skipped per user]`. Silent narrowing is not allowed; declared narrowing is fine.
- **TELEMETRY** — retro, run-log, CONTRACT, review artifact. These don't make the code safer, but they are the durable PROOF the gates ran and the history the skill improves from (losing them is exactly how months of retros vanished). Cheap; always do them. Missing telemetry ⇒ the run is *unrecorded* (`INCOMPLETE`), not necessarily unsafe — but it is **not done** either.

Run the shared verifier (`refactor-contract --contract <path> check`, `SKILL.md` "Result") against THIS run's explicit contract path and record
its exit status and output. Missing/unreadable evidence is not PASS. Fix unmet requirements before
COMPLETE; record unresolved risks and publish readiness separately.

### Post-Completion Summary

```
REFACTOR <COMPLETE|UNCOMMITTED|PARTIAL|BLOCKED>
Gate: refactor-contract check exit=<n>
------------------------------------
Type: [TYPE] | Target: [filename]
Files modified: [N] | Files created: [N]
CQ: [before] -> [after] | Tests: [status] | Commits: refactor [sha7][ + fix [sha7] (N bugs fixed in-run)] | Preserved bugs: [N filed]
Complexity: maxfn [before]→[after] ([-N%| ESSENTIAL — file remains complex: <reason>]) | file LOC [before]→[after]   (SPLIT/GOD_CLASS/SIMPLIFY only)
Backlog commit: [<sha7> | none: nothing to stage | not committed: <path>, …] [left out: <path> (<reason>)]

Run: <ISO-8601-Z>\trefactor\t<project>\t<CQ>\t<Q>\t<VERDICT>\t<TASKS>\t<DURATION>\t<NOTES>\t<BRANCH>\t<SHA7>\t<INCLUDES>\t<TIER>
------------------------------------
```

**Append via wrapper (REQUIRED).** Never `>>` directly to `~/.zuvo/runs.log` — the wrapper is the gate that verifies a retro entry exists for this run. Order: retro bash executed → wrapper invoked → completion claimed.

```bash
printf '%b\n' "$RUN_LINE" | ~/.zuvo/append-runlog
```

Expected stdout: `OK: appended to runs.log (retro verified for <skill> on <project>)`. If exit 2 with `RETRO_REQUIRED` — go execute the retro bash from `retrospective.md` first; never bypass with `ZUVO_SKIP_RETRO_GATE=1`. After the wrapper succeeds, print a `Logs:` evidence line (`tail -1 ~/.zuvo/retros.log`, `grep -c "^<!-- RETRO -->" ~/.zuvo/retros.md`, `tail -1 ~/.zuvo/runs.log`) before claiming completion. Printing the markdown retro section without executing the bash leaves all three log files empty.

Field hints — VERDICT: PASS/WARN/FAIL/BLOCKED/ABORTED (COMPLETE with baseline debt or `not_run:` mutation = WARN, UNCOMMITTED = WARN, PARTIAL = FAIL). CQ: post-audit score. Q: test score or `-`. TASKS: files modified+created. DURATION: phase reached (e.g., `phase-3`). NOTES: type + target (max 80 chars).

---

## Batch Mode (batch <file>)

The full batch-mode protocol — queue parse/triage + PriorityScore ordering, the per-file
pipeline, zero-stop overrides, the anti-rationalization gate, the mandatory aggregate review,
and batch completion — lives in `../../../shared/includes/refactor-reference.md` -> "Batch Mode".
Load it when `$ARGUMENTS` begins with `batch`. The same Definition of Done + external commit-gate
apply to every file; per-file Prove is recorded in each file's CONTRACT before its commit.

## GOD_CLASS Protocol

When GOD_CLASS is detected (>600L, 5+ responsibilities):

1. **Identify:** List public methods grouped by responsibility. Map internal dependencies. Extract the group with the FEWEST internal dependencies first.
2. **Decompose iteratively:** For each responsibility: create new module, delegate from original, update imports, run tests, verify equivalence, commit. Repeat until original is under size limit with single responsibility.
3. **Size gate:** After each extraction check original file, new module, and all modules (CQ self-eval via Split-File Audit Rule). Continue if any exceeds limit.
4. **Residual-core gate:** when every responsibility is extracted and the survivor's worst function
   is still ≥90% of the Phase 1 baseline, the extraction removed the easy parts and left the reason
   the file was a GOD_CLASS. Decompose that function itself (within-function strategies in
   `refactor-reference.md` → "ADDITIVE vs ESSENTIAL") before recording `prove.complexity_reduced` —
   or record `essential:...:reason=` and say the file remains complex.

---
