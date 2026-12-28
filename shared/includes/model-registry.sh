#!/usr/bin/env bash
# shared/includes/model-registry.sh — SINGLE SOURCE OF TRUTH for the concrete AI model IDs the zuvo
# shell scripts pass to each provider CLI. Bump a model HERE when a new generation ships, instead of
# hunting hardcoded ids across scripts — that scatter is exactly how claude-sonnet-4-6 went a full
# generation stale (2026-07). Every value is env-overridable: an already-set ZUVO_MODEL_* wins.
#
# NOT for skill dispatch. skills/*.md use ABSTRACT tier labels (`model: sonnet|opus|haiku`) that the
# harness resolves to the current model at runtime — those need no registry and MUST stay abstract.
# This file is only for scripts that must name a concrete model id/string to a CLI (agy/codex/claude/
# cursor/gemini-api).
#
# Sourced by: adversarial-review.sh and benchmark.sh directly, and through scripts/lib/model-subprocess.sh
# (zms_source_registry) by:
#   * scripts/reviewer-model-route.sh — every Claude/Codex reviewer id of its routing table
#     (ZUVO_MODEL_CODEX_PRIMARY/_ALT/_REVIEW_ALT/_SMALL, ZUVO_MODEL_CLAUDE_REVIEWER_OPUS). No registry, or a
#     value that is not one id, fails the route closed (the routing-failed sentinel).
#   * scripts/zuvo-home/model-run — the audit efforts for --mode audit (ZUVO_CODEX_EFFORT_AUDIT,
#     ZUVO_CLAUDE_REVIEWER_OPUS_EFFORT). No registry: exit 1, nothing run.
#   * scripts/reviewer-preflight.sh — its canary model ids.
# NOT by blind-audit-codex.sh: since Plan B Task 6 it is a thin wrapper that execs adversarial-review.sh.
# The adversarial driver and the benchmark keep an inline `:-<id>` fallback, so a missing registry does not
# break them; the router and model-run deliberately do not — a reviewer that was never read is never named.
#
# Path: siblings `scripts/` and `shared/includes/` are copied together into every target (Claude
# cache, ~/.codex, ~/.cursor, ~/.gemini/antigravity), so a consumer resolves this as
# `"$(dirname "$0")/../shared/includes/model-registry.sh"` in all of them.

# ── Anthropic (Claude) ──────────────────────────────────────────────
ZUVO_MODEL_CLAUDE_OPUS="${ZUVO_MODEL_CLAUDE_OPUS:-claude-opus-5}"
ZUVO_MODEL_CLAUDE_SONNET="${ZUVO_MODEL_CLAUDE_SONNET:-claude-sonnet-5}"
ZUVO_MODEL_CLAUDE_HAIKU="${ZUVO_MODEL_CLAUDE_HAIKU:-claude-haiku-4-5-20251001}"
# The adversarial `claude` lane's Opus reviewer, separate from ZUVO_MODEL_CLAUDE_OPUS so the benchmark
# skill's judge does not move with it. Measured 2026-09-24 (docs/runbook/model-benchmark.md): Opus 5.5
# at effort high is the strongest single reviewer on the 20-input set (+40, 88%, ~90 s/diff); Opus 5
# ran 4–8.5 min per diff, at the 500 s timeout.
ZUVO_MODEL_CLAUDE_REVIEWER_OPUS="${ZUVO_MODEL_CLAUDE_REVIEWER_OPUS:-claude-opus-5-5}"
ZUVO_CLAUDE_REVIEWER_OPUS_EFFORT="${ZUVO_CLAUDE_REVIEWER_OPUS_EFFORT:-high}"
# The `claude` lane's Sonnet reviewer (an Opus 5.5 author cannot be reviewed by Opus 5.5), separate from
# ZUVO_MODEL_CLAUDE_SONNET so the general Sonnet tier does not move with it. Measured 2026-10-06
# (docs/runbook/model-benchmark.md): Sonnet 5.5 +27 marginal / 91% / ~45 s per diff vs Sonnet 5 +21 / 83% /
# ~43 s (2026-09-24); over the production lineup the swap adds +7 defects. The marginal gap is inside the
# ±10 run-to-run noise; the precision gain and equal latency/subscription cost decided it.
ZUVO_MODEL_CLAUDE_REVIEWER_SONNET="${ZUVO_MODEL_CLAUDE_REVIEWER_SONNET:-claude-sonnet-5-5}"

# ── OpenAI (Codex) ──────────────────────────────────────────────────
# gpt-5.6 family (GA 2026-07-09): Sol=flagship, Terra=mid, Luna=fast. Benchmarked 2026-07-19
# on identical planted-bug review @ medium: sol 18s/5 findings (most complete), terra 15s/4,
# luna 13s/3 — all caught the bug. Requires codex CLI ≥0.144 (0.142 rejects 5.6 ids).
#
# THE 5.4 FAMILY IS GONE FROM THIS ACCOUNT, measured 2026-09-09 (codex-cli 0.144.6, one probe
# per id, `codex exec --model <id>` asking for 6+7):
#   gpt-5.4 / gpt-5.4-mini / gpt-5.5-mini -> HTTP 400 "not supported when using Codex with a
#                                            ChatGPT account". Not a transient outage: the same
#                                            body came back for 206 consecutive review runs
#                                            (~/.zuvo/adversarial.log) while the lane kept being
#                                            sampled, because a 400 with the refusal in the BODY
#                                            lands as "empty", not as an auth error.
#   gpt-5.5 / gpt-5.6-sol / gpt-5.6-terra / gpt-5.6-luna -> answer normally.
#   gpt-6-astra -> 400 "requires a newer version of Codex" — worth knowing because that is what
#                  ~/.codex/config.toml pins as the host model, i.e. the HOST cannot run it
#                  through this CLI either.
# So every lane below names an id that was proven to answer on this account TODAY. When one of
# these starts refusing, re-probe before re-pinning: the failure is per-account, not per-CLI.
#
# RE-PROBED 2026-09-23 with a FRESH account limit and codex CLI 0.156.1 — both of the things that
# could plausibly have changed the 09-09 result. All three still refuse, identically:
#   gpt-5.4 / gpt-5.4-mini / gpt-5.5-mini -> "not supported when using Codex with a ChatGPT
#   account". An account-TIER block, not a quota and not the CLI.
# The models exist in the API and are priced ($2.50/$15 and $0.75/$4.50 per 1M) — they are simply
# unreachable through this CLI without a plain API key. And they would not win if they were:
# gpt-6-sol is $2.00/$10.00, cheaper on both sides and a generation newer. Recorded so nobody
# probes this a third time on the theory that a fresh limit changes it.
# GPT-6 (2026-09-23). Benchmarked the day it shipped: 11 configurations (3 models x their effort
# ladders) on the SAME 20 diffs as everything else in this file, judged by Opus against the shared
# defect vocabulary. Full coverage, 20/20 answered in every configuration.
#
#   config                prec  REAL  NEW  time   $/100 reviews   $/new defect
#   gpt-6-sol  / none      93%    38    5   33s      1.04            0.042   <- primary
#   gpt-5.5    / high      79%    33    8   41s      9.10            0.227
#   gpt-5.5    / medium    78%    32    6   40s      4.54            0.151
#   gpt-6-sol  / high     100%    29    3   63s      2.54            0.169
#   gpt-6-luna / medium    82%    14    2   32s      0.08            0.008   <- alt
#   gpt-6-sol  / medium   100%    30    0   45s      2.10              —
#
# THE EFFORT DIAL RUNS BACKWARDS for this job, and that is why neither lane is set to `high`.
# Raising effort raised PRECISION and lowered MARGINAL value: sol at `medium` reached 100%
# precision and contributed ZERO defects the rest of the set misses. It gets conservative, and in
# a panel the obvious defects are already covered by somebody else — the value lives in the
# uncertain ones. `gpt-6-luna / max` is the extreme case: 131s (6x luna/low), most tokens of any
# configuration, and ONE new defect.
#
# gpt-5.5 buys the highest marginal coverage (8) at 9x the price of sol/none and 79% precision;
# kept available as an override, not as a default.
#
# Requires codex CLI >=0.156 (0.153 rejects gpt-6 ids with "Model metadata not found" + an opaque
# 400 that reads like an ACCOUNT problem). codex_cli_guard() in adversarial-review.sh downgrades
# automatically on an older CLI rather than failing every review. gpt-6.1-terra needs >=0.165, gpt-6.2-sol (below) >=0.174.
ZUVO_MODEL_CODEX_PRIMARY="${ZUVO_MODEL_CODEX_PRIMARY:-gpt-6-sol}"  # strong tier + cross-vendor reviewer
# The codex-5.3 review LANE has its own id since 2026-10-29 (owner's call): gpt-6.1-terra / low.
# Same 20 diffs, judged by Opus: terra/low 97% precision, +4 new, ~14 s, ~23 reasoning tokens;
# terra/medium 100%, +3; production sol/none (light) 81%, +5, ~141 s in production. +4 vs +5 is
# inside the run-to-run noise, and terra is ~10x faster and spends far less of the Codex limit.
# The strong tier and the router keep gpt-6-sol: those are audits at effort high, a different job.
# Since 2026-12-05 (owner's call) the lane runs gpt-6.2-sol through the ChatGPT subscription instead: the
# 2026-11-30 bench put sol62/medium at +18 new, 99% precision (sol62/low +14) against terra/low +4. The same
# model as the openai-api lane, but on the subscription, so it costs nothing per call. Needs codex CLI >=0.174.
ZUVO_MODEL_CODEX_53="${ZUVO_MODEL_CODEX_53:-gpt-6.2-sol}"
# Since 2026-12-05 (owner's call) it SHARES the review modes' sol slot with openai-api: with ZUVO_ADV_OPENAI_API=1
# each driver run draws ONE of the two at random among those that can run (_sol_slot_draw), never both. On a CLI below 0.174 codex_cli_guard lowers the model and the
# lane keeps its effort (default medium, which every rung accepts).
# Reachable with --provider gpt-terra or codex-5.3; blind audit uses it as its OpenAI reviewer (effort high there).
# Reasoning effort is a SEPARATE dial from the model id and is per-lane. Valid for gpt-6-sol:
# none|low|medium|high|xhigh|max (NOT `minimal` — sol rejects it; luna and gpt-5.5 accept it).
# The Codex UI calls sol's `none` "Light".
# ZUVO_CODEX_EFFORT, when set, is the manual override for BOTH codex lanes (a per-lane variable still wins):
# defaulting the per-lane variables here unconditionally made the override the lanes document unreachable.
ZUVO_CODEX_EFFORT_PRIMARY="${ZUVO_CODEX_EFFORT_PRIMARY:-${ZUVO_CODEX_EFFORT:-medium}}"  # the gpt-terra lane's effort (sol62: medium +18 vs low +14)
# codex-5.4 lane (host-flip). The LANE NAME is historical and deliberately left alone — it is a
# token in ~/.zuvo/adversarial.log, in tests and in --provider arguments, so renaming it would
# break every measurement built on it. What changed is the id it resolves to: gpt-5.5, which is a
# different GENERATION from the primary (better cross-model spread for an adversarial second
# opinion than sol's same-family siblings terra/luna would give).
# 2026-09-23: gpt-5.5 -> gpt-6-luna. Still a different generation from the primary (the point of
# this lane), and $0.10/$0.50 per 1M against gpt-5.5's $5/$30 — 50x cheaper for 2 new defects
# against gpt-5.5's 6. At $0.008 per new defect it is the cheapest contribution in the field, which
# is what earns it a standing slot rather than its raw score.
ZUVO_MODEL_CODEX_ALT="${ZUVO_MODEL_CODEX_ALT:-gpt-6-luna}"
ZUVO_CODEX_EFFORT_ALT="${ZUVO_CODEX_EFFORT_ALT:-${ZUVO_CODEX_EFFORT:-medium}}"
# Effort for AUDIT-type reviews run on Codex (blind coverage audit, test-audit batches). A user
# decision of 2026-09-25, NOT a benchmark result: the backwards dial above was measured on the
# adversarial PANEL, where value is what nobody else finds; an audit has to enumerate everything
# it can see, which is the job the higher setting is for. Not `xhigh`: a large audit at xhigh
# thinks for more than 5 minutes without emitting a stream event and Codex's own 300 s idle
# timeout kills it ("stream disconnected before completion", blind-audit-codex.sh:20-28).
ZUVO_CODEX_EFFORT_AUDIT="${ZUVO_CODEX_EFFORT_AUDIT:-high}"
# Small/fast tier — what the Codex build resolves an abstract `haiku` agent to. gpt-5.4-mini used
# to sit here and is refused by this account, so a `haiku` sub-agent in the Codex distribution was
# being handed a model that cannot run. Luna is the fast member of the current family.
ZUVO_MODEL_CODEX_SMALL="${ZUVO_MODEL_CODEX_SMALL:-gpt-5.6-luna}"
# The alternate review lane, kept as its own name because callers and tests set it, but it now
# DERIVES from the lane above instead of carrying a fourth literal. Previously it held gpt-5.5
# independently, which is how the ALT lane could rot to a dead id while this one stayed alive.
ZUVO_MODEL_CODEX_REVIEW_ALT="${ZUVO_MODEL_CODEX_REVIEW_ALT:-$ZUVO_MODEL_CODEX_ALT}"

# ── Google (Gemini) ─────────────────────────────────────────────────
# Flash, not Pro — reversed 2026-09-01 on measurement, and the reasoning that put Pro
# here is preserved below because it was CORRECT WHEN WRITTEN and only a newer model
# retired it.
#
# The old pin cited a 2026-08-07 result (8 uncovered defensive paths a same-model audit
# called CLEAN) run on Pro (High), and noted that `agy models` "tops out at 3.1 for the
# Pro tier — 3.5/3.6 exist only as Flash". Both statements were true. 3.7 Flash shipped
# after that measurement, so the comparison it rested on no longer describes the choice.
#
# Measured 2026-09-01, same 20 real review diffs through the same prompt, both lanes:
#   3.7 Flash (High)  20/20 answered, 64s avg, 69 REAL findings, 82% precision
#   3.1 Pro   (High)   7/20 answered, 225s avg (12 timeouts + 1 empty) — and that is
#                      WITH DEFAULT_TIMEOUT already raised to 400s (cb913be)
# A size ladder (one diff cut to 5/12/20/28 kB, 2 reps each) shows why: Pro's wall clock
# scales 4.6x with input size (52s -> 239s) and crosses the timeout at ~20 kB, while Flash
# stays flat at 60-90s. The fleet log agrees — in the 15-30 kB band, 54% of all runs, the
# Pro lane failed to answer 52% of the time.
# An Opus judge also caught Pro reviewing the production file named in a diff HEADER
# instead of the artifacts actually in the diff — a correctness fault, not just latency.
#
# A reviewer that does not answer has precision 0, whatever it scores when it does.
# The model id, exactly as `agy models` prints it in its first column.
#
# The blocks below are this lane's history, oldest first; the LAST block is the current default.
#
# 3.8 Flash (High) since 2026-09-05, on measurement: the same 20 review diffs through both,
# every finding judged REAL/FALSE_POSITIVE by an independent Opus judge against the diff,
# with a shared defect vocabulary so neither model scores twice for one defect.
# The decisive number is MARGINAL coverage over the other six providers, not the head-to-head:
#   others alone 215 defects · +3.7 Flash 232 (17 unique) · +3.8 Flash 247 (32 unique)
# 3.8 nearly doubles what this lane contributes that nobody else finds. It is bought with
# three real regressions, all measured, none disqualifying for an ADVERSARIAL reviewer where
# a false positive dies in triage and a missed defect ships:
#   precision 82% -> 73%   (30 false positives vs 15)
#   median 66s -> 172s, p90 273s, max 308s against the 400s PROVIDER_TIMEOUT
#   1/20 empty answer, plus 2/20 returning zero findings — one of them a diff in which the
#   other providers found 37 real defects and 3.7 found 6. 3.8 is streakier, not just slower.
# Running BOTH was measured and rejected: +9 defects over 3.8 alone for two of the five
# provider slots spent on one vendor, and cross-VENDOR spread is where the coverage comes from.
#
# 3.8 Flash (Medium) since 2026-09-23 — effort sweep, all three levels run the SAME day on the
# same 20 diffs with the same Opus judge (a fresh High run included, not the 09-05 number):
#                 unique over others  precision  REAL  avg/diff  timeouts (500s)
#   Low                 14               56%       48     28s        0
#   Medium              25               75%       86    148s        0
#   High                21               71%       82    167s        2
# The same High config measured +32 on 09-05 and +21 today: run-to-run noise is ~±10, so
# Medium is NOT proven better than High — it is not worse, and it never timed out while High
# lost the same diff to the 500s ceiling three times out of three. 3.8 Flash Low was ruled out: it
# found half as much and 44% of what it reported was false (Hydrogen Low is a different model, below).
#
# Gemini 4 Hydrogen (Medium) since 2026-11-15 (owner's decision) — all four configs run the SAME day on the
# same 20 diffs, same Opus 5 judge, driver with the agy 1.5.9 envelope fix (v1.6.123), every config in its
# own review session (before PR #144 the pass cap refused later labels), 20/20 answered, 0 timeouts:
#                         unique over others(215)  precision  REAL/FP  "no issues"  avg/diff  ~API $/review
#   Hydrogen Low                   8                  96%      23/1       9/20        14s       0.054
#   Hydrogen Medium               20                  89%      56/7       3/20        36s       0.097
#   Hydrogen High                 24                  92%      74/6       4/20        83s       0.177
#   3.8 Flash Medium (was)         8                  55%      45/37      0/20        19s       0.037
# Observations from one run (r1) per config, not a proven repeatable gain: Hydrogen Medium/High were 34-37
# precision points above 3.8 Flash and +12-16 in marginal coverage. The marginal gap is not separable from
# run-to-run variation — 3.8 Flash Medium itself went from +25 (09-23 sweep above) to +8 today. Medium over High
# is a cost call: High was +4 and +3 precision points, inside the noise, for 2.3x the time and 1.8x the tokens.
# Hydrogen Low said "no issues" on 9/20 diffs. $ = tokens x the
# OpenRouter list price — agy runs on the Antigravity subscription, so it is quota spent, not a bill.
#
# Hydrogen (Medium) AND Neon (Medium) since 2026-12-01 (owner's decision) — each driver run draws one of the two
# at random (_AGY_DRAW in adversarial-providers.sh: one per run, so the health bench and the log agree on it).
# Same 20 diffs, same Opus judge, reference set 215, run 2026-11-30:
#                         unique over others(215)  precision  REAL/FP  "no issues"  avg/diff
#   Neon Low                       17                  94%      49/3       4/20        46s
#   Neon Medium                    25                  94%      81/5       3/20       102s
#   Hydrogen Medium (11-15)        20                  89%      56/7       3/20        36s
# Neon Medium over Hydrogen Medium is +5, inside the ~±10 run-to-run noise, so neither replaces the other; the
# rotation keeps both in production, where the per-model rows of adversarial.log measure them on real diffs.
# ZUVO_MODEL_AGY (or ZUVO_AGY_MODEL) pins one model and turns the rotation off — the bench relies on that.
# Model IDS, not display names: on 2026-12-27 agy listed "Gemini Neon (Medium)" for what had been
# "Gemini 4 Neon (Medium)" and refused the old label ("not recognized as a known model"), so every unpinned
# run of this lane failed. The ids (first column of `agy models`) did not change.
# Empty here on purpose: a default would read as a pin.
ZUVO_MODEL_AGY="${ZUVO_MODEL_AGY-}"
ZUVO_MODEL_AGY_POOL="${ZUVO_MODEL_AGY_POOL:-gemini-4-hydrogen-medium|gemini-4-neon-medium}"
# Fixed to Hydrogen Medium, NOT the rotation (it was the lane's default when this was written). High is not deeper in what the set gains (+4 over Medium, inside the noise) and costs
# 2.3x the time, so pointing the DEEP lane at it buys latency, not coverage.
ZUVO_MODEL_AGY_DEEP="${ZUVO_MODEL_AGY_DEEP:-gemini-4-hydrogen-medium}"
# FALLBACK, used only when the primary model above is out of quota. Antigravity meters each
# model separately — verified 2026-09-22, Gemini exhausted for the week while the others
# answered in 15-25s — so a dead model here is not a dead lane, and before this existed the
# lane simply hung ~160s per chunk and returned nothing (5/5 real reviews on 2026-09-21).
#
# Why Opus 4.6 and not the cheaper two. All three benched on the SAME 20 diffs as the rest of
# the field, judged by Opus against a shared defect vocabulary:
#   Claude Opus 4.6 (Thinking)    65% precision, +12 new defects   (11/20 — quota, not the model)
#   Claude Sonnet 4.6 (Thinking)  39% precision, +7   (19/20) — 9 false alarms per unique defect
#   GPT-OSS 120B (Medium)         22% precision, +8   (15/20) — worst of the whole field
# Sonnet and GPT-OSS are deliberately NOT a second and third rung: below ~40% precision a
# reviewer costs more triage than the coverage it adds, and this lane already has a standing
# alternative in the other providers.
#
# It is a FALLBACK, never a lane: measured 2026-09-22, ~12 calls exhaust its 5-hour allowance
# (11 consecutive ok, then the wall, in 37 minutes) against a fleet that ran 640 agy calls in a
# day. That is fine for the handful of chunks one review needs and hopeless as a standing slot.
#
# RETIRED 2026-10-09 — default is now NO fallback. Antigravity dropped Opus 4.6 (`agy models` lists
# only Opus/Sonnet 5.5), so every quota'd Gemini chunk was handed to a model that no longer exists:
# 620/620 such calls on the Mac 10-04..10-07 came back empty and were logged under the dead name.
# No 5.5 model has been benched for this slot; set ZUVO_AGY_FALLBACK_MODEL to one only after
# measuring it the way the table above was measured.
ZUVO_MODEL_AGY_FALLBACK="${ZUVO_MODEL_AGY_FALLBACK-}"
ZUVO_MODEL_GEMINI_API="${ZUVO_MODEL_GEMINI_API:-gemini-3.1-pro-preview}"  # gemini-api curl fallback (needs GEMINI_API_KEY)

# ── OpenRouter (paid, opt-in) ───────────────────────────────────────
# Two models, chosen by measurement, not by benchmark rank. 20 real review diffs, every
# finding judged REAL / FALSE_POSITIVE / UNVERIFIABLE by an independent Opus judge against
# the diff, with a shared defect-id vocabulary so overlapping findings collapse:
#   z-ai/glm-5.3        85 REAL /  1 FP (99%) — adds 32 defects nothing free covers, 363s, $2.92/20
#   qwen/qwen3.8-flash  80 REAL /  2 FP (98%) — adds 22, 336s, $0.26/20
# Both fit under DEFAULT_TIMEOUT=400.
#
# What the same measurement REJECTED, so nobody re-adds them on price or speed:
#   qwen/qwen3-coder-next  25% precision, 66 false positives — the cheapest ($0.04/20) and
#                          fastest (16s) model in the whole field, and almost pure fabrication.
#                          Zero reasoning tokens; it does not analyse, it pattern-matches.
#   poolside/laguna-s-2.1  35%, 46 FP — same shape, same trap.
#   minimax/minimax-m3     62% under an Opus judge vs 84% under a Sonnet one. Weak-judge
#                          artifact; it reads convincingly and is wrong.
# The lesson those three encode: findings COUNT is a gadfly metric. A model that emits five
# plausible paragraphs per diff outranks a careful one until somebody checks the claims.
# CZTERY lane'y OpenRoutera, wybrane 2026-09-09 z pomiaru 19 modeli na tych samych 20 diffach
# (wspolny slownik defektow, sedzia Opus). Kolumna, ktora decydowala, to NOWE defekty ponad
# darmowy zestaw — ten sam znajduje 154 i placenie za ich powtorzenie jest bezwartosciowe.
#
#   lane            model                          nowe  prec   czas   $/wywolanie
#   openrouter      qwen/qwen3.8-flash               30   98%   336s   0.0331
#   openrouter-alt  deepseek/deepseek-v4-flash       13   80%   309s   0.0241
#   openrouter-3    inception/mercury-2.5-preview    13   28%     8s   0.0007
#   openrouter-4    openai/gpt-oss-120b              13   32%    79s   0.0008
#
# Dwa pierwsze to jakosc (98% i 80% precyzji — najwyzsze w calej stawce), dwa ostatnie to
# pokrycie za grosze: kazdy dokłada 13 defektow, ktorych darmowy zestaw nie widzi, po cenie
# ponizej jednej dziesiatej centa. Ich precyzja 28-32% jest zla, ale falszywka ginie przy
# triazu, a przeoczony defekt jedzie na produkcje — przy recenzencie ADVERSARIAL ta asymetria
# uzasadnia szum, ktorego nie uzasadnialaby w zadnym innym miejscu.
#
# Oba pierwsze wymagaja limitu >=500s: mierzone srednie 336s i 309s przy suficie 450s to byla
# ruletka, a nie margines. Limit podniesiony razem z tym wyborem (patrz DEFAULT_TIMEOUT).
#
# Odrzucone mimo dobrych liczb: glm-5.3 (38 nowych, 99% precyzji — najlepszy recenzent w
# stawce, ale $0.134 za wywolanie w produkcji i 31% wywolan gineło na suficie, wiec ponad
# jedna trzecia rachunku kupowala cisze) oraz muse-spark-1.3 (23 nowe, byl tu do 09-09).
# Odrzucone jako szkodliwe: gemini-2.5-flash-lite (118 falszywek na 13 trafien, precyzja 10%)
# i gemini-3.5-flash-lite (11 z 20 review zakonczonych "czysto" w 3 sekundy na diffach, ktore
# defekty MAJA — to nie szybkosc, to odmowa pracy).
#
# Lane jest wlaczany flaga ZUVO_ADV_OPENROUTER=1 (platny, wiec nigdy sama obecnoscia klucza).
# 2026-10-16, owner: "two or three cheap, good models so the pool never runs dry". From the benchmark, on
# OpenRouter today: openrouter = z-ai/glm-5.3-flashx (+18, 88%, 166 s), openrouter-3 = inclusionai/ling-3.1-flash
# (+16, 77%, 189 s, $0.075/$0.225 per M), openrouter-4 = thinkingmachines/inkling-small (+12, 80%, 89 s). All four
# OpenRouter lanes answer to ZUVO_OPENROUTER_DAILY_USD (default $5 a day on the key): benchmark prices undercount
# production ~30x (deepseek: $0.001 benched, $0.04 a real call), so the cap, not the price list, bounds the bill.
ZUVO_MODEL_OPENROUTER="${ZUVO_MODEL_OPENROUTER:-z-ai/glm-5.3-flashx}"
# openrouter-alt = xiaomi/mimo-v2.6-flash: +17 defects over the production lineup at ~$0.0063 per review
# (docs/runbook/model-benchmark.md). Slow: its benchmark mean (~319 s) is above the 300 s lane ceiling.
ZUVO_MODEL_OPENROUTER_ALT="${ZUVO_MODEL_OPENROUTER_ALT:-xiaomi/mimo-v2.6-flash}"
# deepseek-v4.1-flash left openrouter-3 on 2026-10-16 ($72 in one day); it runs on BytePlus / the Token Plan.
ZUVO_MODEL_OPENROUTER_3="${ZUVO_MODEL_OPENROUTER_3:-inclusionai/ling-3.1-flash}"
ZUVO_MODEL_OPENROUTER_4="${ZUVO_MODEL_OPENROUTER_4:-thinkingmachines/inkling-small}"
# openrouter-mini = minimax/minimax-m3.1-flash, PAID since 2026-10-24 ($0.15/M in, $0.60/M out). The `:free` id it ran
# from 2026-10-20 left OpenRouter when the free period ended (2026-10-22); from then the lane only timed out. Benchmark
# (frozen harness, 19/20 batches): 79 REAL / 27 FP (75%), +28 defects over the 215 the rest of the roster finds — the
# best marginal coverage of any lane. Slow when unpinned (median ~122 s, 5/20 batches over 300 s), so its hosts are
# pinned (openrouter_pin_order, adversarial-lanes-http.sh). Owner's decision 2026-10-24.
ZUVO_MODEL_OPENROUTER_MINI="${ZUVO_MODEL_OPENROUTER_MINI:-minimax/minimax-m3.1-flash}"
# openrouter-5 = inception/mercury-3 (added 2026-10-24, owner's decision): cheap ($0.10/M in, $0.35/M out) and fast;
# benchmark precision 81-88%, +5-6 defects over the roster, 2/10 missed. Its host (Inception, the only endpoint)
# answers HTTP 429 when many calls overlap (10/20 at 8 parallel workers), so the lane runs under a per-model in-flight
# cap (openrouter_inflight_cap, adversarial-lanes-http.sh).
ZUVO_MODEL_OPENROUTER_5="${ZUVO_MODEL_OPENROUTER_5:-inception/mercury-3}"

# ── BytePlus ModelArk Coding Plan (prepaid, opt-in via ZUVO_ADV_BYTEPLUS=1) ──
# A SUBSCRIPTION, not a meter. Two consequences that shape everything below:
#   * a review costs nothing extra until the plan's quota is spent, and then it hard-stops —
#     "Other packages or account balances will not be consumed" (vendor FAQ). No surprise bill.
#   * the quota is SHARED with whatever else points at the plan (the owner's own Claude Code,
#     Cursor, …), which is why the lane is opt-in even though it is already paid for.
#
# THE BASE URL IS A BILLING DECISION, not a detail. The same key works on both:
#   https://ark.ap-southeast.bytepluses.com/api/coding/v3   consumes the plan   <- use this
#   https://ark.ap-southeast.bytepluses.com/api/v3          bills the balance   <- never
# run_openrouter refuses any bytepluses.com/volces.com URL that is not the /api/coding path,
# because one wrong character would meter every chunk of every review in silence.
ZUVO_BYTEPLUS_BASE_URL="${ZUVO_BYTEPLUS_BASE_URL:-https://ark.ap-southeast.bytepluses.com/api/coding/v3}"
# glm-5.3-flash: 95% precision and +18 defects nobody else in the set finds — the best reviewer
# measured after Gemini 3.8 Flash, on the same 20 diffs and the same Opus judge as the rest of
# this file. On OpenRouter the identical model is $0.15/$0.50 per 1M; here it is inside the plan.
ZUVO_MODEL_BYTEPLUS="${ZUVO_MODEL_BYTEPLUS:-glm-5.3-flash}"
# deepseek-v4.1-flash: a second vendor family in the same plan, for cross-model coverage. With the
# quota spent glm and deepseek run on the Alibaba Token Plan, then on provider-pinned OpenRouter endpoints
# (byteplus_or_fallback; ZUVO_GLM_OR_MODEL/_PROVIDERS, ZUVO_DEEPSEEK_OR_MODEL/_PROVIDERS, empty = off).
ZUVO_MODEL_BYTEPLUS_ALT="${ZUVO_MODEL_BYTEPLUS_ALT:-deepseek-v4-1-flash-260910}"
# Verified 2026-09-22 against the live plan: glm-5.3-flash 7s, deepseek-v4-flash 5s.
# 'ark-code-latest' is REJECTED as UnsupportedModel on this plan — name a concrete model.

# ── Z.ai GLM Coding Plan (lane `zai`, opt-in ZUVO_ADV_ZAI=1): /api/coding/paas/v4 is the plan, /api/paas/v4 meters ──
ZUVO_ZAI_BASE_URL="${ZUVO_ZAI_BASE_URL:-https://api.z.ai/api/coding/paas/v4}"
# glm-5.3-flash (owner's choice 2026-10-18), sent with reasoning_effort low (run_openrouter, ZUVO_ZAI_REASONING): with
# thinking on, glm-5.3 and the flash both reasoned past the 300 s lane budget on real diffs. glm-5.3-flashx is not
# in this plan (1311). ZUVO_ZAI_MODEL picks another.
ZUVO_MODEL_ZAI="${ZUVO_MODEL_ZAI:-glm-5.3-flash}"

# ── Cursor ──────────────────────────────────────────────────────────
# A named model, not `auto`: on `auto` Cursor's router picks per request and the client never says
# which, so the lane cannot be measured. run_cursor_agent reads provider_model: this line is what runs.
ZUVO_MODEL_CURSOR="${ZUVO_MODEL_CURSOR:-composer-2.5-fast}"

# ── Moonshot (Kimi) ─────────────────────────────────────────────────
# kimi CLI (Kimi Code subscription, OAuth). Model and thinking effort measured 2026-09-24 on the
# 20-diff bench corpus, same Opus judge, 500 s timeout (docs/runbook/model-benchmark.md):
#
#   variant             done  s/diff  REAL  FP  precision  marginal
#   k3 low              20/20    43    74   34     69%       16
#   k3 high             20/20   236    75   23     77%       21
#   k3-256k low         20/20    60    73   32     70%       21
#   k3-256k high        20/20    84    86   18     83%       20   <- chosen
#   k2.8 preview low    20/20   175    63   33     66%       21
#   k2.8 preview high   19/20   159    68   26     72%       22   (1 timeout)
#   k2.7 highspeed low  20/20   244    61   39     61%       12
#   k2.7 highspeed high 20/20   119    64   38     63%       17
#
# Marginal coverage spans 16-22, inside the ~±10 run-to-run noise, so it decides nothing here.
# k3-256k high wins on the rest: most real defects, fewest false positives, 3x faster than k3
# high. Low effort costs 7-13 points of precision on every model. One "NO ISSUES FOUND" on a
# corpus where every diff has real defects. kimi-for-coding-highspeed is the weakest of the
# four models despite its name: lowest precision, fewest real defects, not faster. The effort is passed per call, so the owner's interactive kimi keeps
# whatever ~/.kimi-code/config.toml says.
ZUVO_MODEL_KIMI_CLI="${ZUVO_MODEL_KIMI_CLI:-kimi-code/k3-256k}"      # kimi CLI -m alias
ZUVO_MODEL_KIMI_CLI_EFFORT="${ZUVO_MODEL_KIMI_CLI_EFFORT:-high}"     # low|high|max, per call via KIMI_MODEL_THINKING_EFFORT
ZUVO_MODEL_KIMI="${ZUVO_MODEL_KIMI:-kimi-k2.6}"                      # kimi-api curl fallback (needs MOONSHOT_API_KEY); k2.7-code = coding variant, same price
