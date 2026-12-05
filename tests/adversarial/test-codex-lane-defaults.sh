#!/usr/bin/env bash
# test-codex-lane-defaults.sh — the codex lanes' model, their effort dial, and the CLI guard.
#
# Three things here are only ever exercised on a host, which is why they get a test instead:
#
# 1. EFFORT IS PER-LANE. The two lanes deliberately run different dials (sol at `none`, luna at
#    `medium`) because the 2026-09-23 benchmark found the dial runs BACKWARDS for panel value:
#    sol at `medium` scored 100% precision and contributed zero defects the rest of the set
#    misses. A single global effort would collapse both lanes onto one setting and quietly undo
#    that result — the run would still succeed, which is what makes it worth pinning.
#
# 2. THE CLI GUARD IS A CHAIN. gpt-6 ids need codex CLI >=0.156; on an older CLI they fail as an
#    opaque 400 that reads like an ACCOUNT problem ("not supported when using Codex with a
#    ChatGPT account") — a diagnosis that was actually made, out loud, and was wrong. The guard
#    downgrades gpt-6 -> gpt-5.6-sol -> gpt-5.5, and a chain that stops one rung short is
#    invisible: it just picks a model that also fails.
#
# 3. An unparsable version must count as TOO OLD. Wrongly downgrading a new CLI costs one
#    generation; wrongly keeping a new id on an old CLI costs EVERY review.

ADV="$ROOT/scripts/adversarial-review.sh"
export ZUVO_ADVERSARIAL_TEST_HARNESS=1

CLTMP="$HERE/.tmp/codexlane.$$"; mkdir -p "$CLTMP/bin"
cleanup_cl() { rm -rf "$CLTMP"; }
trap cleanup_cl EXIT

# The guard shells out to `codex --version`. A fake one lets us test every rung without owning
# five CLI installs — and without the test depending on whichever version this host happens to
# have, which would make it pass or fail for reasons that are not the code.
# Every fake also writes the HOME / CODEX_HOME it was started with to $CLTMP/seen-env, so the test
# can show the guard never runs against the user's own ~/.zuvo or ~/.codex, and appends a line to
# $CLTMP/probes, so a case can count how often the CLI was asked (probes_since_reset).
fake_codex() { # fake_codex <version-string-or-empty>
  # shellcheck disable=SC2016  # expanded by the fake, not here
  printf '#!/bin/sh\nprintf "HOME=%%s CODEX_HOME=%%s\\n" "$HOME" "${CODEX_HOME:-}" > "%s/seen-env"\necho probe >> "%s/probes"\n' "$CLTMP" "$CLTMP" > "$CLTMP/bin/codex"
  if [ -z "$1" ]; then
    printf 'exit 1\n' >> "$CLTMP/bin/codex"
  else
    printf 'echo "codex-cli %s"\n' "$1" >> "$CLTMP/bin/codex"
  fi
  chmod +x "$CLTMP/bin/codex"
}

# The driver's codex_cli_guard is a one-line delegation to the shared runner's zms_codex_cli_guard
# (plan Task 4; the delegation itself is pinned by tests/hooks/test-adversarial-lane-golden.sh), so
# the ladder is exercised there, by sourcing the library — not by sed-extracting a driver function.
# codex is found the way a user's driver finds it: the fake on PATH, no ZUVO_CODEX_BIN, no app bundle.
# HOME and CODEX_HOME are a temp dir: nothing the library (or the fake) reads may come from the
# user's own ~/.zuvo or ~/.codex.
LIB="$ROOT/scripts/lib/model-subprocess.sh"
mkdir -p "$CLTMP/home/.codex"
# probes_since_reset — how many times the fake codex ran since the last `rm -f "$CLTMP/probes"`.
probes_since_reset() { if [ -f "$CLTMP/probes" ]; then wc -l < "$CLTMP/probes" | tr -d ' '; else echo 0; fi; }
guard() { # guard <model> -> what the guard resolves it to
  HOME="$CLTMP/home" CODEX_HOME="$CLTMP/home/.codex" PATH="$CLTMP/bin:$PATH" ZUVO_CODEX_APP_BIN=/nonexistent bash -c '
    unset ZUVO_CODEX_BIN; . "$1" || exit 9
    zms_codex_cli_guard "$2" TEST_OVERRIDE' _ "$LIB" "$1" 2>/dev/null
}

# ─── 1. a current CLI keeps the benchmarked ids ───────────────────────────
start_test "cx.1 codex CLI 0.156 runs the gpt-6 ids unchanged"
fake_codex "0.156.1"
# Removed right before the guarded call: a seen-env left by an earlier fake would otherwise satisfy
# the HOME/CODEX_HOME check below even if this call never ran codex.
rm -f "$CLTMP/seen-env"
assert_eq "gpt-6-sol"  "$(guard gpt-6-sol)"  "gpt-6-sol survives on a current CLI"
assert_eq "re-created" "$([ -f "$CLTMP/seen-env" ] && echo re-created || echo missing)" \
  "the guarded call ran the fake codex (seen-env re-created)"
assert_eq "HOME=$CLTMP/home CODEX_HOME=$CLTMP/home/.codex" "$(cat "$CLTMP/seen-env" 2>/dev/null)" \
  "the guard ran with a temp HOME and CODEX_HOME, never the user's ~/.zuvo or ~/.codex"
assert_eq "gpt-6-luna" "$(guard gpt-6-luna)" "gpt-6-luna survives on a current CLI"

# Bug caught: gpt-6.1-terra (codex-5.3 since 2026-10-29) sent to a CLI that predates it — the opaque 400 on
# every review — or downgraded past gpt-6-sol on a CLI that can run sol.
start_test "cx.1b gpt-6.1-terra runs on CLI 0.165 and falls back to gpt-6-sol below it"
fake_codex "0.165.0"
assert_eq "gpt-6.1-terra" "$(guard gpt-6.1-terra)" "kept on 0.165, the oldest CLI it was measured on"
fake_codex "0.160.2"
assert_eq "gpt-6-sol" "$(guard gpt-6.1-terra)" "0.160: one rung down, to the previous lane model"
fake_codex "0.150.0"
assert_eq "gpt-5.6-sol" "$(guard gpt-6.1-terra)" "0.150: terra -> sol -> gpt-5.6-sol"

# Bug caught: gpt-6.2-sol (gpt-terra since 2026-12-05) sent to a CLI older than the one it was measured on, or
# lowered past terra on a CLI that runs terra.
start_test "cx.1c gpt-6.2-sol runs on CLI 0.174 and falls back to gpt-6.1-terra below it"
fake_codex "0.174.0"
assert_eq "gpt-6.2-sol" "$(guard gpt-6.2-sol)" "kept on 0.174, the oldest CLI it was measured on"
fake_codex "0.170.0"
assert_eq "gpt-6.1-terra" "$(guard gpt-6.2-sol)" "0.170: one rung down, to the previous lane model"
fake_codex "0.160.2"
assert_eq "gpt-6-sol" "$(guard gpt-6.2-sol)" "0.160: sol62 -> terra -> gpt-6-sol"

# ─── 2. an older CLI downgrades ONE rung, not to the floor ────────────────
start_test "cx.2 CLI 0.150 downgrades gpt-6 to gpt-5.6-sol (which it can run)"
fake_codex "0.150.0"
assert_eq "gpt-5.6-sol" "$(guard gpt-6-sol)" "one rung down, not straight to the floor"
# The rung it lands on is one this CLI CAN run: gpt-5.6 needs >=0.144 (model-subprocess.sh, the gpt-5.6* arm
# of zms_codex_cli_guard), so 0.150 keeps it as configured.
assert_eq "gpt-5.6-sol" "$(guard gpt-5.6-sol)" "gpt-5.6-sol is KEPT on 0.150 (it needs >=0.144)"
# The luna id takes the same rung — the gpt-6* fallback is gpt-5.6-sol whichever gpt-6 it was — and stops
# there; the second rung is checked against the version already read ("asked at most once").
rm -f "$CLTMP/probes"
assert_eq "gpt-5.6-sol" "$(guard gpt-6-luna)" "gpt-6-luna on 0.150 -> gpt-5.6-sol, and no further"
assert_eq "1" "$(probes_since_reset)" "…the CLI was asked for its version once for both rungs"

# ─── 3. THE CHAIN: a CLI too old for BOTH must reach the floor ────────────
# This is the rung that a hand-written guard forgets. 0.140 cannot run gpt-6 (needs 156) and
# cannot run gpt-5.6 either (needs 144), so stopping at gpt-5.6-sol would pick a second model
# that also fails — and report success while doing it.
start_test "cx.3 CLI 0.140 falls all the way through to gpt-5.5"
fake_codex "0.140.0"
assert_eq "gpt-5.5" "$(guard gpt-6-sol)"   "gpt-6 -> gpt-5.6-sol -> gpt-5.5"
assert_eq "gpt-5.5" "$(guard gpt-5.6-sol)" "gpt-5.6 -> gpt-5.5 directly"

# ─── 4. an unparsable version counts as too old ───────────────────────────
start_test "cx.4 a CLI whose version cannot be read is treated as too old"
fake_codex ""
assert_eq "gpt-5.5" "$(guard gpt-6-sol)" "no version -> safest model, not the newest"

# ─── 5. a model outside the guarded families passes through untouched ─────
start_test "cx.5 an unguarded model id is returned as-is"
fake_codex "0.156.1"
rm -f "$CLTMP/probes"
assert_eq "gpt-5.5" "$(guard gpt-5.5)" "gpt-5.5 is not downgraded by its own fallback rule"
# zms_codex_cli_guard: "not at all for a model outside the guarded families" — the probe happens only inside
# the gpt-6*/gpt-5.6* arms, so an unguarded id never runs `codex --version`.
assert_eq "0" "$(probes_since_reset)" "…and codex --version was never run for it"

# ─── 6. the lanes carry the benchmarked defaults ──────────────────────────
start_test "cx.6 lane defaults match the benchmarks (2026-09-23; codex-5.3 2026-10-29)"
REG="$ROOT/shared/includes/model-registry.sh"
assert_contains "$(cat "$REG")" 'ZUVO_MODEL_CODEX_PRIMARY:-gpt-6-sol'   "strong tier / router = gpt-6-sol"
assert_contains "$(cat "$REG")" 'ZUVO_MODEL_CODEX_53:-gpt-6.2-sol'     "gpt-terra lane = gpt-6.2-sol (since 2026-12-05)"
assert_contains "$(cat "$REG")" 'ZUVO_MODEL_CODEX_ALT:-gpt-6-luna'      "alt lane = gpt-6-luna"
# The efforts by VALUE, from the registry sourced with no effort variable set (ZUVO_CODEX_EFFORT, when set,
# overrides both — hardening F43): the text pin broke on the first change that kept the defaults.
assert_eq "medium medium" "$(env -u ZUVO_CODEX_EFFORT -u ZUVO_CODEX_EFFORT_PRIMARY -u ZUVO_CODEX_EFFORT_ALT \
  bash -c '. "$1" || exit 9; echo "$ZUVO_CODEX_EFFORT_PRIMARY $ZUVO_CODEX_EFFORT_ALT"' _ "$REG")" "gpt-terra effort = medium (sol62 bench), alt effort = medium"

# ─── spy fixtures for cx.7-cx.10 ───────────────────────────────────────────
# A spy codex that records the model_reasoning_effort its isolated CODEX_HOME was built with — the one place
# the dial reaches the client — or the sentinel `<no effort line>` when config.toml carries none. It then
# prints $SPY_STDERR (printf %b) on its stderr, answers a review and exits $SPY_EXIT (default 0).
mkdir -p "$CLTMP/spy" "$CLTMP/spyhome/.codex" "$CLTMP/tmp"
cp "$ROOT/tests/hooks/fixtures/model-subprocess/codex-home/auth.json" "$CLTMP/spyhome/.codex/auth.json"
cat > "$CLTMP/spy/codex" <<'EOF'
#!/bin/sh
[ "${1:-}" = --version ] && { echo "codex-cli 0.156.1"; exit 0; }
cat > /dev/null
e="$(sed -n 's/^model_reasoning_effort = "\(.*\)"$/\1/p' "${CODEX_HOME:-/nonexistent}/config.toml" 2>/dev/null)"
printf '%s\n' "${e:-<no effort line>}" > "$SPY_OUT"
[ -z "${SPY_STDERR:-}" ] || printf '%b' "$SPY_STDERR" >&2
printf 'SEVERITY: INFO\nFILE: x.ts:1\nISSUE: the spy reviewed this\nFIX: none\n'
exit "${SPY_EXIT:-0}"
EOF
chmod +x "$CLTMP/spy/codex"
printf 'diff --git a/x.ts b/x.ts\n@@ -1 +1 @@\n-const a = 1\n+const a = 2\n' > "$CLTMP/diff"
# spy_run <driver> <lane> [VAR=value...] — one review by <lane> through the spy; status = the driver's.
# ZUVO_ADVERSARIAL_TEST_HARNESS survives `env -i`: the cases review the same diff far more than 3 times, and
# outside the harness the driver's pass cap would refuse the fourth.
spy_run() {
  local drv="$1" lane="$2"; shift 2
  rm -f "$CLTMP/spy.out"
  env -i ZUVO_ADVERSARIAL_TEST_HARNESS=1 HOME="$CLTMP/spyhome" CODEX_HOME="$CLTMP/spyhome/.codex" ZUVO_HOME="$CLTMP/spyhome/.zuvo" \
    TMPDIR="$CLTMP/tmp" PATH="$PATH" LANG=C ZUVO_NO_CAFFEINATE=1 ZUVO_PROVIDER_BENCH=0 \
    ZUVO_CODEX_BIN="$CLTMP/spy/codex" ZUVO_CODEX_APP_BIN=/nonexistent SPY_OUT="$CLTMP/spy.out" "$@" \
    bash "$drv" --provider "$lane" --mode code < "$CLTMP/diff" > /dev/null 2> "$CLTMP/effort.err"
}
# effort_of <driver> <lane> [VAR=value...] — the effort that lane's client got, or "rc=<n>" when the run failed.
effort_of() {
  local rc=0
  spy_run "$@" || rc=$?
  if [ "$rc" -eq 0 ]; then cat "$CLTMP/spy.out" 2>/dev/null || echo "<spy never ran>"; else echo "rc=$rc"; fi
}
# NOREG — a copy of the driver with its modules and the shared runner but no model registry: an install
# without it, where the lane wrappers' own fallbacks decide.
. "$ROOT/tests/lib/adversarial-driver.sh"
adv_driver_copy "$ADV" "$CLTMP/noreg/adversarial-review.sh" || fail "premise: copying the driver failed"
cp "$ROOT/scripts/lib/model-subprocess.sh" "$CLTMP/noreg/lib/model-subprocess.sh"
NOREG="$CLTMP/noreg/adversarial-review.sh"

# ─── 7. the two efforts are INDEPENDENT, not one global ───────────────────
# The wrappers must read a per-lane variable first. If both collapsed onto ZUVO_CODEX_EFFORT the
# reviews would still run — with the wrong dial on one lane and nothing to show for it.
start_test "cx.7 each lane reads its own effort variable"
# The repo driver loads the model registry, which gives each lane its own default.
assert_eq "medium" "$(effort_of "$ADV" codex-5.3)" "codex-5.3 (gpt-terra, sol62): medium, the registry's per-lane default"
assert_eq "medium" "$(effort_of "$ADV" codex-5.4)" "codex-5.4 (luna): medium"
# Neither value is a lane default (medium/medium), so a lane that ignored its variable would show it.
assert_eq "xhigh" "$(effort_of "$ADV" codex-5.3 ZUVO_CODEX_EFFORT_PRIMARY=xhigh ZUVO_CODEX_EFFORT_ALT=high)" \
  "codex-5.3 takes ZUVO_CODEX_EFFORT_PRIMARY…"
assert_eq "high" "$(effort_of "$ADV" codex-5.4 ZUVO_CODEX_EFFORT_PRIMARY=xhigh ZUVO_CODEX_EFFORT_ALT=high)" \
  "…and codex-5.4 ZUVO_CODEX_EFFORT_ALT, each its own"
# A driver that finds no registry (an install without it) falls back inside the lane wrappers: the lane's
# own variable, then the global ZUVO_CODEX_EFFORT, then the lane's benchmarked default.
assert_eq "medium" "$(effort_of "$NOREG" codex-5.3)" "no registry: codex-5.3 falls back to medium"
assert_eq "medium" "$(effort_of "$NOREG" codex-5.4)" "no registry: codex-5.4 falls back to medium"
assert_eq "high" "$(effort_of "$NOREG" codex-5.3 ZUVO_CODEX_EFFORT=high)" "no registry: the global ZUVO_CODEX_EFFORT comes before the lane default (codex-5.3)"
assert_eq "high" "$(effort_of "$NOREG" codex-5.4 ZUVO_CODEX_EFFORT=high)" "…(codex-5.4)"
assert_eq "low"  "$(effort_of "$NOREG" codex-5.4 ZUVO_CODEX_EFFORT=high ZUVO_CODEX_EFFORT_ALT=low)" \
  "no registry: the lane's own variable comes before the global"

# ─── 8. an EMPTY lane variable is an unset one ────────────────────────────
# Both the registry (`${ZUVO_CODEX_EFFORT_PRIMARY:-none}`) and the wrappers (adversarial-lanes.sh:167, :172,
# `${ZUVO_CODEX_EFFORT_ALT:-${ZUVO_CODEX_EFFORT:-medium}}`) read with `:-`, so `VAR=` takes the next source.
# Never the empty string: run_codex turns an empty effort into NO model_reasoning_effort line (cx.9), and a
# lane would then silently run at the model's own default instead of its benchmarked dial.
start_test "cx.8 an empty per-lane effort variable falls through, it does not blank the dial"
assert_eq "medium" "$(effort_of "$ADV" codex-5.3 ZUVO_CODEX_EFFORT_PRIMARY=)" "registry: an empty PRIMARY gives codex-5.3 its default medium"
assert_eq "medium" "$(effort_of "$ADV" codex-5.4 ZUVO_CODEX_EFFORT_ALT=)" "registry: an empty ALT gives codex-5.4 its default medium"
assert_eq "high"   "$(effort_of "$NOREG" codex-5.3 ZUVO_CODEX_EFFORT_PRIMARY= ZUVO_CODEX_EFFORT=high)" \
  "no registry: an empty PRIMARY falls through to the global ZUVO_CODEX_EFFORT"
assert_eq "medium" "$(effort_of "$NOREG" codex-5.4 ZUVO_CODEX_EFFORT_ALT= ZUVO_CODEX_EFFORT=)" \
  "no registry: empty ALT and empty global — the lane default medium, not <no effort line>"

# ─── 9. run_codex itself: no effort given → no effort line ────────────────
# The wrappers always pass an effort (cx.8), so this is reachable only through run_codex itself: the shared
# runner and the driver's modules sourced into one shell, runner_ready taken from the driver's text.
start_test "cx.9 run_codex with no effort argument writes no effort line, or the global one"
awk '/^runner_ready\(\) \{/ { f = 1 } f { print } f && /^}/ { exit }' "$ADV" > "$CLTMP/runner_ready.sh"
assert_contains "$(cat "$CLTMP/runner_ready.sh")" "runner_ready()" "premise: runner_ready read from the driver"
CX_MODDIR="$(adv_driver_module_dir "$ADV")"
# direct_codex [VAR=value...] — run_codex gpt-5.5 codex-5.3 (two arguments, no effort) against the spy: the
# effort the client got, or "rc=<n>".
direct_codex() {
  local rc=0
  rm -f "$CLTMP/spy.out"
  # shellcheck disable=SC2016,SC2046  # expanded by the inner bash; module names are single words
  env -i HOME="$CLTMP/spyhome" CODEX_HOME="$CLTMP/spyhome/.codex" TMPDIR="$CLTMP/tmp" PATH="$PATH" LANG=C \
    ZUVO_CODEX_BIN="$CLTMP/spy/codex" ZUVO_CODEX_APP_BIN=/nonexistent SPY_OUT="$CLTMP/spy.out" "$@" \
    bash -c '
      lib="$1" md="$2" rr="$3"; shift 3
      . "$lib" || exit 9
      for m in "$@"; do . "$md/$m" || exit 9; done
      . "$rr" || exit 9
      ZMS_LOADED="$lib" REVIEW_MODE=code PROVIDER_TIMEOUT=60 REVIEW_PROMPT="review this"
      JSON_TMPDIR="$(mktemp -d)" || exit 9
      rc=0; run_codex gpt-5.5 codex-5.3 > /dev/null || rc=$?
      rm -rf "$JSON_TMPDIR"; exit "$rc"' _ "$LIB" "$CX_MODDIR" "$CLTMP/runner_ready.sh" $(adv_driver_modules "$ADV") \
    2> "$CLTMP/direct.err" || rc=$?
  if [ "$rc" -eq 0 ]; then cat "$CLTMP/spy.out" 2>/dev/null || echo "<spy never ran>"; else echo "rc=$rc"; fi
}
assert_eq "<no effort line>" "$(direct_codex)" "no argument, no ZUVO_CODEX_EFFORT: config.toml has no model_reasoning_effort"
assert_eq "low" "$(direct_codex ZUVO_CODEX_EFFORT=low)" "no argument: ZUVO_CODEX_EFFORT is the effort"

# ─── 10. token accounting (ZUVO_CODEX_TOKENS_FILE) ────────────────────────
# adversarial-lanes.sh:78-83: opt-in; after the client exits — success OR failure — the line after the
# client's `tokens used` stderr line is appended to the file, commas and spaces removed, as one line; anything
# that is then not all digits (or no such line at all) appends an EMPTY line, so one run is one line.
start_test "cx.10 ZUVO_CODEX_TOKENS_FILE gets one line per run: the token count, or nothing"
TOK="$CLTMP/tokens.txt"; rm -f "$TOK"
tok_lines() { tr '\n' '|' 2>/dev/null < "$TOK"; }
spy_run "$ADV" codex-5.3 ZUVO_CODEX_TOKENS_FILE="$TOK" SPY_STDERR='working\ntokens used\n12,345\n'
assert_exit_code "0" "$?" "a review whose client reported 12,345 tokens"
assert_eq "12345|" "$(tok_lines)" "…the file holds 12345 (separator removed) on one line"
spy_run "$ADV" codex-5.3 ZUVO_CODEX_TOKENS_FILE="$TOK" SPY_STDERR='tokens used\nn/a\n'
assert_eq "12345||" "$(tok_lines)" "a count that is not all digits appends an empty line"
spy_run "$ADV" codex-5.3 ZUVO_CODEX_TOKENS_FILE="$TOK" SPY_STDERR='boom\ntokens used\n9,876\n' SPY_EXIT=3
assert_exit_code "2" "$?" "a client that fails (exit 3): no review"
assert_eq "12345||9876|" "$(tok_lines)" "…and its tokens are still recorded (accounting runs before the status check)"
spy_run "$ADV" codex-5.3 ZUVO_CODEX_TOKENS_FILE="$TOK"
assert_eq "12345||9876||" "$(tok_lines)" "a client that printed no 'tokens used' appends an empty line"

# ─── 11. token accounting is OFF unless asked for ─────────────────────────
# adversarial-lanes.sh:78 gates the block on `-n`: unset or empty, the count reaches no file under HOME,
# TMPDIR or the cwd. The control sets the knob, so the number was there to be written.
start_test "cx.11 ZUVO_CODEX_TOKENS_FILE unset or empty: the token count is written nowhere"
CX11="$CLTMP/cx11"; mkdir -p "$CX11/cwd"
# cx11_hits — files under the run's HOME, TMPDIR and cwd that hold the count, in either spelling.
cx11_hits() { grep -rlE '73,?519' "$CLTMP/spyhome" "$CLTMP/tmp" "$CX11/cwd" 2>/dev/null | wc -l | tr -d ' '; }
assert_eq "0" "$(cx11_hits)" "premise: no file holds the count before the runs"
rc=0; ( cd "$CX11/cwd" && spy_run "$ADV" codex-5.3 SPY_STDERR='working\ntokens used\n73,519\n' ) || rc=$?
assert_exit_code "0" "$rc" "unset: the review ran (the client printed 'tokens used' and 73,519)"
assert_eq "0" "$(cx11_hits)" "unset: no file anywhere holds the count"
rc=0; ( cd "$CX11/cwd" && spy_run "$ADV" codex-5.3 ZUVO_CODEX_TOKENS_FILE= SPY_STDERR='working\ntokens used\n73,519\n' ) || rc=$?
assert_exit_code "0" "$rc" "empty: the review ran"
assert_eq "0" "$(cx11_hits)" "empty is unset (-n, lanes.sh:78): no file anywhere holds the count"
assert_eq "" "$(ls -A "$CX11/cwd")" "…and nothing at all was written into the working directory"
rc=0; ( cd "$CX11/cwd" && spy_run "$ADV" codex-5.3 ZUVO_CODEX_TOKENS_FILE="$CX11/tokens.txt" SPY_STDERR='working\ntokens used\n73,519\n' ) || rc=$?
assert_exit_code "0" "$rc" "control: the same review with the knob set"
assert_eq "73519" "$(cat "$CX11/tokens.txt" 2>/dev/null)" "control: then the count IS written, as one line (lanes.sh:79-82)"
assert_eq "0" "$(cx11_hits)" "control: …to the named file only — still nothing under HOME, TMPDIR or the cwd"

# ─── 12. the run log records the effort each codex lane ran at ────────────
# spy_run's log is ZUVO_HOME/adversarial.log; the column is found by NAME in its header. The expected values
# are the ones cx.7 proved reach the client — the log must say what ran, not what is configured somewhere.
# logged_effort <lane> -> that lane's effort in the newest row of the spy's log
logged_effort() {
  awk -F'\t' -v l="$1" 'NR == 1 { for (i = 1; i <= NF; i++) { if ($i == "effort") e = i; if ($i == "provider") p = i }; next }
                       e && $p == l { v = $e } END { print (e ? v : "<no effort column>") }' "$CLTMP/spyhome/.zuvo/adversarial.log" 2>/dev/null
}
start_test "cx.12 each codex lane's log row carries the effort its client got"
rm -f "$CLTMP/spyhome/.zuvo/adversarial.log"
assert_eq "medium" "$(effort_of "$ADV" codex-5.3)" "premise: codex-5.3's client got medium"
assert_eq "medium" "$(logged_effort gpt-terra)" "gpt-terra row: medium"
assert_eq "medium" "$(effort_of "$ADV" codex-5.4)" "premise: codex-5.4's client got medium"
assert_eq "medium" "$(logged_effort gpt-luna)" "gpt-luna row: medium"
assert_eq "low" "$(effort_of "$ADV" codex-5.3 ZUVO_CODEX_EFFORT_PRIMARY=low)" "premise: an override reaches the client"
assert_eq "low" "$(logged_effort gpt-terra)" "…and the row: the override, not the registry default"
# Both lanes default to medium, so a lane reading the OTHER lane's variable would pass the checks above.
assert_eq "medium" "$(effort_of "$ADV" codex-5.3 ZUVO_CODEX_EFFORT_ALT=high)" "gpt-luna's override does not reach gpt-terra"
assert_eq "medium" "$(effort_of "$ADV" codex-5.4 ZUVO_CODEX_EFFORT_PRIMARY=low)" "gpt-terra's override does not reach gpt-luna"
assert_eq "high" "$(effort_of "$ADV" codex-5.4 ZUVO_CODEX_EFFORT_ALT=high)" "premise: gpt-luna's own override reaches its client"

start_test "cx.13 the logged effort is lowercased, and one that is still not a plain word is ?"
# The runner passes these on (it refuses only quotes, backslashes and control characters, so a tab never reaches a
# row through codex — test-lane-effort le.5 covers that one on provider_effort directly).
rm -f "$CLTMP/spyhome/.zuvo/adversarial.log"
assert_eq "High" "$(effort_of "$ADV" codex-5.3 ZUVO_CODEX_EFFORT_PRIMARY=High)" "premise: the client got High"
assert_eq "high" "$(logged_effort gpt-terra)" "the row: high — the level that ran, in the column's one spelling"
assert_eq "very high" "$(effort_of "$ADV" codex-5.3 "ZUVO_CODEX_EFFORT_PRIMARY=very high")" "premise: the client got 'very high'"
assert_eq "?" "$(logged_effort gpt-terra)" "the row: ? (a space is not a plain word)"
# Every gpt-terra row, not the last one: an earlier malformed row must fail too.
assert_eq "2 rows, 0 bad" "$(awk -F'\t' '$14 == "gpt-terra" { n++; if (NF != 25) b++ } END { printf "%d rows, %d bad", n, b }' \
  "$CLTMP/spyhome/.zuvo/adversarial.log" 2>/dev/null)" "…each gpt-terra row has exactly 25 fields (the header's count)"


# ─── 14. the default review roster has no codex lane; blind audit keeps gpt-terra ──
# The model ids every case below compares are pinned here, so a registry default that moves cannot turn a case
# green or red; a case's own VAR=value comes after them and wins.
# The codex CLI is pinned too: 0.165 runs every pinned model as is (the spy above answers 0.156, on which
# codex_cli_guard lowers gpt-6.1-terra to gpt-6-sol); cx.23 swaps in an older one.
mkdir -p "$CLTMP/lphome/.codex" "$CLTMP/tmp" "$CLTMP/newcli" "$CLTMP/oldcli"
printf '#!/bin/sh\necho "codex-cli 0.165.0"\n' > "$CLTMP/newcli/codex"; chmod +x "$CLTMP/newcli/codex"
printf '#!/bin/sh\necho "codex-cli 0.160.0"\n' > "$CLTMP/oldcli/codex"; chmod +x "$CLTMP/oldcli/codex"
LP_PATH="$CLTMP/spy:$(dirname "$(command -v bash)"):/usr/bin:/bin"
LP_PINS="ZUVO_MODEL_CODEX_53=gpt-6.1-terra ZUVO_MODEL_CODEX_ALT=gpt-6-luna ZUVO_OPENAI_MODEL=gpt-6.2-sol
  ZUVO_MODEL_OPENROUTER_4=thinkingmachines/inkling-small ZUVO_MODEL_BYTEPLUS_ALT=deepseek-v4-1-flash-260910
  ZUVO_BYTEPLUS_FALLBACK_BYTEPLUS_ALT=deepseek-v4.1-flash ZUVO_DEEPSEEK_OR_MODEL=deepseek/deepseek-v4.1-flash-1017"
# _lp_env <VAR=value...> -- <command...> — the command with no host signal and the pins, then the case's values.
_lp_env() {
  local pre=()
  while [ "$#" -gt 0 ] && [ "$1" != -- ]; do pre+=("$1"); shift; done
  shift
  # shellcheck disable=SC2086  # LP_PINS is a list of words without blanks inside them
  env -i HOME="$CLTMP/lphome" ZUVO_HOME="$CLTMP/lphome/.zuvo" CODEX_HOME="$CLTMP/lphome/.codex" TMPDIR="$CLTMP/tmp" \
    LANG=C PATH="$LP_PATH" ZUVO_CODEX_APP_BIN=/nonexistent ZUVO_NO_CAFFEINATE=1 ZUVO_CODEX_BIN="$CLTMP/newcli/codex" $LP_PINS ${pre[@]+"${pre[@]}"} "$@"
}
# lp <mode> [VAR=value...] — `--list-providers --mode <mode>`: the listed lanes on one line, or `<exit N>` when the
# driver failed (an absence check must not pass on a crash); the status also in $CLTMP/lp.rc, for a case whose list
# may be empty. stderr in $CLTMP/lp.err.
lp() {
  local mode="$1" rc=0; shift
  _lp_env "$@" -- bash "$ADV" --list-providers --mode "$mode" > "$CLTMP/lp.out" 2> "$CLTMP/lp.err" || rc=$?
  echo "$rc" > "$CLTMP/lp.rc"
  if [ "$rc" -ne 0 ]; then echo "<exit $rc>"; return 0; fi
  tr '\n' ' ' < "$CLTMP/lp.out" | sed 's/ $//'
}
# ro [VAR=value...] — the lanes a code review would RUN after every exclusion: the dry run's `Providers:` line,
# with the candidates fixed to $RO_CANDS (all six could review; only the host decides which go). `<exit N>` or
# `<no Providers line>` when the driver did not get that far. stderr in $CLTMP/lp.err.
RO_CANDS="gpt-terra gpt-luna openai-api openrouter-4 deepseek claude"
printf 'diff --git a/x b/x\n@@ -1 +1 @@\n-a\n+b\n' > "$CLTMP/lp.diff"
ro() {
  local rc=0 line
  _lp_env ZUVO_ADVERSARIAL_TEST_HARNESS=1 "ZUVO_REVIEW_TEST_PROVIDERS=$RO_CANDS" ZUVO_REVIEW_MAX_PROVIDERS=9 "$@" -- \
    bash "$ADV" --mode code --dry-run < "$CLTMP/lp.diff" > /dev/null 2> "$CLTMP/lp.err" || rc=$?
  if [ "$rc" -ne 0 ]; then echo "<exit $rc>"; return 0; fi
  line="$(sed -n 's/^Providers: //p' "$CLTMP/lp.err" | head -1)"
  echo "${line:-<no Providers line>}"
}
# has_lane <list> <lane> — yes/no, whole word; <lane> is quoted in the pattern, so it matches literally.
has_lane() { case " $1 " in *" $2 "*) echo yes ;; *) echo no ;; esac; }
# host_line — the "Host detected:" line of the last lp/ro run.
host_line() { awk '/Host detected:/ { print; exit }' "$CLTMP/lp.err"; }

start_test "cx.14a the helpers: has_lane is literal, a failed driver is not an empty list"
assert_eq "no" "$(has_lane "gpt-terra gpt-luna" '*')" "has_lane: '*' is not a lane of the list"
assert_eq "no" "$(has_lane "gpt-terra" 'gpt-*')" "has_lane: 'gpt-*' is not gpt-terra"
assert_eq "<exit 2>" "$(lp no-such-mode)" "lp: a driver that refuses says so instead of listing nothing"

# Bug caught: gpt-terra (gpt-6.1-terra, +5 over a set that already holds sol through openai-api) back in every
# code review, or blind audit losing its only OpenAI reviewer when it left.
start_test "cx.14 code mode lists no codex lane; blind-audit mode lists gpt-terra (codex detected)"
code_list="$(lp code)"
assert_eq "0" "$(cat "$CLTMP/lp.rc")" "code mode: the driver exited 0 (premise: detection ran)"
assert_eq "no" "$(has_lane "$code_list" gpt-terra)" "code mode: gpt-terra is not in the default roster"
assert_eq "no" "$(has_lane "$code_list" gpt-luna)" "code mode: nor gpt-luna"
assert_eq "yes" "$(has_lane "$(lp blind-audit)" gpt-terra)" "blind-audit mode: gpt-terra is (the spy codex WAS detected)"

start_test "cx.14b with no host every candidate runs (the positive anchor for the cases below)"
assert_eq "$RO_CANDS" "$(ro)" "no host: all six"

# ─── 14c. the review modes' sol slot: ONE of openai-api / gpt-terra per run (owner, 2026-12-05) ─────
# Bug caught: both gpt-6.2-sol lanes in one review (one model counted as two opinions), the draw landing on a lane
# that cannot run here (no key, no codex, excluded by the host), or the slot appearing without the opt-in.
printf 'sk-test-not-a-key\n' > "$CLTMP/sol.key"
SOL_ON="ZUVO_ADV_OPENAI_API=1 ZUVO_OPENAI_KEY_FILE=$CLTMP/sol.key ZUVO_ADVERSARIAL_TEST_HARNESS=1"
# sol_lanes <VAR=value...> — the sol-slot lanes code mode lists, space-joined ("" when none).
# shellcheck disable=SC2086  # SOL_ON is a list of words without blanks inside them
sol_lanes() { lp code $SOL_ON "$@" | tr ' ' '\n' | grep -E '^(openai-api|gpt-terra)$' | tr '\n' ' ' | sed 's/ $//'; }
start_test "cx.14c code mode's sol slot holds exactly one lane, the one drawn"
assert_eq "openai-api" "$(sol_lanes ZUVO_TEST_SOL_PICK=0)" "draw 0: openai-api alone"
assert_contains "$(cat "$CLTMP/lp.err")" "sol slot: openai-api (drawn from: openai-api gpt-terra)" "…and the draw is announced with both candidates"
assert_eq "gpt-terra" "$(sol_lanes ZUVO_TEST_SOL_PICK=1)" "draw 1: gpt-terra alone"
start_test "cx.14d only a lane that can run enters the draw"
assert_eq "gpt-terra" "$(sol_lanes ZUVO_TEST_SOL_PICK=0 ZUVO_OPENAI_KEY_FILE=/nonexistent)" "no key: gpt-terra, whatever the draw"
assert_eq "openai-api" "$(sol_lanes ZUVO_TEST_SOL_PICK=1 ZUVO_CODEX_BIN=/nonexistent)" "no codex client: openai-api, whatever the draw"
assert_eq "openai-api" "$(sol_lanes ZUVO_TEST_SOL_PICK=1 CODEX_SHELL=1 CODEX_MODEL=gpt-6.1-terra)" "a host on gpt-terra's model: openai-api"
# LP_PINS keep gpt-terra on gpt-6.1-terra; here it runs the production gpt-6.2-sol, the host's model.
assert_eq "" "$(sol_lanes CODEX_SHELL=1 CODEX_MODEL=gpt-6.2-sol ZUVO_MODEL_CODEX_53=gpt-6.2-sol)" "a sol62 host excludes both: the slot is empty"
assert_contains "$(cat "$CLTMP/lp.err")" "sol slot empty" "…with a NOTE saying so"
# Bug caught: the draw landing on a lane its stop check already rules out (daily cap spent), so the slot runs nothing.
assert_eq "gpt-terra" "$(sol_lanes ZUVO_TEST_SOL_PICK=0 ZUVO_OPENAI_DAILY_USD=0)" "openai-api at its daily cap: gpt-terra, whatever the draw"
assert_contains "$(cat "$CLTMP/lp.err")" "openai-api left out of the draw" "…with a NOTE naming the stop"
start_test "cx.14e no opt-in, no sol slot; blind audit keeps gpt-terra"
assert_eq "" "$(lp code ZUVO_OPENAI_KEY_FILE="$CLTMP/sol.key" | tr ' ' '\n' | grep -E '^(openai-api|gpt-terra)$')" "without ZUVO_ADV_OPENAI_API=1 neither lane"
assert_eq "yes" "$(has_lane "$(lp blind-audit $SOL_ON ZUVO_TEST_SOL_PICK=0)" gpt-terra)" "blind audit: gpt-terra, not replaced by the draw"
# Bug caught: blind audit running gpt-terra AND openai-api — both gpt-6.2-sol, one opinion counted twice.
assert_eq "gpt-terra" "$(lp blind-audit $SOL_ON | tr ' ' '\n' | grep -E '^(openai-api|gpt-terra)$' | tr '\n' ' ' | sed 's/ $//')" "blind audit: gpt-terra only, never with openai-api"

# ─── 15. a codex host excludes the lanes that run ITS model, by model ─────
# Bug caught: a codex host excluding the wrong codex lane, so the host's own model reviews its own diff.
start_test "cx.15 host-model gpt-6.1-terra: only gpt-terra is excluded"
assert_eq "gpt-luna openai-api openrouter-4 deepseek claude" "$(ro CODEX_SHELL=1 CODEX_MODEL=gpt-6.1-terra)" "terra host: roster"
assert_eq "  Host detected: codex gpt-terra -- auto-excluding gpt-terra to prevent self-review" "$(host_line)" "terra host: message"
start_test "cx.16 host-model gpt-6-luna: only gpt-luna is excluded"
assert_eq "gpt-terra openai-api openrouter-4 deepseek claude" "$(ro CODEX_SHELL=1 CODEX_MODEL=gpt-6-luna)" "luna host: roster"
assert_eq "  Host detected: codex gpt-luna -- auto-excluding gpt-luna to prevent self-review" "$(host_line)" "luna host: message"

# Bug caught: an unknown host model (it may be sol) letting openai-api, or an OpenRouter lane on an OpenAI model,
# review the host's own diff.
start_test "cx.17 host-model unknown: every lane on an OpenAI model is excluded, with a NOTE"
assert_eq "openrouter-4 deepseek claude" "$(ro CODEX_SHELL=1)" "unknown host model: roster"
assert_eq "  Host detected: codex gpt-terra gpt-luna openai-api -- auto-excluding gpt-terra gpt-luna openai-api to prevent self-review" \
  "$(host_line)" "unknown host model: the codex lanes and openai-api"
assert_contains "$(cat "$CLTMP/lp.err")" "NOTE: codex host model unknown" "…and the NOTE says why"
assert_eq "deepseek claude" "$(ro CODEX_SHELL=1 ZUVO_MODEL_OPENROUTER_4=openai/gpt-oss-120b)" \
  "unknown host model: an OpenRouter lane on openai/* goes too"
# Bug caught: the codex fail-closed rule leaking onto a Claude host, which keeps every lane (claude flips its model).
start_test "cx.17b a Claude host is unchanged: every candidate runs"
assert_eq "$RO_CANDS" "$(ro CLAUDECODE=1 CLAUDE_MODEL=opus)" "claude host: all six"

# Bug caught: the host lane named twice in the exclusion (once by model, once by the vendor table).
start_test "cx.18 host-model blind audit: the vendor's lanes, each named once"
ba_list="$(lp blind-audit CODEX_SHELL=1 CODEX_MODEL=gpt-6-luna)"
assert_eq "  Host detected: codex gpt-luna -- auto-excluding gpt-luna gpt-terra openai-api to prevent self-review" \
  "$(host_line)" "luna host, blind audit: each lane once, no 'codex' word"
assert_eq "0" "$(cat "$CLTMP/lp.rc")" "…the driver exited 0 (premise: detection ran)"
assert_eq "no" "$(has_lane "$ba_list" gpt-terra)" "…and gpt-terra is not a candidate on a codex host"
# Bug caught: blind audit's own codex reviewer auditing a terra host's work.
start_test "cx.18b host-model gpt-6.1-terra, blind audit: gpt-terra is not a candidate"
ba_list="$(lp blind-audit CODEX_SHELL=1 CODEX_MODEL=gpt-6.1-terra)"
assert_eq "  Host detected: codex gpt-terra -- auto-excluding gpt-terra gpt-luna openai-api to prevent self-review" \
  "$(host_line)" "terra host, blind audit: the whole vendor"
assert_eq "0" "$(cat "$CLTMP/lp.rc")" "…the driver exited 0 (premise: detection ran)"
assert_eq "no" "$(has_lane "$ba_list" gpt-terra)" "…gpt-terra is not listed"

# Bug caught: the host's model reviewing its own diff over another route (openai-api runs gpt-6.2-sol over HTTP).
start_test "cx.19 host-model gpt-6.2-sol: openai-api, on the host's model, is excluded too"
assert_eq "gpt-terra gpt-luna openrouter-4 deepseek claude" "$(ro CODEX_SHELL=1 CODEX_MODEL=gpt-6.2-sol)" "sol host: roster"
assert_eq "  Host detected: codex openai-api -- auto-excluding openai-api to prevent self-review" "$(host_line)" "sol host: message"

# Bug caught: a host model no lane runs excluding a codex lane on another model, or reported as an --exclude no-op.
start_test "cx.20 host-model gpt-6-sol (no lane runs it): the marker only, nothing excluded"
assert_eq "$RO_CANDS" "$(ro CODEX_SHELL=1 CODEX_MODEL=gpt-6-sol)" "gpt-6-sol host: all six"
assert_eq "  Host detected: codex -- no lane runs the host's model, nothing to exclude" "$(host_line)" "gpt-6-sol host: message"

# Bug caught: the host's model reviewing itself through OpenRouter, whose id may or may not carry an author prefix.
start_test "cx.21 host-model gpt-6.2-sol: an OpenRouter lane on gpt-6.2-sol is excluded too, with or without openai/"
assert_eq "gpt-terra gpt-luna deepseek claude" "$(ro CODEX_SHELL=1 CODEX_MODEL=gpt-6.2-sol ZUVO_MODEL_OPENROUTER_4=openai/gpt-6.2-sol)" \
  "openai/gpt-6.2-sol: roster"
assert_eq "  Host detected: codex openai-api openrouter-4 -- auto-excluding openai-api openrouter-4 to prevent self-review" \
  "$(host_line)" "openai/gpt-6.2-sol: message"
assert_eq "gpt-terra gpt-luna deepseek claude" "$(ro CODEX_SHELL=1 CODEX_MODEL=gpt-6.2-sol ZUVO_MODEL_OPENROUTER_4=gpt-6.2-sol)" \
  "gpt-6.2-sol without a prefix: roster"

# Bug caught: one model spelled two ways (case, an OpenRouter :variant, a longer path) read as two models.
start_test "cx.22 model ids are compared case-blind, without a :variant and without any path prefix"
assert_eq "gpt-terra gpt-luna openrouter-4 deepseek claude" "$(ro CODEX_SHELL=1 CODEX_MODEL=GPT-6.2-SOL)" "host GPT-6.2-SOL: openai-api goes"
assert_eq "gpt-terra gpt-luna openrouter-4 deepseek claude" "$(ro CODEX_SHELL=1 CODEX_MODEL=gpt-6.2-sol:high)" "host gpt-6.2-sol:high: openai-api goes"
assert_eq "gpt-terra gpt-luna deepseek claude" \
  "$(ro CODEX_SHELL=1 CODEX_MODEL=gpt-6.2-sol ZUVO_MODEL_OPENROUTER_4=openai/gpt-6.2-sol:nitro)" "openai/gpt-6.2-sol:nitro goes"
assert_eq "gpt-terra gpt-luna deepseek claude" \
  "$(ro CODEX_SHELL=1 CODEX_MODEL=gpt-6.2-sol ZUVO_MODEL_OPENROUTER_4=x/openai/gpt-6.2-sol)" "x/openai/gpt-6.2-sol goes"
# Bug caught: normalising into a prefix match, so a different model that starts with the host's id is excluded.
assert_eq "gpt-terra gpt-luna openrouter-4 deepseek claude" \
  "$(ro CODEX_SHELL=1 CODEX_MODEL=gpt-6.2-sol ZUVO_MODEL_OPENROUTER_4=openai/gpt-6.2-sol-mini)" "openai/gpt-6.2-sol-mini stays"

# Bug caught: a lane that falls back to the host's model at run time (BytePlus out of quota -> Token Plan, then
# OpenRouter; an old codex CLI lowering a codex lane's model) reviewing the host's own diff.
start_test "cx.23 a lane whose runtime fallback is the host's model is excluded"
assert_eq "gpt-terra gpt-luna openrouter-4 claude" \
  "$(ro CODEX_SHELL=1 CODEX_MODEL=gpt-6.2-sol ZUVO_DEEPSEEK_OR_MODEL=openai/gpt-6.2-sol ZUVO_DEEPSEEK_OR_PROVIDERS=openai)" \
  "deepseek's OpenRouter step on openai/gpt-6.2-sol: roster"
assert_eq "  Host detected: codex openai-api deepseek -- auto-excluding openai-api deepseek to prevent self-review" \
  "$(host_line)" "…message"
assert_eq "gpt-terra gpt-luna openrouter-4 claude" \
  "$(ro CODEX_SHELL=1 CODEX_MODEL=gpt-6.2-sol ZUVO_BYTEPLUS_FALLBACK_BYTEPLUS_ALT=gpt-6.2-sol)" "deepseek's Token Plan step on gpt-6.2-sol"
assert_eq "gpt-luna openai-api openrouter-4 deepseek claude" \
  "$(ro CODEX_SHELL=1 CODEX_MODEL=gpt-6-sol ZUVO_CODEX_BIN="$CLTMP/oldcli/codex")" \
  "codex CLI 0.160 lowers gpt-terra to gpt-6-sol on a gpt-6-sol host: gpt-terra goes"
assert_eq "$RO_CANDS" "$(ro CODEX_SHELL=1 CODEX_MODEL=gpt-6-sol)" "…while a CLI that runs gpt-6.1-terra keeps it (0.165)"
