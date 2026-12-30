#!/usr/bin/env bash
# Exercise the real doctor with a stubbed dispatcher. No provider or health ledger is contacted.
# shellcheck source=/dev/null
. "$ROOT/scripts/lib/adversarial-dispatch.sh"
# shellcheck source=/dev/null
. "$ROOT/scripts/lib/adversarial-run.sh"

ar_env_int() { printf '%s\n' "$2"; }
provider_model() { printf '%s\n' 'fixture-model'; }

dispatch_provider() {
  case "$1:$mode" in
    deepseek:canary)
      case "$REVIEW_PROMPT" in
        'Reply with exactly: PROVIDER-OK') printf '%s\n' 'PROVID?ER-OK' ;;
        'Reply with exactly: READY') printf '%s\n' READY ;;
        *) return 2 ;;
      esac ;;
    gemini:canary)
      [[ "$REVIEW_PROMPT" == 'Reply with exactly: PROVIDER-OK' ]] || return 2
      printf '%s\n' 'The probe says PROVIDER-OK.' ;;
    *:echo) printf '%s\n' "$REVIEW_PROMPT" ;;
    *) printf '%s\n' "$reply"; return "$dispatch_rc" ;;
  esac
}

run_doctor() (
  local mode="$2" reply="${3:-}" dispatch_rc="${4:-0}"
  # Read by ar_run_doctor in the sourced module.
  # shellcheck disable=SC2034
  local DOCTOR=true ALL_DETECTED_PROVIDERS="$1" ZUVO_PROVIDER_BENCH=0 TMPDIR="$ADV_TEST_HOME"
  ar_run_doctor
)

assert_doctor() {
  local lanes="$1" mode="$2" expected_rc="$3" lane="$4" status="$5"
  local out rc=0
  out=$(run_doctor "$lanes" "$mode" "${6:-}" "${7:-0}") || rc=$?
  assert_contains "$out" "$(printf '  %-14s %s ' "$lane" "$status")" "$lane is $status"
  assert_exit_code "$expected_rc" "$rc" 'doctor exit'
}

start_test 'DeepSeek answers READY where the old canary yields PROVID?ER-OK'
assert_doctor deepseek canary 0 deepseek WORKING

start_test 'DeepSeek accepts READY surrounded by whitespace'
assert_doctor deepseek reply 0 deepseek WORKING $'\t \r\nREADY\t \r\n'

start_test 'DeepSeek rejects the corrupted old canary'
assert_doctor deepseek reply 1 deepseek SUSPECT 'PROVID?ER-OK'

start_test 'DeepSeek rejects an echoed instruction'
assert_doctor deepseek echo 1 deepseek SUSPECT

start_test 'DeepSeek rejects unrelated text containing READY'
assert_doctor deepseek reply 1 deepseek SUSPECT 'The probe says READY.'

start_test 'DeepSeek reports TIMEOUT when a timed-out dispatch prints READY'
assert_doctor deepseek reply 1 deepseek TIMEOUT READY 124

start_test 'DeepSeek reports FAILED when a nonzero dispatch prints READY'
assert_doctor deepseek reply 1 deepseek FAILED READY 2

start_test 'The other lane still sends and accepts the legacy canary beside DeepSeek'
assert_doctor 'deepseek gemini' canary 0 gemini WORKING

start_test 'The other lane still rejects an echoed legacy instruction'
assert_doctor gemini echo 1 gemini SUSPECT

start_test 'The other lane rejects the DeepSeek-only reply'
assert_doctor gemini reply 1 gemini SUSPECT READY
