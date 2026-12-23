# Adversarial Loop

> **Protocol spec** for the adversarial review contract. Skills implement this protocol inline via `adversarial-review` bash calls — they do NOT load this file at runtime. This file documents the contract for reference and maintenance.
> For document artifacts (specs, plans, audit reports): see `adversarial-loop-docs.md`.

## Purpose

After a skill writes code, consult a DIFFERENT AI model to catch blind spots before presenting results to the user. This is a **smart adversarial second opinion** — not a QA gate, not proof of correctness.

**MANDATORY.** This loop is not optional. The agent does NOT decide whether to run it. If the skill references this include, the adversarial review runs. Period. Self-review bias (the agent skipping review of its own output) is the primary failure mode this protocol prevents.

## What Counts as Code Changes

Adversarial review runs when the skill produces any of these:
- New or modified source code files (.ts, .tsx, .js, .py, .go, .php, .rs, etc.)
- New or modified test files (.test.*, .spec.*, *_test.*)
- New or modified shell scripts with logic
- Modified database migrations, schema files

**Skip ONLY when ALL of these are true:**
- Config-only changes (package.json version bump, tsconfig, .env, CI config) with zero logic changes
- OR mechanical-only changes (symbol rename without logic change, formatting by tool, import reordering only)
- OR no provider available (note in output, proceed normally)

When skipped, state the reason. "Skipped" is NOT a clean pass — make this clear in output.

## Execution

### Step 1: Risk override

The calling skill sets the default mode. Check if high-risk signals require an override:

```
HIGH_RISK = diff content contains: auth, guard, token, session, payment, billing,
            charge, migration, schema, encrypt, decrypt, hash, secret, password, pii
         OR file paths match: */migrations/*, schema.prisma, *.sql, */auth/*,
            */payment/*, */billing/*, */crypto/*

IF HIGH_RISK AND mode is "code":
  Override to --mode security

IF HIGH_RISK AND file paths match */migrations/*, schema.prisma, *.sql:
  Override to --mode migrate
```

### Mode table

| Skill | Default mode | Risk override |
|-------|-------------|---------------|
| /build | `code` | `security` or `migrate` on high-risk signals |
| /execute | `code` | same |
| /write-tests | `test` | N/A |
| /write-e2e | `test` | N/A |
| /refactor | `code` | `security` on high-risk signals |
| /debug | `code` | `security` on high-risk signals |
| /fix-tests | `test` | N/A |
| /receive-review | `code` | `security` on high-risk signals |
| /seo-fix | `code` | N/A |

### Step 2: Run adversarial review

Run the script as a **single Bash call with a long timeout**. The script auto-detects available providers and returns results. Do NOT manage providers yourself.

> **The Bash-tool timeout — NOT the script — is the #1 cause of spurious "adversarial timed out/skipped".** The Bash tool defaults to **120s**, but the script runs each provider up to `PROVIDER_TIMEOUT` (**300s** since 2026-10-15, flat — no per-mode bump). A foreground call left at the 120s default is KILLED before findings arrive (retros 2026-07-03/04: repeated "multi timed out under CPU load", "single-provider forced"). **Do ONE of these, always:**
> - **Background + wait (preferred):** run with `run_in_background: true`, then WAIT for the completion notification before reading the artifact. No timeout guessing; survives 600s runs.
> - **Foreground with an explicit timeout:** set the Bash tool's `timeout` parameter to **≥ 600000** (600s — the script's own 300s ceiling plus grace and artifact-writing margin; it covers ONE wave of chunks, so an input over 30,000 chars, which is split into parts run 3 at a time, goes in the background, never foreground; this is the same number the outer `timeout 600` wrappers in `cross-provider-review.md` and `plan/SKILL.md` use). The bare 120s default is never enough, and so is the 420000 this line used to say: it sat BELOW the script's ceiling, so the outer kill fired first and the run died with NO artifact — strictly worse than the timeout it was meant to prevent.
>
> **On a loaded machine** (concurrent builds/tests/other agents) a lane that does not answer in 300s is dropped from that pass, and the pass is `partial` — that is the intended trade (2026-10-15: the owner capped every lane at 300s; 10-18% of all passes had been held to the old 500s ceiling by the one or two lanes that rarely answer). Do NOT raise `ZUVO_REVIEW_TIMEOUT` to rescue a slow lane, and do not record the reduced coverage as a clean pass: surface `timeout_count` as Step 2's `partial` row says.

**Build the review input with the scoped patch helper — never by staging.** `~/.zuvo/build-review-patch` (installed by `scripts/install.sh`) emits the review patch on **stdout** and **never writes the git index**: no `git add`, no `git stash`, no `--intent-to-add`. Staging the caller's work to build a diff silently changes what their next commit captures, and `--staged` alone still misses brand-new untracked files — the helper covers tracked changes (unstaged + staged) *and* untracked, non-ignored files in one patch.

Helper contract: `build-review-patch [--base <ref>] [--] [PATH...]`. With no `PATH` args it covers the whole dirty tree — **including every untracked, non-ignored file, and all of that content is sent to the configured external providers**, which the old staged-diff form never did; prefer an explicit list and treat the no-PATH form as the fallback for a skill that genuinely cannot know its file set. **Concretely: `.gitignore` is the only thing standing between an untracked scratch file and an external provider.** A `notes.txt`, a `.env.local` that was never added to `.gitignore`, a downloaded customer CSV sitting in the working tree — all of it is untracked, non-ignored content, and the no-PATH form sends it. There is deliberately NO size cap or file-type filter on this path: a filter that silently drops files is the exact defect this helper exists to remove — the superseded staging form looked "safe" precisely because it omitted things — so the mitigation is naming your files, not trusting a heuristic to guess which ones are private. With `PATH` args (each quoted **separately** — never one space-joined string) it scopes to exactly the files the skill wrote. `--base <ref>` widens the patch to include commits since `<ref>`.

The three exit codes are disjoint, so none of them needs caller-side corroboration:

- **0** — a non-empty patch is on stdout.
- **3** — the supplied paths RESOLVED and nothing in them changed. A genuine, quiet success; review is legitimately skippable. It never means "your paths were wrong".
- **2** — the caller made a mistake: not a repo, bad `--base`, a path outside the repo, an unreadable file, or **paths that matched nothing** (the space-joined-list trap below). Never read 2 as "no changes".

Because an unmatched path is 2 and never 3, an exit 3 does **not** need cross-checking against `git status` — believe it.

| Helper exit | Meaning | Caller action |
|-------------|---------|---------------|
| `0` | patch on stdout | pipe it into `adversarial-review` |
| `3` | paths resolved, nothing in them changed | record `adversarial review: skipped (no changes)` and proceed — a genuine success, NOT an error, and NOT something to double-check |
| `2` | caller error: not a repo, bad `--base`, path outside the repo, unreadable file, **or paths that matched nothing** | BLOCKED — surface it and fail the branch; never read it as "no changes" |

**Pass paths as SEPARATE, individually-quoted arguments — never a single space-joined string.** Word-splitting differs between shells: bash splits an unquoted `$FILES` into several arguments, **zsh does not** — so `build-review-patch --base <ref> $FILES` hands zsh's helper ONE argument that is the whole joined list. Nothing matches it, so the helper exits **2** (caller error) — which your BLOCKED branch must surface and fail on. It is deliberately NOT exit 3: conflating "your paths were wrong" with "nothing changed" is what would turn a typo into a silently skipped review. Safe shapes:

```bash
"$HOME/.zuvo/build-review-patch" "src/a.ts" "src/b.ts"       # literal quoted list
FILES=("src/a.ts" "src/b.ts")                                 # bash array …
"$HOME/.zuvo/build-review-patch" "${FILES[@]}"                # … expanded element-wise
```

**Failure signature — recognise it instantly:** exit **2** with stderr naming a single "directory" that is really several paths — `could not open directory '<the whole joined list>'`. One "directory" made of several paths means the arguments were joined. (Before the helper distinguished these, this surfaced as a misleading exit 3; if you ever see exit 3 while `git status` shows changes, you are on an old helper.)

**Capture with `|| _prc=$?`, never `; _prc=$?`.** Under `set -e` (which `hooks/post-skill-adversarial-check.sh` and most wrapper scripts enable) `_patch=$(cmd); _prc=$?` **aborts the shell at the assignment** whenever the helper exits non-zero — so exit 3 ("no changes", a normal outcome) becomes a hard abort and exit 2 dies before the BLOCKED message can print. Putting the assignment in an `||` list makes it a *tested* command, which `set -e` exempts. Verified: with `; _prc=$?` a stub returning 2 or 3 never reaches its branch; with `|| _prc=$?` all of 0/2/3 do.

**The failure branch must FAIL, not just print.** A branch that only `echo`s leaves the block's exit status at 0, so a hook, a CI step, a `set -e` wrapper or an `if ! …; then` caller sails straight past a review that never ran — printing is not enforcement. End it with `false` (in a script that owns its exit, `exit 1`). `false` rather than `exit` in a pasteable block, so an inlining caller's shell is not killed. Exit 3 stays a genuine success path and returns 0.

**Then branch on the exit code.** Piping the helper straight into `adversarial-review` is FORBIDDEN: a pipe discards the helper's exit code, and on a clean tree the empty stdin makes `adversarial-review` exit 2 — a no-op reported as a hard error.

```bash
# Per-run artifact path. A FIXED /tmp name is unsafe here for two reasons:
# parallel agents in the same or different repos overwrite each other's file,
# and the downstream coverage gates READ this artifact as proof — so one run
# can be credited with another run's review. /tmp is also world-writable, so a
# predictable name is a symlink target (CWE-59). mktemp gives a fresh, private
# path per run; export it once and reuse it for every pass in this flow.
#
# The X's MUST be the last characters of the template. BSD mktemp (macOS) does
# not substitute a template whose X's are followed by a suffix: `…-XXXXXX.json`
# returns that literal string for the first caller and then fails with "File
# exists" and prints NOTHING for the next one — so a suffixed template gives you
# a fixed path AND an empty path under concurrency, which is worse than the
# hardcoded name it was meant to replace. Verified on macOS bash 3.2.
_ADV_ART="$(mktemp "${TMPDIR:-/tmp}/zuvo-adv-XXXXXX")"

# SET THIS FIRST, from the Step 1 mode table above. It is a real shell assignment,
# not a placeholder to hand-edit: `--mode "$_ADV_MODE"` below then cannot ship an
# unsubstituted literal. The call used to carry a brace placeholder instead, and 45 runs
# in one week reached the providers with that literal string — which the script treated
# as a generic code review, so a run that believed it had asked for `security` got
# `code` and nothing said so. The script now rejects an unknown mode with exit 2.
_ADV_MODE=code   # code | test | tests | security | spec | plan | audit | migrate | article

if [ -x "$HOME/.zuvo/build-review-patch" ]; then
  _prc=0; _patch=$("$HOME/.zuvo/build-review-patch" "<written-file-1>" "<written-file-2>") || _prc=$?
  if [ "$_prc" -eq 3 ]; then echo "adversarial review: skipped (no changes)"
  elif [ "$_prc" -ne 0 ]; then echo "BLOCKED: build-review-patch failed (rc=$_prc). Adversarial review did NOT run; do NOT proceed to commit and do NOT report this skill complete" >&2; false
  else printf '%s\n' "$_patch" | ~/.zuvo/adversarial-review --json --artifact "$_ADV_ART" --mode "$_ADV_MODE"; fi
else
  ~/.zuvo/adversarial-review --json --artifact "$_ADV_ART" --mode "$_ADV_MODE" --files "<changed files>"
fi
```

Default is multi-provider (all available run in parallel). The script handles provider detection and dispatch.

**Capture full output before triage — NEVER pipe through `tail`/`head`.** Multi-provider output exceeds one screen; `tail`/`head` silently truncates the first providers (codex, gemini) and drops their CRITICAL findings (two documented loss-of-finding incidents). Use the `--artifact <path>` flag with a `mktemp`-generated path (or redirect `... > "$_ADV_ART" 2>&1`) and triage from the full file/variable. Prefer `--artifact` — it is a real script flag that also records metadata for downstream gates.

**If the helper is not installed** (`~/.zuvo/build-review-patch` missing — a Codex/Cursor-only install where `install_zuvo_home` never ran), take the `else` branch above and name the files explicitly:
```bash
~/.zuvo/adversarial-review --json --mode "$_ADV_MODE" --files "path/to/changed/file.ts"
```
(`$_ADV_MODE` is the assignment from the block above — set it in the same shell call, or
inline the literal mode. Passing an unknown or unsubstituted mode is exit 2, not a fallback.)

**IMPORTANT — always WAIT for the complete artifact before triage.** Whether you ran background (wait for the completion notification) or foreground-with-`timeout: 600000`, never triage before the full output/artifact is on disk — a truncated read drops the first providers' CRITICALs. (The former "run foreground, do NOT background" rule is REMOVED — with the Bash tool's 120s default it guaranteed the cutoff this whole section now prevents.)

**If `adversarial-review` is not in PATH** — on Claude Code it often is NOT, and worse, it can STOP being there mid-session. Claude Code adds `{installPath}/bin` to PATH once, at session start; a release then creates a new cache dir and removes the old one, so a session that was open across a release keeps a PATH entry pointing at a deleted directory. Measured 2026-08-05 after four same-day releases: a live session still had `.../zuvo/1.6.53/bin` on PATH while only 1.6.56 and 1.6.57 existed. `command -v adversarial-review` returned nothing and every call died `127`. That is the "adversarial doesn't work" report — not a provider fault, and nothing in the run says so.

**Prefer `~/.zuvo/adversarial-review`.** `install.sh` puts it there alongside `append-runlog`, `build-review-patch` and `verify-plan-dag`; the path is version-independent, so it cannot be invalidated by a release. Use it directly and skip the resolver entirely:

```bash
AR_CMD="$HOME/.zuvo/adversarial-review"
[ -x "$AR_CMD" ] || AR_CMD=""      # fall through to the resolver below only if absent
```

If it is genuinely absent (a machine that has not re-run `install.sh` since 2026-08-05), resolve an absolute `$AR_CMD` with the snippet below and substitute it for every bare `adversarial-review` in the calls above and below (including the two inside the Step 2 block). Do **not** use a bare `zuvo/*/scripts/...` glob: with both a version dir and a SHA-named cache dir present it expands to two paths and runs the wrong one.

```bash
# Claude Code — canonical resolver (single source of truth: shared/includes/env-compat.md)
ZUVO_BASE="${ZUVO_BASE:-$(sed -n 's/.*"installPath"[[:space:]]*:[[:space:]]*"\([^"]*zuvo[^"]*\)".*/\1/p' \
  "$HOME/.claude/plugins/installed_plugins.json" 2>/dev/null | head -1)}"
[ -d "$ZUVO_BASE/scripts" ] || ZUVO_BASE=$(ls -d "$HOME/.claude/plugins/cache/zuvo-marketplace/zuvo"/*/ \
  2>/dev/null | grep -E '/[0-9]+\.[0-9]+\.[0-9]+/$' | sort -V | tail -1 | sed 's:/$::')
AR_CMD="$ZUVO_BASE/scripts/adversarial-review.sh"
```

On other harnesses `$AR_CMD` is the build-time-absolute path: Codex `~/.codex/scripts/adversarial-review.sh`, Antigravity `~/.gemini/antigravity/scripts/adversarial-review.sh`, Cursor `~/.cursor/scripts/adversarial-review.sh`.

**Host auto-exclusion:** The script auto-detects which IDE/CLI is the host (via `CLAUDECODE`, `CODEX_SANDBOX`, `VSCODE_GIT_ASKPASS_MAIN`) and excludes the host's provider from review. This prevents self-review (e.g., Gemini reviewing Gemini's work inside Antigravity). Override with explicit `--exclude` or `--provider`.

**If the script exits non-zero with empty output:** note `adversarial review: skipped (no provider available)` and proceed.

**If output is not valid JSON:** treat as raw text findings. Do NOT try to parse severity programmatically from prose. Present raw text in the adversarial section. Do NOT auto-fix based on unstructured output.

### Step 3: Meta-review check

```
IF findings == 0 AND diff_lines > 150:
  Add to output: "⚠ Adversarial returned clean on 150+ line diff — possible false negative. Consider running zuvo:review for thorough multi-provider check."
```

### Step 3b: Partial / single-provider handling (D2 + D3)

The script may return a non-clean `status` when not all requested providers ran. Branch on it explicitly. Notable: `status: "partial"` with exit 0 means *some* providers succeeded and *some* timed out or failed — surface the `timeout_count` field to the user. `single_provider_only` produces exit code 3 (distinct from exit code 124 = all-timeout, exit 2 = all-failed, exit 1 = no provider available).

| JSON `status` | Exit code | Meaning | Caller action |
|---------------|-----------|---------|---------------|
| `ok` | 0 | All requested providers succeeded | normal delivery |
| `partial` | 0 | Some succeeded, some timed out or failed (`timeout_count > 0` or `provider_count < attempted_count`) | continue, but surface `timeout_count` + `provider_count` in user-visible output so they know coverage was reduced |
| `timeout` | 124 | ALL providers timed out (`provider_count == 0`, `timeout_count == attempted_count`), or the whole-run deadline fired | record `Adversarial review: skipped (timeout)` and continue — do NOT retry inline |
| `suspended` | 125 | The HOST slept mid-run (lid close / system sleep). `suspended_seconds` says for how long. The providers were never given a chance, so this is NOT reduced coverage — it is a run that did not happen | **retry once**, then treat a second `suspended` as `timeout`. Never report this as a provider or infrastructure outage |
| `single_provider_only` | 3 | `--multi` or `--rotate` requested but post-exclusion provider count < 2 — exit code 3 is unique to this case | install a second provider, retry with `--single`, or pass `--provider <name>` explicitly |
| *(none — stderr `adversarial-review cannot run`)* | 2 | The driver's own modules (`scripts/lib/adversarial-*.sh`) are missing, incomplete, out of step with their install stamp, or do not load — nothing was read and no provider was called; stdout is empty, so `--json` callers get no document | reinstall (`./scripts/install.sh`); record the pass as not run, never as reviewed |
| `error` | 2 | Every provider was reached and returned no review | record `Adversarial review: skipped (provider error)` and continue. Each provider's stderr is preserved under `evidence_dir` (`~/.zuvo/adversarial-failures/<run_id>/`) — read it before claiming a cause |
| `no_material` | **5** | **NOTHING WAS REVIEWED** — the payload carried nothing to judge (an empty or preamble-only code payload, or a document below the per-mode minimum), so no provider was called | **Do NOT record coverage, do not tick an adversarial gate, do not cite this pass as a review.** Fix the payload and re-run: the usual cause is a `git diff <range>` that resolved to nothing while a `PRIOR FINDINGS:` line kept the input non-empty. Until 2026-09-18 this case exited **0**, which every caller reads as a clean review. For a document below its minimum, a plan under its task minimum or a code payload with no hunks, the driver writes `REVIEW SKIPPED: <why>` (e.g. `below-min-words words=<n> min=<m>`) to stderr and to `--artifact` (not on `--dry-run`/`--chunk-plan`), with no `REVIEW BY:` line: cite that line, never attest to it. The record always starts a fresh artifact: a file already at `--artifact` that holds a pass is moved to `<path>.superseded-<utc>.<pid>` first, so its earlier `REVIEW BY:` lines can never stand as proof for the content this run refused to review. Still use a fresh `--artifact` path per call. A short `--mode audit`/`tests` report that cites files: add `--with-cited-files` and it is reviewed together with them |
| *(none — stderr `PASS CAP:`)* | **7** | **NOTHING WAS REVIEWED** — three earlier passes of the same reviewer (this agent session; with no session id, this agent process; with neither, cron/CI/shell runs), within the last 7 days (3 h on main/master/develop/trunk), in this repository (any worktree) on this branch, shared at least half of the smaller file set with the files under review now (Step 5's hard cap — the part of it the driver can see; no override). stderr lists the proofs those passes wrote | do not run another pass, do not retry, do not narrow the scope or re-base the diff to dodge the count; cite the listed proofs as `adversarial:` in the review artifact, print `[ADVERSARIAL: cap-reached covered-by=<those proof files>]`, record the open findings as known concerns and finish per Step 6 — an open VERIFIED CRITICAL still means "not complete". At an AGGREGATE gate (`zuvo:execute` Phase Final-2, `zuvo:review`'s post-fix gate) this is the EXPECTED outcome whenever per-task passes already spent the cap: cite the per-task proofs (they cover each task's own diff, not the cross-task integration, and say so). A fix applied after the cap has no pass and the cited proofs predate it: a BEHAVIOURAL fix counts as proven only when a regression test that fails before the fix and passes after it exists; a non-behavioural one (dead code, type narrowing, comment) by the green suite/typecheck plus the diff; any other post-cap fix is reported `[ADVERSARIAL: cap-reached UNCOVERED-FIX <id>]`, never as covered. The one extra driver call this row allows: a file of the range that no cited proof reviewed may be submitted alone (`--files <those paths>`; it shares nothing with the counted passes) — a file a cited proof already reviewed is never re-submitted narrower |
| *(none — stderr `over ZUVO_ADV_MAX_INPUT_BYTES`)* | 2 | The input is over the ceiling (default 8 MiB) — refused before any provider was called | record the pass as not run; review the change in parts (`--files` on a subset) |
| `partial_no_material` | **4** | **A CHUNKED run reviewed some parts and never judged others** (no material, or not started because `ZUVO_RUN_DEADLINE` was spent) — same practical state as a truncated input: part of the range reached no provider | treat exactly as exit 4 below: findings are real, absence proves nothing about the unjudged parts. The stderr `CHUNKED:` line names how many |
| `ok` / any | **4** | **Review COMPLETED but the input was TRUNCATED** — part of the change was never sent to any provider (`input_truncated=true`, and the artifact lists the omitted files) | **Do NOT report the review complete.** Findings that came back are real; the ABSENCE of findings says nothing about the omitted files. Re-run over the omitted set (`build-review-patch <those paths>`) or split the input, then merge the verdicts |

**Exits 4 and 5 are the two that look like success and are not** — 5 because it used to BE zero.
A pass that reviewed nothing must never leave the same trace as a pass that found nothing: the
first says the code was not looked at, the second says it was looked at and was clean. Conflating
them is how a push gate ends up satisfied by a proof no provider produced.

**Exit 4 is the one that looks like success and is not.** 0 and 4 both mean "providers ran and
produced a verdict"; only 4 also means "over part of the change". A call-site written as
`if [ "$rc" -ne 0 ]` treats 4 as failure (safe but noisy); one written as `if [ "$rc" -eq 0 ]` —
or one that ignores the code, which is how this went unnoticed — reports a green review over code
no model ever saw. That is the exact failure the loop exists to prevent, with the loop supplying
the green: a 50583-char patch on 2026-07-31 dropped its single largest file and exited 0 with a
normal verdict. Chunking now handles most oversized inputs without dropping anything, so 4 fires
only where there is nothing to split on (`--mode tests`, a single ADDED line of code or a `--files` section
over the cap, chunking disabled; a single hunk over the cap is split at its lines) — rarer, not safer.
A LINE no part can hold that the change does NOT add exits 0 and is recorded instead: a deleted
file holding one is sent as its header plus an `=== OMITTED (zuvo-omit #N): deleted file … ===`
line, a removed or context line keeps its first 200 bytes, and each such omission is an
`input_omitted=` line in the proof (`input_omitted` in each `--json` result) and a
`NOTE: input omitted:` on stderr. A deleted file of ordinary lines is split and reviewed whole. An
added line no part can hold in a test fixture (`.json`, `.jsonl`, `.ndjson`, `.csv`, `.tsv` under
`__fixtures__/`, `fixtures/`, `testdata/` or `test-data/`) is recorded the same way. Any other added line over the cap is named as `input_unsplittable=` and
still exits 4: added code is never shortened to a green.

Defence in depth: `pg_artifact_proven` REFUSES an artifact carrying `input_truncated=true`
outright, so the gates do not depend on any individual call-site having checked the code.

**Never collapse 124 / 125 / 2 into one "all providers blocked" message.** They have different causes and different correct responses: a slept host is free to retry, a timeout is not, and a refusal has evidence on disk naming the reason. Reporting all three as blocked infrastructure is what produced the 2026-07-30 misdiagnosis — a closed laptop lid reported as five dead providers.

**Cross-call rotation pattern** (D4 — for skills that invoke `adversarial-review` multiple times in the same flow):

```bash
# Per-RUN prefix, then a per-PASS suffix under it. Two passes of the same run
# must not share a file (pass 2 would clobber pass 1's evidence), and two runs
# must not share a prefix (see the mktemp note above — parallel agents, and the
# gates that read these artifacts as proof of coverage).
_ADV_DIR="$(mktemp -d "${TMPDIR:-/tmp}/zuvo-adv-XXXXXX")"

# Pass 1 — capture to a per-pass artifact; never pipe through tail/head
out1=$(~/.zuvo/adversarial-review --rotate --json --artifact "$_ADV_DIR/pass1.json" --files "$ARTIFACT")
last_provider=$(jq -r '.providers_used_list[0] // .providers_used' <<<"$out1")

# Pass 2 — exclude last to force a different provider, distinct artifact
out2=$(~/.zuvo/adversarial-review --rotate --exclude-last "$last_provider" --json --artifact "$_ADV_DIR/pass2.json" --files "$ARTIFACT")
```

If only 1 provider remains after the exclusion, pass 2 will exit 3 (`single_provider_only`) — caller chooses whether to fall back to `--single` or accept single-perspective results.

### Step 4: Evidence validation

#### Step 4.0: Known false-positive classes (verify-then-dismiss, do NOT churn the diff)

These FP classes recur from CLI/provider artifacts and cost a turn each if treated as real. For each,
do the ONE-LINE verification and dismiss if confirmed FP — do not apply a fix, do not loop:

| FP class | Symptom | One-line verification → dismiss |
|----------|---------|--------------------------------|
| **CLI-token mangling** | A provider (notably `gemini`) reports a "hallucinated/invalid file path" CRITICAL where the "path" is actually an email, `user@host`, URL, or `@`-decorator token in the diff | Check the cited token in the diff: if it's an `@`-token / email / host, not a real path → `FP: CLI @-token mangling`. |
| **Markdown-regex balance** | "Unbalanced parens / stray lookaround / broken regex" on a regex inside a **markdown table cell** (`\\(`, `\|` double-escaped for the table) | Extract the real regex (unescape `\|`→`|`, `\\(`→`\(`) and `python3 -c 'import re; re.compile(r"…")'`. Compiles → `FP: markdown double-escape miscount`. |
| **Type-system-disproven** | "May be null/falsy/0/undefined" on a value a declared type forbids (e.g. a string-union can't be `0`; a non-optional field can't be `undefined`) | Confirm the declared type; if it excludes the claimed value → `FP: type-disproven`. |
| **Already-a-fact** | Re-raises a settled fact (lockfile present, bundled types, file already patched at HEAD) | Confirm against the `FACTS:` block / current tree → `FP: settled-fact`. |

Record each dismissal as a one-line `FP: <class> — <token/evidence>` in the output; these do NOT
count toward the known-concerns limit and do NOT block the verdict. **Verify before dismissing** —
an unverified "probably FP" is not a dismissal, it's a skipped finding.

**Triage order — lane agreement first.** A location several lanes raised independently is the best predictor
of a real defect. With `--json`, walk the findings in the order of the document's `.agreement` array: groups of
findings on the same file CHAINED by line — each within ±`ZUVO_ADV_AGREE_WINDOW` lines (default 5) of its
neighbour, so a group can span more than the window — most lanes first, then highest severity. Each group lists
its `lanes`, `ids` and `max_severity`; `.agreement` is `null` when it could not be computed (then triage by
severity). A text review prints the multi-lane locations on stderr, in an `AGREEMENT:` block after the
`VERDICTS:` hint. Agreement orders the work; it never dismisses a single-lane finding.

Before applying any fix policy, validate each remaining finding for mandatory evidence.

**Every CRITICAL or WARNING finding MUST include:**
- `file:line` — exact file path and line number where the issue occurs
- A description that references the specific code or behavior (not just "this looks wrong")

```
IF finding.severity in [CRITICAL, WARNING]:
  IF finding has no file:line reference:
    Downgrade to INFO
    Annotate: "(downgraded: no file:line evidence — cannot action)"
```

**Why a single-lane CRITICAL is a WARNING until confirmed (2026-10-15).** The severity is the lane's
word, not a fact. Of the lane-reported CRITICALs Bill judged on 2026-10-01..15 (Mac + ryzen-dev,
16,362 of them) 21-22% were real and ~50% false positives; and every one handled as "fix immediately"
bought a fix plus another full pass. Agreement between lanes and your own verification are what
separate the fifth that is real. Verifying is cheap — read the cited code — so a single-lane CRITICAL
is still checked, never waved through; it just does not start the fix-and-re-run loop on its own say-so.

**Rationale:** Vague findings without evidence cannot be verified, fixed, or explained to the user. A finding that says "authentication looks insecure" with no location is unfixable. A finding that says "auth/token.ts:47 — JWT secret is hardcoded as a string literal, violates no-hardcoded-secrets" is actionable.

After validation, apply fix policy:

```
For each finding:

  CRITICAL  ->  CONFIRMED? (>= 2 lanes in its `.agreement` group, OR you verified it yourself:
                a failing test, a reproduced input, or the cited code read and the defect traced)
                  YES  ->  Fix immediately. No exceptions.
                           Output: [CRITICAL] <description> (<file>:<line>) — confirmed by <lanes|evidence>
                  NO   ->  You checked and could neither confirm nor refute it (refuted = rejected).
                           Triage it as a WARNING (rule below) and say so:
                           Output: [CRITICAL→WARNING single-lane] <description> (<file>:<line>)

  WARNING   ->  Is the fix < 10 lines AND localized (same file, no cross-file impact)?
                  YES  ->  Fix immediately
                  NO   ->  Do NOT fix. Add to "known concerns."
               Output: [WARNING] <description> (<file>:<line>) — <fix-or-not reason>

  INFO      ->  Do NOT fix. Add to "known concerns."
               Output: [INFO] <description> (<file>:<line> or "general")
```

**Known concerns limit:** Max 3 items, one line each, highest severity first. If more than 3, keep top 3 and note "(N more omitted)".

#### Step 4.9: Record every verdict in the findings ledger (MANDATORY after triage)

Every review writes one row per finding to `~/.zuvo/adversarial-findings.log`, keyed by the
finding's fingerprint — the `ID:` line of each finding in text output, the `id` field with `--json`.
Copy it verbatim into the call below. That row says which model RAISED it; only you know what it was
worth. Without your verdict the ledger can rank models by volume only, which rewards the noisiest
one. So once Step 4 has decided every finding, record all of them in ONE call, from the same
repository the review ran in (the ledger keys a verdict on project + fingerprint):

```bash
~/.zuvo/adversarial-review \
  --record-disposition "<id>" fixed \
  --record-disposition "<id>" rejected \
  --record-disposition "<id>" deferred
```

| Your Step 4 outcome | Verdict |
|---|---|
| Fixed (CRITICAL, or a localized WARNING) | `fixed` |
| Dismissed as a false positive (Step 4.0 FP class, disproven on verification, downgraded for no `file:line` and not real) | `rejected` |
| Real but not fixed now (known concern, backlog, INFO kept) | `deferred` |

- The id is copied verbatim from the finding — its `ID:` line in text output, its `id` with `--json` —
  never re-typed or reworded. Every lane that
  reported the same `id` gets the verdict, which is correct: they found the same thing.
- A Step 5 re-run that changes a verdict (the "fix" did not hold) is recorded again; the latest
  row wins, nothing is edited.
- Skip a finding the reviewer gave no ID (nothing to key on — the ledger did not record it), a
  `--mode blind-audit` run (not recorded at all), or a review with no findings.
- Exit 1 names the ids that were NOT recorded: no review from this repository raised them
  (a re-typed id, the wrong directory, or a finding without an ID). Fix the id and record those again; it never blocks the
  skill's verdict.

The result, per model — findings raised, CRITICALs, precision = (fixed + deferred) / judged — is
printed by `~/.zuvo/adversarial-review --effectiveness`.

### Step 5: Validation re-run — HARD CAP: 3 passes per change, never more

Pass 1 is Step 2. **Pass 2** runs only if Step 4 fixed a CONFIRMED CRITICAL or a WARNING that changed
behaviour — not for wording, comments, renames or test-only edits — and it reviews the **fix delta
only**. **Pass 3** runs only if pass 2 found a NEW CONFIRMED CRITICAL and you fixed it; it reviews that
fix delta. There is no pass 4: a confirmed CRITICAL that pass 3 raises is fixed and proven by a
regression test that fails before the fix and passes after it — never by another pass — and
everything else still open is a known concern (Step 6 wording). INFO, NIT and robustness-only
residuals never trigger a pass. No skill may raise this cap. The driver enforces it as far as it can
see a "change": it refuses a pass when three earlier passes of the same reviewer, within the last 7 days (3 h on a
shared default branch), in this repository (any worktree) on this branch, shared at least half of the smaller file set
with the files under review now (exit 7, `PASS CAP:`). A re-based `--diff`, a wider scope or a fix delta
of the same change all count. "The same reviewer" is the agent session (`ZUVO_ADV_SESSION`, else
`CLAUDE_CODE_SESSION_ID`, else Codex's thread/session id). A run with no session id is counted by its
agent process — the nearest ancestor process named like an agent CLI (claude, codex, cursor-agent, kimi,
agy, gemini, qwen, opencode) — so an independent reviewer that exports no id does not inherit the author's
passes, while an agent that unsets its own id still counts the passes it ran with it. A run with neither
(cron, CI, a bare shell) shares one count with the other such runs. A session id, when present, is the
reviewer's identity on its own (one Codex app process hosts many threads, each its own reviewer), so
setting a NEW id is still a new count — a fourth pass all the same. Only detaching a pass from its agent
process (setsid with the parent gone) escapes that — a deliberate evasion, which this cap does not try to
stop. **Every counted pass leaves a proof:** without `--artifact` the driver writes it to
`zuvo/proofs/auto-<branch>-<pass id>.txt` (under `ZUVO_OUTPUT_DIR` when set), says so on stderr
(`PROOF:`; a location it cannot write is a `WARN`, not a failed review — then pass `--artifact`), and records it in `~/.zuvo/adversarial-passes.tsv`; the exit-7 refusal lists the proofs of the
passes that spent the cap, ready to cite as `adversarial:` in `memory/reviews/<base7>..<head7>-<slug>.md`. A detached HEAD has no branch: its "branch" is `ZUVO_ADV_PASS_KEY` when
set, else the change's first commit past the merge-base with origin's default branch (fix commits keep
it, an unrelated detached change does not share it). Every pass prints `adversarial pass N of 3` on stderr and records
`adversarial_pass=N/3` in its artifact. Spacing passes out or renaming a branch to get round it is still a
fourth pass.

**The fix delta, concretely.** Print `git rev-parse HEAD` right after the pass, commit the fixes, and
build the next pass's input with `build-review-patch --base <that sha>`: the fix commits, anything
still uncommitted, and new files (a regression test) — `git diff <sha>` would drop untracked ones.
When the reviewed state was never committed: `build-review-patch` with only the files the fixes
touched as `PATH` args — more than the fixes, far less than the first pass.

For pass 2 (and 3), when the trigger above holds:

1. Re-build the patch as the FIX DELTA above — `build-review-patch --base <sha printed after the pass>`, or the helper with only the files the fixes touched — never Step 2's whole scope again. The fixes are in the working tree, so the fresh patch contains them; there is nothing to stage. (If the helper now returns exit 3, the "fixes" changed nothing — investigate, do not report a clean second pass.)

   **Do NOT reuse `$_patch` from Step 2.** Each agent Bash call runs in a FRESH SHELL: `$_patch` is empty here, `printf '%s\n' "$_patch"` would pipe an empty string, and `adversarial-review` would exit 2 on empty input — a silently failed validation run at the exact moment it matters most. Re-invoke the helper.

2. **Prepend the VERIFIED CONTEXT block to the patch and pipe the concatenation** — the block must reach the reviewer's stdin, not merely be written down:

   ```bash
   # No heredoc on purpose: a heredoc terminator must sit at column 0, so a block
   # copied with this list's indent would never terminate. A quoted string does not care.
   _ctx='VERIFIED CONTEXT (checked this session — cite contradicting code to reopen):
   - schema: orders.tenant_id is NOT NULL + FK (migrations/0042_orders.sql:14)'
   _prc=0; _patch=$("$HOME/.zuvo/build-review-patch" "<only the files the fixes touched>") || _prc=$?
   if [ "$_prc" -eq 3 ]; then echo "BLOCKED: validation re-run produced an empty patch. Exit 3 means the paths resolved and nothing in them changed — so the Step 4 fixes are NOT on disk. Do NOT report this skill complete" >&2; false
   elif [ "$_prc" -ne 0 ]; then echo "BLOCKED: build-review-patch failed (rc=$_prc). Adversarial review did NOT run; do NOT proceed to commit and do NOT report this skill complete" >&2; false
   else printf '%s\n\n%s\n' "$_ctx" "$_patch" | ~/.zuvo/adversarial-review --json --mode "$_ADV_MODE"; fi
   ```

   The re-run sees the diff, not the system around it — so it re-derives the same false positives
   the first round produced, and the second pass is spent re-litigating instead of finding
   anything new. State the context you VERIFIED while fixing, each with its evidence:

   ```
   VERIFIED CONTEXT (checked this session — cite contradicting code to reopen):
   - schema: orders.tenant_id is NOT NULL + FK (migrations/0042_orders.sql:14)
   - middleware: requireAuth + tenantScope applied app-wide (src/app.ts:31-33), not per-route
   - absent by design: no "draft order" concept exists in this product (grep: 0 hits for draft_)
   ```

   Two halves, and both matter: a reviewer may only reopen a finding covered by this block **by
   citing code that contradicts it** — and every line in the block must be something you actually
   checked, with the file:line to prove it. A block full of assertions is worse than no block: it
   suppresses real findings on the strength of the author's confidence, which is exactly what the
   adversarial pass exists to bypass. Also pass prior fingerprints via `--known-finding` so settled
   items are reported separately instead of consuming the new-finding budget.
3. **This is a validation run, NOT a new repair cycle.** If new issues found:
   - **False-re-raise check FIRST.** If a re-flagged CRITICAL is the SAME issue you just fixed
     (same `file:line` + same root cause) and you can prove the fix holds (the regression test for
     it passes / the changed code is present at HEAD), it is a **false-re-raise, NOT non-convergence**:
     dispose `[POST-CAP: FIXED] false-re-raise — <file:line>, verified by <test/evidence>` and STOP
     cleanly. Do NOT count it toward the retry cap, do NOT re-fix, do NOT flip the verdict to BLOCKED.
     A provider re-stating an already-fixed finding is noise; the test is ground truth.
   - New CRITICAL (genuinely distinct from what you fixed) → CONFIRM it (Step 4 rule). Confirmed and this
     was pass 2 → fix it and run pass 3 on that fix delta. Confirmed on pass 3 → fix it with a
     red-then-green regression test, no further pass. Unconfirmed → known concerns, STOP.
   - New WARNING caused by previous fix → add to known concerns, STOP.
   - Only INFO → add to known concerns, proceed.

**Hard limit: 3 total adversarial passes per change** (a chunked pass is one pass). No fourth run.

### Step 6: Present to user

| State | Presentation | Wording |
|-------|-------------|---------|
| No findings | Normal delivery | "complete" |
| Clean on large diff (150+ lines) | Normal with note | "complete" + false-negative warning |
| Only INFO | Normal delivery | "complete" + known concerns |
| Unresolved WARNING | Deliver with disclosure | "complete" + explicit WARNING list |
| Unresolved CRITICAL | **DO NOT say "complete"** | "implementation done, but adversarial review found unresolved critical issue(s)" |
| Skipped | Normal with note | "complete" + `adversarial review: skipped ([reason])` |

**Output format:**

```
[task description] complete
Adversarial review ([provider]): [N] issues found, [N] fixed ([N] downgraded for missing evidence)
  Fixed:
  - [CRITICAL] <description> (<file>:<line>)
  - [WARNING]  <description> (<file>:<line>) — fixed (< 10 lines, localized)
  Known concerns (not fixed):
  - [WARNING]  <description> (<file>:<line>) — non-local fix
  - [INFO]     <description> (<file>:<line> or "general")
  Downgraded (no evidence):
  - [INFO↓]    <original description> — no file:line provided
```

Every finding in Fixed and Known concerns **must** include `(<file>:<line>)`. No exceptions. If the provider returns a finding without a location, it is downgraded and listed in the Downgraded section — it does NOT block or trigger fixes.

When clean:
```
[task description] complete
Adversarial review ([provider]): clean pass
```

When skipped:
```
[task description] complete
Adversarial review: skipped ([reason])
```

Valid skip reasons: `config-only changes`, `mechanical-only changes`, `no provider available`, `script not found`

---

## Integration Points

Each skill adds the adversarial loop at a specific phase. The loop is **MANDATORY** at these points — the agent does not decide whether to run it.

### /build — Phase 4.4 (after implementation + tests passing)
### /write-tests — Phase 4.5 (after all tests written and passing)
### /execute — Step 7b (after quality review passes, every task)
### /refactor — Phase 4 (after CQ Post-Audit)
### /debug — Phase 4.6 (after CQ self-eval)
### /fix-tests — Step 5 (after all tests pass)
### /receive-review — after all fixes implemented
### /write-e2e — Phase 3 (after quality gates pass)
### /seo-fix — Phase 3 (after verify/build passes)

---

## What This Is NOT

- **Not a replacement for zuvo:review** — this is a quick multi-provider check during writing. zuvo:review is a full multi-pass audit with confidence scoring.
- **Not a quality gate** — does not block completion (except: unresolved CRITICAL changes wording).
- **Not recursive** — at most 3 passes per change (Step 5), and no caller may raise it: the
  per-skill larger caps (`zuvo:refactor`'s 4 for big diffs, "one verification pass beyond the cap")
  were removed on 2026-10-15 and the driver enforces the limit (exit 7). "The last pass found
  something so I ran another" is an unbounded loop, not a cap.
- **Not proof of correctness** — "clean pass" means one model found nothing. Different model = potentially different findings.
- **Not optional** — if referenced by a skill, it runs. The agent does not skip it.
