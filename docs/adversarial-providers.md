# Adversarial Review — Provider & Model Matrix

> How a model or effort gets CHOSEN for a lane (benchmark, pitfalls, noise): `docs/runbook/model-benchmark.md`.
>
> Which AI providers `adversarial-review` can use for cross-model code review, what model each runs,
> how to install/authenticate them, and what is working headless right now.

The single source of truth is [`scripts/adversarial-review.sh`](../scripts/adversarial-review.sh).
This doc is generated from it — if they disagree, the script wins.

## Why cross-model

The same model shares systematic blind spots: code written by Claude-Opus and reviewed by
Claude-Opus misses the same things. `adversarial-review` runs a hostile review with a **different
model** than the author — never author-reviews-author. The requirement is **cross-MODEL**, and the
strength tiers are:

1. **Different vendor** (best) — e.g. Opus author reviewed by `gemini` (Google) or `openai-api` (OpenAI). Use
   `--multi` to require ≥2 providers and get multi-vendor consensus.
2. **Different model, same vendor** (valid fallback) — `run_claude` flips Opus↔Sonnet. This is a genuine independent check, NOT self-review, and it keeps a local reviewer alive
   when no external vendor is installed. It is weaker than cross-vendor (shared family priors), so it
   is a fallback, not the goal.

Self-review (same model reviews its own output) is the ONLY thing that is never allowed — the host
self-exclusion below enforces it.

## Lane names

Lanes are named after the model family they run where one exists (`gemini`, `gpt-terra`, `gpt-luna`, `deepseek`, `glm`, `mimo`, `ling`). A family lane may switch models inside its family: `gemini` draws Gemini 4 Hydrogen or Neon per run. Lanes named after their client (`cursor-agent`, `muse`, `claude`, `kimi`) and lanes named after an account slot (`byteplus`, `byteplus-3`, `openrouter-4`, `openrouter-5`, `openrouter-mini`) keep their names; for those the model comes from an env variable and can change.

Old names stay accepted forever as aliases: `--provider`, `--exclude`,
`--exclude-last`, `ZUVO_REVIEW_PROVIDER`, the lane lists (`ZUVO_ADV_OPENROUTER_LANES`, `ZUVO_ADV_BYTEPLUS_LANES`,
`ZUVO_REVIEW_PIN_PROVIDERS`, `ZUVO_BLIND_AUDIT_ALLOWLIST`, `ZUVO_ADV_COOLDOWN_OFF`) and `--list-providers` consumers all
resolve an old name to the new one, and output uses the new name. `gemini-api` was never a lane alias: it was a separate
provider, retired on 2026-08-04, and it stays refused.

| Old name | New name | Runs |
|---|---|---|
| `agy` (alias) | `gemini` | Gemini 4 Hydrogen / Neon (Medium) through the Antigravity CLI |
| `codex-5.3` (alias) | `gpt-terra` | `gpt-6.2-sol` through the codex CLI (the lane name is historical: it ran `gpt-6.1-terra` until 2026-12-05) |
| `codex-5.4` (alias) | `gpt-luna` | `gpt-6-luna` through the codex CLI |
| `byteplus-alt` (alias) | `deepseek` | `deepseek-v4-1-flash-260910` on the BytePlus Coding Plan |
| `zai` (alias) | `glm` | `glm-5.3-flash` on Z.ai's Coding Plan |
| `openrouter-alt` (alias) | `mimo` | `xiaomi/mimo-v2.6-flash` on OpenRouter |
| `openrouter-3` (alias) | `ling` | `inclusionai/ling-3.1-flash` on OpenRouter |

Names that are not model-named keep their name: `claude`, `cursor-agent`, `kimi`, `kimi-api`, `muse`, `qwen`, `codestral`,
`openai-api`, `anthropic-api`, `byteplus` (glm-5.3-flash on the BytePlus plan), `byteplus-3`, and the OpenRouter lanes
`openrouter`, `openrouter-4`, `openrouter-mini`, `openrouter-5`.

- **History is read through the aliases.** `~/.zuvo/adversarial.log`, the findings ledger, `adversarial-stats` and the health
  ledger count rows written under an old name together with the new name. The health ledger (`provider-health.tsv`) is
  rewritten under the new names on the next write; the first rewrite keeps a copy as `provider-health.tsv.pre-lane-rename`.
- **A raw `gemini` before 2026-08-05 00:00 UTC is the retired gemini CLI.** In history it reads as `gemini-cli-retired`, not as the
  new `gemini` lane. The old name `agy` is the Antigravity lane at any date. `gemini-api` is still refused.
- **Environment variables, file names and binaries keep their old spelling.** The old name stays in the variables
  `ZUVO_MODEL_AGY`, `ZUVO_MODEL_CODEX_53`, `ZUVO_MODEL_CODEX_ALT`, `ZUVO_MODEL_OPENROUTER_ALT`, `ZUVO_OR_SORT_BYTEPLUS_ALT`
  and `ZUVO_ADV_ZAI`, in the key file `~/.zuvo/zai.key` (an old name too), in the install path `~/.gemini/antigravity`,
  and in the agy binary and `codex exec`.

## Provider matrix

| Provider | Vendor | Default model | Override env | Invocation (headless) |
|----------|--------|---------------|--------------|-----------------------|
| `gemini` | Google (Antigravity) | each run draws `Gemini 4 Hydrogen (Medium)` or `Gemini 4 Neon (Medium)` at random (since 2026-12-01, `ZUVO_MODEL_AGY_POOL`; a set `ZUVO_AGY_MODEL`/`ZUVO_MODEL_AGY` pins one; Hydrogen alone 2026-11-15, before that `Gemini 3.8 Flash (Medium)`); no quota fallback by default (Opus 4.6 retired by Antigravity) | `ZUVO_AGY_MODEL` (pins one model) / `ZUVO_MODEL_AGY_POOL` (the rotation, `\|`-separated) / `ZUVO_AGY_FALLBACK_MODEL` | `agy -p "<prompt>" --model <m> --dangerously-skip-permissions` (prompt = **arg**) |
| `gpt-terra` | OpenAI | `gpt-6.2-sol` @ effort `medium` on the ChatGPT subscription (since 2026-12-05; `gpt-6.1-terra` @ `low` from 2026-10-29, `gpt-6-sol` @ `none` before). Blind audit runs it at effort `high`. Not in the default review roster since 2026-12-01: reachable with `--provider gpt-terra`, and blind audit still uses it | `ZUVO_MODEL_CODEX_53` / `ZUVO_CODEX_EFFORT_PRIMARY` (`ZUVO_CODEX_EFFORT` sets both codex lanes' effort when the per-lane one is unset) | `codex` (gpt-6.2-sol needs codex CLI ≥0.174, gpt-6.1-terra ≥0.165, gpt-6 ids ≥0.156; `codex_cli_guard` downgrades automatically on older) |
| `gpt-luna` | OpenAI | `gpt-6-luna` @ effort `medium` | `ZUVO_MODEL_CODEX_ALT` / `ZUVO_CODEX_EFFORT_ALT` | **not auto-selected** — reachable only by `--provider gpt-luna` (see roster note below) |
| `openai-api` | OpenAI (API credits) | `gpt-6.2-sol` @ `reasoning_effort` medium | `ZUVO_MODEL_OPENAI_API` / `ZUVO_OPENAI_MODEL` | plain HTTP, in the roster with `ZUVO_ADV_OPENAI_API=1` (see "OpenAI API" below) |
| `claude` | Anthropic | Opposite of author: `claude-sonnet-5-5` (Opus author; `ZUVO_MODEL_CLAUDE_REVIEWER_SONNET`) or `claude-opus-5-5` @ effort `high` (Sonnet/Haiku author or a Codex host; `ZUVO_MODEL_CLAUDE_REVIEWER_OPUS`) | `ZUVO_CLAUDE_REVIEWER_MODEL` (Sonnet branch, wins over the registry) / `ZUVO_MODEL_CLAUDE_REVIEWER_SONNET` / `ZUVO_MODEL_CLAUDE_REVIEWER_OPUS` | `claude --model <m> --print --output-format text` |
| `cursor-agent` | Cursor | `composer-2.5-fast` | `ZUVO_CURSOR_MODEL` | `… \| cursor-agent -p --model <m> --mode ask --trust --workspace /tmp` (prompt = **stdin**) |
| `kimi` | Moonshot (Kimi) | `kimi-code/k3-256k` at effort `high` (OAuth) | `ZUVO_KIMI_CLI_MODEL` (`-m` alias), `ZUVO_KIMI_EFFORT` (`low\|high\|max`, passed per call as `KIMI_MODEL_THINKING_EFFORT`) | `kimi -p "<prompt>" --output-format stream-json -m <model> --agent-file <tool-less profile>` (prompt = **arg**; assistant lines extracted via jq — plain text mode leaks reasoning bullets + resume footer). The profile declares `tools: []`: the default agent ran shell commands mid-review. Runs from tmpdir, never `-y`. A 403 plan limit is outcome `quota`, not `empty`. |
| `kimi-api` | Moonshot (Kimi) | `kimi-k2.6` | `ZUVO_KIMI_MODEL` (`kimi-k2.7-code` = coding variant) | `curl` to `api.moonshot.ai/v1/chat/completions` (OpenAI-compatible) — fallback when the CLI is absent and `MOONSHOT_API_KEY` is set; `ZUVO_KIMI_BASE_URL` for the `.cn` endpoint |
| `codestral` | Mistral | `codestral-latest` | `ZUVO_CODESTRAL_MODEL` | manual only (`--provider codestral`, needs `CODESTRAL_API_KEY`) |
| `mimo` | OpenRouter (Xiaomi) | `xiaomi/mimo-v2.6-flash` on pinned hosts | `ZUVO_MODEL_OPENROUTER_ALT` | `curl` to OpenRouter chat completions; out of the default since 2026-12-02 (cost): `--provider mimo` or `ZUVO_ADV_OPENROUTER_LANES` |
| `ling` | OpenRouter (inclusionAI) | `inclusionai/ling-3.1-flash` on pinned hosts | `ZUVO_MODEL_OPENROUTER_3` | `curl` to OpenRouter chat completions; only when named in `ZUVO_ADV_OPENROUTER_LANES` |
| `deepseek` | BytePlus (Coding Plan) | `deepseek-v4-1-flash-260910` | `ZUVO_MODEL_BYTEPLUS_ALT` | streamed HTTP to the plan; in the roster with `ZUVO_ADV_BYTEPLUS=1` (see "A spent BytePlus quota" below) |
| `glm` | Z.ai (Coding Plan) | `glm-5.3-flash`, `reasoning_effort` low | `ZUVO_MODEL_ZAI` / `ZUVO_ZAI_MODEL` | HTTP to the plan; in the roster with `ZUVO_ADV_ZAI=1` (see "GLM runs on Z.ai's own plan" below) |
| `openrouter-mini` | OpenRouter (MiniMax, paid) | `minimax/minimax-m3.1-flash` on pinned hosts | `ZUVO_MODEL_OPENROUTER_MINI` | `curl` to OpenRouter chat completions; reachable with `--provider` or `ZUVO_ADV_OPENROUTER_LANES` (see "`openrouter-mini` and `openrouter-5`" below) |
| `openrouter-5` | OpenRouter (Inception) | `inception/mercury-3` | `ZUVO_MODEL_OPENROUTER_5` | `curl` to OpenRouter chat completions under an in-flight cap; reachable with `--provider` or `ZUVO_ADV_OPENROUTER_LANES` |

**Effort in the run log.** `~/.zuvo/adversarial.log` column 18 (`effort`, since 2026-10-09) is the
effort each lane actually ran at: the codex effort (the audit effort in `--mode blind-audit`), the
claude reviewer's `--effort` (empty for Sonnet, which runs at its default), kimi's
`KIMI_MODEL_THINKING_EFFORT` (empty when `kimi-api` answered for a failed CLI), and for `gemini` the
`(Low|Medium|High)` level in the name of the model it ran. Empty means the lane sets no effort or did
not run — read it with the `outcome` column. Values are lowercased; one that then does not match
`[a-z][a-z0-9_-]{0,15}` is logged as `?`. Columns 1-17 are unchanged.

**Tokens, OpenRouter host and cost in the run log.** Columns 19-22 (`tokens_in`, `tokens_cached`,
`tokens_out`, `tokens_reasoning`, since 2026-10-19) are the lane's calls as the vendor counted them, empty
when it reported none. Columns 23-25 (since 2026-10-24) are filled for OpenRouter calls only — an
`openrouter*` lane or a BytePlus lane's OpenRouter fallback step — and are empty for every other lane and
on older rows: `served_by` is the upstream host that answered (the response's `provider`, e.g. `Parasail`,
`GMICloud`; several distinct hosts comma-joined in first-seen order), `cost_usd` the summed `usage.cost` OpenRouter billed, and
`gen_id` the generation ids (`gen-…`, comma-joined) to look a call up in OpenRouter's activity page. The
pin table (`openrouter_pin_order`) says which hosts MAY serve a model; only these columns say which did.
`adversarial-stats` shows them as COST and HOSTS. The header line of an old log is never rewritten: read
the newest `#schema` line for the current column names (the first line can be several schemas old).

The prompt is passed to `agy -p` as an **argument, not stdin** (stdin makes agy answer an empty
prompt). `--model` values for the agy CLI and `cursor-agent` are the **display / id strings** from
`agy models` / `cursor-agent models`.

## Current status (as of 2026-12-01)

**Working headless 4-way cross-model:**

| Provider | Model | Status | Typical latency |
|----------|-------|--------|-----------------|
| `gemini` | Gemini 4 Hydrogen / Neon (Medium), one per run | ✅ working (Hydrogen Medium 2026-11-15: +20 defects nobody else finds, 89% precision; Neon Medium 2026-11-30: +25, 94% — see `docs/runbook/model-benchmark.md`) | ~35s Hydrogen, ~100s Neon |
| `gpt-terra` | gpt-6.2-sol @`medium` | ✅ working (not in the default roster since 2026-12-01) (gpt-6.2-sol since 2026-12-05: 2026-11-30 bench +18 new, 99% precision, ~37 s; gpt-6.1-terra before it, benchmarked 2026-10-27 on the same 20 diffs: 97% precision, +4 new, ~14s; replaced gpt-6-sol @`none`, 81%/+5, ~141s in production; gpt-6.2-sol needs codex CLI ≥0.174, older CLIs fall back down the guard's ladder) | ~37s (bench) |
| `claude` | Sonnet 5 (Opus author) | ✅ working (benchmarked 2026-09-23: +21 defects nobody else finds, 83% precision) | ~40s |
| `cursor-agent` | Composer 2.5 Fast | ✅ working (after `cursor-agent login`) | ~19s |
| gemini CLI (free, retired; read as `gemini-cli-retired` in history) | — | ❌ dead: `IneligibleTierError: UNSUPPORTED_CLIENT` | — |
| `kimi` (CLI) | kimi-code/k3-256k (K3-256k, OAuth, effort high) | ✅ working — bench 2026-09-24: 20/20 diffs, 86 real defects, 83% precision (best of 8 kimi variants; table in `shared/includes/model-registry.sh`) | ~84s |
| `kimi-api` | kimi-k2.6 | ⏸ wired fallback, activates only when CLI absent + `MOONSHOT_API_KEY` set (smoke-tested: bad key → provider FAIL, not fake CLEAN) | ~2-5s expected |

> **The free gemini CLI is dead for individuals.** Google returns
> `IneligibleTierError … "migrate to the Antigravity suite of products"` and upgrading the CLI does
> **not** fix it (it is account-tier, not client-version). Use the **`gemini` lane**, which runs the Antigravity CLI (the sanctioned
> channel). `gemini-api` was removed on 2026-08-04 and is refused.

## Usage & billing — `~/.zuvo/adversarial-stats`

A client- or slot-named lane is an **account slot, not a model** (see "Lane names"): `byteplus-3` is "the third BytePlus slot", and its
model comes from an env variable (`ZUVO_MODEL_BYTEPLUS_3`, …). One vendor can run three unrelated
models (2026-09-30: `byteplus` = glm-5.3-flash, `byteplus-3` = dola-seed-2.0-code, `deepseek`
= deepseek-v4-flash; since 2026-10-15 deepseek-v4-1-flash-260910). So never report usage per lane alone:

**The BytePlus lanes stream (`"stream": true`, since 2026-10-05).** The Coding Plan endpoint closes a
non-streaming request after ~60 s without a byte (curl exit 16 over HTTP/2, 52 over HTTP/1.1), and a
reasoning model on a real diff thinks for minutes — so before streaming, every such review ended
"empty" at ~62 s (11 of 43 production calls answered, 2026-10-04/05). `openrouter_assemble_stream`
folds the SSE body back into the non-streaming shape; OpenRouter lanes are unchanged. A stream that is
not whole — a torn or non-object event, no `[DONE]` and no `finish_reason`, an assembly failure — is
never a review: it fails with a named reason and is retried like a dropped connection (as are curl
18/92). An error event the provider sent on purpose is not retried. Still open: glm-5.3-flash needs
3-10 min per review (bench rerun 2026-10-06: 171-576 s), so the slowest diffs exceed the 500 s lane
timeout — backlog `B-20261006-BYTEPLUS-GLM-TIMEOUT-VS-500S`.

**A spent BytePlus quota falls back in three steps (since 2026-10-20, owner's decision).** The plan answers a spent
monthly, weekly or 5-hour quota with HTTP 429 `AccountQuotaExceeded` and names its reset ("It will
reset at 2026-10-22 23:59:59 +0800"). That 429 is not retried: the reset goes to
`~/.zuvo/byteplus-quota-until`, an hour ahead when the message names none, and until then no lane,
chunk or run asks the plan. Meanwhile `byteplus` (glm-5.3-flash, back in the default roster) and
`deepseek` (deepseek-v4-1-flash-260910) run:

1. **BytePlus** Coding Plan (prepaid) — until the quota stop.
2. **Alibaba Token Plan** (prepaid, qwen CLI) as `glm-5.3` / `deepseek-v4.1-flash` — needs `ZUVO_ADV_QWEN=1`
   and the model declared on a Token Plan endpoint in `~/.qwen/settings.json`. `ZUVO_BYTEPLUS_FALLBACK_<LANE>`
   sets the stand-in; set but empty turns this step off.
3. **OpenRouter** (metered, priced against `ZUVO_OPENROUTER_DAILY_USD`), pinned to named endpoints with
   `allow_fallbacks: false` and only the quantizations those endpoints name — never an fp4 endpoint nobody chose:

   | Lane | OpenRouter model | Endpoints, in order | Override |
   |---|---|---|---|
   | `byteplus` | `z-ai/glm-5.3-flash` | `baseten/fp8` > `baseten/fp8/us` > `wafer/nvfp4` | `ZUVO_GLM_OR_MODEL` / `ZUVO_GLM_OR_PROVIDERS` |
   | `deepseek` | `deepseek/deepseek-v4.1-flash-1017` | `inference-net/fp8` > `parasail/fp8` > `atlas-cloud/fp8` | `ZUVO_DEEPSEEK_OR_MODEL` / `ZUVO_DEEPSEEK_OR_PROVIDERS` |

   Needs `ZUVO_ADV_OPENROUTER=1`; either override set but empty turns this step off. Prices on 2026-10-20 (per 1M
   in/out): BaseTen $0.15/$0.50, Wafer $0.074/$0.20, inference.net $0.08/$0.50, Parasail and AtlasCloud
   $0.30/$1.20. This replaces the 2026-10-16 rule "deepseek never on OpenRouter", which followed $72 spent in one
   day (2026-10-15) by deepseek routed to any endpoint.

A step that cannot run, or ends in its own quota stop, passes to the next; a review that fails for another reason
ends the lane. `byteplus-3` (dola-seed-2.0-code) exists only on BytePlus and is out of the default BytePlus lanes; it is left out (outcome `no-key`, not
held against the lane). Each step says so on stderr (`fallback step 2: …`, `fallback step 3: …`), and the run
log, the artifact and the health ledger name what answered — the Token Plan model, or the OpenRouter model and
endpoint as `<model>@<provider>` (`z-ai/glm-5.3-flash@BaseTen`). adversarial-stats bills a BytePlus-lane row
with an OpenRouter model to OpenRouter. Delete the stop file to ask the plan again before the reset.

**OpenRouter provider routing (since 2026-10-20).** Unpinned, OpenRouter weights calls by price: it balanced mimo
onto Relace's mxfp4 endpoint, and `mimo` timed out on 2152 of 6622 calls (32%), ~430 s each. One pin
table, `openrouter_pin_order` in `scripts/lib/adversarial-lanes-http.sh`, names the hosts for a pinned model, sent
with `allow_fallbacks: false` (and, when every entry names its quantization, only those quantizations):

| Model | Hosts, in order | Used by |
|---|---|---|
| `xiaomi/mimo-v2.6-flash` | `makora` > `deepinfra` | `mimo` (owner's call, #108) |
| `inclusionai/ling-3.1-flash` | `novita` | `ling` (owner's call, #108) |
| `minimax/minimax-m3.1-flash` | `parasail/fp8` > `gmicloud/fp8` | `openrouter-mini` (measured 2026-10-24, below) |
| `deepseek/deepseek-v4.1-flash-1017` | `inference-net/fp8` > `parasail/fp8` > `atlas-cloud/fp8` | `deepseek` step 3 |
| `z-ai/glm-5.3-flash` | `baseten/fp8` > `baseten/fp8/us` > `wafer/nvfp4` | `byteplus` step 3 |

Any other model (glm-5.3-flashx, inkling-small, mercury-3) is sent `provider.sort: "throughput"` —
a review is one long answer, so tokens/s decides whether it ends inside the budget, and first-token latency does
not — and `quantizations: fp8,fp16,bf16,fp32` where the model has such endpoints (glm-5.3-flashx, inkling-small).
None for mercury-3: its one endpoint (Inception) declares no quantization, and the filter would leave it none. Per
lane `ZUVO_OR_SORT_<LANE>` (price|throughput|latency) and `ZUVO_OR_QUANTS_<LANE>` (comma list) override that; set but
empty sends nothing. A timeout already stops generation: on 2026-10-20 five calls cut at 6 s (DeepInfra, Novita,
InferenceNet, BaseTen, Relace; stream and non-stream) all show `cancelled: true` in `/api/v1/generation`, billed
only for the tokens produced before the cut. Each OpenRouter answer names its endpoint on stderr (`answered by
provider …`).

**`openrouter-mini` and `openrouter-5` (since 2026-10-24, owner's decision).** The default OpenRouter roster is
empty since 2026-12-02 (owner's decision): `mimo` cost $13.14 a day on the PR review host, `ling` answered empty
93 times in a row. `ZUVO_ADV_OPENROUTER=1` plus `ZUVO_ADV_OPENROUTER_LANES` (e.g. `ling`) brings a lane back. Both lanes answer to `ZUVO_OPENROUTER_DAILY_USD`.

**`openrouter-mini` left the default on 2026-10-30 (owner's decision).** Bill's verdicts on ryzen-dev,
2026-10-23..30: 14% precision (2 101 real / 12 426 false positive) against 28% for `deepseek`
(`deepseek-v4-1-flash`, Coding Plan), 23.5 vs 22.1 real findings per 100 calls, 8.1 vs 8.8 found by no other
lane, and ~$119 a week on one host. Its 41% precision held only at low volume before 2026-10-24. The lane still
runs when named in `ZUVO_ADV_OPENROUTER_LANES` or `--provider`.

**`openrouter-5` left the default on 2026-10-30 too (owner's decision).** Bill, same window: 27% precision (350
real / 949 false positive), but 15.3 real findings per 100 calls and 4.3 found by no other lane (deepseek 22.1
and 8.8), 12% empty answers, ~$34 a week: ~$0.10 per real finding, the most of any OpenRouter lane.

- `openrouter-mini` runs the PAID `minimax/minimax-m3.1-flash` ($0.15/M in, $0.60/M out). From 2026-10-20 it ran
  the `:free` id; the free period ended on 2026-10-22, the id left OpenRouter, and the lane only timed out after
  that. Benchmark (frozen harness, 19/20 batches): 79 REAL / 27 FP (75% precision), **+28 defects over the 215 the
  rest of the roster finds**, the best marginal coverage of any lane. Unpinned it was slow: median ~122 s per
  batch, and 5/20 batches ran past the 300 s lane timeout. Its hosts are now pinned to `parasail/fp8`, then `gmicloud/fp8`.
  `allow_fallbacks: false` still tries the listed hosts in order; it only keeps OpenRouter off every host not
  listed. Measured 2026-10-24 on the five slowest bench batches, one request per batch and host, through the
  frozen driver's prompt:

  | Host (tag) | Wall time per batch, s | Median | Over 300 s | Clean / empty answers | Findings |
  |---|---|---|---|---|---|
  | **`parasail/fp8`** | 20, 82, 85, 64, 52 | **64** | **0/5** | 0 / 0 | 26 |
  | `gmicloud/fp8` | 89, 223, 321, 197, 502 | 223 | 2/5 | 1 / 0 | 19 |
  | `novita/fp16` | 170, 330, 464, 220, 401 | 330 | 3/5 | 1 / 0 | 20 |
  | `minimax` | 68, 235, 509, 476, 383 | 383 | 3/5 | 1 / 0 | 18 |

  Parasail was the only host that kept every batch inside the ceiling. The slowest batch from the 2026-10-20
  run (365 s, empty) took 20 s there with 7 findings. GMICloud is the fallback: the second fastest and also fp8, but
  2/5 of its slowest batches still passed 300 s, so a review that lands there may time out. One sample per batch
  and host: a host's speed moves with its load, so re-measure before changing the order. The 20 calls cost $0.38
  in total.

- `openrouter-5` runs `inception/mercury-3` ($0.10/M in, $0.35/M out): cheap and fast, 81-88% precision, +5-6
  defects over the roster, 2/10 missed. Its only host, Inception, answers HTTP 429 when calls overlap (10 of 20
  batches at 8 parallel workers). So the lane runs under an **in-flight cap**.

**In-flight cap (`openrouter_inflight_cap`, since 2026-10-24).** This is the most calls one model may have open
at once under one `ZUVO_HOME` (one user on one machine), across every review and every lane that runs the model: 3
for `inception/mercury-3` and none for any other model. `ZUVO_OR_MAX_INFLIGHT_<MODEL>` overrides it, `<MODEL>` being
the model id upper-cased with every other character as `_` (`ZUVO_OR_MAX_INFLIGHT_INCEPTION_MERCURY_3`; `0` or empty
= no cap). A call takes a slot (a directory under `~/.zuvo/or-inflight/<model-slug>/`, the slug being the model id
with `/` and every other character outside `a-zA-Z0-9.-` as `_`, or under `ZUVO_OR_INFLIGHT_DIR`) before its first
request and holds it through its
retries. One review already sends 3 chunks at once (`ZUVO_ADV_CHUNK_PARALLEL`), so the cap bounds the fleet's own
overlap.

- While every slot is busy, the call polls once a second inside its own time budget. If no slot frees before too
  little budget is left, the lane is not run and not held against it (outcome `no-key`).
- A slot whose holder died, for example a review killed by a timeout, is broken the way a stale lock is
  (`_ar_lock_stale`): the slot's `pid` file names no live process, or one started after the slot was taken (a
  reused pid), or the slot has no `pid` for over 2 minutes.
- A slot directory that cannot be created or written (a read-only or full disk) leaves the call uncapped, with a
  NOTE, rather than not run. A single unusable slot (a file where it belongs) is skipped; the call runs uncapped
  only when no slot can be kept.

**429 policy on a paid lane.** HTTP 429 is transient: up to 3 requests in all (`OR_ATTEMPTS`), 3 s then 6 s apart,
with the in-flight slot held throughout, so a throttled lane has no more calls open than its cap (except in the
uncapped fallback above, when slots cannot be kept at all). After that it
is the lane's own failure.
It counts toward the cooldown (2 failures → 30 min, `#115`), and the parts of one chunked review count as one strike.

A `:free` model set by hand (`ZUVO_MODEL_OPENROUTER_MINI=…:free`) is still handled as before. It is rationed, not
billed, so it never answers to the spend cap. Its HTTP 429 is a quota stop and is not retried: the reset goes to
`~/.zuvo/openrouter-free-quota-until`, and the lane is left out until then. Free-model providers may log prompts:
for repos whose code must not be logged, leave `ZUVO_ADV_OPENROUTER` off or narrow `ZUVO_ADV_OPENROUTER_LANES` to
paid lanes.

**GLM runs on Z.ai's own plan, lane `glm` (since 2026-10-16).** `byteplus` (glm-5.3-flash) left the
default BytePlus set that day and came back on 2026-10-20 with its fallback chain (owner's decisions). Setup:

```bash
( umask 077; pbpaste > ~/.zuvo/zai.key )   # the FULL key, {API Key ID}.{secret} — Z.ai shows it once; the file keeps its old name
# or, from 1Password on every machine: a line in ~/.zuvo/key-sync.conf, then ~/.zuvo/key-sync
#   zai.key<TAB>op://Hetzner/Api z.ai/password
echo ZUVO_ADV_ZAI=1 >> ~/.zuvo/review-lanes.conf   # opt-in: the plan's 5-hour/weekly quota is shared
~/.zuvo/adversarial-review --doctor        # glm must answer
```

The key file keeps its old name, `zai.key` (an old name from before the lane became `glm`).

**Opt-ins belong in `~/.zuvo/review-lanes.conf`, not only in a shell profile** (since 2026-10-18). The
driver reads that file itself, so a cron job, a systemd timer or an agent session started without the
variables still gets the plan lanes; an `export` reaches only the processes that inherit it. One
`ZUVO_ADV_QWEN|ZAI|BYTEPLUS|OPENROUTER|OPENAI_API|ANTHROPIC_API=0|1` per line; a variable set in the environment wins over the file.

- Endpoint `https://api.z.ai/api/coding/paas/v4` (`ZUVO_ZAI_BASE_URL`). Any other `z.ai` /
  `bigmodel.cn` path, e.g. the metered `/api/paas/v4`, is refused before a request is sent — the same
  guard as BytePlus (`_plan_endpoint`, `scripts/lib/adversarial-lanes-http.sh`).
- Model `glm-5.3-flash` (`ZUVO_ZAI_MODEL` / `ZUVO_MODEL_ZAI`), sent with `reasoning_effort: low`
  (`ZUVO_ZAI_REASONING=low|medium|high|off`). With reasoning on, glm-5.3 and the flash spent ~150 s
  thinking on a 3k-char diff and timed out at 300 s on real review prompts (4 in a row on 2026-10-17 benched the
  lane for 6 h); at effort low (or off) the same review took 11 s. `glm-5.3-flashx` is not in the plan (1311). The plan's list:
  `GET $ZUVO_ZAI_BASE_URL/models`.
- A 429 that is the plan refusing — window spent (1308, 1310, 1316–1321), no package (1113), plan
  expired (1309, 1314), model not in the plan (1311), Fair Usage (1313), wrong key type (1315) — is
  not retried; a rate limit (1302) or overload (1305) is. No stop file and no fallback.
- With the flag on, every review's diff goes to Z.ai (Zhipu AI) under its terms — leave it off for repos
  whose code may not leave the approved vendors.
- Not guarded: Z.ai's account-level **extra usage**. With it enabled and a balance, requests past
  the window are paid from the balance. Keep it off for this key.

**OpenAI API on the ChatGPT subscriber credits, lane `openai-api` (since 2026-11-09).** ChatGPT Pro comes with
monthly OpenAI API credits. They pay for Chat Completions / Responses calls made with an API key of the linked org,
but not for Codex through an API key (claiming the credits turns that off for the org), and they expire each billing
cycle (developers.openai.com/api/docs/guides/chatgpt-api-credits). So the lane is plain HTTP to
`https://api.openai.com/v1/chat/completions` (fixed: the key goes to OpenAI only), never `codex exec`. Setup:

```bash
( umask 077; pbpaste >> ~/.zuvo/openai.key )         # an API key of an org that claimed the credits, one per line
echo ZUVO_ADV_OPENAI_API=1 >> ~/.zuvo/review-lanes.conf
~/.zuvo/adversarial-review --doctor                    # openai-api must answer
```

- Key: `ZUVO_OPENAI_API_KEY` or `~/.zuvo/openai.key` (`ZUVO_OPENAI_KEY_FILE`, mode 600/400). Never the generic
  `OPENAI_API_KEY`, which may belong to another org's bill. The file may hold several keys, one per line (one per
  ChatGPT account, each with its own credits): the lane uses them in order and moves to the next key when one's
  balance is spent or the key is refused (401/403, not remembered).
- Model `gpt-6.2-sol` since 2026-12-01, was `gpt-6.1-sol` (`ZUVO_OPENAI_MODEL` / `ZUVO_MODEL_OPENAI_API`), `reasoning_effort` medium
  (`ZUVO_OPENAI_REASONING`), no temperature (reasoning models accept only the default).
- **Exact accounting.** Each answer's usage block is priced at the list price in `openai_price`
  (`scripts/lib/adversarial-lanes-http.sh`): (prompt − cached)·input + cached·cached-input + completion·output, reasoning
  tokens included in completion. The run log gets the tokens (columns 19-22), `served_by` `openai`, the cost in USD
  (column 24) and the `chatcmpl-…` id (column 25), so a call can be matched against platform.openai.com/usage. A
  model the table does not price is refused unless `ZUVO_OPENAI_PRICE="in,cached,out"` (USD per 1M) prices it.
- Spend stops: `ZUVO_OPENAI_DAILY_USD` (default 100, per host per UTC day, all keys together, from the log's cost
  column; `off` = none) —
  a soft cap, checked before each call: runs in flight together can pass it by their own calls;
  a 429 `insufficient_quota` / `credit_balance_exhausted` is that key's balance spent — not retried with it, kept in
  `~/.zuvo/openai-credits-until` (`<epoch> <key fingerprint>` lines, never the key) until the next UTC day; the lane
  stops only when every key is spent. A rate-limit 429 or a 5xx is retried.
- With the flag on, every review's diff goes to OpenAI under the API terms.

**Claude API on prepaid Anthropic credits, lane `anthropic-api` (since 2026-11-14).** Credits bought or granted on
platform.claude.com pay for Messages API calls made with that org's API key — not for the `claude` lane, which runs on
the Claude Code subscription. Plain HTTP to `https://api.anthropic.com/v1/messages` (fixed), the key sent as
`x-api-key`. It shares the openai-api machinery (`credit_request`): key rotation, the fingerprint stop file, the
daily cap. Setup:

```bash
( umask 077; pbpaste >> ~/.zuvo/anthropic.key )      # an API key of an org with credits, one per line
echo ZUVO_ADV_ANTHROPIC_API=1 >> ~/.zuvo/review-lanes.conf
~/.zuvo/adversarial-review --doctor                    # anthropic-api must answer
```

- Key: `ZUVO_ANTHROPIC_API_KEY` or `~/.zuvo/anthropic.key` (`ZUVO_ANTHROPIC_KEY_FILE`, mode 600/400). Never the
  generic `ANTHROPIC_API_KEY`. Several keys, one per line, are used in order as for openai-api.
- Model: the reviewer opposite to the author (`claude_reviewer_model`: an Opus author is reviewed by Sonnet 5.5,
  anything else by Opus 5.5), so a Claude session never reviews itself with its own model;
  `ZUVO_ANTHROPIC_MODEL` overrides. `output_config.effort` medium (`ZUVO_ANTHROPIC_EFFORT`), API version
  `2026-10-21` (no temperature), `fallbacks: "default"` so a refused request is answered by the fallback model.
- **Exact accounting** as for openai-api, priced at the model that answered (`.model` of the response — a fallback
  may differ from the request): input·in + cache-read·cached + cache-write·1.25·in + output·out (thinking included in
  output). Unknown model: `ZUVO_ANTHROPIC_PRICE="in,cached,out"`. Message id `msg_…` in column 25.
- Spend stops: `ZUVO_ANTHROPIC_DAILY_USD` (default 100, `off` = none); a spent balance (`billing_error`, or the 400
  "credit balance is too low") moves to the next key and is kept in `~/.zuvo/anthropic-credits-until` until the next
  UTC day. A `stop_reason: refusal` answer is a failed lane, never a clean review.
- With the flag on, every review's diff goes to Anthropic under the API terms.

```bash
~/.zuvo/adversarial-stats                 # last 7 days: LANE, MODEL, PAYS, RUNS, OK%, P50/P90, FIND, CRIT, FAILURES
~/.zuvo/adversarial-stats --days 30 --project zuvo-plugin
~/.zuvo/adversarial-stats --markdown      # for a chat or a doc
```

**Rule: every usage summary table ends with the billing links** of the vendors in it — the tool
prints them; a hand-made table must too. `CRIT` is what a model *reported*, not what was right.

| Vendor | Lanes | Where the usage / bill is |
|---|---|---|
| BytePlus ModelArk (Coding Plan) | `byteplus`, `deepseek`, `byteplus-3` | https://console.byteplus.com/ark/region:ap-southeast-1/subscription/coding-plan |
| Z.ai (GLM Coding Plan) | `glm` | no usage page recorded (z.ai → GLM Coding Plan → Usage) |
| OpenRouter (per token) | `openrouter`, `mimo`, `ling`, `openrouter-4`, `openrouter-mini`, `openrouter-5` | https://openrouter.ai/activity |
| Alibaba Model Studio (Token Plan Intl) | `qwen` | https://modelstudio.console.alibabacloud.com/ap-southeast-1/subscription/token-plan/personal |
| OpenAI API (ChatGPT Pro credits, per token) | `openai-api` | https://platform.openai.com/usage |
| Anthropic API (prepaid credits, per token) | `anthropic-api` | https://platform.claude.com/usage |
| OpenAI (ChatGPT plan) | `gpt-terra`, `gpt-luna` | https://chatgpt.com/codex/settings/usage |
| Anthropic (Claude plan) | `claude` | https://claude.ai/settings/usage |
| Cursor | `cursor-agent` | https://cursor.com/dashboard?tab=usage |
| Mistral | `codestral` | https://console.mistral.ai/usage |
| Google Antigravity | `gemini` | no usage page recorded |
| Google Gemini API (retired CLI) | `gemini-cli-retired` (a raw `gemini` row before 2026-08-05 00:00 UTC) | no usage page recorded |
| Moonshot Kimi Code | `kimi` | no usage page recorded |
| Moonshot API (per token) | `kimi-api` | no usage page recorded |
| Muse | `muse` | no usage page recorded |

Qwen models reach the panel through TWO bills: the `qwen` lane (Alibaba Token Plan, gated by
`ZUVO_ADV_QWEN=1`) and the `openrouter` lane (`qwen/qwen3.8-flash`, gated by
`ZUVO_ADV_OPENROUTER=1`). Alibaba's usage page shows nothing while `ZUVO_ADV_QWEN` is off.
New lane → add its vendor to `BILLING` in `scripts/zuvo-home/adversarial-stats` AND a row here;
`tests/hooks/test-adversarial-stats.sh` fails when this table is missing a `BILLING` vendor or URL.

## Install & authenticate

```bash
# Google Gemini: the `gemini` lane runs the agy CLI (Antigravity) — the working paid channel
curl -fsSL https://antigravity.google/cli/install.sh | bash    # -> ~/.local/bin/agy (the agy binary, SHA512-verified)
# then sign in via the Antigravity app; verify:
agy -p "reply OK" --dangerously-skip-permissions
agy models            # list the models your Antigravity account offers

# OpenAI via Codex CLI (the gpt-terra / gpt-luna lanes)
npm install -g @openai/codex
codex                 # first run: login with ChatGPT

# Anthropic via Claude CLI — already installed if you use Claude Code

# Cursor Composer
curl https://cursor.com/install -fsS | bash
cursor-agent login    # or: export CURSOR_API_KEY=<key>
cursor-agent models   # composer-2.5-fast = "Composer 2.5 Fast (current)"
```

## Detection & selection order

`detect_providers` builds the candidate list from installed CLIs and enabled flags, in this priority order:

1. `cursor-agent` if installed
2. `gemini` — the Antigravity CLI (the agy binary), the only Gemini lane; the old `gemini`/`gemini-api` lanes were removed 2026-08-04. Skipped on an Antigravity host.
3. The sol slot (since 2026-12-05, owner's decision): with `ZUVO_ADV_OPENAI_API=1` the review modes run ONE gpt-6.2-sol reviewer per run, drawn at random between `openai-api` (API keys) and `gpt-terra` (codex CLI on the ChatGPT subscription), so the two share the load. Only a lane that can run here enters the draw (a key, the `codex` client, not excluded by the host or `--exclude`); never both, since the same model twice is one opinion counted twice. The driver prints `sol slot: <lane> (drawn from: …)`. Blind audit draws nothing: it adds `gpt-terra` (when `codex` is present) as its OpenAI reviewer, and `openai-api` only when there is no `gpt-terra`. A lane with a known stop (a spent daily cap) is left out of the draw with a NOTE. `gpt-luna` is never added automatically.
4. Opt-in lanes, each switched on by its own flag and key: OpenRouter lanes (`ZUVO_ADV_OPENROUTER=1` + `ZUVO_ADV_OPENROUTER_LANES`; none by default since 2026-12-02), `deepseek` (`ZUVO_ADV_BYTEPLUS=1`; `byteplus-3` is out of the default BytePlus lanes), `glm` (`ZUVO_ADV_ZAI=1`), `openai-api` (`ZUVO_ADV_OPENAI_API=1`), `anthropic-api` (`ZUVO_ADV_ANTHROPIC_API=1`)
5. `claude` if installed
6. `muse` if installed
7. Moonshot Kimi — strict priority: **`kimi`** CLI (OAuth, K3) → **`kimi-api`** (if `MOONSHOT_API_KEY`
   set). A Kimi Code host excludes both (see "Host self-exclusion"); under every other host they run.
8. `qwen` (`ZUVO_ADV_QWEN=1`)

`codestral` is manual-only (`--provider codestral`, needs `CODESTRAL_API_KEY`).

The yield, reliability and latency of five lanes, measured over ~43,000 provider invocations in
`~/.zuvo/adversarial.log` (30 days to 2026-08-19, rows read through the aliases; mock and test-fixture rows excluded, and
`not-attempted` rows excluded from the denominator so each provider is judged only on calls it
actually received), which set the priority order `--single` and `--rotate` follow:

| provider | attempted | ok% | timeout% | empty% | find/ok | crit/ok | **crit per attempt** | p50 | p90 |
|---|---|---|---|---|---|---|---|---|---|
| `cursor-agent` | 5,648 | 87% | 2% | 11% | 6.85 | 1.02 | **0.89** | 53s | 93s |
| `gemini` | 5,489 | 53% | 9% | 38% | 4.89 | 1.42 | **0.75** | 69s | 200s |
| `claude` | 5,286 | 97% | 3% | 0% | 2.05 | 0.39 | 0.38 | 145s | 240s |
| `kimi` | 5,299 | 48% | 11% | 41% | 5.12 | 0.65 | 0.31 | 133s | 208s |
| `gpt-terra` | 5,946 | 87% | 1% | 12% | 2.44 | 0.33 | 0.29 | 38s | 61s |

These numbers were measured under the old lane names (`agy` is `gemini`, `codex-5.3` is `gpt-terra`); the log rows are read through the aliases.

On that measurement `gpt-terra` held the third slot over the nominally higher-yield `claude` because subset coverage,
not per-provider yield, is what a 3-provider fan-out buys: over the same window `gemini+gpt-terra+cursor-agent`
covered **91.9%** of runs that produced any CRITICAL and **90.6%** of runs that produced any finding,
versus 91.4% / 83.1% for `gemini+claude+cursor-agent`. `gpt-terra` has since left the default roster (see item 3). `claude` is also the wall-clock setter in 30-36% of
runs, and `kimi` returns nothing 41% of the time.

**Caveat on what this measures.** The log records finding COUNTS, not whether a finding was
accepted. So this ranks reviewers on yield, reliability and latency — a volume proxy, not precision.
Per-finding dispositions (which would make it a precision ranking) are the subject of the unmerged
`feat/adversarial-effectiveness` branch.

## Fan-out cap (`ZUVO_REVIEW_MAX_PROVIDERS`, default 5)

Every detected provider used to run. With five installed, one review meant five CLI calls — measured
over 30 days (to 2026-08-19): 9,613 adversarial invocations → **43,228 provider calls**, 890M characters shipped to
external providers, **387 hours** of summed wall-clock, against 891 skill runs in the last week alone
(~2.5 adversarial passes per skill run).

The cap bounds the cost of one run, and it is applied **last** — after host self-exclusion, `--exclude`,
`--exclude-last` and the auth-failure cache — so it draws from the providers still standing. `gemini` and
`cursor-agent` are pinned: they always take a slot when present (`ZUVO_REVIEW_PIN_PROVIDERS` overrides the pins, old
names accepted; empty pins nothing). The remaining slots are filled at random, so every other lane gets its turn over many
runs. Both sets are announced on stderr:

```
  Fan-out cap: 5 of 7 (cursor-agent gemini claude muse kimi) — pinned: cursor-agent gemini, rest sampled at random; not running this time: deepseek
```

`--provider <name>` bypasses the cap. `ZUVO_REVIEW_MAX_PROVIDERS=N` sizes it (a non-numeric or zero value warns and falls
back to the default rather than filtering the list to nothing); `ZUVO_REVIEW_PROVIDER_PICK=ranked` keeps the top N of the
priority list instead of sampling. `--mode blind-audit` sizes its own panel (`ZUVO_BLIND_AUDIT_PANEL`, default 3).

**Known stops are left out before the draw** (`ar_skip_stopped_lanes`, 2026-10-17). Some lanes would only
end as "not run — not held against the lane": muse inside a spent window, a BytePlus lane while the plan is
out of quota with no fallback step it can use (Token Plan off or spent, OpenRouter step off or over the day's cap), an OpenRouter lane once today's spend has reached
`ZUVO_OPENROUTER_DAILY_USD`, an OpenRouter lane on a `:free` model while its ration is spent. Those are removed from the pool first, from local state only (no request), and
named on stderr (`Known stops, left out before the fan-out draw: …`), so the cap's slots go to lanes that can
answer. Before this, rdesigner #4111 drew 5 of 8, four were known stops, and the run ended single-provider
(exit 3) while three working lanes sat undrawn. A stop first hit during a run still ends that lane; the next
run skips it. When every lane has a stop, none is removed, so each one still says why.

Because the draw is random, every unpinned lane keeps appearing in `~/.zuvo/adversarial.log`, so the table above can be
refreshed from the log. With `ZUVO_REVIEW_PROVIDER_PICK=ranked` the dropped lanes would stop appearing, so do not compare a
ranked period against a sampled one.

**Volume is not value — the findings ledger.** `find/ok` and `crit/ok` above count what a lane
SAID, not what was true: a lane that emits seven speculative issues outranks one that finds two real
bugs. `~/.zuvo/adversarial-findings.log` closes that gap. Every review appends one row per distinct
finding that carries a fingerprint — the `ID:` line of the text format, the `id` of `--json` (provider,
model, fingerprint, severity, project = the main checkout's path),
and the triaging agent appends a verdict per `id` (`adversarial-loop.md` Step 4.9):

```bash
~/.zuvo/adversarial-review --record-disposition "<id>" fixed --record-disposition "<id>" rejected
~/.zuvo/adversarial-review --effectiveness   # per model: raised, CRIT, fixed/deferred/rejected, open, precision
```

precision = (fixed + deferred) / judged; `rejected` is the false-positive column and unjudged
findings are excluded, not counted against the lane. A verdict judges the raises logged before it; a
later raise of the same `id` is a new, open occurrence. A finding without an ID is not recorded (no
verdict could join it); `--mode blind-audit` runs are not recorded, and `mock-*` lanes never write the
real ledger. Rank lanes on
precision × coverage from here, not on the table above.

## Doctor — verify providers actually WORK (not just exist)

`command -v <cli>` proves presence, not a working login. Field lesson 2026-07-19: fleet bots had
codex/gemini/claude on PATH with expired/revoked OAuth tokens — every review burned full provider
timeouts before discovering nothing could run. After provisioning a host or bot (and whenever
reviews start failing across the board), run:

```bash
adversarial-review --doctor        # probes each detected provider with a tiny prompt, 60s cap each
```

Output: `WORKING (Ns, model: …)` / `FAILED (exit N: first error line)` / `TIMEOUT` per provider +
a `usable providers: N/M` summary. Exit 0 when ≥1 works. Override per-probe cap with
`ZUVO_DOCTOR_TIMEOUT`. Verified 2026-07-19 on the Mac host: 5/5 WORKING (gpt-terra, gemini,
cursor-agent, kimi, claude) in ~45s total.

### `provision-host.sh` — the doctor plus what to DO about it

`--doctor` answers "what works here". It cannot answer "what is missing and how do I add it",
because a CLI that was never installed is invisible to a probe over detected providers — which is
exactly the silent degradation this page opens with. `scripts/provision-host.sh` closes that half:

```bash
scripts/provision-host.sh                    # matrix + the exact install/login command per gap
scripts/provision-host.sh --install          # additionally offer to install MISSING CLIs (per-provider prompt)
scripts/provision-host.sh --remote h1 h2     # read-only probe over SSH, one block per host
scripts/provision-host.sh --quiet            # matrix only, for cron
```

Read-only by default; `--install` is local-only and prompts per provider, because remote installs
need per-host package managers and sudo. **Exit code is the fleet signal:** `0` = ≥2 usable
providers (real cross-model review possible), `1` = fewer (every review here will be
single-provider), `2` = the probe could not run at all. That makes it usable as a health check in
cron without parsing its output.

Its remediation commands mirror the "Install & authenticate" block above —
`tests/hooks/test-provision-host.sh` asserts they have not drifted apart.

Then the mode flag picks how many run:

| Flag | Behavior |
|------|----------|
| _(none)_ | all detected providers in parallel |
| `--multi` | REQUIRE ≥2 providers (else exit 3 `single_provider_only`) — cross-model consensus |
| `--rotate` | shuffle, pick ONE (sequential passes rotate a different provider each call) |
| `--single` | one provider |
| `--provider <name>` | force exactly that provider |
| `--exclude <name>` / `--exclude-last <name>` | drop a provider (rotation uses this) |

## When nothing comes back

"Every provider returned nothing" has three causes with three different correct responses. The
script separates them; a caller that collapses them into "provider infrastructure is blocked" is
guessing. This separation exists because of a concrete misdiagnosis: on 2026-07-30 a run that
started at 11:52 hit `Clamshell Sleep` at 11:53, woke at 13:32, and reported five dead providers.

| Exit | `status` | What actually happened | Response |
|------|----------|------------------------|----------|
| 124 | `timeout` | Providers were reachable and too slow, or the whole-run deadline fired | Do not retry inline; rotate or accept reduced coverage |
| 125 | `suspended` | The **host** slept mid-run (`suspended_seconds` says how long) | Retry once — nothing was actually attempted |
| 2 | `error` | Providers were reached and refused or errored | Read `evidence_dir` before naming a cause |

Suspension is measured, not guessed: the script samples a monotonic clock (which does not tick
while the machine is asleep) alongside the wall clock, and the gap between them is the sleep.

**Failure evidence.** When a run produces no review at all, every provider's stderr is copied to
`~/.zuvo/adversarial-failures/<run_id>/` with a `meta.txt` (mode, dispatch, providers, outcomes),
kept 7 days. Before this existed the tmpdir was deleted on exit, which is why the largest class of
failures — providers that reject in under 30 seconds, i.e. auth or quota or rate limit — could not
be told apart after the fact.

**Timeouts are hard.** Each provider runs under `timeout -k` (grace: `ZUVO_TIMEOUT_GRACE`, default
15s), so a CLI that ignores SIGTERM is still killed, and provider output is captured through files
rather than `$( )` so a surviving grandchild cannot hold the pipe open. A whole-run deadline is the
backstop: timeout + grace + 70 s in every mode — 585 s by default, inside the 600 s wrappers the
skills call it from, so a wedged lane ends with this run's exit 124 and its evidence rather than the
caller's kill — overridable with `ZUVO_RUN_DEADLINE`. `--single`/`--rotate` walk their lanes inside
that one budget: a lane after the first gets what is left (and is not started below the floor a lane's
own fallback uses), so a lane that timed out leaves nothing for the next — set `ZUVO_RUN_DEADLINE` to
allow a longer walk. A chunked run takes `ZUVO_RUN_DEADLINE`, when set, as the bound for ALL its parts:
each part gets what is left, and a part that would start with too little is not started (exit 4, a
`not_started` entry in `--json`). A negative or digit-less override falls back to that computed
deadline (a negative one — a `-` or a Unicode minus such as U+2212 before the first digit — with a
WARN naming it) rather than arming no watchdog at all; `0` still
disables the watchdog. Before these, 94 of 5989 runs over 30 days exceeded their 240/360s budget, the
worst at 34273s — 9.5 hours.

## Host self-exclusion (no self-review)

`detect_host_platform` detects which model is DRIVING the current session and auto-excludes it, so a
provider never reviews its own author:

| Host | Excluded / adjusted |
|------|---------------------|
| Codex (any of the four host signals) | no flip. **Review modes** drop every lane that can run the host's own model on any route (`gpt-terra`, `gpt-luna`, `openai-api`, an OpenRouter lane whose model is `openai/*`), comparing normalized model ids (the host model comes from `CODEX_MODEL` or the top-level `model =` of `config.toml`). A lane that runs a different OpenAI model than the host stays. When the host model is unknown, every OpenAI-model lane is dropped, with a NOTE; export `CODEX_MODEL` to keep lanes on another model. **Blind audit** drops the host's whole vendor instead (`bap_vendor_excluded`): `gpt-terra`, `gpt-luna` and `openai-api`, whatever model the host runs. `gemini`, `claude` and `anthropic-api` are never dropped by a Codex host. |
| Antigravity (`ANTIGRAVITY_SESSION_ID` / app path) | exclude `gemini`, the one lane that reaches the host's Gemini model |
| Cursor (app path) | exclude `cursor-agent` |
| Claude | **KEPT** — `run_claude` flips Opus↔Sonnet, so it is genuinely cross-model, not self-review (blind audit excludes `claude` and `anthropic-api`: it excludes the host's whole vendor) |
| Kimi (`~/.kimi-code/bin` on `PATH`) | exclude `kimi` and `kimi-api` |
| Qwen Code (`QWEN_CODE=1`) | exclude `qwen`, and the `openrouter` lane while its model is a Qwen model (its default, glm-5.3-flashx, is not, so normally `qwen` alone). No other OpenRouter lane is checked. |

**Why the asymmetry** (Gemini and OpenAI lanes excluded on their hosts, Claude kept with a flip): the Claude flip
(Opus↔Sonnet) is a same-vendor cross-MODEL check that keeps a local reviewer alive when no external vendor is installed.
`gemini` has no equivalent non-Gemini flip, and on an Antigravity host excluding it still leaves `claude`, `cursor-agent`
and `kimi` (three external vendors) — better coverage than a Gemini-flips-Gemini check. A codex flip (gpt-terra to
gpt-luna) is gone too: with many lanes, it only bought a weaker panel. So the rule is: keep a same-vendor flip only when
it is the best remaining option, exclude every lane that reaches the host's model when stronger cross-vendor lanes remain.

**A host is a SET of lanes.** Excluding one client of a model while another still reaches it leaves a self-review hole, so
detection names every lane that can reach the host's model. Blind audit goes further and excludes the host's whole vendor
(`bap_vendor_excluded` in `scripts/lib/blind-audit-panel.sh`): a Codex host drops `gpt-terra`, `gpt-luna` and `openai-api`; a
Claude host `claude` and `anthropic-api`; Antigravity `gemini`; Cursor `cursor-agent`; Kimi `kimi` and `kimi-api`. A host
that has no vendor mapping excludes only its own lane, and says so.

**Prompt delivery differs by CLI:** the agy CLI takes the prompt as a command **argument** (`agy -p "<prompt>"`);
`cursor-agent`, `claude`, and `codex` read it from **stdin** (`printf … | cursor-agent -p …`). This is
why the `gemini` lane (`run_agy`) passes `"$REVIEW_PROMPT"` inline while the others pipe it.

## Blind coverage audit (`--mode blind-audit`)

One production file + its test file, audited against `shared/includes/blind-coverage-audit.md` by a
cross-vendor PANEL of lanes that cannot read anything but the prompt. It is a coverage audit, never a
review proof: `--artifact` is refused, and `post-skill-adversarial-check.sh` / `pg_artifact_proven`
ignore its rows. Every decision lives in `scripts/lib/blind-audit-panel.sh`; the driver only wires it.
Plan: `docs/specs/2026-09-25-blind-audit-panel-plan.md`.

```bash
adversarial-review.sh --mode blind-audit --production src/sum.sh --test tests/sum.test.sh [--protocol F] [--provider P] [--json]
```

| Flag | Meaning |
|------|---------|
| `--production F`, `--test F` | required; an empty file → exit 5, a missing one or a NUL byte → exit 2 |
| `--protocol F` | the protocol (must hold `Audit mode: strict`); default: the repo copy, then `~/.zuvo/` |
| `--provider P` | a panel of ONE lane — at best `degraded`, exit 3 |
| `--json` | the document below instead of the block |

Stdin, `--diff`, `--files`/`--file`, `--artifact`/`--append-artifact` are refused (exit 2); the three
flags above are refused in every other mode. Stdin counts as given when it is a pipe or a file (never a
tty or `/dev/null`) and a first byte arrives within 1 s — any byte, a NUL or a newline included. The
probe is bash's own bounded `read`, so it needs no `timeout` on PATH.

**The panel.** `ZUVO_BLIND_AUDIT_PANEL` lanes (default 3; `gemini` pinned, the rest random) from the lanes
whose isolation is proven — `ZUVO_BLIND_AUDIT_ALLOWLIST` can only narrow that list, never add
`cursor-agent` or `muse`. An override that names only unproven lanes admits NOTHING: one stderr line
names the refused names, every candidate is dropped (one `Blind audit: excluding …` line names them),
and the run ends at the no-lane ERROR, exit 1. The host's whole vendor is excluded (a Claude host
drops `claude`). Both files go whole: above `ZUVO_BLIND_AUDIT_ARGV_MAX` bytes (120000) the argv lanes
`gemini`/`kimi` are left out, above `ZUVO_BLIND_AUDIT_MAX_BYTES` (400000) nothing runs (exit 6). Nothing
is ever shortened.

**The answer.** Each reply must be a strict block (anchored markers, the protocol's exact table header,
no echo of the protocol's template). One that is not is outcome `invalid`. Valid answers merge into
ONE block: the worst verdict (REWRITE > FIX > CLEAN), every non-FULL row prefixed with its lane, and
a second line `Audit panel: strict|degraded valid=k/m providers=… verdicts=… failed=…`. The
`Prioritized findings` and `Highest-value missing test` sections of each answer are carried over too. A
line opens one of them when, after optional `#`s, a list marker or number and markup, it starts with
the title, and the title is followed only by optional closing markup, at most one `(…)` (a count or
qualifier, dropped) and markup again, then nothing or a colon plus inline text (kept as the section's
first line). Any other continuation, such as a word, a comma, a dash or `(…)` followed by more words,
is prose that happens to start with those words, not a section header.

| Exit | Meaning | stdout (text) |
|------|---------|---------------|
| 0 | strict — ≥ 2 valid answers | the merged block |
| 3 | degraded — exactly 1 valid answer (in the other modes 3 means `single_provider_only`) | the merged block |
| 2 | no valid answer — and, before any lane runs, a usage error (bad flag, missing file, NUL byte); and, after the lanes ran, an internal merge/JSON failure: the stderr ERROR names the step (`bap_merge`/`bap_json`), its rc, and the panel outcome it withheld (status, valid count, the exit it would have had) | EMPTY |
| 1 | no lane left after the exclusions — the ERROR block names each exclusion | empty |
| 5 | an empty production or test file | empty |
| 6 | the prompt is over `ZUVO_BLIND_AUDIT_MAX_BYTES` | empty |
| 124 / 125 | every lane timed out / the host slept, and nothing answered | empty |

`--json` prints one document in every one of those outcomes that reaches the lanes:
`{status, mode, verdict, valid_providers[], provider_outcomes, prompt_bytes, excluded_argv_lanes[],
merged_block, results{}}` — `status` is `strict|degraded|none|timeout|suspended`, `verdict` is null
without a valid answer, `provider_outcomes` is the same `lane:outcome,…` string as the other modes,
`excluded_argv_lanes` the argv lanes this prompt size rules out, `results` the raw reply of every lane
that answered, valid or not.

**Timeouts.** Per lane `ZUVO_BLIND_AUDIT_TIMEOUT` (default 480 s; `ZUVO_REVIEW_TIMEOUT` does not apply);
above 510 it is clamped with a WARN, and garbage or 0 falls back to 480 with a WARN (0 would mean *no*
timeout to GNU `timeout`). The whole-run deadline is timeout + `ZUVO_TIMEOUT_GRACE` + 60 and **never
passes 585 s**, so the run ends inside the 600 s Bash call its skill runs it in: 555 s by default, 585 s
at the 510 s clamp. `ZUVO_RUN_DEADLINE` does not apply either — a larger value would break that 585 s
invariant, a smaller one would SIGTERM the panel before a lane can answer, so it is ignored here with a
NOTE naming the (sanitized) value. The kill grace is part of that budget — a longer grace SHORTENS the
per-lane timeout instead of moving the deadline (grace 60 → 465 s per lane; one WARN names the effective
per-lane timeout and deadline). The floor is 1 s per lane (reached at 524 s of grace: 1 + 524 + 60 =
585); a grace too long even for that (≥ 525 s) is cut by the deadline itself: `bap_deadline` still
computes timeout + grace + 60, but then clamps that sum to the 585 s ceiling, so whatever a requested
grace of 525 s or more adds past 524 s is simply discarded — the whole run still ends at 585 s, not
later. Codex lanes run at `ZUVO_BLIND_AUDIT_EFFORT` (default `ZUVO_CODEX_EFFORT_AUDIT`, high).
`--single` and `--rotate` are ignored with a NOTE: the panel always runs in parallel.

**Health ledger.** Only outcomes that describe a lane's ACCOUNT are recorded: `ok`, `auth`, `quota`. A
`timeout`, an `empty` or an `invalid` answer (and any other outcome) describes this input or prompt — a
large file pair or a protocol a model misreads must not bench a lane that reviews code fine — and is
not recorded. `empty` is the driver's catch-all for a lane that produced no answer and was not
classified as a timeout, an auth stub, a quota limit or a missing runner — a CLI that rejected the
arguments it was given looks exactly the same — so it is not evidence of an outage either: the live
smoke (`tests/hooks/smoke-blind-audit.sh`, SMOKE-B2) excuses a failed panel as an infra outage (exit
75) only when every failed lane is `timeout`, `auth` or `quota` — never `empty`, `invalid` or any other
outcome, because `--json` carries nothing that tells those apart from a code or content regression.

**Logs and evidence.** `adversarial.log` gets one row per lane with column 3 `blind-audit`; its
`findings` column is the number of uncovered rows that lane contributed to the merged block (0 for an
invalid or failed lane), the severity columns stay 0, and there is no `SUMMARY` row. A run without a
valid answer keeps every lane's stderr AND each invalid reply under
`~/.zuvo/adversarial-failures/<run_id>/`, as the other modes do for a run without a review.

## Known limitations

- **Antigravity host running a non-Gemini model.** `agy models` also exposes Claude 4.6 and GPT-OSS.
  Host detection assumes the Antigravity *default* (Gemini) and excludes the `gemini` lane — it cannot
  see which model an Antigravity session actually selected. If you switch your Antigravity model to
  Claude, the `claude` provider is NOT auto-excluded (a potential Claude-reviews-Claude). Mitigation:
  export `CLAUDE_MODEL=<your Antigravity model>` (so `run_claude` flips to the opposite) or pass
  `--exclude claude` for that session.
- **No live provider health probe yet.** A dead-but-installed CLI (e.g. an unauthenticated
  `cursor-agent`) is still attempted and only skipped after it fails/times out. Keep providers logged
  in, or use `--provider`/`--exclude` to pin the working set.

## Timeouts and ceilings

- Per-provider timeout: `ZUVO_REVIEW_TIMEOUT` seconds (default `500`, every mode; at least 1 — `0`
  would be `timeout 0`, no limit, and is refused with a WARN). A provider that exceeds it is skipped
  (`WARN … timed out`), not fatal. A lane's fallback (the `gemini` lane's second model, kimi's API lane) gets what
  is left of it, never a second full window.
- Input ceiling: `ZUVO_ADV_MAX_INPUT_BYTES` (default 8 MiB). The input is held whole and sent to
  several lanes; past the ceiling the run refuses (exit 2, nothing sent) — review it in parts.
- One lane's answer is kept up to 2 MiB (a review is a few KB); a longer one is cut, said in a WARN.
- A lane that fails says why: the driver's `failed or returned empty` line ends with the lane's own
  last WARN (a refused key, a billing endpoint, a malformed model id, its client's error), cleaned of
  terminal escapes.
- `ZUVO_SHARED_HOST=1`: `gemini` (the agy CLI) and the kimi CLI are left out — their clients take the review prompt, the
  diff, as an argument, which every user of a shared host can read through `ps`. kimi-api, which sends a
  payload file, still reaches the same vendor.
- For a tiny diff (TIER 0), the `zuvo:review` skill scopes adversarial to ONE `--single` pass with a
  60s ceiling — see `skills/review/SKILL.md` §1.6 (proportionality).

<!-- Evidence Map
| Section | Source file(s) |
|---------|---------------|
| Provider matrix — models | scripts/lib/adversarial-providers.sh (provider_model) |
| gemini lane invocation + default (the agy CLI) | scripts/lib/adversarial-lanes.sh (run_agy, _agy_attempt) |
| claude opposite-model | scripts/lib/adversarial-lanes.sh (run_claude), scripts/lib/adversarial-providers.sh (claude_reviewer_model) |
| cursor-agent invocation | scripts/lib/adversarial-lanes.sh (run_cursor_agent) |
| codex lanes (gpt-terra, gpt-luna) | scripts/lib/adversarial-lanes.sh (run_codex, run_codex_53, run_codex_54) |
| lane names, aliases, routes | scripts/lib/adversarial-providers.sh (LANE_ALIASES, LANE_ROUTES), mirrored in scripts/zuvo-home/zuvo_lanes.py |
| gemini-api fallback | removed 2026-08-04 — see the detect_providers comment in scripts/lib/adversarial-providers.sh |
| Detection order | scripts/lib/adversarial-providers.sh (detect_providers) |
| gemini CLI dead / the gemini lane runs the agy binary | scripts/lib/adversarial-providers.sh (detect_providers comment) |
| Host self-exclusion | scripts/lib/adversarial-providers.sh (detect_host_platform, ar_exclude_host_lanes) |
| ENV vars | scripts/lib/adversarial-cli.sh (ar_parse_args, the --help text) |
| TIER-0 proportionality | skills/review/SKILL.md §1.6 |
| Blind coverage audit | scripts/lib/adversarial-blind-audit.sh (the wiring), scripts/lib/blind-audit-panel.sh (the decisions), tests/hooks/test-adversarial-blind-audit.sh |
-->
