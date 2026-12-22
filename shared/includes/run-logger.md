# Run Logger

> Shared include — referenced by all skills that log their execution.

## When to Log

Log at the END of every skill run, after all work is done. One line per run.

## Log File

Use an environment-aware log path:

- Claude Code: `~/.zuvo/runs.log`
- Codex CLI (local): `~/.zuvo/runs.log`
- Codex App (cloud): `memory/zuvo-runs.log`

Detection:

```bash
if [ -n "$CODEX_WORKSPACE" ] || ! mkdir -p ~/.zuvo 2>/dev/null || ! test -w ~/.zuvo; then
  LOG_PATH="memory/zuvo-runs.log"
else
  LOG_PATH="$HOME/.zuvo/runs.log"
fi
```

## Field Resolution

Resolve these values before composing the log line:

```bash
# PROJECT — worktree-safe, falls back to pwd for non-git directories
PROJECT=$(basename "$(git rev-parse --show-toplevel 2>/dev/null || pwd)")

# BRANCH — current git branch, or - if not in a git repo
BRANCH=$(git branch --show-current 2>/dev/null || echo "-")

# HEAD_SHA7 — short commit hash, or - if not in a git repo
HEAD_SHA7=$(git rev-parse --short HEAD 2>/dev/null || echo "-")

# DATE — UTC ISO 8601 with Z suffix
DATE=$(date -u +%Y-%m-%dT%H:%M:%SZ)
```

## Format

Single-line TSV (tab-separated), 13 fields per entry:

```
DATE\tSKILL\tPROJECT\tCQ_SCORE\tQ_SCORE\tVERDICT\tTASKS\tDURATION\tNOTES\tBRANCH\tHEAD_SHA7\tINCLUDES\tTIER
```

| # | Field | Value | Example |
|---|-------|-------|---------|
| 1 | DATE | ISO 8601 UTC with Z suffix | `2026-04-05T18:45:00Z` |
| 2 | SKILL | Skill name without `zuvo:` prefix | `build` |
| 3 | PROJECT | Git root directory basename (see Field Resolution) | `tgm-survey-platform` |
| 4 | CQ_SCORE | `N/<applicable>`, `N-critical` (audits), or `-`. Denominator is the APPLICABLE count for that run (40 minus out-of-scope minus N/A) — never a fixed number | `34/37` |
| 5 | Q_SCORE | `N/<applicable>`, `N-total` (audits), or `-`. The denominator is the APPLICABLE count for that run (gate set minus N/A minus out-of-scope), never a hardcoded total — it changes as the registry grows. | `16/19` |
| 6 | VERDICT | `PASS`, `WARN`, `FAIL`, `INCOMPLETE`, `BLOCKED`, or `ABORTED` only. `INCOMPLETE` = an audit whose Validity/coverage gate failed — it cannot certify PASS/WARN (audits: `audit-postamble.md` §1) | `PASS` |
| 7 | TASKS | Number of tasks completed, or `-` | `4` |
| 8 | DURATION | `N-phase`, `N-tasks`, `tier-N`, or skill-specific label | `standard` |
| 9 | NOTES | One-line summary, max 80 chars, no tabs | `added user export CSV` |
| 10 | BRANCH | Current git branch (see Field Resolution) | `main` |
| 11 | HEAD_SHA7 | Short commit hash (see Field Resolution) | `a3f7b2c` |
| 12 | INCLUDES | Pipe-separated list of loaded includes/rules as `name:bytes`, or `-` | `env-compat:1538\|cq-patterns:27396` |
| 13 | TIER | Classification tier used by the skill, or `-` | `STANDARD` |

**Field 12 — INCLUDES: write `AUTO` and let the helper fill it.** `~/.zuvo/append-runlog` expands
that from the tracker itself, which removes a hand-composed step and settles which of the two
commands below is correct — this document gave both, and they differ. `sort -u` dedupes by whole
LINE, so an include recorded twice with different byte counts appears twice and the field carries a
repeated key; measured across 4,541 real rows, 97 (2%) do. `sort -t: -k1,1 -u` dedupes by NAME and
is the right one. Compose it by hand only if you are not going through the helper.

**Field 12 — INCLUDES:** List every `shared/includes/*.md` and `rules/*.md` file that was actually Read during this skill run. Format: `name:bytes` pairs separated by `|`. The `track-includes.sh` PostToolUse hook automatically captures these with exact file sizes. To get the list, run:

```bash
INCLUDES=$(sort -t: -k1,1 -u /tmp/zuvo-includes-*.txt 2>/dev/null | paste -sd'|' - || echo "-")
```

If the hook file doesn't exist (e.g., Codex/Cursor without hooks), fall back to manually listing includes as `name:0` (size unknown). If no includes were loaded, use `-`.

**Field 13 — TIER:** The classification tier the skill resolved to. Common values: `LIGHT`, `STANDARD`, `DEEP`, `NANO`, `HEAVY`, `COMPONENT`, `THIN`, `COMPLEX`. If the skill does not use tiering, use `-`.

**Backward compatibility:** Fields 1-9 are unchanged from v1. Existing `cut -f1-9` queries continue to work. Fields 10-11 added in v2. Fields 12-13 added in v3.

## Log-in-Output Pattern

**Do NOT use a trailing `## Run Log` section.** Instead, embed the log line as a required field inside the skill's named output block.

### How it works

Each skill has a named output block (e.g., `BUILD COMPLETE`, `REVIEW COMPLETE`). The `Run:` line is a mandatory field inside that block — the block is not complete without it.

### Example (build skill)

```markdown
## BUILD COMPLETE

Feature: user export to CSV
Tier: STANDARD | Files: 3 created + 2 modified
CQ: 34/37 | Q: 21/24
Verdict: PASS
Run: 2026-04-05T14:30:00Z	build	zuvo-plugin	34/37	21/24	PASS	4	standard	user export CSV	main	a3f7b2c	env-compat:1538|codesift-setup:1582|cq-patterns:27396|testing:21723|code-contract:5916|quality-gates:7722	STANDARD

After printing this block, append the `Run:` line value (without the `Run: ` prefix) to the log file path resolved above.
```

### Append via retro-gate wrapper (REQUIRED for skills with retrospective)

For any skill that loads `shared/includes/retrospective.md`, **do NOT append directly** to `~/.zuvo/runs.log`. Use the wrapper:

```bash
printf '%b\n' "$RUN_LINE" | ~/.zuvo/append-runlog
```

**Use `printf '%b\n'`, never `echo -e`.** `RUN_LINE` carries literal backslash-t
(`\t`) field separators; `%b` expands them to real tabs on every shell. `echo -e`
is non-POSIX — under `/bin/sh` (dash) it prints a literal `-e ` prefix that
corrupted `runs.log` (the `-e 2026-...` rows). `printf '%s\n'` is also wrong here
(it would write literal `\t` and break field parsing). The wrapper additionally
**owns field 1**: it strips a stray `Run: `/`-e ` prefix, rejects a non-ISO or
future timestamp, and stamps `date -u` when absent — so you never hand-type the
timestamp and a forged future date can never enter the append-only log.

Behavior:
- The wrapper checks `~/.zuvo/retros.log` for a matching retro entry (same SKILL + PROJECT). If found, appends to runs.log. If not, **exits with code 2 and refuses the write** until retro is appended first.
- Order is enforced: retros.log first, then runs.log.
- Skills exempt from the gate (no retro protocol expected): `using-zuvo`, `backlog`, `benchmark`, `agent-benchmark`, `deploy`, `canary`, `worktree`. These can append directly.
- Override (rare, audited): `ZUVO_SKIP_RETRO_GATE=1 ~/.zuvo/append-runlog "$RUN_LINE"`.

This closes the silent-skip failure mode where an audit writes the report + Run line + finishes the session, never reaching the retrospective phase. The wrapper makes the order forcing-functioned: agent CANNOT write runs.log without retro first.

If the wrapper script does not exist on the host (e.g., Codex CLI / Cursor without zuvo install), fall back to direct append (`printf '%b\n' "$RUN_LINE" >> "$LOG_PATH"` — never `echo -e`) and add `retro_gate=missing` to the next retrospective's friction notes so the install gap is surfaced.

**Strong-signal match (2026-05-18 retro-checkpoint).** The gate is satisfied **only by a full retro** (canonical predicate in `retrospective.md`: `^RETRO:` AND field-5 ∉ {abandoned,context-out,partial-recovery}) for the **same skill + exact project** AND for **this run window** (retro `SHA7` == HEAD, or retro timestamp ≥ the run line's DATE). A stale retro or a checkpoint stub does NOT satisfy a fresh completed run. Documented relax: `ZUVO_MATCH_LOOSE=1` (any matching full retro, any date — audited). `ZUVO_SKIP_RETRO_GATE=1` still bypasses, but now also appends a rotated, parseable `SKIP:` line to `$ZUVO_HOME/skip-retro-gate.log` (consumed by `zuvo:context-audit`). The runs.log/skip-log append is serialized by a portable mkdir-lock; on lock-busy the wrapper exits non-zero (`runs.log NOT appended; retry`) — never a silent drop, never an indefinite hang. State dir is `ZUVO_HOME` (default `$HOME/.zuvo`); `ZUVO_BIN` resolves helper executables independently.

### Order relative to the run's last commit (SHA7 trap, live test 2026-11-29)

The retro's SHA7 is the HEAD at the moment it is written, and `append-runlog` matches the retro to
the run line by that SHA7 or by timestamp. Two rules keep that from forcing a second retro:

1. **Make the run's last commit FIRST** (the closing backlog commit, the fix commit), then write the
   retro, then print the run line. A skill that commits after its retro must not write another
   retro for the same run.
2. If a commit still lands between retro and run line, `append-runlog` accepts a retro whose SHA7 is
   an ancestor of HEAD and was written within `ZUVO_RETRO_AFTER_COMMIT_SEC` (default 1800) of that
   commit. An older retro (an earlier run) fails the time bound and is still refused, so the gate
   keeps its meaning. Never answer `RETRO_REQUIRED` with `ZUVO_SKIP_RETRO_GATE=1` or by writing a
   duplicate; run the retro once with the real answers.

A retro written for a different executor on the same commit is not this run's retro: the writer
appends a second row when the content differs, so each run records its own.

### Audit skill example (TASKS=`-`, NOT skipped)

Audits don't produce tasks — **TASKS field must be `-`**, not omitted. Never merge TASKS into DURATION.

```
Run: 2026-04-11T14:00:00Z	db-audit	tgm-survey-platform	0-critical	14-total	WARN	-	13-dimensions	delta refresh partial M1 fix	chore/audit-fixes	cc12109	codesift-setup:1582|env-compat:1538|cq-patterns:27396|quality-gates:7722|knowledge-prime:6396	-
```

Field-by-field (tab-separated):
1. `2026-04-11T14:00:00Z` — DATE
2. `db-audit` — SKILL
3. `tgm-survey-platform` — PROJECT
4. `0-critical` — CQ (audit format)
5. `14-total` — Q (audit format)
6. `WARN` — VERDICT
7. **`-`** — TASKS (audit has no tasks → use `-`, do NOT skip)
8. `13-dimensions` — DURATION (audit-specific label)
9. `delta refresh partial M1 fix` — NOTES
10. `chore/audit-fixes` — BRANCH
11. `cc12109` — HEAD_SHA7
12. `codesift-setup|env-compat|cq-patterns|quality-gates|knowledge-prime` — INCLUDES
13. `-` — TIER (audit has no tier → use `-`)

**Critical:** Always emit all 13 fields. If a field has no value, write `-`. Never skip a field — tab count must be exactly 12.

### Template format

Each skill's SKILL.md includes a literal template with placeholders. The value
PIPED to the wrapper carries NO `Run: ` label prefix (that prefix belongs only
to the human-facing output block); field 1 is a machine-stamped placeholder, not
a hand-typed timestamp:

```
<DATE-machine-stamped>\t<skill>\t<project>\t<CQ>\t<Q>\t<VERDICT>\t<TASKS>\t<DURATION>\t<NOTES>\t<BRANCH>\t<SHA7>\t<INCLUDES>\t<TIER>
```

The LLM fills the non-DATE placeholders, then pipes the line via
`printf '%b\n' "$RUN_LINE" | ~/.zuvo/append-runlog`. The wrapper stamps/validates
field 1 itself — do NOT copy a literal example timestamp into it.

**Filling INCLUDES:** A PostToolUse hook (`hooks/track-includes.sh`) automatically tracks every `shared/includes/*.md` and `rules/*.md` file Read during the session. To get the list, run:

```bash
INCLUDES=$(sort -t: -k1,1 -u /tmp/zuvo-includes-*.txt 2>/dev/null | paste -sd'|' - || echo "-")
```

If the hook file doesn't exist (e.g., Codex/Cursor without hooks), fall back to manually listing the includes you loaded. Use basenames without `.md`, pipe-separated. Example: `env-compat|cq-patterns-core|testing|quality-gates`. If none, use `-`.

**Filling TIER:** Use the tier/classification you resolved in Phase 0 or Phase 1 (e.g., `LIGHT`, `STANDARD`, `DEEP`). If the skill has no tiering, use `-`.

## VERDICT Vocabulary

Only these 6 values are valid. Skills with non-standard internal vocabularies must map to these:

| Standard | Meaning |
|----------|---------|
| `PASS` | Skill completed successfully |
| `WARN` | Completed with non-critical issues |
| `FAIL` | Critical issues found or skill failed |
| `INCOMPLETE` | An audit whose Validity/coverage gate failed: it cannot certify PASS or WARN (`audit-postamble.md` §1 row 3) |
| `BLOCKED` | Could not proceed due to hard blocker |
| `ABORTED` | User cancelled or skill rejected |

## What NOT to Log

- Do not log failed skill invocations (wrong skill routed, user cancelled immediately)
- Do not log partial runs where no work was done
- Do not include file paths, code snippets, or sensitive data in NOTES
- Do not send data anywhere — this is a local file only

## Reading the Log

Resolve the log path first (same logic as writing), then query:

```bash
# Last 20 runs
tail -20 "$LOG_PATH"

# Runs for a specific project
grep "tgm-survey" "$LOG_PATH"

# Only failures
grep "FAIL" "$LOG_PATH"

# CQ scores over time for build
grep "build" "$LOG_PATH" | cut -f4

# Branch distribution
grep "zuvo-plugin" "$LOG_PATH" | cut -f10 | sort | uniq -c | sort -rn

# Include loading frequency (v3 field 12)
cut -f12 "$LOG_PATH" | tr '|' '\n' | sort | uniq -c | sort -rn

# Tier distribution per skill (v3 field 13)
awk -F'\t' '{print $2, $13}' "$LOG_PATH" | sort | uniq -c | sort -rn

# Which includes does review actually load?
grep "^.*review" "$LOG_PATH" | cut -f12 | tr '|' '\n' | sort | uniq -c | sort -rn
```
