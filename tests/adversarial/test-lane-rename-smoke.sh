# test-lane-rename-smoke.sh — SMOKE1 of the lane-family-names plan: the rename and the roster change, end to end
# through the real driver. Sourced by run.sh; also runs alone (bash tests/adversarial/test-lane-rename-smoke.sh).
# ZUVO_DRIVER names another driver (the base tree, for the RED run); default = this tree's.
#
# Every unit test of the rename reads a table or a function; only a run through the driver shows that the
# pieces agree: the roster, the alias, the model the client got, the log column, the ledger and the env names.
# Hermetic: env -i, a temp HOME and ZUVO_HOME, spy-cli as `codex`, a stub `agy`, CLAUDECODE=1.

if [[ -z "${ROOT:-}" ]]; then
  HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; ROOT="$(cd "$HERE/../.." && pwd)"
  ADV_TEST_HOME="$HERE/.tmp"; mkdir -p "$ADV_TEST_HOME"; STANDALONE=1
  # shellcheck source=tests/adversarial/assert.sh
  . "$HERE/assert.sh"
fi
ADV="${ZUVO_DRIVER:-$ROOT/scripts/adversarial-review.sh}"
FIXD="$ROOT/tests/hooks/fixtures/model-subprocess"
# shellcheck source=tests/lib/hermetic-tools.sh
. "$ROOT/tests/lib/hermetic-tools.sh"

S="$(mktemp -d "$ADV_TEST_HOME/lane-smoke.XXXXXX")" || { echo "lane-smoke: mktemp failed" >&2; return 1 2>/dev/null || exit 1; }
# Only when run alone: sourced by run.sh, an EXIT trap here would replace the runner's own.
[[ -n "${STANDALONE:-}" ]] && trap 'rm -rf "$S"' EXIT
mkdir -p "$S/bin" "$S/home" "$S/tmp" "$S/spy"
hermetic_link_tools "$S/bin" timeout:gtimeout jq
cp -R "$FIXD/codex-home" "$S/codex-home"   # dummy auth.json the runner copies into its isolated CODEX_HOME
cp "$FIXD/spy-cli" "$S/bin/codex"; chmod +x "$S/bin/codex"
printf '#!/bin/sh\n: > "%s/agy.called"\nexit 1\n' "$S" > "$S/bin/agy"; chmod +x "$S/bin/agy"
cp "$HERE/mocks/mock-success" "$S/bin/mock-success"
# A review long enough that the runner does not discard it as an unverified stub.
cat > "$S/spy/codex.reply" <<'EOF'
SEVERITY: WARNING
FILE: x.ts:1
ISSUE: the smoke review — the value is compared with == where === is needed, so "1" and 1 pass as equal.
Nothing else in the file guards the type, and the caller feeds it strings read from the query.
FIX: compare with === after parsing the input to a number.

SEVERITY: INFO
FILE: x.ts:2
ISSUE: no test covers the boundary this line introduces, so a later change can break it unnoticed.
FIX: add a table test for the values around the boundary.
EOF
printf 'const a = 1\n' > "$S/x.ts"

LOG="$S/adversarial.log"; HEALTH="$S/home/.zuvo/provider-health.tsv"
mkdir -p "$S/home/.zuvo"
# drive <tag> [VAR=value...] -- <driver args...> — one run; stdout in $S/<tag>.out, stderr in $S/<tag>.err.
drive() {
  local tag="$1" envs=(); shift
  while [[ "$1" != "--" ]]; do envs+=("$1"); shift; done; shift
  rm -f "$S/spy/codex.rec" "$S/agy.called"
  env -i HOME="$S/home" ZUVO_HOME="$S/home/.zuvo" TMPDIR="$S/tmp" PATH="$S/bin:$HERE/mocks:/usr/bin:/bin" CLAUDECODE=1 \
    ZUVO_NO_CAFFEINATE=1 ZUVO_ADVERSARIAL_TEST_HARNESS=1 ZUVO_CODEX_APP_BIN=/nonexistent SPY_DIR="$S/spy" CODEX_HOME="$S/codex-home" \
    ZUVO_ADVERSARIAL_LOG_FILE="$LOG" ZUVO_PROVIDER_HEALTH_FILE="$HEALTH" ZUVO_PROVIDER_BENCH=1 ZUVO_MODEL_AGY=probe-agy-model \
    ${envs[@]+"${envs[@]}"} bash "$ADV" "$@" > "$S/$tag.out" 2> "$S/$tag.err"
}
spied_model() { sed -n 's/^config=model = "\(.*\)"$/\1/p' "$S/spy/codex.rec" 2>/dev/null; }   # the model in the client's own config.toml

# Bug caught: terra (gpt-6.1-terra) still in the default roster — every default review spends a lane the owner took out.
# And the rename lost: agy still listed under the old name, or blind-audit losing terra along with the default roster.
start_test "SMOKE1.1 the default roster has gemini, no agy and no terra; blind-audit keeps terra"
drive list-code -- --list-providers --mode code
drive list-blind -- --list-providers --mode blind-audit
assert_eq "gemini" "$(awk '$1 == "gemini" { print $1 }' "$S/list-code.out")" "gemini is in the code roster"
assert_eq "" "$(awk '$1 == "agy" || $1 ~ /^(gpt-terra|codex-5\.3)$/' "$S/list-code.out")" "neither agy nor terra is in the code roster"
assert_eq "gpt-terra" "$(awk '$1 == "gpt-terra" { print $1 }' "$S/list-blind.out")" "blind-audit lists gpt-terra"
assert_eq "" "$(awk '$1 == "agy" || $1 == "codex-5.3"' "$S/list-blind.out")" "blind-audit lists no old name"

# Bug caught: the old name accepted but run under a different lane/model, or logged under the old name.
start_test "SMOKE1.2 --provider codex-5.3 runs as gpt-terra on gpt-6.1-terra and is logged as gpt-terra"
: > "$LOG"
rc=0; drive alias -- --provider codex-5.3 --mode code --files "$S/x.ts" --json || rc=$?
assert_exit_code "0" "$rc" "the old lane name is accepted"
assert_eq '["gpt-terra"]' "$(jq -c '.providers_used_list' "$S/alias.out" 2>/dev/null)" "providers_used is the new name"
assert_eq "gpt-6.1-terra" "$(spied_model)" "the client was asked for the terra model"
assert_eq "gpt-terra" "$(awk -F'\t' 'NF >= 14 && $14 != "provider" { print $14 }' "$LOG" | sort -u)" "adversarial.log column 14 (provider) reads gpt-terra"

# Bug caught: a history row under the old name keeps benching nothing (a second row appears) or the bench ignores the
# alias and dispatches the lane the ledger says is dead.
start_test "SMOKE1.3 a benched agy row benches gemini, and the ledger ends with one gemini row and no agy row"
printf 'agy\tprobe-agy-model\t3\t%s\tauth\n' "$(date +%s)" > "$HEALTH"
drive bench ZUVO_REVIEW_TEST_PROVIDERS="gemini mock-success mock-findings-a" -- --multi --files "$S/x.ts" || true   # the exit code reflects the mock findings, not the bench
assert_contains "$(cat "$S/bench.err")" "gemini: cooldown until" "stderr says gemini is on cooldown"
assert_eq "no" "$([[ -e "$S/agy.called" ]] && echo yes || echo no)" "the benched agy client was never run"
assert_eq "0 1" "$(awk -F'\t' '$1 == "agy" { a++ } $1 == "gemini" { g++ } END { print a + 0, g + 0 }' "$HEALTH")" "ledger: no agy row, exactly one gemini row"

# Bug caught: the renamed lane reading a new env name only, so an operator's existing ZUVO_MODEL_CODEX_53 pin silently stops working.
start_test "SMOKE1.4 ZUVO_MODEL_CODEX_53 still steers the renamed gpt-terra lane"
rc=0; drive pin ZUVO_MODEL_CODEX_53=probe-model -- --provider gpt-terra --mode code --files "$S/x.ts" --json || rc=$?
assert_exit_code "0" "$rc" "the pinned run completes"
assert_eq "probe-model" "$(spied_model)" "the client was asked for the pinned model"

if [[ -n "${STANDALONE:-}" ]]; then
  echo ""; echo "SUMMARY: $TESTS_RUN run, $((TESTS_RUN - TESTS_FAILED)) passed, $TESTS_FAILED failed"
  [[ "$TESTS_FAILED" -eq 0 ]]
fi
