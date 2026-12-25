# Testing & Verification Runbook

How to verify this repo — before a commit, before a release, and on the periodic deep audit.
Written 2026-08-01 after the MD/gate/rules/pattern-doc audit sweep, so that sweep is repeatable
instead of a one-off.

**The rule this repo runs on:** a check that only says "no errors" proves nothing about what it
did not look at. Every layer below states what it CANNOT catch, and the periodic audit exists
precisely for that residue.

---

## 0. Prerequisites (check once per machine)

```bash
python3 --version        # required — validators, generator, coverage gate
rg --version             # required by tests/seo-suite (its absence FAILED the suite silently once)
jq --version             # adversarial JSON mode
bats --version           # OPTIONAL — scripts/tests/*.bats group SKIPs without it (not a failure)
shellcheck --version     # OPTIONAL — gates all shell files at 0 errors + a ratcheted
                         #            warning count (B-SHELLCHECK); loud SKIP if absent
ruff --version           # OPTIONAL — Python lint gate, ratcheted; loud SKIP if absent
mypy --version           # OPTIONAL — Python type gate at hard zero; loud SKIP if absent
ls ~/.zuvo/{append-runlog,append-retro,verify-audit,compute-preload}   # telemetry + gates
adversarial-review --help | head -3     # cross-model review CLI
```

A missing optional tool must be reported in the run summary, never silently absorbed. `bats`
absent is a legitimate SKIP; `rg` absent is a broken run that LOOKS like a test failure.

**`shellcheck` is now one of those tools** (B-SHELLCHECK, 2026-08-18). `tests/hooks/test-shellcheck.sh`
gates the repo's 273 shell files at **zero errors** and ratchets warnings against a number written in
plain sight at the top of that file. Absent shellcheck it prints a loud SKIP rather than passing
quietly — the repo spent months with no shell linting at all, and a gate that disappears silently is
how that state persists.

Two things about it worth knowing before you touch it:

- **The corpus selector excludes the polyglot `sh`/`python` helpers** in `scripts/zuvo-home/` (they
  open `#!/bin/sh` and re-exec python3 on line 8). A selector that keys on the shebang alone lints
  Python as shell and reports **52 errors, all false** — enough noise to hide the 3 real ones.
- **When you fix warnings, LOWER `MAX_WARNINGS`.** The test prints the new number when the count
  drops. Raising it to make a run green is the one edit that defeats the whole mechanism.

**`ruff` and `mypy` are the Python half** (`tests/hooks/test-python-lint.sh`, same entry). mypy is a
HARD ZERO — it found a real defect on its first run and is clean now, so a ratchet would be weaker.
ruff is ratcheted at `MAX_RUFF`, same rule as above.

- **The corpus includes the extensionless POLYGLOT sh/python helpers** in `scripts/zuvo-home/`.
  A `*.py` glob misses nearly all of this repo's Python.
- **mypy is scoped to `*.py`** because it resolves module names from paths and cannot handle the
  polyglots. That is a tooling limit, not a reason to skip the files it can check.
- Both gates read `git ls-files`, so an UNTRACKED file is invisible to them. Intentional (untracked
  files do not ship), and worth knowing when a probe seems not to fire.

---

## 1. The five commands (in this order, always)

| # | Command | Time | What it proves |
|---|---------|------|----------------|
| 1 | `bash scripts/validate-skills.sh` | ~10 s | Structural lint: frontmatter, H1, argument tables, mandatory-file-loading blocks, **include-path integrity** (existence + canonical depth), **count consistency** across 8 files, gate-region freshness |
| 2 | `python3 scripts/gen-gate-copies.py` | ~1 s | Every GENERATED gate region matches the registry (no `--write` = read-only check; prints `N stale`) |
| 3 | `bash tests/gates/test-gate-consistency.sh` | ~5 s | Gate-family invariants: contiguous IDs, no hand-maintained copy outside the registry, no stale `AP1-APnn` range claims, percentage-not-count thresholds, criticality vocabulary, CAP9↔CQ11 paired limits |
| 4 | `python3 scripts/audit-registry-integrity.py` | ~1 s | Cross-registry referential integrity: pentest probes ↔ finding types ↔ safe patterns, check↔fix pairing, severity-vocabulary rows |
| 4b | `python3 scripts/verify-review-claims.py --claims <artifact> --anchor <range>` | ~1 s | Review's Validity Gate claims (sub-agent dispatches, adversarial passes, self-review `--multi`) against the HARNESS-written session transcript — the only check that can catch a typed-but-not-done gate |
| 5 | `bash tests/run-all.sh` | ~2-3 min | The whole child suite — hooks, seo/geo/pentest/benchmark/skill suites, bats corpus (`tests/run-all.sh --list` prints the current set). `RESULT: PASS=n FAIL=0` is the only acceptable outcome |

Anything that edits a gate: run 1→2→3. Anything that edits a registry: add 4. Anything else: 1 then 5.

```bash
# One-liner for "am I clean right now"
bash scripts/validate-skills.sh && python3 scripts/gen-gate-copies.py \
  && bash tests/gates/test-gate-consistency.sh \
  && python3 scripts/audit-registry-integrity.py --strict && bash tests/run-all.sh
```

**On the test farm:** run the default fast suite with `rt --git=full bash tests/run-all.sh`.
The X8 check in `test-test-audit-subprocess-dispatch.sh` compares the shipped Phase 3b command
with historical commit `e6c2bedda3e576c2b7fbe6715df8d74ab3cbbf3a`; it requires Git metadata and that
object. A normal farm snapshot has no `.git` and fails this check. `--git=full` supplies the history;
it does not enable the `ZUVO_TEST_SCOPE=full` provider/Docker scope.

**Container-starting tests need patience, not a timeout.** `tests/infra-suite/*` brings up Docker
fixtures on fixed loopback ports. Run them in the background and WAIT; a timeout kills the script
and orphans the containers, and the next run then fails on a port conflict that looks like a flake.
If you must stop one, run the compose `down -v --remove-orphans` shown in §5 afterwards.

**Scope switch:** `ZUVO_TEST_SCOPE=full bash tests/run-all.sh` adds `tests/adversarial/run.sh`
(hits real provider CLIs — slow, needs auth) and `tests/infra-suite/test-suite-e2e.sh` (starts
three Docker containers and drives real SSH). Default `fast` is what you run per change.

**Reading a slow run.** `run-all.sh` prints each child's wall clock next to its PASS/SKIP line and
a `slowest children` table before the summary. Start there rather than guessing — the two costs
that made this suite take 13 minutes were both invisible until somebody hand-timed files one at a
time: the Docker infra e2e (400s+, over half the run, since moved to `full`) and six redundant
distribution builds. Nothing in the output had ever named a suspect, because the runner reported
counts and no durations at all.

**Why a markdown-only repo has minute-scale tests.** Four children run a real
`build-<platform>-skills.sh` over all 57 skills — they test the *installer and the four platform
builds*, not the skills; the markdown is their input, not their subject. `tests/lib/dist-build.sh`
memoizes each platform once per suite run (`ZUVO_DIST_CACHE`, a temp dir run-all creates and
deletes), so six builds became four and no child can truncate a `dist/` tree another is asserting
against. Running one of those files by hand still performs a real build — the helper is a
pass-through when the variable is unset.

---

## 2. Per-change-type checklist

| You changed… | Run | Also |
|---|---|---|
| A gate row in `shared/includes/gate-registry.md` | 1→2 (`--write`)→3 | Sweep prose ranges: `grep -rn 'CQ1-CQ40\|Q1-Q25\|CAP1-CAP29\|AP1-AP32' --include='*.md' .` — the range guard catches ranges, **not** prose counts like "30 anti-patterns" (that one shipped) |
| A skill (`skills/*/SKILL.md`) | 1, 5 | `bash scripts/build-codex-skills.sh "$PWD"` — the Codex build fails on Claude-Code-only tool names the validator does not check |
| A check/fix registry or the pentest family | 1, **4**, 5 | `--strict` in the pre-commit loop: an unreachable fix type or a dangling probe id is invisible to every other check |
| A shared include | 1, 5 | Check its loaders: `grep -rln '<filename>' skills/ shared/` — an include nobody loads is dead weight |
| A rules file | 1, 5 | Verify at least one stack-detection table routes to it (`skills/{review,using-zuvo,refactor,security-audit}/SKILL.md`) |
| Adding a skill | The 8-place checklist in `CLAUDE.md` → then 1, 5 | `count-consistency: OK (N)` must show the new N |
| Any Python edit, especially one made by a script | 1 | `rt --light bash tests/hooks/test-python-no-shadowed-defs.sh` — stdlib-only, so it runs where ruff does not. It exists because the farm has neither ruff nor mypy: a scripted edit left two `def cmd_archive` in one file, ruff's F811 would have caught it, the Python gate printed `SKIP`, and the suite reported PASS with the dead duplicate in it |
| The backlog archive / dedup rule (`backlog-protocol.md`, `skills/backlog`, `scripts/zuvo-home/backlog-*`, the auto-archive block in `append-runlog`) | 1, 5 | `rt --light bash tests/hooks/test-backlog-archive-dedup.sh` — A2 is the probe (an archived id must not read as new), A3 the one that catches a key that moves when an entry is closed, A5 the symlink fork, A13 that ONE resolved entry is already a finding (the size threshold it replaced is why the feature went unused for two days), A14 that the move happens in `append-runlog` and cannot block a run, A16 that archiving into an already-inconsistent namespace is refused, A17 that an ordinal id (`B-70`) is a position and not an identity, A18 that `drop-stale` keeps the removed problem statement, A19 that the INSTALLED hook is run rather than grepped, A25 that an entry is not one line, A27 that a resolution marker in prose is not a closure, A29 that a warning survives the hook's output filter |
| A provider model or effort (`shared/includes/model-registry.sh`, provider defaults in `scripts/adversarial-review.sh`) | 1, 5 | Benchmark first: `docs/runbook/model-benchmark.md`. Measure every candidate the same day and re-run the reference. A gap under ~10 marginal defects is noise, not a result |
| A hook / `scripts/*.sh` | `bash -n <file>`, 5 | Hook tests live in `tests/hooks/`; add one for new behavior |
| Anything shipped to users | all five + `./scripts/install.sh` | Restart the client app AFTER install completes (Codex indexes skills at launch) |

---

## 3. Review gate (before push)

This repo gates its own pushes on review coverage (`hooks/lib/pipeline-gate-lib.sh`). A change of
≥3 production files or ≥150 lines needs a review artifact whose content key matches the pushed
blobs:

```bash
/zuvo:review <base>..<head>          # writes memory/reviews/<base7>..<head7>-<slug>.md + proof
scripts/review-artifact-sync.sh --check      # the push gate's verdict on the artifact, before you rely on it
```

The artifact needs a real `adversarial:` proof file with ≥2 `REVIEW BY:` provider lines (or one plus an honest single-provider note) —
`zuvo/context/` or `zuvo/proofs/`; it may cite several proofs (repeated lines or a comma list) and
every one must pass. An artifact without its proof reads to the gate exactly like "never reviewed".
`--check` applies that same gate verdict: it exits 1 wherever the push gate would refuse (missing,
truncated, blind-audit or weak proof included) and 2 when the gate library cannot be loaded.

---

### Verify review scope and interruption

Use a throwaway checkout for the fixture. These tests use mock providers, keep the real
three-pass limit under test and avoid writing to the author's files.

```bash
rt env ADV_HARDENING_ONLY=F54 bash tests/hooks/test-adversarial-hardening.sh
rt env ADV_HARDENING_ONLY=F41 bash tests/hooks/test-adversarial-hardening.sh
rt bash tests/infra-suite/test-infra-agents.sh
rt bash tests/hooks/test-noverify-content-binding.sh
rt bash tests/gates/test-verify-review-claims.sh
rt bash tests/adversarial/run.sh test-pass-cap test-review-access test-input-chunking
```

An invocation in a transcript only establishes that someone requested a review. For a dynamic
wrapper, retain `UNKNOWN` unless a literal call can be verified. Check the exit status and proof.
Each `review_input_oid` identifies the normalized input to one part (trailing newlines replaced
by one newline). A complete chunked pass also has a `review_group_oid`. Compare the appropriate
ID with the refused `unreviewed_input_oid` on exit 7. An overlap in paths can exhaust the budget
even when the bytes differ. Keep later changes separate and record the outstanding scope.

The commit check reads full object IDs from the index, including changes of file type.
An unreadable index blocks the commit. A diff with no hunks cannot establish a regular
file's contents. For a rename or permission change, include the full regular file in
the review with `--files` and verify that its staged bytes match. For symlinks, review
the complete staged patch with the link text. Reading the target file proves different
bytes. Binary placeholders cannot establish coverage.

For a live review use `ZUVO_REVIEW_ACCESS=read` for Claude and Codex. Compare the checkout
before and after the run. The driver's snapshots cover Git-visible files and can detect edits
to already dirty files. Changes reverted between snapshots are invisible. Investigate any
`tree_modified_during_review` warning without restoring files automatically.

---

## 4. Periodic deep audit (quarterly, or after a big feature wave)

The suite verifies STRUCTURE. It cannot verify that a document tells the truth. That is this
section — the procedure that produced the 2026-08-01 sweep, in repeatable form.

### 4.1 Scope inventory

```bash
git ls-files '*.md' | awk -F/ '{print $1}' | sort | uniq -c | sort -rn
ls rules/*.md | wc -l ; ls shared/includes/*.md | wc -l ; ls skills/*/SKILL.md | wc -l
```

Audit in four batches, one agent each (they are independent; run in parallel):
1. **Core quality** — `rules/cq-*.md`, `file-limits.md`, `security.md`
2. **Testing** — `rules/testing.md` + the `shared/includes/test-*.md` family + `q-scoring-protocol.md`
3. **Stacks** — `rules/{python,php,yii2,nestjs,express,go,rust,dotnet,ruby,astro,payload,sanity,typescript,react-nextjs}.md`
4. **Registries & examples** — pentest family, seo/geo/content/infra check+fix registries, `write-e2e/references/*`

### 4.2 The five questions each agent answers per file

1. **Purpose-fit** — one clear job? content that belongs elsewhere?
2. **Correctness for the current year** — deprecated/removed APIs (this is where PHPUnit 12's
   removed `addMethods()` and Express 5's changed async-error semantics surfaced), version-stale
   claims, wrong facts.
3. **Does every example implement its own prose?** ← the highest-yield question in the whole
   procedure. Two of the most serious findings of the last sweep came from it (a path-traversal
   example that realpath'd the wrong directory; a mock guide whose rule contradicted its own
   snippet). Grep and row-counting cannot find this class.
4. **Duplication / drift** — same content in two files that load together, or two copies that
   have diverged (one has a fix the other never got).
5. **Load path** — who reads this file? An authoritative document nobody loads is as broken as a
   missing one, and a pointer into a file the tier SKIPs is worse (it looks correct).

### 4.3 Mechanical integrity checks

```bash
python3 scripts/audit-registry-integrity.py            # human output, exit 0
python3 scripts/audit-registry-integrity.py --strict   # exit 1 on any finding (use in CI/gates)
```

Checks that the suite structurally cannot: every `probe_template_id` the pentest finding map
references is defined (and vice versa), every `finding_type` used by a safe-pattern row exists,
every seo/geo/content fix type is emittable by at least one check row (deliberate
manual-escalation types are allowlisted in the script, not silently ignored), and every skill
that cites `severity-vocabulary.md` has a row in it. Each of those was a real defect on
2026-08-01 — 11 dangling probes, 2 undefined finding types, 4 unreachable geo fix types with
~140 lines of dead templates, 4 missing severity rows.

```bash
python3 scripts/check-skill-structure.py --verbose     # per-skill, run 1 already calls it silently
```

Two classes that reading the files does NOT catch, both proven on real defects. A code fence
closed in the WRONG PLACE still passes a parity count of ```` ``` ````, and that hid eight skills
whose `### Retrospective (REQUIRED)` section sat inside the completion block's fence — rendering
as sample output to print rather than an instruction to follow. Those are the exact steps the
retro-gate enforces, so a skill could reach COMPLETE with all three log files empty. Separately,
a duplicate ordinal in a Mandatory File Loading list is cosmetic, but it hid four skills printing
a file as READ that their prose never told the agent to open — one of them `no-pause-protocol.md`,
the HARD rule against mid-batch pauses. Both are locked by `tests/gates/test-skill-structure.sh`,
which also pins the false-positive classes (template headings inside a fence are legitimate).

### 4.4 Output

Write findings to `zuvo/reports/<topic>-audit-YYYY-MM-DD.md` with a prioritized change plan
(the three from this sweep are the template: `gate-audit-`, `rules-audit-`, `pattern-docs-audit-`).
Implement in small batches, each verified by §1 and committed separately, then review the whole
range with `/zuvo:review` and fix what the providers find.

---

> **Before typing any command below, see `operating.md`** — the companion runbook of commands that
> look right and are not (`pkill -f` matching your own shell, nested heredocs through ssh, `grep -c`
> printing 0 *and* exiting 1, editing a script while it runs). Every entry there is a mistake that
> was actually made, most of them more than once in a single session.

## 5. Failure triage

| Symptom | Almost always means |
|---|---|
| `include-integrity` ERROR | A path with the wrong depth. `agents/` and `references/` files sit 3 levels deep → `../../../`; `SKILL.md` sits 2 → `../../` |
| `count-consistency` ERROR | A skill count changed and one of the 8 places was missed (README's intro line was the blind spot until it got its own check) |
| `gate-registry: stale` | A generated region was hand-edited, or the registry changed without `gen-gate-copies.py --write` |
| `stale gate range(s) claimed` | A family grew and a `AP1-APnn`-style claim was left behind |
| `hand-maintained gate table outside the registry` | A table of ≥12 gate-ID rows appeared outside a GENERATED region — split it or move it into the registry |
| seo-suite fails at "Shared Registries" | `rg` is not installed (see §0) — an environment failure wearing a test failure's clothes |
| infra-suite: `Bind for 127.0.0.1:220x failed: port is already allocated` | An EARLIER run of this suite was killed (timeout, Ctrl-C, harness stop) and its containers outlived the script. **Never kill a container-starting test with a timeout** — the script dies, the containers do not. Clean with `cd tests/infra-suite/fixtures && docker compose -p zuvo-infra-fixtures down -v --remove-orphans`, then re-run. Misreading this as a pre-existing baseline is the trap: it presents as a flaky Docker test and is actually your own debris (happened 2026-08-02, and was written into a commit message as "pre-existing" before being diagnosed). |
| `test-suite-e2e.sh` FAILs in the suite but PASSes standalone | Two different things hide behind that one child, and they need opposite responses. **Attribute before you label** (2026-08-03): `test-infra-collector-hardening.sh` fails identically at the previous commit — deterministic and pre-existing, NOT flaky. `test-infra-collector-live.sh` passes 2/2 standalone and fails under the full suite (lynis emits no `Hardening index` marker) — context-dependent on suite load. Calling the whole child "flaky" because the standalone run was green is wrong on the first half. Attribute with `git worktree add --detach /tmp/base-check HEAD~1` and run the same child there (§6b); a standalone pass alone proves nothing. |
| `rt` exits **24** with `INFRA_FAILURE=INFRA_DEPS — npm install failed` | **The host, not the code.** The farm says so itself in that line; it is not a test result and must never be recorded as one. Measured 2026-10-05: the broker placed two consecutive zuvo-plugin runs on **hz4-tf**, which pins node v18.19.1 and fails both `npm ci --prefer-offline` and `npm install` — in a repo whose `package.json` declares no dependencies at all (on waw-tf the same step prints *"package.json declares no dependencies — nothing to assert about the installed tree"*). **Fixed 2026-10-10: hz4-tf runs node v24.21 like the rest of the fleet** (`B-20261005-FARM-HZ4-NPM-INSTALL`). **Do not pin `TF_HOST=waw-tf` any more** — an explicit `TF_HOST` bypasses the broker, and that old workaround alone put ~30 zuvo-plugin runs an hour on waw-tf while it ran at load 1.09x with CI 18/18 and ryzen-tf sat idle. Let the broker place the run; if exit 24 comes back, report the host from the `rt:` line instead of pinning around it |
| farm `run-all` reports FAIL=3 and the children are `refusing to remove an unexpected scratch path` + `no git repository … cannot prove X8` | **`tests/skill-suite/test-test-audit-subprocess-dispatch.sh`, pre-existing and environmental — attributed, not assumed.** The same two failures appear at `a7224dc0` (before the backlog-grooming merges) and at `6e098f3d` (after), identical text, only the per-run `/scratch/tf/t/<id>/` and job paths differing. Phase 3b compares against a named commit and the delta mirror carries no `.git`; the cleanup guard rejects `$TMPDIR` because the farm moves it. Tracked as `B-20261005-SKILL-SUITE-NEEDS-GIT-AND-OWN-SCRATCH`. Do the same attribution before trusting any other farm red — the row below exists because two that looked exactly like this one were real |
| A farm `run-all` red that you are tempted to file under the row below | **Attribute it before you write it off.** §5's farm row says a farm run is not a valid green/red *signal*; it does not say a farm red is never a real defect, and reading it that way costs real bugs. Measured 2026-09-30 on PR 2 Task 3: two `run-all` samples came back 140/1 with a **different** red each time — the classic environment-mismatch signature — and **both were genuine defects in the change under test**, invisible to that task's own Verify list (a Kimi build that refuses a skill shipping `agents/` with no reference to it, and a dispatch-authorization gate that derives "every delegating skill" from the tree). With both fixed the full farm suite went green, 141/0. The cheap discriminator: a red that reproduces standalone is yours; a red that passes standalone AND moves between samples is the race. Run the named child standalone before choosing. |
| A dozen `tests/hooks/*` children FAIL under `rt` (i9 farm) but PASS locally | **Do not run this repo's hook tests on the farm.** Measured 2026-08-03: `rt bash tests/run-all.sh` reported 13 failures in 108 s; every one of them passed standalone both at HEAD and at the previous commit. The hook suite asserts on real git state, `~/.claude`, `~/.zuvo` and gitignored `memory/reviews/` artifacts, none of which the farm's delta mirror carries — so gates that should see a covered range see an unreviewed one and cases like `(d1) small should pass` fail. This is an environment mismatch wearing a regression's clothes, and it is the reason a farm run of the FULL suite here is not a valid green/red signal. `rt` stays correct for the parts of the suite that are pure file analysis. Attribute the same way as the row above before believing any farm failure. |
| `test-references-guards.sh` FAILs in the suite but PASSes standalone | **Concurrency, and it is dispositioned in the test's own header** — do not re-raise it as a finding. The suite mutates the REAL `skills/` tree (a PID-unique `tmp-refguard-$$-test/references/` fixture) and then runs the whole-repo validator, so any concurrently-running child that also touches `skills/` or runs `validate-skills.sh` makes assertion (C) or (D) — "untouched repo still validates clean" — see a tree that is not untouched. The failure mode is a false FAIL only: fixture paths are PID-unique and existence-guarded, so it can never delete another run's work and never produces a false PASS. Confirm rather than assume: re-run the child standalone AND check `bash scripts/validate-skills.sh` prints `ERRORS: 0` — that second command IS assertion (D)'s content, which is why a standalone pass means more here than in the `test-suite-e2e.sh` row above. Validating a copied tree via `--root` would forfeit the real-repo coverage (D) exists to provide, so this is a known cost, not a bug to fix |
| `smoke-skill-testing.sh` step 1 FATAL, children green | It re-runs the whole suite; a concurrent session committing mid-run races it. Re-run on a quiet tree |
| Suite green, behavior wrong in the client | The install/cache path, not the code: `./scripts/install.sh`, then restart the app; verify `installPath` in `installed_plugins.json` |
| **No zuvo skills visible at all** (not "one skill misbehaves" — *none* of them exist) | **`claude plugin list \| grep -A3 zuvo` FIRST.** `Status: ✘ disabled` is a different failure from the stale-`installPath` row above and has the opposite fix (`claude plugin enable zuvo@zuvo-marketplace`), yet presents identically. A release run from inside a running Claude Code can end this way while printing `✓ Plugin enabled`: the CLI writes `~/.claude/settings.json`, the running app owns it and persists its older view later. Happened three times on 2026-08-12 and was caught only by the user saying "it doesn't work". `hooks/zuvo-plugin-enable-guard.sh` now self-heals it at the next session start (once per install stamp — a deliberate second `disable` sticks); check `~/.zuvo/plugin-enable-guard.log` for what it decided and why. |
| A release printed `✓` lines but there is no tag | The push was BLOCKED by the pipeline-entry gate, and `dev-push.sh` dies there — **before** `git tag` and **before** `install.sh`. Everything it printed earlier still stands, so the run reads as successful. The tell is `git describe --tags --exact-match HEAD` failing and `tests/skill-suite/test-ship-release-ownership.sh` going red. Fix the gate (run `zuvo:review` on the range to write the covering artifact), then re-push; tag AT the release commit, never at HEAD. |

---

## 6. Cadence

| Frequency | Action |
|---|---|
| Every change | §1 (commands 1 + 5; add 2-4 for gate/registry edits) |
| Every push of ≥3 files / ≥150 lines | §3 review artifact + proof |
| Every release | All five + `bash scripts/build-codex-skills.sh` + `./scripts/release.sh` (which re-runs the suite) |
| Quarterly / post-feature-wave | §4 deep audit, one report per batch |
| When a retro repeats a theme 3× | Audit that specific area early — the retro loop (`docs/retro-learning-loop.md`) is the trigger, not the calendar |

---

## 6b. Never test an old commit by checking it out in a shared checkout

To answer "did this fail before my work?", the obvious move is `git stash && git checkout <old>
&& run && git checkout - && git stash pop`. **Do not.** This repo regularly has a second agent
session working in the same tree (it happened three times on 2026-08-02). That sequence stashes
THEIR uncommitted work, makes their files vanish from disk for the duration, and relies on a clean
pop. It worked when I did it — and it was luck, not method.

Use a throwaway worktree instead; it touches nothing:

```bash
git worktree add /tmp/base-check <old-sha>
( cd /tmp/base-check && bash tests/<the-one-test>.sh ); echo "exit=$?"
git worktree remove --force /tmp/base-check
```

## 7. What none of this catches (stated, not hidden)

- **Self-attested review fields other than the three verified ones.** `verify-review-claims.py`
  checks dispatches, adversarial passes and the self-review `--multi` rule against the transcript.
  The per-gate CQ/Q scores, confidence numbers, severities and every `N/A` justification remain
  the agent's word. Anchor the check on a value the WORK produced (a post-work SHA, the artifact
  filename) — the transcript contains the conversation, so an anchor you merely discussed matches
  itself.

- **Behavioral quality of the skills themselves.** The suite checks contracts and structure; only
  `zuvo:skill-eval` (against `evals/*.evals.json`, 24 corpora) measures whether a skill actually
  does its job on a real task.
- **Prose that is well-formed and wrong.** Only the §4 audit, and only via question 3.
- **Cross-session interference.** Two agents committing to this repo at once produce ranges that
  contain each other's work — check `git log` before treating a finding as yours (that happened
  twice during the 2026-08-01 sweep).
- **Anything on the user's machine after install.** The cache/`installPath` layer is verified by
  restarting the client, not by this suite.
