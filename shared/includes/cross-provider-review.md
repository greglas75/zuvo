# Cross-Provider Adversarial Review

Run an adversarial code review using a DIFFERENT AI provider to catch blind spots shared between the code author (Claude) and the internal reviewer (also Claude).

## Why

The same model family shares systematic blind spots. Code written by Claude and reviewed by Claude misses the same classes of bugs. A different model (Gemini, GPT, Qwen) catches 30-40% more issues because it has different training biases.

## How It Works

The script `adversarial-review` auto-detects the best available provider and runs a hostile review:

Lanes are named after the model family they run where one exists (`gemini`, `gpt-terra`, `gpt-luna`, `deepseek`, `glm`, `mimo`, `ling`); a family lane may switch models inside its family (`gemini` draws Hydrogen or Neon). Lanes named after their client (`cursor-agent`, `muse`, `claude`, `kimi`) or an account slot (`byteplus`, `openrouter-4`, ...) keep their names. Default roster, in priority order:

1. **cursor-agent** (Cursor) — needs `cursor-agent login` or `CURSOR_API_KEY`
2. **gemini** (Google) — Gemini 4 Hydrogen or Neon (Medium), drawn at random per run (`ZUVO_MODEL_AGY` pins one), run through the Antigravity CLI (the agy binary) on the paid Antigravity subscription. This is the
   only Gemini channel: the free `gemini` CLI is DEAD for individuals (Google returns
   `IneligibleTierError: UNSUPPORTED_CLIENT` → "migrate to Antigravity") and `gemini-api` is refused. Install:
   `curl -fsSL https://antigravity.google/cli/install.sh | bash`, then sign in via the Antigravity app.
3. **claude** (Anthropic) — kept as a cross-model reviewer (flips Opus↔Sonnet on a Claude host)
4. **muse** (Muse Code CLI), when `muse` is on PATH
5. **kimi** (Moonshot) — Kimi K3 via the `kimi` CLI (OAuth subscription; **no API key needed** — sign in
   with `kimi login`). Distinct vendor from every other host we run under; only a Kimi Code host excludes it (and `kimi-api`). Fallback `kimi-api` (curl, needs `MOONSHOT_API_KEY`) only when the CLI is absent.

Lanes switched on by an explicit flag, never by a key on disk: OpenRouter lanes (`ZUVO_ADV_OPENROUTER=1` plus the lanes named in `ZUVO_ADV_OPENROUTER_LANES`, e.g. `ling`, `mimo`; none by default since 2026-12-02), `deepseek`
(`ZUVO_ADV_BYTEPLUS=1`), `glm` (`ZUVO_ADV_ZAI=1`), `openai-api` (gpt-6.2-sol, `ZUVO_ADV_OPENAI_API=1`),
`anthropic-api` (`ZUVO_ADV_ANTHROPIC_API=1`), `qwen` (`ZUVO_ADV_QWEN=1`).

**gpt-terra** (`gpt-6.2-sol` at effort `medium`, on the ChatGPT subscription; the name is historical) and **gpt-luna** (`gpt-6-luna` at `medium`) run through the `codex` CLI. With `ZUVO_ADV_OPENAI_API=1`
gpt-terra shares the review modes' sol slot with `openai-api`: one of the two per run, drawn at random (since 2026-12-05). gpt-luna is only reached with `--provider gpt-luna`. Blind audit adds gpt-terra as its OpenAI reviewer.

Old lane names (`agy`, `codex-5.3`, `codex-5.4`, `byteplus-alt`, `zai`, `openrouter-alt`, `openrouter-3`) are accepted everywhere as aliases;
the table is in `docs/adversarial-providers.md`.

A genuine cross-model pass needs ≥2 DIFFERENT vendors. The default headless set is
**cursor-agent (Cursor) + gemini (Google) + claude (Anthropic) + kimi (Moonshot)**, plus **muse** when installed and **openai-api (OpenAI)** when its flag is set —
check what answers on this machine with `~/.zuvo/adversarial-review --doctor`. Kimi's default model is `kimi-code/k3-256k` at effort `high`.

On a Codex host the driver drops every lane that can run the host's own model, on any route (the codex lanes, `openai-api`, OpenRouter `openai/*`
models). When the host model is unknown, it drops every OpenAI lane.

The script outputs structured findings with severity, file:line, and suggested fixes.

## When to Run

| Skill | Condition | How |
|-------|-----------|-----|
| `zuvo:review` | TIER 2+ with 3+ production files | Automatic after internal adversarial pass |
| `zuvo:execute` | Complex tasks (4+ files) | After quality reviewer passes |
| `zuvo:ship` | 100+ LOC diff | After zuvo:review completes |
| `zuvo:code-audit` | `--deep` mode | After batch CQ evaluation |
| `zuvo:test-audit` | `--deep` mode | After batch Q evaluation |
| `zuvo:security-audit` | Always (security is high-stakes) | After Phase 7 (before report) |

## Integration Pattern (for skill authors)

### Step 1: Check availability

```bash
# Resolve $AR_CMD once (canonical resolver: shared/includes/env-compat.md). On Claude Code
# `adversarial-review` is NOT on PATH, so resolve the absolute wrapper instead of calling bare.
if command -v adversarial-review >/dev/null 2>&1; then
  AR_CMD=adversarial-review
else
  # `|| true`: under `set -e`, a plain `ZUVO_BASE="$(...)"` assignment aborts the script AT this
  # exact line if zuvo-base itself exits non-zero (it exits 3 when nothing resolves) — before the
  # next line's guard ever runs. Tolerating the exit here keeps the guard reachable either way.
  ZUVO_BASE="$(~/.zuvo/zuvo-base)" || true   # empty + exit 3 if nothing resolves; add --why to see the rule
  [ -n "$ZUVO_BASE" ] || { echo "ZUVO_BASE is empty — run '~/.zuvo/zuvo-base --why' to see which rule failed" >&2; exit 1; }
  AR_CMD="$ZUVO_BASE/scripts/adversarial-review.sh"   # Codex/Cursor/Antigravity: built absolute
  # -x, not -f: the calls below run "$AR_CMD" directly, so a copy without its exec bit is as unusable as none.
  [ -x "$AR_CMD" ] || { echo "the review driver is missing or not executable: $AR_CMD — stale ZUVO_BASE? run '~/.zuvo/zuvo-base --why'" >&2; exit 1; }
fi
# Then call: "$AR_CMD" --json --mode "$_ADV_MODE" ...   # _ADV_MODE=code|test|tests|security|
#   spec|plan|audit|migrate|article — set it as a real assignment; an unknown or unsubstituted
#   mode is exit 2, not a silent fallback to a generic code review.
```

An empty `$ZUVO_BASE` carried forward silently builds a broken `AR_CMD`, so the guard above stops the run right here. `env-compat.md` also documents the pre-1.6.72 fallback recipe for a host where the helper itself is not installed.

### Step 2: Run the review

```bash
# Option A: Pipe a diff
git diff HEAD~1 | "$AR_CMD" > /tmp/cross-review.md

# Option B: Specify diff ref
"$AR_CMD" --diff HEAD~3 > /tmp/cross-review.md

# Option C: Specify files
"$AR_CMD" --files "src/auth.ts src/user.ts" > /tmp/cross-review.md

# Option D: Force a provider
"$AR_CMD" --provider gemini --diff HEAD~1 > /tmp/cross-review.md
```

**A multi-provider pass takes minutes — do not let it look hung.** Providers run concurrently and
each has its own timeout, so a 5-provider `--mode plan` pass measured 178s on a 7-task plan and can
exceed 240s. Two consequences:

- **Never swallow stderr.** It is the progress stream: `Running: <provider>…` on dispatch and
  `Done: <provider>` on each completion. `2>/dev/null` turns a working run into a blank terminal
  and is the reason these get killed as "stalled". Redirect stdout only.
- **Give it a real deadline, or background it.** A 120s default shell timeout kills the pass
  mid-run and leaves no artifact. Either `timeout 600 "$AR_CMD" …`, or run it in the background
  and use `--artifact PATH` as the completion signal — the artifact is written atomically at the
  end, so *the file existing means the pass finished*, and its `provider_outcomes=` header says
  which providers actually contributed. That is the poll mechanism; no separate status file is
  needed.

### Step 3: Parse results

Read the output file. Extract findings between the header/footer markers. Each finding has:
- `SEVERITY:` CRITICAL | WARNING | INFO
- `FILE:` path:line
- `ISSUE:` description
- `ATTACK VECTOR:` production failure scenario
- `SUGGESTED FIX:` brief fix

### Step 4: Merge with internal findings

- CONFIRMED CRITICAL findings (two or more lanes agree in `.agreement`, or verified against the code) are added as `[CROSS]` tagged items at MUST-FIX severity; a single-lane CRITICAL nobody confirmed goes in at RECOMMENDED, tagged `[CRITICAL→WARNING single-lane]` (`adversarial-loop.md` Step 4)
- WARNING findings are added at RECOMMENDED severity
- INFO findings are added at NIT severity
- Deduplicate against internal findings (same file:line + same issue = drop)
- **Secret false-positive suppression.** Before promoting any "hardcoded secret" / `scan_secrets` finding, Read the cited `file:line`: if the match is on a COMMENT line (`//`, `#`, `/* */`, `--`, docstring), a `.env.example` placeholder, a test fixture, or an obvious placeholder token (`xxx`, `your-key-here`, `<REDACTED>`, `changeme`), DROP it — it is not a live secret. Only an assignment to a real config/runtime value on a non-comment line is a true finding. (A flood of comment-line secret false positives buries the one real leak.)

### Step 5: Report

In the final report, cross-provider findings are clearly marked:

```
R-N [MUST-FIX] [CROSS:gemini] Missing rate limiting on password reset endpoint
  File: src/auth/auth.controller.ts:45
  Confidence: 85/100
  Provider: Gemini 2.5
  Evidence: No rate limiter decorator on resetPassword handler
  Fix: Add @Throttle(5, 60) decorator
```

## Graceful Degradation

If no cross-provider tool is available:
1. Print a one-line notice: `[CROSS-REVIEW] No external provider available. Using internal adversarial pass only.`
2. Fall back to the internal adversarial agent (same model, different persona)
3. Do NOT block the review pipeline — cross-provider review is an enhancement, not a gate

## Large diffs

**Auto-chunking is built in (2026-08-01).** Input over the cap (30K chars code/test, 50K
document modes) with 2+ file boundaries is split at file boundaries automatically; the script
re-invokes itself per chunk and merges outputs (`=== ADVERSARIAL CHUNK i/N ===` banners; in
`--json` a `{chunked: true, chunks: N, results: [...]}` wrapper; one `--artifact` accumulates
every chunk's evidence). You do NOT pre-chunk by hand any more — 32% of all historical runs hit
the cap and relied on each agent remembering to. Stderr prints
`CHUNKED INPUT: <orig> chars > <cap> cap -> N chunks … (no truncation)`.

What still needs caller attention:

1. **Wall time scales with chunk WAVES** — parts run `ZUVO_ADV_CHUNK_PARALLEL` at a time (default 3,
   since 2026-10-15), each up to the 300s lane ceiling, so 5 parts take two waves, ~10 min. For very
   large ranges prefer `--rotate` (one provider per chunk) over `--multi`; a 500KB range under
   `--multi` is N chunks x M providers.
2. **Always verify the artifact exists and is non-empty** before treating a pass as complete:
   `[ -s "$ARTIFACT" ] || { echo "[CROSS-REVIEW] empty artifact"; }`. Exit 0 alone does NOT
   prove the pass produced findings.
3. **Truncation still exists in three places** and a truncated pass is NOT coverage for what it
   dropped: a SINGLE file bigger than the cap (no boundary to cut at — its own chunk, tail
   truncated), an explicit `--no-chunk` / `ZUVO_ADV_NO_CHUNK=1`, and document modes
   (spec/plan/audit/migrate — one artifact, no file boundaries). Whenever
   `WARN: input truncated … (omitted: <files>)` appears (or `input_truncated: true` in
   `--json`), re-run the omitted set before accepting the result, and never report omitted
   files as reviewed.

## Bounding adversarial whack-a-mole (finding closure)

Rotated passes each bring a fresh provider with no memory of what earlier passes settled, so an
unbounded loop drifts from "find real defects" into "invent one more hypothetical convention".
That burns passes without raising quality. Bound it without suppressing genuine bypasses:

1. **State the supported input conventions up front** for the boundary under review (what the
   sanitizer/parser/validator is contracted to accept). A finding against an unsupported,
   never-produced input shape is a feature request, not a defect.
2. **After two clean fixes at the same boundary**, a *newly invented* unsupported convention drops
   below threshold — UNLESS the provider demonstrates a **live call site** that can actually
   produce it. Evidence promotes it back immediately; speculation does not.
3. **Concrete bypasses are never suppressed by this rule.** A finding with a reachable path,
   reproduction, or cited call site is in scope no matter which pass surfaced it.

Where a skill keeps a finding-disposition ledger (see `zuvo:refactor` Phase 3), record these as
dispositioned rather than dropping them silently — the point is to stop re-litigating, not to hide.

## Installation (for users)

```bash
# Codex CLI (gpt-terra / gpt-luna lanes, blind audit; needs ChatGPT sub)
npm install -g @openai/codex
codex    # first run: login with ChatGPT

# Google Gemini: the `gemini` lane runs through the agy CLI (Antigravity) — the paid, WORKING channel.
# The free @google/gemini-cli is dead for individuals (IneligibleTierError: UNSUPPORTED_CLIENT),
# so do NOT rely on it — Google forces the Antigravity suite.
curl -fsSL https://antigravity.google/cli/install.sh | bash   # installs ~/.local/bin/agy (the agy binary)
# then sign in via the Antigravity app; verify: agy -p "reply OK" --dangerously-skip-permissions

# Claude CLI (comes with Claude Code) — already installed if you use Claude Code.

# Cursor: cursor-agent (login required)
curl https://cursor.com/install -fsS | bash
cursor-agent login          # or: export CURSOR_API_KEY=<key>

```

## JSON Status Enum (2026-05-17 — adversarial-robustness A1+A2)

The script's `--json` output includes a `status` field. Skills should branch on it:

| `status` | Exit | Meaning |
|----------|------|---------|
| `ok` | 0 | All requested providers succeeded |
| `partial` | 0 | Some providers succeeded, others timed out or failed (`provider_count < attempted_count`) — proceed but surface `timeout_count` to user |
| `timeout` | 124 | ALL providers timed out (`provider_count == 0`), or the whole-run deadline fired — no inline retry; caller chooses next action |
| `suspended` | 125 | The HOST slept mid-run (`suspended_seconds` > 0). Not a provider fault and not reduced coverage — retry once |
| `single_provider_only` | 3 | `--multi` or `--rotate` requested but only 1 provider available after host self-exclusion — caller must use `--single` or install another provider |
| `error` | 2 | Every provider was reached and returned no review; `evidence_dir` holds their stderr |
| (n/a) | 130 | Interrupted (SIGINT — user pressed Ctrl-C) |
| (n/a) | 143 | Terminated (SIGTERM — orchestrator killed the process) |

Always-present count fields: `attempted_count` (candidates), `dispatched_count` (actually asked),
`provider_count`, `timeout_count`, `suspended_seconds`, `provider_outcomes`.

Report 124, 125 and 2 as the distinct things they are. "All providers blocked" for any of them is
a misdiagnosis: 125 means the machine was asleep, 2 has the providers' own error text on disk.

For cross-call rotation (extracting last-used provider for `--exclude-last`), use the **array** field `providers_used_list[0]` — the string field `providers_used` cannot be indexed with `[0]` in jq.

## Environment Variables

| Variable | Default | Description |
|----------|---------|-------------|
| `ZUVO_REVIEW_PROVIDER` | (auto-detect) | Force one lane by its name (`gemini`, `claude`, `gpt-terra`, ...); an old name works too. Ignored in `--mode blind-audit` |
| `ZUVO_MODEL_AGY` | (random Hydrogen/Neon Medium) | Pin the `gemini` lane to one model |
| `ZUVO_MODEL_CODEX_53` | `gpt-6.2-sol` | Model of the `gpt-terra` lane |
| `ZUVO_MODEL_CODEX_ALT` | `gpt-6-luna` | Model of the `gpt-luna` lane |
| `CLAUDE_MODEL` | — | Used for opposite-model detection |
