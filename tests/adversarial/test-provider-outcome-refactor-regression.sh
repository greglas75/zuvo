#!/usr/bin/env bash
# test-provider-outcome-refactor-regression.sh — how a lane's answer becomes its outcome, in both collection
# loops (scripts/lib/adversarial-dispatch.sh): the outcome recorder (record_provider_failure_outcome), the
# auth-stub exclusion (exclude_auth_stub), the empty-answer test (result_has_text) and the no-runner path.
# The lane outcomes in provider_outcomes, the counts and the credited lanes are what an artifact gate reads.
# Every case is self-contained: its own ZUVO_HOME, its own mock lanes on its own PATH entry.
ADV="${ADV_OVERRIDE:-$ROOT/scripts/adversarial-review.sh}"
export ZUVO_ADVERSARIAL_TEST_HARNESS=1
export PATH="$HERE/mocks:$PATH"
OUTCOME_HOME="$(mktemp -d "$ADV_TEST_HOME/outcome-regression.XXXXXX")"
trap 'rm -rf "$OUTCOME_HOME"' EXIT
# home_for <case> — that case's own ZUVO_HOME. One home shared by every case made them order-dependent: a
# lane's failure recorded in one case's provider-health ledger could bench it in the next.
home_for() { mkdir -p "$OUTCOME_HOME/home-$1" && printf '%s' "$OUTCOME_HOME/home-$1"; }
# bin_for <case> — that case's own directory of mock lanes, put first on PATH by the case's run only, so no
# case depends on another having made its mock first.
bin_for() { mkdir -p "$OUTCOME_HOME/bin-$1" && printf '%s' "$OUTCOME_HOME/bin-$1"; }
# mock_lane <bin> <name> <body> — an executable lane <name> in <bin> that reads its prompt, appends its name
# to $OC_TRACE (when set: proof it was invoked) and then runs <body>.
mock_lane() {
  printf '#!/usr/bin/env bash\ncat > /dev/null\n[[ -z "${OC_TRACE:-}" ]] || printf "%%s\\n" "%s" >> "$OC_TRACE"\n%s\n' "$2" "$3" > "$1/$2"
  chmod +x "$1/$2"
}
# OC_LANE_BUDGET — ZUVO_REVIEW_TIMEOUT where one lane must TIME OUT (it hangs far past this) while another
# must ANSWER inside it, even when a loaded farm host starts it late. The answering mock is instant; the
# budget is margin, not a race.
OC_LANE_BUDGET=5
outcomes_of() { printf '%s' "$1" | jq -r '.provider_outcomes' 2>/dev/null; }   # outcomes_of <json>

start_test "OC.5 multi mode retains the original duplicate-timeout record"
out=$(ZUVO_HOME="$(home_for oc5)" ZUVO_REVIEW_TEST_PROVIDERS="mock-timeout mock-timeout mock-success" ZUVO_REVIEW_TIMEOUT="$OC_LANE_BUDGET" \
  bash "$ADV" --multi --json --files "$ADV_TEST_EMPTY" 2>/dev/null); rc=$?
assert_exit_code "0" "$rc" "the successful lane still answers"
assert_eq "mock-timeout:timeout,mock-timeout:timeout,mock-success:ok" \
  "$(outcomes_of "$out")" "parallel timeout remains unconditional"

start_test "OC.6 multi mode does not reclassify an auth stub"
oc6_bin="$(bin_for oc6)"; mock_lane "$oc6_bin" mock-authstub "echo 'Error: Not logged in. Please run /login'"
out=$(PATH="$oc6_bin:$PATH" ZUVO_HOME="$(home_for oc6)" ZUVO_RUN_ID="oc6-$$" ZUVO_REVIEW_TEST_PROVIDERS="mock-authstub mock-success" \
  bash "$ADV" --multi --json --files "$ADV_TEST_EMPTY" 2>/dev/null); rc=$?
assert_exit_code "0" "$rc" "the real review remains available"
assert_eq "mock-authstub:auth,mock-success:ok" \
  "$(outcomes_of "$out")" "auth has exactly one outcome"

start_test "OC.7 single mode skips an auth stub before a real review — and stops at that review"
# --single walks its lanes in order and stops at the FIRST real answer (the --single walk in ar_dispatch_lanes):
# the auth stub is skipped (exclude_auth_stub), mock-success answers, and the lane after it is never asked.
oc7_bin="$(bin_for oc7)"
mock_lane "$oc7_bin" mock-authstub "echo 'Error: Not logged in. Please run /login'"
mock_lane "$oc7_bin" mock-answers 'echo "{\"findings\":[]}"'
mock_lane "$oc7_bin" mock-after "echo 'should never be asked'"
: > "$OUTCOME_HOME/trace-oc7"
out=$(PATH="$oc7_bin:$PATH" OC_TRACE="$OUTCOME_HOME/trace-oc7" ZUVO_HOME="$(home_for oc7)" ZUVO_RUN_ID="oc7-$$" \
  ZUVO_REVIEW_TEST_PROVIDERS="mock-authstub mock-answers mock-after" \
  bash "$ADV" --single --json --files "$ADV_TEST_EMPTY" 2>/dev/null); rc=$?
assert_exit_code "0" "$rc" "the real review remains available"
assert_eq "mock-authstub:auth,mock-answers:ok" \
  "$(outcomes_of "$out")" "auth has exactly one outcome"
assert_eq "mock-authstub mock-answers" "$(tr '\n' ' ' < "$OUTCOME_HOME/trace-oc7" | sed 's/ $//')" \
  "the stub and the answering lane were each invoked once, in order — the lane after the answer never was"
assert_eq "2" "$(printf '%s' "$out" | jq -r '.dispatched_count' 2>/dev/null)" "dispatched_count counts the two lanes asked"

start_test "OC.8 multi mode rejects output from a failing process"
oc8_bin="$(bin_for oc8)"
mock_lane "$oc8_bin" mock-nonzero-body "echo 'UNTRUSTED_REVIEW_BODY_927'
printf 'x%.0s' {1..700}
exit 1"
out=$(PATH="$oc8_bin:$PATH" ZUVO_HOME="$(home_for oc8)" ZUVO_REVIEW_TEST_PROVIDERS="mock-nonzero-body mock-success" \
  bash "$ADV" --multi --json --files "$ADV_TEST_EMPTY" 2>/dev/null); rc=$?
assert_exit_code "0" "$rc" "a healthy second lane still answers"
assert_eq "mock-nonzero-body:empty,mock-success:ok" \
  "$(outcomes_of "$out")" "the failed lane is not successful"
assert_eq "null" "$(printf '%s' "$out" | jq -r '.results["mock-nonzero-body"] // "null"')" "failed body is excluded"
if [[ "$out" == *UNTRUSTED_REVIEW_BODY_927* ]]; then
  fail "failed body is absent from every JSON field"
else
  pass "failed body is absent from every JSON field"
fi
assert_eq "1" "$(printf '%s' "$out" | jq -r '.provider_count')" "only the healthy lane is counted"
assert_eq "mock-success" "$(printf '%s' "$out" | jq -r '.providers_used')" "only the healthy lane is credited"
assert_eq "partial" "$(printf '%s' "$out" | jq -r '.status')" "a failed lane makes the run partial"

start_test "OC.9 multi mode discards a timed-out partial response"
oc9_bin="$(bin_for oc9)"
# Prints part of an answer, then hangs far past OC_LANE_BUDGET and the kill grace: a timeout; bounded if the
# kill ever misses.
mock_lane "$oc9_bin" mock-timeout-with-body "echo 'UNTRUSTED_PARTIAL_TIMEOUT_927'
printf 'x%.0s' {1..700}
sleep 60"
out=$(PATH="$oc9_bin:$PATH" ZUVO_HOME="$(home_for oc9)" ZUVO_REVIEW_TEST_PROVIDERS="mock-timeout-with-body mock-success" ZUVO_REVIEW_TIMEOUT="$OC_LANE_BUDGET" \
  bash "$ADV" --multi --json --files "$ADV_TEST_EMPTY" 2>/dev/null); rc=$?
assert_exit_code "0" "$rc" "the healthy lane still answers"
assert_eq "mock-timeout-with-body:timeout,mock-success:ok" \
  "$(outcomes_of "$out")" "partial output does not override timeout"
assert_eq "1" "$(printf '%s' "$out" | jq -r '.timeout_count')" "timed-out lane is counted"
if [[ "$out" == *UNTRUSTED_PARTIAL_TIMEOUT_927* ]]; then
  fail "timed-out body is absent from every JSON field"
else
  pass "timed-out body is absent from every JSON field"
fi

mkdir -p "$OUTCOME_HOME/no-runner-bin" "$OUTCOME_HOME/no-runner-home"
. "$ROOT/tests/lib/adversarial-driver.sh"
# The driver with its own modules (scripts/lib/adversarial-*.sh) but no shared runner beside it.
start_test "OC.10 premise: a driver copy with its modules and without the shared runner"
if adv_driver_copy "$ADV" "$OUTCOME_HOME/no-runner-bin/adversarial-review.sh" \
   && [ ! -e "$OUTCOME_HOME/no-runner-bin/lib/model-subprocess.sh" ] && [ ! -e "$OUTCOME_HOME/no-runner-bin/model-subprocess.sh" ]; then
  pass "modules copied, model-subprocess.sh absent"
else
  fail "the copy is not the scenario: adv_driver_copy failed, or it brought model-subprocess.sh along"
fi
start_test "OC.10 missing shared runner is not a provider failure"
out=$(HOME="$OUTCOME_HOME/no-runner-home" ZUVO_HOME="$OUTCOME_HOME/no-runner-home/zuvo" \
  ZUVO_RUN_ID="oc10-$$" ZUVO_REVIEW_TEST_PROVIDERS="codex-5.3 claude" \
  bash "$OUTCOME_HOME/no-runner-bin/adversarial-review.sh" --multi --json --files "$ADV_TEST_EMPTY" 2>"$OUTCOME_HOME/oc10.err"); rc=$?
# Exit 2 is also the module loader's refusal: this case is about the RUNNER, so the run must get past it.
# Shown positively, not by the refusal's absence (which a driver that never ran satisfies too): the
# bootstrap's one warning names the missing runner, and the reason note comes from the report phase — a
# module, so the modules loaded and the run went all the way through them.
if grep -q 'adversarial-review cannot run' "$OUTCOME_HOME/oc10.err"; then
  fail "the run stopped at the module loader, not at the missing runner" "$(head -c 300 "$OUTCOME_HOME/oc10.err")"
else
  pass "the module loader did not refuse"
fi
assert_eq "1" "$(grep -c 'model-subprocess.sh (the shared codex/claude runner) not loaded' "$OUTCOME_HOME/oc10.err")" \
  "the bootstrap warns ONCE that the shared runner is missing"
assert_contains "$(cat "$OUTCOME_HOME/oc10.err")" "no lane could run — the shared runner model-subprocess.sh was not loaded" \
  "the report phase (a module) names the missing runner as the reason"
assert_exit_code "2" "$rc" "neither lane could start"
assert_eq "gpt-terra:no-runner,claude:no-runner" \
  "$(outcomes_of "$out")" "missing runner never counts as empty output"
assert_eq "0" "$(printf '%s' "$out" | jq -r '.provider_count')" "no review is counted"

start_test "OC.11 an exit-0 answer of only whitespace is 'empty', never a review (multi and single)"
# result_has_text (adversarial-dispatch.sh): a lane that printed only blank lines exited 0 with a non-empty
# result file and was recorded `ok` — a review with zero findings, and a REVIEW BY: in the artifact the push
# gate reads, for an answer that said nothing. CR, FF and VT are blank too (awk's NF splits on space, tab and
# newline only, so a CRLF blank answer counted as text), and so are terminal escapes with nothing between them:
# CSI with a non-letter final byte or ':' parameters, an OSC title (closed and unclosed), a DCS string, a
# charset switch, CSI in its UTF-8 C1 form, a UTF-8 C1 control (NEL) and a CSI cut off before its final byte.
oc11_bin="$(bin_for oc11)"
mock_lane "$oc11_bin" mock-blank "printf '   \\r\\n\\n\\t\\n \\f\\v \\r\\n\\033[0m\\033[2K\\033[11~\\033[38:5:1m\\n\\033]0;title\\007\\033(B \\302\\205\\n\\033]0;unclosed\\n\\033Pqsixel\\033\\\\\\302\\2330m\\n\\033[12'
exit 0"
out=$(PATH="$oc11_bin:$PATH" ZUVO_HOME="$(home_for oc11)" ZUVO_REVIEW_TEST_PROVIDERS="mock-blank mock-success" \
  bash "$ADV" --multi --json --files "$ADV_TEST_EMPTY" 2>/dev/null); rc=$?
assert_exit_code "0" "$rc" "multi: the real review still answers"
assert_eq "mock-blank:empty,mock-success:ok" "$(outcomes_of "$out")" "multi: the blank answer is recorded empty"
assert_eq "1 mock-success partial" "$(printf '%s' "$out" | jq -r '"\(.provider_count) \(.providers_used) \(.status)"' 2>/dev/null)" \
  "multi: only the real review is counted and credited; the run is partial"
out=$(PATH="$oc11_bin:$PATH" ZUVO_HOME="$(home_for oc11s)" ZUVO_REVIEW_TEST_PROVIDERS="mock-blank mock-success" \
  bash "$ADV" --single --json --files "$ADV_TEST_EMPTY" 2>/dev/null); rc=$?
assert_exit_code "0" "$rc" "single: the walk goes on to the real review"
assert_eq "mock-blank:empty,mock-success:ok" "$(outcomes_of "$out")" "single: the blank answer does not stop the walk as a success"
assert_eq "mock-success" "$(printf '%s' "$out" | jq -r '.providers_used' 2>/dev/null)" "single: only the real review is credited"

start_test "OC.11b a review wrapped in terminal escapes is still a review"
# The other side of OC.11: an answer whose text sits between escapes is a review. The same answer a client
# prints in colour — a finding between a bold and a reset, after an unclosed OSC title on its own line.
oc11b_bin="$(bin_for oc11b)"
mock_lane "$oc11b_bin" mock-colour "printf '\\033]0;review\\n\\033[1m{\"findings\": []}\\033[0m\\n'
exit 0"
out=$(PATH="$oc11b_bin:$PATH" ZUVO_HOME="$(home_for oc11b)" ZUVO_REVIEW_TEST_PROVIDERS="mock-colour" \
  bash "$ADV" --single --json --files "$ADV_TEST_EMPTY" 2>/dev/null); rc=$?
assert_exit_code "0" "$rc" "the coloured review answers"
assert_eq "mock-colour:ok" "$(outcomes_of "$out")" "the coloured review is recorded ok, not empty"

start_test "OC.12 a lane with no API key is 'no-key', never 'empty', and the walk goes on past it (multi and single)"
# lane_no_key (adversarial-lanes-http.sh) leaves the nokey_<lane> marker, and record_provider_failure_outcome
# (adversarial-dispatch.sh) reads it after the timeout and no-runner arms: `no-key`, which the provider-health
# ledger does not count. Recorded `empty`, a lane that never ran read as a reviewer that failed. codestral with
# CODESTRAL_API_KEY empty (run_codestral) beside a mock lane that answers; the mock logs each call.
oc12_bin="$(bin_for oc12)"; mock_lane "$oc12_bin" mock-answers 'echo "{\"findings\":[]}"'
for oc12_mode in --multi --single; do
  : > "$OUTCOME_HOME/trace-oc12$oc12_mode"
  out=$(PATH="$oc12_bin:$PATH" OC_TRACE="$OUTCOME_HOME/trace-oc12$oc12_mode" ZUVO_HOME="$(home_for "oc12$oc12_mode")" CODESTRAL_API_KEY='' \
    ZUVO_REVIEW_TEST_PROVIDERS="codestral mock-answers" bash "$ADV" "$oc12_mode" --json --files "$ADV_TEST_EMPTY" 2>"$OUTCOME_HOME/oc12$oc12_mode.err"); rc=$?
  assert_exit_code "0" "$rc" "$oc12_mode: the answering lane's review stands"
  assert_eq "codestral:no-key,mock-answers:ok" "$(outcomes_of "$out")" "$oc12_mode: the keyless lane is no-key, the answer ok, in order"
  if [[ ",$(outcomes_of "$out")," == *",codestral:empty,"* ]]; then
    fail "$oc12_mode: the keyless lane is never recorded empty" "$(outcomes_of "$out")"
  else
    pass "$oc12_mode: the keyless lane is never recorded empty"
  fi
  assert_eq "1 mock-answers null" "$(printf '%s' "$out" | jq -r '"\(.provider_count) \(.providers_used) \(.results.codestral // "null")"' 2>/dev/null)" \
    "$oc12_mode: only the answering lane is counted and credited; the keyless lane has no result"
  assert_eq "mock-answers" "$(tr '\n' ' ' < "$OUTCOME_HOME/trace-oc12$oc12_mode" | sed 's/ $//')" \
    "$oc12_mode: the lane after the keyless one was asked, once"
  assert_eq "2" "$(printf '%s' "$out" | jq -r '.dispatched_count' 2>/dev/null)" "$oc12_mode: both lanes were dispatched"
  assert_contains "$(cat "$OUTCOME_HOME/oc12$oc12_mode.err")" \
    "codestral has no usable API key (CODESTRAL_API_KEY is not set) — not run, and not held against the lane" \
    "$oc12_mode: the run relays the lane's own reason (lane_reason, as both ar_dispatch_lanes loops call it)"
done

# ─── Old lane names in history (hl_load): defect caught below — a renamed lane loses its cooldown history ───
LN_NOW=$(date +%s)
ln_hf() { printf '%s/health.tsv' "$(home_for "$1")"; }
# ln_write <case> — one review over two mock lanes (one alone is the single-provider refusal): a ledger write,
# which rewrites every row of the ledger. Output is appended to $OUTCOME_HOME/<case>.log; a driver that exits
# non-zero fails the case, or a crash would pass every "nothing changed" assertion after it.
ln_write() {
  local rc=0
  ZUVO_HOME="$(home_for "$1")" ZUVO_PROVIDER_HEALTH_FILE="$(ln_hf "$1")" ZUVO_PROVIDER_BENCH=1 \
    ZUVO_REVIEW_TEST_PROVIDERS="mock-success mock-findings-a" bash "$ADV" --multi --files "$ADV_TEST_EMPTY" \
    >> "$OUTCOME_HOME/$1.log" 2>&1 || rc=$?
  [[ "$rc" -eq 0 ]] || fail "$1: the driver exited $rc" "$(tail -c 400 "$OUTCOME_HOME/$1.log")"
}
assert_not_contains() {   # <haystack> <needle> <label> — the needle is a literal string
  if printf '%s' "$1" | grep -qF -- "$2"; then fail "$3" "found <$2>"; else pass "$3"; fi
}
# pair_rows <ledger> <model> — "lane count epoch" of each row for <model>, one per line.
pair_rows() { awk -F'\t' -v m="$2" '$2 == m { print $1, $3, $4 }' "$1" 2>/dev/null; }

# Fixed epochs after the gemini CLI cutoff (1785888000): a write rewrites these rows without touching their time.
LN_E1=1790000000; LN_E2=1790000300
# ln_case <case> <rows> — seed the case's ledger with <rows> (printf %b) and run one write over it.
ln_case() { printf '%b' "$2" > "$(ln_hf "$1")"; ln_write "$1"; }

start_test "dup-merge-newest-wins: an old-name row and a newer new-name row of one model merge into the newer"
ln_case dm1 "agy\tgem-t\t3\t$LN_E1\tempty\ngemini\tgem-t\t1\t$LN_E2\tempty\n"
assert_eq "gemini 1 $LN_E2" "$(pair_rows "$(ln_hf dm1)" gem-t)" "one row, the newer one (last in the file), under the new name"
ln_case dm1b "gemini\tgem-t\t1\t$LN_E2\tempty\nagy\tgem-t\t3\t$LN_E1\tempty\n"
assert_eq "gemini 1 $LN_E2" "$(pair_rows "$(ln_hf dm1b)" gem-t)" "the newer row wins when it comes first too (not last-read-wins)"

start_test "dup-merge-old-newer: when the old-name row is the newer, its count survives under the new name"
ln_case dm2 "gemini\tgem-t\t1\t$LN_E1\tempty\nagy\tgem-t\t3\t$LN_E2\tempty\n"
assert_eq "gemini 3 $LN_E2" "$(pair_rows "$(ln_hf dm2)" gem-t)" "the old row's 3 strikes, renamed"

start_test "dup-merge-tie: at equal epochs the row already under the new name wins, in either order"
ln_case dt1 "agy\tgem-t\t3\t$LN_E1\tempty\ngemini\tgem-t\t1\t$LN_E1\tempty\n"
assert_eq "gemini 1 $LN_E1" "$(pair_rows "$(ln_hf dt1)" gem-t)" "new-name row last"
ln_case dt2 "gemini\tgem-t\t1\t$LN_E1\tempty\nagy\tgem-t\t3\t$LN_E1\tempty\n"
assert_eq "gemini 1 $LN_E1" "$(pair_rows "$(ln_hf dt2)" gem-t)" "new-name row first"

start_test "dup-merge-same-spelling: of two rows of one spelling the newest wins; at equal epochs the first row read wins"
ln_case ds1 "gemini\tgem-t\t1\t$LN_E2\tempty\ngemini\tgem-t\t4\t$LN_E1\tempty\n"
assert_eq "gemini 1 $LN_E2" "$(pair_rows "$(ln_hf ds1)" gem-t)" "the newer row, though it comes first"
ln_case ds2 "gemini\tgem-t\t1\t$LN_E1\tempty\ngemini\tgem-t\t4\t$LN_E1\tempty\n"
assert_eq "gemini 1 $LN_E1" "$(pair_rows "$(ln_hf ds2)" gem-t)" "equal epochs: the first row"

start_test "dup-merge-two-models: an old-name row and a new-name row of different models stay two rows"
ln_case d2m "agy\tgem-x\t2\t$LN_E1\tempty\ngemini\tgem-y\t1\t$LN_E2\tempty\n"
assert_eq "gemini 2 $LN_E1 | gemini 1 $LN_E2" "$(pair_rows "$(ln_hf d2m)" gem-x) | $(pair_rows "$(ln_hf d2m)" gem-y)" "each model keeps its own row"

start_test "dup-merge-one-second: rows one second apart: the newer wins"
ln_case d1s "gemini\tgem-t\t1\t$LN_E1\tempty\nagy\tgem-t\t3\t$((LN_E1 + 1))\tempty\n"
assert_eq "gemini 3 $((LN_E1 + 1))" "$(pair_rows "$(ln_hf d1s)" gem-t)" "the agy row, one second newer"

start_test "dup-merge-pre-cutoff-agy: of two agy rows older than the cutoff the newer wins, compared before the clamp"
# Clamped first, both rows read as the cutoff epoch and the first row won whatever its age.
ln_case dpc1 "agy\tgem-t\t5\t1785000000\tauth\nagy\tgem-t\t2\t1785000100\tempty\n"
assert_eq "gemini 2 1785888000" "$(pair_rows "$(ln_hf dpc1)" gem-t)" "newer row last"
ln_case dpc2 "agy\tgem-t\t2\t1785000100\tempty\nagy\tgem-t\t5\t1785000000\tauth\n"
assert_eq "gemini 2 1785888000" "$(pair_rows "$(ln_hf dpc2)" gem-t)" "newer row first"

start_test "rewrite-idempotent: an agy row older than the cutoff stays gemini after two writes, never the retired CLI"
ln_case id "agy\tgem-t\t5\t1785000000\tauth\n"; ln_write id
assert_eq "gemini 5 1785888000" "$(pair_rows "$(ln_hf id)" gem-t)" "renamed, its epoch raised to the cutoff"

start_test "gemini-nonnumeric-epoch: a gemini row whose epoch is not a number stays gemini"
ln_case nn "gemini\tgem-t\t2\tyesterday\tauth\n"
assert_eq "gemini 2 yesterday" "$(pair_rows "$(ln_hf nn)" gem-t)" "a malformed time counts as after the cutoff"

start_test "dead-cli-row-ignored: a gemini row from the retired CLI (before 2026-08-05) does not cool the new gemini lane"
# An epoch before the cutoff under `gemini` is the retired CLI's: read as the new lane it is a cooldown past its
# window, a canary the stub fails, and the lane benched on another lane's history.
dc_bin="$(bin_for dc)"; mock_lane "$dc_bin" agy 'echo "SEVERITY: INFO - stub review"'
printf 'gemini\tgemini-2.5-pro\t5\t1785000000\tauth\n' > "$(ln_hf dc)"
out=$(env -u ZUVO_ADV_NO_COOLDOWN PATH="$dc_bin:$PATH" ZUVO_HOME="$(home_for dc)" ZUVO_PROVIDER_HEALTH_FILE="$(ln_hf dc)" \
  ZUVO_PROVIDER_BENCH=1 ZUVO_AGY_MODEL=gemini-2.5-pro ZUVO_REVIEW_TEST_PROVIDERS="gemini mock-success" \
  ZUVO_REVIEW_TIMEOUT=20 bash "$ADV" --multi --json --files "$ADV_TEST_EMPTY" 2>"$OUTCOME_HOME/dc.err"); rc=$?
assert_exit_code "0" "$rc" "the review ran"
assert_not_contains "$(cat "$OUTCOME_HOME/dc.err")" "gemini: cooldown" "no cooldown and no canary for the new lane"
assert_contains ",$(outcomes_of "$out")," ",gemini:ok," "the gemini lane ran and answered"
assert_eq "gemini-cli-retired 5 1785000000" "$(pair_rows "$(ln_hf dc)" gemini-2.5-pro | grep '^gemini-cli-retired ')" \
  "the dead CLI's row is kept apart, renamed gemini-cli-retired"

# --effectiveness over a findings log with both spellings and a gemini row from the retired CLI.
LN_FL="$OUTCOME_HOME/findings-ln.log"
{ printf '2026-11-20T10:00:00Z\tr1\tcode\tagy\tgem-t\tfp-a\tWARNING\t80\tx.ts\tnew\t/p\n'
  printf '2026-11-21T10:00:00Z\tr2\tcode\tgemini\tgem-t\tfp-b\tWARNING\t80\tx.ts\tnew\t/p\n'
  printf '2026-07-01T10:00:00Z\tr3\tcode\tgemini\tgem-t\tfp-c\tWARNING\t80\tx.ts\tnew\t/p\n'
  printf '2026-7-02T10:00:00Z\tr4\tcode\tgemini\tgem-t\tfp-d\tWARNING\t80\tx.ts\tnew\t/p\n'
  printf 'notadate\tr5\tcode\tgemini\tgem-t\tfp-e\tWARNING\t80\tx.ts\tnew\t/p\n'; } > "$LN_FL"
LN_EFF="$(ZUVO_FINDINGS_LOG_FILE="$LN_FL" ZUVO_HOME="$(home_for eff)" bash "$ADV" --effectiveness 2>&1)"
eff_raised() { printf '%s\n' "$LN_EFF" | awk -v p="$1" '$1 == p { print $3 }'; }

start_test "effectiveness-one-group: agy and gemini findings are one lane"
assert_eq "4" "$(eff_raised gemini)" "gemini credits fp-a (agy), fp-b, fp-d and fp-e (malformed dates count as after the cutoff)"
assert_eq "" "$(eff_raised agy)" "no separate agy row"

start_test "effectiveness-retired-cli: a gemini finding dated before 2026-08-05 is the retired CLI's"
assert_eq "1" "$(eff_raised gemini-cli-retired)" "fp-c goes to gemini-cli-retired"

start_test "reader-precedence-both-orders: before any rewrite the newest of two spellings decides the cooldown"
# Rows in both file orders: a reader that takes the first or the last row per lane fails one of the orders.
# rp_run <case> <want-rc> <rows> [VAR=value ...] — a dry run over gemini + mock-success; stderr in
# $OUTCOME_HOME/<case>.err. want-rc 3 = gemini cools and mock-success alone is the single-provider refusal.
rp_run() {
  local c="$1" want="$2" rows="$3" rc=0; shift 3
  printf '%b' "$rows" > "$(ln_hf "$c")"
  env -u ZUVO_ADV_NO_COOLDOWN ZUVO_HOME="$(home_for "$c")" ZUVO_PROVIDER_HEALTH_FILE="$(ln_hf "$c")" ZUVO_PROVIDER_BENCH=1 \
    ZUVO_AGY_MODEL=gem-t ZUVO_REVIEW_TEST_PROVIDERS="gemini mock-success" "$@" \
    bash "$ADV" --multi --dry-run --files "$ADV_TEST_EMPTY" >"$OUTCOME_HOME/$c.out" 2>"$OUTCOME_HOME/$c.err" || rc=$?
  [[ "$rc" -eq "$want" ]] || fail "$c: the dry run exited $rc, not $want" "$(tail -c 400 "$OUTCOME_HOME/$c.err")"
  [[ "$rc" -ne 3 ]] || assert_contains "$(cat "$OUTCOME_HOME/$c.err")" "single_provider_only" "$c: exit 3 is the single-provider refusal"
}
# Rows dated from now, with margins far from every window (soft 45 min, full 4-6 h): ages 1 and 10 minutes.
rp_now=$(date +%s)
assert_eq "past" "$( (( rp_now - 30000 > 1785888000 )) && echo past || echo "before the cutoff ($rp_now)")" "setup: now is well past the gemini CLI cutoff"
rp_gemini_ok_older="gemini\tgem-t\t0\t$((rp_now - 600))\tok\n"; rp_agy_auth_newer="agy\tgem-t\t3\t$((rp_now - 60))\tauth\n"
rp_gemini_auth_older="gemini\tgem-t\t3\t$((rp_now - 600))\tauth\n"; rp_agy_ok_newer="agy\tgem-t\t0\t$((rp_now - 60))\tok\n"
rp_run rp1 3 "$rp_gemini_ok_older$rp_agy_auth_newer"; assert_contains "$(cat "$OUTCOME_HOME/rp1.err")" "gemini: cooldown until" "newer agy auth row cools (agy row last)"
rp_run rp2 3 "$rp_agy_auth_newer$rp_gemini_ok_older"; assert_contains "$(cat "$OUTCOME_HOME/rp2.err")" "gemini: cooldown until" "newer agy auth row cools (agy row first)"
rp_run rp3 0 "$rp_gemini_auth_older$rp_agy_ok_newer"; assert_not_contains "$(cat "$OUTCOME_HOME/rp3.err")" "gemini: cooldown" "newer agy ok row clears (agy row last)"
rp_run rp4 0 "$rp_agy_ok_newer$rp_gemini_auth_older"; assert_not_contains "$(cat "$OUTCOME_HOME/rp4.err")" "gemini: cooldown" "newer agy ok row clears (agy row first)"

start_test "reader-precedence-legacy-bench: the old bench (ZUVO_ADV_NO_COOLDOWN=1) reads the newest spelling too"
rp_run lb1 3 "$rp_gemini_ok_older$rp_agy_auth_newer" ZUVO_ADV_NO_COOLDOWN=1; assert_contains "$(grep -F Benched "$OUTCOME_HOME/lb1.err")" "gemini" "newer agy auth row benches (agy row last)"
rp_run lb2 3 "$rp_agy_auth_newer$rp_gemini_ok_older" ZUVO_ADV_NO_COOLDOWN=1; assert_contains "$(grep -F Benched "$OUTCOME_HOME/lb2.err")" "gemini" "newer agy auth row benches (agy row first)"
rp_run lb3 0 "$rp_gemini_auth_older$rp_agy_ok_newer" ZUVO_ADV_NO_COOLDOWN=1; assert_eq "" "$(grep -F Benched "$OUTCOME_HOME/lb3.err")" "newer agy ok row: not benched (agy row last)"
rp_run lb4 0 "$rp_agy_ok_newer$rp_gemini_auth_older" ZUVO_ADV_NO_COOLDOWN=1; assert_eq "" "$(grep -F Benched "$OUTCOME_HOME/lb4.err")" "newer agy ok row: not benched (agy row first)"

start_test "reader-precedence-row-now: the re-probe reads the newest spelling of the row, so a stale ok skips no canary"
# _ar_cooldown_row_now: an exact-name read finds the older gemini ok row and keeps the lane without its canary.
# The stub agy notes each call in $RN_TRACE: `canary` for the cooldown probe's prompt, `review` otherwise.
rn_bin="$(bin_for rn)"
cat > "$rn_bin/agy" <<'RNSTUB'
#!/usr/bin/env bash
case "$*" in *"Reply with exactly: PROVIDER-OK"*) printf 'canary\n' >> "$RN_TRACE" ;; *) printf 'review\n' >> "$RN_TRACE" ;; esac
echo "SEVERITY: INFO - stub review"
RNSTUB
chmod +x "$rn_bin/agy"
for rn_order in agy-first agy-last; do
  # Ages 20000 s and 30000 s: past the 1 h window of 3 strikes, far from the 4 h cap.
  rn_now=$(date +%s); : > "$OUTCOME_HOME/rn-$rn_order.trace"
  rn_agy="agy\tgem-t\t3\t$((rn_now - 20000))\tempty\n"; rn_gem="gemini\tgem-t\t0\t$((rn_now - 30000))\tok\n"
  if [[ "$rn_order" == agy-first ]]; then printf '%b' "$rn_agy$rn_gem" > "$(ln_hf "rn-$rn_order")"
  else printf '%b' "$rn_gem$rn_agy" > "$(ln_hf "rn-$rn_order")"; fi
  env -u ZUVO_ADV_NO_COOLDOWN PATH="$rn_bin:$PATH" RN_TRACE="$OUTCOME_HOME/rn-$rn_order.trace" ZUVO_HOME="$(home_for "rn-$rn_order")" ZUVO_PROVIDER_HEALTH_FILE="$(ln_hf "rn-$rn_order")" \
    ZUVO_PROVIDER_BENCH=1 ZUVO_AGY_MODEL=gem-t ZUVO_REVIEW_TEST_PROVIDERS="gemini mock-success" ZUVO_REVIEW_TIMEOUT=20 \
    bash "$ADV" --multi --json --files "$ADV_TEST_EMPTY" >"$OUTCOME_HOME/rn-$rn_order.out" 2>"$OUTCOME_HOME/rn-$rn_order.err"; rc=$?
  assert_exit_code "3" "$rc" "$rn_order: gemini cooled, mock-success alone is the single-provider refusal"
  assert_contains "$(cat "$OUTCOME_HOME/rn-$rn_order.err")" "single_provider_only" "$rn_order: exit 3 is that refusal"
  assert_eq "canary" "$(tr '\n' ' ' < "$OUTCOME_HOME/rn-$rn_order.trace" | sed 's/ $//')" "$rn_order: the stub ran the canary, and no review"
  assert_contains "$(cat "$OUTCOME_HOME/rn-$rn_order.err")" "gemini: cooldown until" "$rn_order: the failed canary cools the lane"
done

start_test "pre-rename-snapshot: the first renaming write keeps the ledger as it was, once, for a downgrade"
ln_case ps "agy\tgem-t\t2\t$LN_E1\tempty\n"; printf 'agy\tgem-t\t2\t%s\tempty\n' "$LN_E1" > "$OUTCOME_HOME/ps.expected"
assert_eq "same" "$(cmp -s "$OUTCOME_HOME/ps.expected" "$(ln_hf ps).pre-lane-rename" && echo same || echo differs)" "the copy is byte-equal to the pre-write ledger"
assert_eq "gemini 2 $LN_E1" "$(pair_rows "$(ln_hf ps)" gem-t)" "and the ledger itself was rewritten under the new name"
ln_case ps "codex-5.3\tterra-t\t1\t$LN_E2\tempty\n"
assert_eq "same" "$(cmp -s "$OUTCOME_HOME/ps.expected" "$(ln_hf ps).pre-lane-rename" && echo same || echo differs)" "a later renaming write never overwrites the copy"
assert_eq "gpt-terra 1 $LN_E2" "$(pair_rows "$(ln_hf ps)" terra-t)" "the later write itself still renamed"

start_test "pre-rename-snapshot-none: a ledger with no old names leaves no copy"
ln_case pn "gemini\tgem-t\t1\t$LN_E1\tempty\n"
assert_eq "absent" "$( [[ -e "$(ln_hf pn).pre-lane-rename" || -L "$(ln_hf pn).pre-lane-rename" ]] && echo present || echo absent)" "no .pre-lane-rename file"

start_test "pre-rename-snapshot-fails: a copy that cannot be made is said, and the run still records"
# A dangling link at the copy's path: never replaced (the copy is never overwritten), and a run that refused to
# record over it would freeze the ledger for good.
printf 'agy\tgem-t\t2\t%s\tempty\n' "$LN_E1" > "$(ln_hf fs)"
if ln -s "$OUTCOME_HOME/fs-no-such-target" "$(ln_hf fs).pre-lane-rename"; then pass "setup: the dangling link is in place"
else fail "setup: the dangling link is in place"; fi
ln_write fs
assert_contains "$(cat "$OUTCOME_HOME/fs.log")" "is a dangling link" "the missing copy is said"
assert_eq "gemini 2 $LN_E1" "$(pair_rows "$(ln_hf fs)" gem-t)" "the ledger was rewritten under the new name"
assert_eq "mock-success 0" "$(awk -F'\t' '$1 == "mock-success" { print $1, $3 }' "$(ln_hf fs)")" "this run's outcome was recorded"
assert_eq "dangling link" "$( [[ -L "$(ln_hf fs).pre-lane-rename" && ! -e "$(ln_hf fs).pre-lane-rename" ]] && echo 'dangling link' || echo replaced)" "the path at the copy is left as it was"
assert_eq "released" "$( [[ -e "$(ln_hf fs).lock" ]] && echo held || echo released)" "the ledger lock (a directory) is released"
printf 'mock-findings-a\tunknown\t7\t%s\tempty\n' "$LN_E1" >> "$(ln_hf fs)"
ln_write fs
assert_not_contains "$(cat "$OUTCOME_HOME/fs.log")" "ledger busy" "a second write takes the lock"
assert_eq "0" "$(awk -F'\t' '$1 == "mock-findings-a" { print $3 }' "$(ln_hf fs)")" "and records again (mock-findings-a: 7 -> 0)"

start_test "ledger-read-error: a ledger that cannot be read is left as it is, never rewritten from what was read"
printf 'agy\tgem-t\t2\t%s\tempty\n' "$LN_E1" > "$(ln_hf re)"; cp "$(ln_hf re)" "$OUTCOME_HOME/re.expected"
chmod 000 "$(ln_hf re)"
if [[ -r "$(ln_hf re)" ]]; then
  chmod 644 "$(ln_hf re)"; fail "setup: a mode-000 ledger is unreadable (running as root?)"
else
  ln_write re; chmod 644 "$(ln_hf re)"
  assert_eq "same" "$(cmp -s "$OUTCOME_HOME/re.expected" "$(ln_hf re)" && echo same || echo differs)" "the ledger is byte-identical"
  assert_contains "$(cat "$OUTCOME_HOME/re.log")" "could not be read in full" "the refusal is said"
  assert_eq "released" "$( [[ -e "$(ln_hf re).lock" ]] && echo held || echo released)" "the ledger lock is released"
fi

start_test "cutoff-constants-agree: the gemini CLI cutoff date and epoch name the same instant"
lc_prov="$ROOT/scripts/lib/adversarial-providers.sh"
command -v python3 >/dev/null 2>&1 && pass "setup: python3, the oracle, is on PATH" || fail "setup: python3, the oracle, is on PATH"
lc_date="$(sed -n 's/^LANE_GEMINI_CLI_CUTOFF_DATE="\(.*\)"$/\1/p' "$lc_prov")"
lc_epoch="$(sed -n 's/^LANE_GEMINI_CLI_CUTOFF_EPOCH=//p' "$lc_prov")"
assert_eq "found" "$( [[ "$lc_date" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ && "$lc_epoch" =~ ^[0-9]+$ ]] && echo found || echo "missing ($lc_date/$lc_epoch)")" \
  "both constants are defined (two empty values would agree)"
lc_oracle="$(TZ=UTC python3 -c 'import calendar,sys; y,m,d=map(int,sys.argv[1].split("-")); print(calendar.timegm((y,m,d,0,0,0)))' "$lc_date" 2>&1)"
assert_eq "${lc_epoch:-<empty epoch>}" "${lc_oracle:-<empty oracle>}" \
  "LANE_GEMINI_CLI_CUTOFF_EPOCH is LANE_GEMINI_CLI_CUTOFF_DATE ($lc_date) at 00:00 UTC"
