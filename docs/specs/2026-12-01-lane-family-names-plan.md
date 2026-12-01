# Implementation Plan: adversarial lanes named after their models, terra out of the default roster

**Spec:** inline — no spec
**spec_id:** none
**planning_mode:** inline
**source_of_truth:** inline brief (owner decisions 2026-12-01)
**plan_revision:** 4
**status:** Approved
**Created:** 2026-12-01
**Tasks:** 12 (rev 2 split stats/Bill and bench/docs on plan-review file-boundary findings)
**Estimated complexity:** 4 complex (T2, T3, T4, T6), 8 standard

Inputs: Architect / Tech Lead / QA reports (session scratchpad `plan-architect.md`, `plan-techlead.md`, QA
assessment summarised below). Worktree `~/DEV/zuvo-wt-lane-names`, branch `adversarial/lane-family-names`,
base origin/main `4f6e0a41` (v1.6.128).

## Goal (owner decisions)

- **G1.** The `codex-5.3` lane leaves the DEFAULT review roster with no replacement. Why it goes: its own
  model, gpt-6.1-terra, adds +4 marginal (2026-11-30 bench). Why nothing replaces it: the best
  candidate for that slot, gpt-6.2-sol low, adds only +5, see the next sentence. Measured 2026-12-01 from the 2026-11-30 bench verdicts: gpt-6.2-sol low adds +5 over a set
  that already holds gpt-6.2-sol medium (the `openai-api` lane); low and medium share 51 of 60 defects.
  The lane can still be chosen with `--provider`.
- **G2.** Lanes are named after their models. Old names are accepted as aliases forever:
  agy→**gemini**, codex-5.3→**gpt-terra** (it runs gpt-6.1-terra, so "gpt-sol" would mislabel it),
  codex-5.4→**gpt-luna** (gpt-6-luna), byteplus-alt→**deepseek**, zai→**glm**, openrouter-alt→**mimo**,
  openrouter-3→**ling**. kimi, qwen, muse, claude, openai-api and cursor-agent keep their names.
  New output uses the new names. Readers of history treat old and new as one lane.
- **Out of scope:** env variable names (`ZUVO_MODEL_AGY`, `ZUVO_AGY_*`, `ZUVO_MODEL_CODEX_53`,
  `ZUVO_ADV_ZAI*`, …) and internal identifiers (`run_agy`, `_agy_*`, the `agy` binary,
  `~/.zuvo/agy-cooldown-<model>`). Which models run does not change.

## Architecture Summary

- **One canonicalization point.** At the top of `scripts/lib/adversarial-providers.sh` (beside
  `lanes_filter`, ~l.17-33):
  - Data strings: `LANE_ALIASES` (old=new) and `LANE_ROUTES` (canonical lane=transport: codex, agy,
    byteplus, zai, openrouter).
  - Functions: `lane_canon`, `lanes_canon` (whole list, `set -f` safe), `lane_route`.
  - It is a driver module, so the install stamp keeps the table in lockstep with the driver. No new
    module, so `AR_MODULES` and `install.d/copy.sh` stay as they are.
- **Python mirror:** new `scripts/zuvo-home/zuvo_lanes.py` (`ALIASES`, `ROUTES`, `canon()`, `route()`).
  `install.d/zuvo-home.sh:320` already copies `scripts/zuvo-home/*` into `~/.zuvo/`.
  A sync test keeps it equal to the bash table.
- **Entry points canonicalized:**
  - CLI: `--provider`, `--exclude`, `--exclude-last`.
  - Env: `ZUVO_REVIEW_PROVIDER`, `ZUVO_ADV_OPENROUTER_LANES`, `ZUVO_ADV_BYTEPLUS_LANES`,
    `ZUVO_REVIEW_PIN_PROVIDERS`, `ZUVO_ADV_COOLDOWN_OFF`, `ZUVO_BLIND_AUDIT_ALLOWLIST`,
    `ZUVO_REVIEW_TEST_PROVIDERS`.
  - Also the output of `detect_host_platform` and `_ar_auth_cached_lanes`.
  - Inside the driver only canonical names exist, so per-run temp files, `adversarial.log`, the
    findings log, JSON, `REVIEW BY`, AGREEMENT and proofs all carry new names with no further change.
- **Route, not name.** Every decision that today pattern-matches a lane name goes through `lane_route`:
  - `_plan_endpoint` (lanes-http l.178), streaming (l.884), the OpenRouter guard (l.907);
  - `_ar_lane_stop` (providers l.1100-1136);
  - the dispatch groups (dispatch l.257-259) and the `codex-*` matches (providers l.195, dispatch l.474);
  - `bap_vendor_excluded`, `pf_map_lane` and billing in `adversarial-stats`.
  - The BytePlus/Z.AI rule "a plan key only goes to its own plan host" stays fail-closed.
- **History:**
  - `provider-health.tsv` is already rewritten whole under its lock. The writer canonicalizes column 1
    and merges duplicate (lane, model) rows: **the newest epoch wins the whole row**.
  - The cooldown readers canonicalize on read, so a ledger never yet rewritten is still read right.
  - The append-only logs are never rewritten. Their readers canonicalize: `ar_cmd_effectiveness`,
    adversarial-stats, Bill tick/status/judge, `zuvo_review_ledger`, `zuvo_escapes_ledgerjoin`.
- **The `gemini` name collision.** The dead gemini CLI was removed on 2026-08-04, and every use of
  `gemini` with that old meaning is retired. `gemini-api` stays refused with the 2026-08-04 message.
  Log and findings rows named `gemini` and dated before 2026-08-05 are the retired CLI: readers label
  them `gemini-cli-retired` and do not merge them into the Antigravity lane.

## Technical Decisions

- **Scaffold.** The Tech Lead's report has it: `_lane_kv`, `lane_canon`, `lane_route` with
  `mock-*`→`mock`, and `lanes_canon`. Awk readers get `-v aliases="$LANE_ALIASES"` and a `canon()`
  function.
- **Blind audit keeps `gpt-terra` as its OpenAI reviewer.** In blind-audit mode only, the roster still
  adds it when `client_available codex`. `openai-api` is not used instead because it is opt-in and paid,
  the preflight has no HTTP canary, and it is not in `_BAP_ISOLATED`. That is a separate follow-up.
- **Host cross-model exclusion (providers l.110-125).**
  - On a codex host, print the vendor marker `codex` plus every codex-route lane whose `lane_model`
    equals the host model.
  - If the host model is unknown, print `codex gpt-terra gpt-luna`, so the default is safe.
  - `*spark*` is no longer special.
  - `_ba_host` (l.195) recognizes the marker.
- **Things that stay deliberately:**
  - The golden record `tests/hooks/fixtures/adversarial-lane-golden/codex-5.3.rec` and its
    `--provider codex-5.3` call. They prove the alias reaches the client byte-identically.
  - `fixtures/blind-audit/banner-prefixed.txt`.
  - Orphaned `_ar_cooldown_slug` lock and verdict files named after old lanes are harmless and get
    no test.
- **adversarial.log provider column = 14** (1-based), verified 2026-12-01 against `LOG_HEADER` (adversarial-ledger.sh:300: date, run_id, mode, model, input_chars, output_chars, findings, critical, warning, info, duration, exit, input_file, **provider**, outcome, …). The architect's "13" was wrong. Findings log lane = column 4.
- **Out-of-repo consumers** (ai-usage `agent.py`, model-bench `build.py`, Bill hub page): patched in THIS session after the release, in their own repos, as deliverable C3 (no backlog deferral). Each applies the same alias map (`zuvo_lanes.history_canon`) to the provider column.

## Quality Strategy

- Tests follow `~/.claude/rules/test-scope.md`. Each new test names the defect it catches, and each
  regression test is first seen failing on the pre-task tree.
- New cases go into the existing files as table loops. Only two new files: `test-lane-names.sh` and
  the smoke test. About 250-350 new test lines in total.
- **Rename only lane labels** in assertions, `--provider`/`--exclude` arguments and expected
  `providers_used`. Binary stubs (`mkstub agy`, `command -v agy`, `~/.gemini/…`, `agy-cooldown-*`)
  stay as they are. There is no mass sed: test-reviewer-preflight-isolation.sh alone has 352 `agy`
  hits, nearly all binary stubs.
- Old names are kept on purpose in alias-coverage spots:
  - the input rows of test-adversarial-stats.sh, test_bill_unit.py and test_auto_ops.py;
  - the seed row at test-provider-bench-cooldown.sh l.119-124;
  - L5 `--exclude codex-5.3` in test-adversarial-blind-audit.sh;
  - zai.1-3 in test-zai-lane.sh;
  - `byteplus-alt` in the billing guard.
- **Running tests:**
  - Single adversarial tests: `bash tests/adversarial/run.sh <name>`.
  - Hook children run standalone on the Mac; testing.md §5 says the farm is not the verdict for hooks.
  - Full suite: `rt --light bash tests/run-all.sh`. Baseline is 1 known false red,
    `test-test-audit-subprocess-dispatch`, because the farm has no `.git`.
- **CQ gates:**
  - CQ3: input canonicalization.
  - CQ4: the plan-host guard is a billing authorization boundary.
  - CQ8: a missing `zuvo_lanes.py` fails loudly.
  - CQ14: one bash table plus one Python mirror, no third copy.
  - CQ16: billing attribution.
  - CQ19: log/JSON consumers.
  - CQ21: the merge runs inside the existing lock.
- `adversarial-providers.sh` is 1359 lines. Do not split it in this change. T1, T3, T4 and T6 all
  touch it and run strictly one after another (Dependencies).

## Coverage Matrix

| Row ID | Authority item | Type | Primary task(s) | Notes |
|--------|----------------|------|-----------------|-------|
| G1 | codex-5.3 out of default review roster, reachable by --provider | requirement | Task 6, Task 12 | blind-audit keeps it |
| G1b | bench reason recorded in model-registry.sh + model-benchmark.md | deliverable | Task 6 | |
| G1c | host cross-model exclusion by model, not name | requirement | Task 6 | |
| G2 | new names in every output | requirement | Task 3, Task 12 | |
| G2a | old names accepted at every entry point | requirement | Task 1, Task 3 | |
| G2b | name-based decisions → route, plan-host guard fail-closed | constraint | Task 2 | |
| G2c | history readers merge old+new (ledger, cooldown, effectiveness) | requirement | Task 4 | |
| G2d | blind-audit panel + vendor exclusion on new names | requirement | Task 5 | |
| G2e | preflight / blind-audit-codex wrappers | requirement | Task 7 | |
| G2f | Python consumers (stats, Bill, ledgers) merge old+new; gemini pre-2026-08-05 kept apart | requirement | Task 8, Task 9 | |
| G2g | bash/python alias tables cannot drift | constraint | Task 1 | |
| G2h | gemini name collision retired; gemini-api still refused | requirement | Task 3, Task 7 | |
| G2i | docs, skills, bench scripts use new names; installed table wired | deliverable | Task 10, Task 11 | |
| C1 | env var names unchanged; models unchanged | constraint | Task 3, Task 12 | T3 proof + SMOKE1 step 4 |
| C2 | release + autoinstall on Mac and ryzen-dev | deliverable | post-execute (ship) | not a plan task |
| C3 | out-of-repo readers (ai-usage agent.py, model-bench build.py, Bill hub page) read old+new as one lane | deliverable | post-execute, same session | in their own repos; verified by re-rendering each page |

## Review Trail
- Phase 1: full fan-out (Architect → Tech Lead → QA, Opus); CodeSift native core unavailable → git grep.
- Plan reviewer: rev 1 -> ISSUES FOUND (T1 proof used a non-existent `--text` interface; wrong test dirs in T3; T7 missing deps T3/T6; panel lacks lanes_canon standalone; T8/T9 oversized; non-pasteable proofs; G2c/G2e/G2f/C1 proof gaps; docs need T6) -> all fixed in rev 2 (12 tasks)
- Cross-model (rev 1, 5 providers: agy, codex-5.3, openrouter-alt, byteplus-alt, openai-api; status ok, 0 timeouts): 31 findings. Fixed in rev 2 (same as the reviewer's): T7 deps, task sizes, T3 verify paths and fallback, non-pasteable proofs, G2i grep. Fixed in rev 3: provider column resolved (14); ledger rollback snapshot; reader precedence before rewrite; shared `history_canon` date rule for every Python reader; G1 rationale explicit; G1 proof on a non-codex host with a positive control; smoke RED on the base tree; install assertion moved to T8 where it is really red; out-of-repo readers made deliverable C3 (not backlog). Rejected: none.
- Plan reviewer: rev 3 -> ISSUES FOUND (4 path/grep nits: T3 append-retro-contract dir, T2 proof grep string, T4 grep missing 2 cases, stale C3 leftovers) -> fixed in rev 4; one re-review budget spent, residual = none
- Status gate: Approved (owner go-ahead 2026-12-01: "tak lec na co czekasz")

## Task Breakdown

Paths are given in full. Line numbers come from the analysis at `4f6e0a41` and drift, so re-anchor each
one by symbol name: `record_provider_health` is at ledger l.509, `_ar_cooldown_rows` at providers l.840,
`_ar_cooldown_row_now` at l.864.

### Task 1: Alias and route tables, bash and Python, with a sync test
**Files:** `scripts/lib/adversarial-providers.sh`, `scripts/zuvo-home/zuvo_lanes.py` (new), `tests/hooks/test-lane-names.sh` (new)
**Surface:** backend-logic
**Complexity:** standard
**Dependencies:** none
**Failure:** halt
**Execution routing:** default implementation tier

- [ ] RED: `tests/hooks/test-lane-names.sh`.
  - (a) Parse `LANE_ALIASES`/`LANE_ROUTES` out of the module, compare them with
    `zuvo_lanes.ALIASES`/`ROUTES`. Defect caught: the two tables drift and Bill groups differently from
    the driver.
  - (b) Table-test `lane_canon`/`lane_route`:
    - every old→new pair maps;
    - every canonical name maps to itself (no chains);
    - `gemini-api`, `mock-gemini` and unknown names pass through;
    - `mock-*` routes to `mock`.
    - Defect caught: an alias collides with a canonical name.
  - (c) Every lane whose old name was route-sensitive (`byteplus*`, `zai`, `openrouter*`, `codex-*`, `agy`)
    has a `LANE_ROUTES` entry. Defect caught: a lane with no route falls back to its name and skips the
    plan guard.
  - (d) `lanes_canon "agy *"` does not glob.
- [ ] GREEN:
  - Add the data strings and `_lane_kv`/`lane_canon`/`lanes_canon`/`lane_route` after `lanes_filter`.
  - Add `zuvo_lanes.py`: two dicts, `canon`, `route`, and `history_canon(lane, ts)`. `history_canon` returns `gemini-cli-retired` for a `gemini` row dated before 2026-08-05, otherwise `canon(lane)`. It is the one date-aware normalizer every Python history reader uses.
  - In bash, `lane_history_canon <lane> <iso-date>` does the same for awk/bash readers (ledger effectiveness).
  - No caller changes yet, so behaviour is unchanged.
- [ ] Verify: `bash /Users/greglas/DEV/zuvo-wt-lane-names/tests/hooks/test-lane-names.sh && bash tests/adversarial/run.sh test-provider-fanout-cap`
  Expected: exit 0.
- [ ] Acceptance Proof:
  - G2a / G2g:
    - Surface: backend-logic
    - Proof: `bash -c 'source scripts/lib/adversarial-providers.sh; for n in agy codex-5.3 codex-5.4 byteplus-alt zai openrouter-alt openrouter-3 gemini-api; do printf "%s=%s/%s\n" $n "$(lane_canon $n)" "$(lane_route $n)"; done'`
      - The module should only define functions when sourced. If it needs globals, use
        `. tests/lib/adversarial-driver.sh; source <(adv_driver_source scripts/adversarial-review.sh)`
        instead and record which one was used.
      - Then `python3 -c 'import sys; sys.path.insert(0,"scripts/zuvo-home"); import zuvo_lanes as z; print(z.canon("zai"), z.route("deepseek"), z.history_canon("gemini","2026-07-01T00:00:00Z"), z.history_canon("agy","2026-11-01T00:00:00Z"))'`
    - Expected:
      - Bash, one pair per line: `agy=gemini/agy`, `codex-5.3=gpt-terra/codex`, `codex-5.4=gpt-luna/codex`,
        `byteplus-alt=deepseek/byteplus`, `zai=glm/zai`, `openrouter-alt=mimo/openrouter`,
        `openrouter-3=ling/openrouter`, `gemini-api=gemini-api/gemini-api`.
      - Python prints `glm byteplus gemini-cli-retired gemini`.
    - Artifact: `zuvo/proofs/task-1-lane-tables.txt`
- [ ] Commit: `adversarial: one alias and route table for lane names, mirrored in Python`

### Task 2: Decisions by lane route; the plan-host guard stays fail-closed for every spelling
**Files:** `scripts/lib/adversarial-lanes-http.sh`, `scripts/lib/adversarial-providers.sh`, `scripts/lib/adversarial-dispatch.sh`, `tests/adversarial/test-byteplus-billing-guard.sh`, `tests/adversarial/test-zai-lane.sh`
**Surface:** backend-logic
**Complexity:** complex
**Dependencies:** Task 1
**Failure:** halt
**Execution routing:** deep implementation tier

- [ ] RED:
  - Billing guard: loop over {`byteplus`, `byteplus-alt`, `deepseek`, `byteplus-3`} × {metered URL,
    foreign plan host}.
  - zai: loop over {`zai`, `glm`} the same way.
  - Each case expects `refusing` and `refused_without_request`.
  - On the tree with only Task 1 applied it is red: `deepseek` and `glm` match neither `byteplus*` nor
    `zai`.
  - Defect caught: a renamed plan lane sends its plan key to a metered or foreign host.
- [ ] GREEN: replace the name tests with `case "$(lane_route "$lane")"` in:
  - `_plan_endpoint` (lanes-http l.178);
  - streaming (l.884);
  - the OpenRouter guard (l.907): `lane_route "${ZUVO_OR_GUARD_LANE:-$_lane}"`;
  - `_ar_lane_stop` (providers l.1100-1136);
  - the dispatch groups (dispatch l.257-259), by route for openrouter and byteplus;
  - the `codex-*`/`agy*` matches at providers l.195 and dispatch l.474.

  The names stay as they are; Task 3 renames them.
- [ ] Verify: `for t in test-byteplus-billing-guard test-zai-lane test-byteplus-stream test-openrouter-routing test-byteplus-or-fallback test-openrouter-budget; do bash tests/adversarial/run.sh $t || exit 1; done`
  Expected: exit 0.
- [ ] Acceptance Proof:
  - G2b:
    - Surface: backend-logic
    - Proof: `{ bash tests/adversarial/run.sh test-byteplus-billing-guard; bash tests/adversarial/run.sh test-zai-lane; } 2>&1 | tee zuvo/proofs/task-2-plan-host-guard.txt | grep -c 'no request was sent'`
    - Expected: the count is at least 12 (6 spellings × 2 hosts), and no case reports a sent request.
    - Artifact: `zuvo/proofs/task-2-plan-host-guard.txt`
- [ ] Commit: `adversarial: plan host, streaming and stops decided by lane route, not name`

### Task 3: New names inside the driver; old names accepted at every entry point; the dead gemini CLI meaning removed
**Files (production, 4):** `scripts/lib/adversarial-cli.sh`, `scripts/lib/adversarial-providers.sh`, `scripts/lib/adversarial-dispatch.sh`, `scripts/lib/adversarial-lanes.sh`
**Files (tests):**
- The new table goes in `tests/hooks/test-adversarial-exclude-set.sh`.
- Label-only edits:
  - `tests/adversarial/`: `test-provider-fanout-cap.sh`, `test-backward-compat.sh` (BC.6), `test-lane-effort.sh`, `test-lane-error-text.sh`, `test-agy-quota-fallback.sh`, `test-artifact-provenance.sh`, `test-openrouter-free-quota.sh`, `test-byteplus-quota-fallback.sh`, `test-lane-cooldown.sh`, `test-d4-exclude-last.sh`, `test-append-retro-contract.sh`
  - `tests/hooks/`: `test-adversarial-hardening.sh`, `test-adversarial-lane-golden.sh` (only l.454-474), `test-agy-lane-resilience.sh`, `test-cursor-reviewer-routing.sh`, `test-install-cross-providers.sh`
  - `tests/skill-suite/test-task-telemetry-contract.sh` and `scripts/tests/adversarial-review.bats`
  - Locate each file with `ls`/`git ls-files` before editing; where a name is listed under the wrong
    directory, the actual path wins.
**Surface:** backend-logic
**Complexity:** complex
**Dependencies:** Task 2
**Failure:** halt
**Execution routing:** deep implementation tier

Why this task is large: it touches 4 production modules plus test files whose only edits are lane
labels. The production modules must change together, because a half-renamed dispatch case sends
`gemini` nowhere. The label edits must land in the same commit, or every commit between the two is red.
They are direct test files (rule 2), and no new logic goes into them.

- [ ] RED: a table in `tests/hooks/test-adversarial-exclude-set.sh`. Run it with no codex on `PATH` and
  assert on the provider list after exclusions.
  - `--exclude agy` removes `gemini`.
  - `--exclude-last codex-5.4` and `--exclude-last gpt-luna` both remove `gpt-luna`.
  - `ZUVO_REVIEW_PROVIDER=zai` gives `providers_used == ["glm"]`.
  - `--provider gemini` is accepted.
  - `--provider gemini-api` exits with the 2026-08-04 message.
  - `ZUVO_ADV_COOLDOWN_OFF=agy` exempts `gemini`.
  - `ZUVO_ADV_BYTEPLUS_LANES=byteplus-alt` gives `deepseek`.

  Narrow BC.6 to `gemini-api`. Defect caught: an old name no longer matches when it comes from a caller's
  earlier JSON (`--exclude-last`) or from an env list.
- [ ] GREEN:
  - Every entry point goes through `lanes_canon`: cli l.83-97 and l.458; providers l.383, l.407 and
    l.1221; the cooldown-off reader; `ZUVO_REVIEW_TEST_PROVIDERS`.
  - Providers allowlist (l.508-539): add `gemini`; keep the refusal for `gemini-api`.
  - Rename the `lane_model`/`provider_model`/`ledger_model` arms, the roster names (`gemini`, `deepseek`,
    `mimo ling`) and `ARGV_PROMPT_LANES`. Pin default becomes `gemini cursor-agent`.
  - `detect_host_platform` returns `gemini`, not `agy gemini`.
  - Dispatch arms: `gpt-luna` → `run_codex_54`, `gpt-terra` → `run_codex_53`, `gemini` → `run_agy`,
    `glm` → zai env.
  - In lanes.sh: labels `gpt-terra`/`gpt-luna`, `record_lane_effort gemini`, `gemini:` prefixes on
    NOTE/WARN. Calls to the `agy` binary stay.
  - Help text and the "Valid:" message use the new names.
- [ ] Verify (run each command in a separate shell call):
  - `for t in test-provider-fanout-cap test-backward-compat test-lane-effort test-lane-error-text test-agy-quota-fallback test-artifact-provenance test-openrouter-free-quota test-byteplus-quota-fallback test-lane-cooldown test-d4-exclude-last test-append-retro-contract; do bash tests/adversarial/run.sh $t || exit 1; done`
  - `for f in test-adversarial-exclude-set test-adversarial-lane-golden test-agy-lane-resilience test-cursor-reviewer-routing test-install-cross-providers; do bash tests/hooks/$f.sh || exit 1; done`
  - `ADV_HARDENING_ONLY=F33 bash tests/hooks/test-adversarial-hardening.sh`
  - `bash tests/skill-suite/test-task-telemetry-contract.sh`
  - `npx bats@1.11.0 scripts/tests/adversarial-review.bats`

  Expected: every command exits 0, and `git diff --quiet -- tests/hooks/fixtures/adversarial-lane-golden/codex-5.3.rec` exits 0.
- [ ] Acceptance Proof:
  - G2 / G2a / G2h / C1:
    - Surface: backend-logic
    - Proof: `export ZUVO_HOME=$(mktemp -d); scripts/adversarial-review.sh --list-providers 2>&1; scripts/adversarial-review.sh --provider gemini-api --files README.md 2>&1; echo rc=$?; ZUVO_MODEL_CODEX_53=probe-model bash -c 'source scripts/lib/adversarial-providers.sh; lane_model gpt-terra; lane_model codex-5.3'`
    - Expected:
      - The list shows `gemini` and `deepseek`, and no `agy` or `byteplus-alt`.
      - `gemini-api` exits non-zero with the 2026-08-04 message.
      - `lane_model` prints `probe-model` twice, so the env var names are unchanged.
    - Artifact: `zuvo/proofs/task-3-entry-points.txt`
- [ ] Commit: `adversarial: lanes named after their models; old names stay accepted everywhere`

### Task 4: History: the health ledger migrates on rewrite; cooldown and effectiveness read through the aliases
**Files:** `scripts/lib/adversarial-ledger.sh`, `scripts/lib/adversarial-providers.sh`, `scripts/lib/adversarial-dispatch.sh`, `tests/adversarial/test-provider-outcome-refactor-regression.sh`, `tests/adversarial/test-provider-bench-cooldown.sh`
**Surface:** db-data
**Complexity:** complex
**Dependencies:** Task 3
**Failure:** halt
**Execution routing:** deep implementation tier

- [ ] RED:
  - Duplicate merge:
    - Seed an `agy` row at E1 (count 3) and a `gemini` row with the same model at E2 > E1 (count 1). One
      write leaves exactly one row, `gemini` at E2.
    - Inverse case: when the old row is newer, its count survives under the new name.
  - A stale `gemini\tgemini-2.5-pro\t5\t…\tauth` row from the dead CLI does not bench the new lane.
  - bench-cooldown l.119-124: keep the old-name seed `codex-5.3\tgpt-6.1-terra…` and expect the benched
    name `gpt-terra`. This is red on the tree before the task, because the reader matches exactly.
  - `ar_cmd_effectiveness`: an `agy` row and a `gemini` row in the findings log form one group, and a
    `gemini` row dated before 2026-08-05 goes to `gemini-cli-retired`.
  - Reader precedence without a rewrite: give the cooldown reader conflicting `agy`/`gemini` rows in both
    orders and check that the newest epoch decides (`reader-precedence-both-orders`).
  - Snapshot: the first migrating write leaves `provider-health.tsv.pre-lane-rename` byte-equal to the
    pre-write ledger; a second write leaves it untouched (`pre-rename-snapshot`).
  - Defect caught: a renamed lane loses its cooldown history and is dispatched straight into a known
    outage.
- [ ] GREEN:
  - `record_provider_health` (ledger l.509): canonicalize `f[1]` while reading and merge rows on
    (canonical lane, model), the newest `f[4]` winning the whole row, inside the existing lock.
  - `_ar_cooldown_rows` and `_ar_cooldown_row_now`: canonicalize when reading, applying the SAME newest-epoch rule when both spellings are present before any rewrite. Ties go to the row already under the canonical name.
  - Rollback: before the first rewrite that changes a lane name, copy the ledger once, inside the lock, to `provider-health.tsv.pre-lane-rename`. The copy is never overwritten, so a downgrade to v1.6.128 can restore it.
  - `_ar_auth_cached_lanes` (dispatch l.301): canonicalize.
  - `ar_cmd_effectiveness`: awk `canon($4)`, with the date rule.
- [ ] Verify: `bash tests/adversarial/run.sh test-provider-outcome-refactor-regression && bash tests/adversarial/run.sh test-provider-bench-cooldown`
  Expected: exit 0.
- [ ] Acceptance Proof:
  - G2c:
    - Surface: db-data
    - Proof: `bash tests/adversarial/run.sh test-provider-outcome-refactor-regression 2>&1 | tee zuvo/proofs/task-4-ledger-merge.txt | grep -E 'dup-merge|effectiveness|gemini-cli-retired|reader-precedence|pre-rename'`. The test cases are named `dup-merge-newest-wins`, `dup-merge-old-newer`, `dead-cli-row-ignored`, `effectiveness-one-group`, `effectiveness-retired-cli`, `reader-precedence-both-orders` and `pre-rename-snapshot`.
    - Expected: all seven cases print PASS.
    - Artifact: `zuvo/proofs/task-4-ledger-merge.txt`
- [ ] Commit: `adversarial: health ledger merges old lane names on rewrite; cooldown reads through aliases`

### Task 5: The blind-audit panel on the new lane names
**Files:** `scripts/lib/blind-audit-panel.sh`, `scripts/lib/adversarial-blind-audit.sh`, `tests/hooks/test-blind-audit-panel.sh`, `tests/hooks/test-adversarial-blind-audit.sh`
**Surface:** backend-logic
**Complexity:** standard
**Dependencies:** Task 3
**Failure:** halt
**Execution routing:** default implementation tier

The panel is a standalone library. In production the driver loads it (`ar_ba_setup`,
adversarial-blind-audit.sh l.43), so `lanes_canon` is defined there. When the panel is sourced on its own
(test-blind-audit-panel.sh, `~/.zuvo/blind-audit-panel.sh`), a `declare -F lanes_canon` guard falls back to
passing names through unchanged. That fallback is the identity, not a third copy of the table (CQ14).

- [ ] RED: a table test of `bap_vendor_excluded`.
  - A codex host excludes `gpt-terra`, `gpt-luna` and `openai-api`.
  - Antigravity excludes `gemini`.
  - With the driver loaded, `ZUVO_BLIND_AUDIT_ALLOWLIST=codex-5.3` is canonicalized before the vendor check.
  - Sourced standalone, the panel neither errors nor calls an undefined function.
  - test-adversarial-blind-audit.sh l.652 expects `gpt-terra gpt-luna`. L5 keeps `--exclude codex-5.3`
    and its expected exit 1.
  - Defect caught: an old name gets past vendor exclusion, and the host ends up reviewing its own code.
- [ ] GREEN:
  - `bap_argv_lanes` becomes `gemini kimi`, and `_BAP_ISOLATED` lists canonical names.
  - The `bap_vendor_excluded` arms list canonical names: codex → `gpt-terra gpt-luna openai-api`,
    antigravity → `gemini`.
  - The allowlist goes through the guarded `lanes_canon`.
  - adversarial-blind-audit.sh l.71-113: where `agy` is a lane label, it becomes `gemini`.
- [ ] Verify: `bash tests/hooks/test-blind-audit-panel.sh && bash tests/hooks/test-adversarial-blind-audit.sh && bash tests/hooks/smoke-blind-audit.sh`
  Expected: exit 0.
- [ ] Acceptance Proof:
  - G2d:
    - Surface: backend-logic
    - Proof: `bash tests/hooks/test-blind-audit-panel.sh 2>&1 | tee zuvo/proofs/task-5-blind-audit-vendor.txt | grep -E 'vendor-|standalone'` (cases `vendor-codex-host`, `vendor-antigravity`, `vendor-allowlist-alias`, `standalone-no-driver`)
    - Expected: all four cases print PASS.
    - Artifact: `zuvo/proofs/task-5-blind-audit-vendor.txt`
- [ ] Commit: `blind-audit: panel and vendor exclusion on canonical lane names`

### Task 6: Terra leaves the default review roster; host exclusion goes by model; bench record
**Files:** `scripts/lib/adversarial-providers.sh`, `shared/includes/model-registry.sh`, `docs/runbook/model-benchmark.md`, `tests/adversarial/test-codex-lane-defaults.sh`, `tests/hooks/test-adversarial-claude-lane-bench.sh`
**Surface:** config
**Complexity:** complex
**Dependencies:** Task 4, Task 5
**Failure:** halt
**Execution routing:** deep implementation tier

- [ ] RED:
  - With a stub `codex` on `PATH`, `--list-providers --mode code` lists no codex-route lane, and
    `--mode blind-audit` lists `gpt-terra`.
  - A host-model table on a codex host:
    - `CODEX_MODEL=gpt-6.1-terra` excludes only `gpt-terra`;
    - the luna model excludes only `gpt-luna`;
    - an unknown model excludes both and prints a NOTE.
  - Red today: l.120 excludes `codex-5.4` on a terra host.
  - claude-lane-bench l.241: the `live_case "Host detected: codex-5.4"` text changes.
  - Defect caught: a codex host excludes the wrong codex lane, which is self-review.
- [ ] GREEN:
  - Remove `client_available codex … codex-5.3` from the review-mode roster (l.287), and add a
    blind-audit-only arm that adds `gpt-terra`.
  - Host exclusion (l.110-125): print the `codex` marker plus the lanes whose `lane_model` equals the host
    model; when the model is unknown, both.
  - `_ba_host` (l.195) accepts the marker.
  - Rewrite the comments at l.285-316 and l.485.
  - `model-registry.sh` after l.104, a 2026-12-01 note:
    - out of the default, with no replacement;
    - sol62-low adds +5 over a set holding sol62-medium via openai-api, inside the ±10 noise;
    - still reachable with `--provider gpt-terra` or `codex-5.3`;
    - blind audit still uses it.
  - `model-benchmark.md`: a 2026-12-01 row with the same text plus the rename list.
- [ ] Verify: `bash tests/adversarial/run.sh test-codex-lane-defaults && bash tests/hooks/test-adversarial-claude-lane-bench.sh && bash tests/adversarial/run.sh test-provider-fanout-cap`
  Expected: exit 0.
- [ ] Acceptance Proof:
  - G1 / G1b / G1c:
    - Surface: config
    - Proof: `d=$(mktemp -d); cp tests/hooks/fixtures/model-subprocess/spy-cli "$d/codex"; chmod +x "$d/codex"; H=$(mktemp -d); run(){ env -i HOME="$H" ZUVO_HOME="$H/.zuvo" CLAUDECODE=1 PATH="$d:/usr/bin:/bin:/opt/homebrew/bin" scripts/adversarial-review.sh --list-providers "$@"; }; run --mode code; run --mode blind-audit; grep -n '2026-12-01' shared/includes/model-registry.sh docs/runbook/model-benchmark.md; bash tests/adversarial/run.sh test-codex-lane-defaults 2>&1 | grep host-model`
    - Expected:
      - The host is claude (`CLAUDECODE=1`, no codex env), so host exclusion cannot be what removes terra.
      - Code mode lists neither `gpt-terra` nor `gpt-luna`.
      - Blind-audit mode on the same host lists `gpt-terra`, the positive control that codex WAS detected.
      - Both records are present.
      - The 3 host-model cases print PASS.
    - Artifact: `zuvo/proofs/task-6-roster.txt`
- [ ] Commit: `adversarial: terra leaves the default review roster; codex host excludes its own model's lane`

### Task 7: Wrappers: reviewer-preflight and blind-audit-codex
**Files:** `scripts/reviewer-preflight.sh`, `scripts/blind-audit-codex.sh`, `tests/hooks/test-reviewer-preflight-isolation.sh`, `scripts/tests/blind-audit-codex.bats`
**Surface:** integration
**Complexity:** standard
**Dependencies:** Task 3, Task 6
**Failure:** halt
**Execution routing:** default implementation tier

The preflight's only source of candidates is the driver's `--list-providers --mode blind-audit`
(reviewer-preflight.sh l.483), and it does not source the providers module. `pf_map_lane` therefore maps
the names the driver prints. Those names are canonical after Task 3, and `gpt-terra` is in the blind-audit
roster after Task 6.

- [ ] RED:
  - `pf_map_lane` maps `gpt-terra`, `gpt-luna` and `codex-5.3` to `codex`.
  - blind-audit-codex.bats:
    - `codex` gives `DRIVER_PROVIDER=gpt-terra`;
    - `gemini` is no longer rejected (the old rejection test is flipped);
    - `--model X` with `gemini` sets `ZUVO_AGY_MODEL`.
  - Defect caught: the preflight treats `gpt-*` as a vendor of its own, never canaries it, and the lane is
    never a candidate.
- [ ] GREEN:
  - `pf_map_lane`: an explicit `gpt-terra|gpt-luna|codex-5*` → `codex` arm. A plain case, because the
    module is not loaded there.
  - Delete the dead gemini CLI canary arm (l.713). `agy)` becomes `gemini|agy)` and still calls the `agy`
    binary.
  - blind-audit-codex.sh l.184-201: `agy|gemini) DRIVER_PROVIDER=gemini`,
    `codex) DRIVER_PROVIDER=gpt-terra`; drop the rejection; update the `HOST_EXCLUDE` comment.
- [ ] Verify: `bash tests/hooks/test-reviewer-preflight-isolation.sh && npx bats@1.11.0 scripts/tests/blind-audit-codex.bats scripts/tests/reviewer-model-route.bats && bash tests/hooks/test-reviewer-route-cross-vendor.sh`
  Expected: exit 0.
- [ ] Acceptance Proof:
  - G2e / G2h:
    - Surface: integration
    - Proof: `{ npx bats@1.11.0 scripts/tests/blind-audit-codex.bats; bash tests/hooks/test-reviewer-preflight-isolation.sh 2>&1 | grep pf_map_lane; } | tee zuvo/proofs/task-7-wrappers.txt`
    - Expected:
      - The bats cases `codex maps to gpt-terra`, `gemini accepted` and `gemini --model sets ZUVO_AGY_MODEL` are ok.
      - The three `pf_map_lane` cases print PASS.
    - Artifact: `zuvo/proofs/task-7-wrappers.txt`
- [ ] Commit: `reviewer wrappers: gpt-* lanes map to the codex canary; gemini means Antigravity`

### Task 8: adversarial-stats merges old and new lanes and bills by route
**Files:** `scripts/zuvo-home/adversarial-stats`, `tests/hooks/test-adversarial-stats.sh`, `tests/hooks/test-install-wiring.sh`
**Surface:** backend-logic
**Complexity:** standard
**Dependencies:** Task 1
**Failure:** halt
**Execution routing:** default implementation tier

- [ ] RED: the provider column is 14 (verified, see Technical Decisions). Then:
  - an `agy` row plus a `gemini` row give one `gemini` group with runs=2;
  - a `gemini` row dated before 2026-08-05 is its own group, billed as "Google Gemini API (retired CLI)";
  - `deepseek` bills as BytePlus, `mimo`/`ling` as OpenRouter, `glm` as Z.ai.
  - The old-name input rows stay; only the expected labels change.
  - Defect caught: one lane's runs and cost are split across two rows, and new lanes are billed "unknown".
- [ ] GREEN:
  - Bill by exact route through `zuvo_lanes.route()`, with the date guard.
  - Use `zuvo_lanes.history_canon(lane, row_date)` for grouping; the date guard lives there, not here.
  - Import from the script's own directory. If the import fails, exit loudly with
    `zuvo_lanes.py missing — reinstall` (CQ8).
  - RED also includes `missing-table-fails-loud`: run stats from a copy of the script with no
    `zuvo_lanes.py` beside it. Expect a non-zero exit and that message, not a traceback.
  - `test-install-wiring.sh`: after a sandbox install, `~/.zuvo/zuvo_lanes.py` exists and `~/.zuvo/adversarial-stats --help` runs without ImportError. This is red before this task, because the stats import does not exist yet.
- [ ] Verify: `bash tests/hooks/test-adversarial-stats.sh && bash tests/hooks/test-install-wiring.sh`
  Expected: exit 0.
- [ ] Acceptance Proof:
  - G2f (stats):
    - Surface: backend-logic
    - Proof: `bash tests/hooks/test-adversarial-stats.sh 2>&1 | tee zuvo/proofs/task-8-stats-merge.txt | grep -E 'merge|retired|route-billing'`
    - Expected:
      - `merge-old-new` PASS: one gemini group, runs 2.
      - `retired-cli-split` PASS.
      - `route-billing` PASS for deepseek, mimo, ling and glm.
    - Artifact: `zuvo/proofs/task-8-stats-merge.txt`
- [ ] Commit: `adversarial-stats: one row per lane across old and new names, billed by route`

### Task 9: Bill and the review ledgers read old and new lane names as one lane
**Files (production, 5):** `scripts/zuvo-home/zuvo_bill_tick.py`, `scripts/zuvo-home/zuvo_bill_status.py`, `scripts/zuvo-home/zuvo_bill_judge.py`, `scripts/zuvo-home/zuvo_review_ledger.py`, `scripts/zuvo-home/zuvo_escapes_ledgerjoin.py`
**Files (tests):** `tests/hooks/test_bill_unit.py`, `tests/hooks/test_auto_ops.py`
**Surface:** backend-logic
**Complexity:** standard
**Dependencies:** Task 1
**Failure:** halt
**Execution routing:** default implementation tier

Five production files, each a one-line `canon()` change at its call site. They ship in one commit, so that
Bill's precision and agreement numbers never come from a mix of merged and split lanes.

- [ ] RED:
  - Bill judge: findings from an `agy` row and from a `gemini` row count as ONE lane for agreement.
  - Bill status: per-lane precision merges the two.
  - A `gemini` row dated before 2026-08-05 stays `gemini-cli-retired`.
  - The old-name inputs stay.
  - Defect caught: one reviewer counted as two agreeing reviewers, and precision split across two rows.
- [ ] GREEN: apply `zuvo_lanes.history_canon(lane, ts)` in Bill tick (l.59), status (l.48-51, 89-90), judge (l.70, 269),
  `LedgerRow.provider` and ledgerjoin. Use the same loud import failure as Task 8.
- [ ] Verify: `python3 -m pytest -q tests/hooks/test_bill_unit.py tests/hooks/test_auto_ops.py && bash tests/hooks/test-bill.sh`
  Expected: exit 0.
- [ ] Acceptance Proof:
  - G2f (Bill):
    - Surface: backend-logic
    - Proof: `python3 -m pytest -q tests/hooks/test_bill_unit.py -k 'alias or retired' 2>&1 | tee zuvo/proofs/task-9-bill-merge.txt`
    - Expected: the selected tests pass, and there is at least 1 agreement case and 1 retired-CLI case.
    - Artifact: `zuvo/proofs/task-9-bill-merge.txt`
- [ ] Commit: `Bill and review ledgers read old and new lane names as one lane`

### Task 10: The bench scripts use the new names
**Files:** `scripts/bench/run-lane.sh`, `scripts/bench/bench-or.py`
**Surface:** integration
**Complexity:** standard
**Dependencies:** Task 3, Task 8
**Failure:** halt
**Execution routing:** default implementation tier

- [ ] RED: none. These are lane-label edits in bench tooling, and the alias behaviour they rely on is already covered by Task 1 (b) and Task 3. No new defect can be named, so there is no new test (test-scope.md).
- [ ] GREEN: `--provider gemini` and the other new names; `../zuvo-home` on `sys.path` where the alias table is read.
- [ ] Verify: `bash tests/benchmark-suite/test-bench-harness.sh && test -z "$(git grep -nwE 'agy|zai|byteplus-alt|openrouter-alt|openrouter-3|codex-5\.[34]' -- scripts/bench | grep -viE 'agy (-p|binary|CLI|models)|command -v agy|~/\.gemini|alias')"`
  Expected: exit 0.
- [ ] Acceptance Proof:
  - G2i (bench):
    - Surface: integration
    - Proof: the Verify commands followed by `echo rc=$?`.
    - Expected: `rc=0`.
    - Artifact: `zuvo/proofs/task-10-bench.txt`
- [ ] Commit: `bench: lane labels follow the model-named lanes`

### Task 11: Shared includes, skills and docs
**Files:** `shared/includes/cross-provider-review.md`, `shared/includes/env-compat.md`, `shared/includes/test-reviewer-routing.md`, `skills/agent-benchmark/SKILL.md`, `skills/refactor/references/review.md`, `docs/adversarial-providers.md`
**Surface:** docs
**Complexity:** standard
**Dependencies:** Task 6, Task 10
**Failure:** halt
**Execution routing:** default implementation tier

These are docs only. There are 6 files and no logic, so the boundary is justified.

- [ ] RED: docs only, so no test.
- [ ] GREEN:
  - Replace lane labels with the new names.
  - `cross-provider-review.md` drops codex from the default roster (Task 6).
  - `docs/adversarial-providers.md` gets an "Old name → new name" table and a note that old names are
    accepted forever.
  - Leave binary names alone: `agy -p`, `~/.gemini`, `codex exec`.
- [ ] Verify: `bash scripts/validate-skills.sh && test -z "$(git grep -nwE 'agy|zai|byteplus-alt|openrouter-alt|openrouter-3|codex-5\.[34]' -- shared/includes/cross-provider-review.md shared/includes/env-compat.md shared/includes/test-reviewer-routing.md skills/agent-benchmark/SKILL.md skills/refactor/references/review.md docs/adversarial-providers.md scripts/bench | grep -viE 'alias|old name|formerly|agy (-p|binary|CLI)|~/\.gemini|command -v agy|agy models')"`
  Expected: exit 0.
- [ ] Acceptance Proof:
  - G2i (docs):
    - Surface: docs
    - Proof: the `test -z` command from Verify, followed by `echo rc=$?`.
    - Expected: `rc=0`.
    - Artifact: `zuvo/proofs/task-11-docs.txt`
- [ ] Commit: `docs: lanes named after their models across includes, skills and docs`

### Task 12: Whole-feature smoke test
**Files:** `tests/adversarial/test-lane-rename-smoke.sh` (new)
**Surface:** integration
**Complexity:** standard
**Dependencies:** Task 6, Task 7, Task 8, Task 9, Task 10, Task 11
**Failure:** halt
**Execution routing:** default implementation tier

- [ ] RED: SMOKE1 below. Seen failing on the BASE tree `4f6e0a41`: run the new script with `ZUVO_DRIVER=<a worktree at 4f6e0a41>/scripts/adversarial-review.sh` (a temporary `git worktree add --detach`, removed afterwards by the orchestrator). It must fail at step 1, where terra is still in the default roster, and at step 2, where the log reads `codex-5.3`.
- [ ] GREEN: no production change. The script honours `ZUVO_DRIVER`, defaulting to the worktree driver. The out-of-repo readers are deliverable C3, done after the release.
- [ ] Verify: `bash tests/adversarial/run.sh test-lane-rename-smoke && rt --light bash tests/run-all.sh`
  Expected: the smoke test passes, and run-all is green except the known baseline
  `test-test-audit-subprocess-dispatch` (the farm has no `.git`). Hook children that are red on the farm
  are re-run standalone on the Mac (testing.md §5).
- [ ] Acceptance Proof:
  - G1 / G2 / C1:
    - Surface: integration
    - Proof: SMOKE1.
    - Expected: steps 1-4 PASS.
    - Artifact: `zuvo/proofs/smoke-lane-rename.txt`
- [ ] Commit: `tests: end-to-end smoke for lane rename and terra leaving the default roster`

## Whole-feature Smoke Proofs

- **SMOKE1 — lane rename end to end**
  - Preconditions:
    - `env -i` with a temporary `HOME` and `ZUVO_HOME`.
    - `PATH` holds `tests/hooks/fixtures/model-subprocess/spy-cli` as `codex`, plus a stub `agy`.
    - `CLAUDECODE=1`.
  - Proof:
    1. `--list-providers --mode code`: no codex-route lane, `gemini` present, `agy` absent.
       `--mode blind-audit`: `gpt-terra` present.
    2. `--provider codex-5.3 --mode code --files X --json` with a canned spy reply:
       - exit 0;
       - `providers_used == ["gpt-terra"]`;
       - the spy recorded the model `gpt-6.1-terra`;
       - column 14 (`provider`) of `adversarial.log` reads `gpt-terra`.
    3. Seed `agy\t<ledger_model gemini>\t3\t$now\tauth`, then run `--provider gemini,mock-success --multi`:
       - stderr shows `gemini` benched, and there is no agy spy record;
       - afterwards `provider-health.tsv` has no `agy` row and exactly one `gemini` row.
    4. `ZUVO_MODEL_CODEX_53=probe-model --provider gpt-terra …`: the spy recorded `probe-model`. The env
       var names still steer the renamed lane.
  - Expected: all four steps hold. That proves an old name is accepted and logged under the new name, the
    model and the env controls are unchanged, and the history carries over.
  - Artifact: `zuvo/proofs/smoke-lane-rename.txt`
