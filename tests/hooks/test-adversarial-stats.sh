#!/usr/bin/env bash
# Contract for ~/.zuvo/adversarial-stats — the usage table must name the lane AND the model, and
# must end with the billing page of every vendor in it. A lane name is an account slot
# (`byteplus-3`), so a table keyed by lane alone hid which model ran and who billed it.
#
# bash 3.2-compatible (macOS default).
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TOOL="$ROOT/scripts/zuvo-home/adversarial-stats"
fail=0
npass=0; nfail=0
pass() { printf 'PASS: %s\n' "$1"; npass=$((npass + 1)); }
bad()  { printf 'FAIL: %s\n' "$1"; fail=1; nfail=$((nfail + 1)); }

command -v python3 >/dev/null 2>&1 || { echo "SKIP: python3 not available"; exit 0; }
[ -f "$TOOL" ] || { bad "scripts/zuvo-home/adversarial-stats does not exist"; printf 'RESULT: PASS=%d FAIL=%d\n' "$npass" "$nfail"; exit 1; }

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
# The host's own ~/.zuvo (cooldown ledger, run log) must not reach the output: on a machine that has run reviews,
# provider-health.tsv names other lanes' models and the --project check saw them as a leak.
export ZUVO_HOME="$TMP/zuvo-home"
# refuses <label> <rc> <stderr text> <tool args...> — the tool exits exactly <rc> with <stderr text> and no
# Python traceback. "Non-zero" alone also passes a crash: a traceback exits 1 too.
refuses() {
  local label="$1" want_rc="$2" want="$3" rc=0; shift 3
  "$TOOL" "$@" > "$TMP/ref.out" 2> "$TMP/ref.err" || rc=$?
  if [ "$rc" = "$want_rc" ] && grep -qF -- "$want" "$TMP/ref.err" && ! grep -q 'Traceback' "$TMP/ref.err"; then pass "$label"
  else bad "$label — rc=$rc (want $want_rc), stderr: $(head -c 300 "$TMP/ref.err")"; fi
}
LOG="$TMP/adversarial.log"
T="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
row() { # lane model outcome findings critical pdur project
  printf '%s\trid\tcode\t%s\t100\t50\t%s\t%s\t0\t0\t9s\t0\t/x.diff\t%s\t%s\t%s\t%s\n' \
    "$T" "$2" "$4" "$5" "$1" "$3" "$6" "$7" >> "$LOG"
}
# The real log starts with the writer's header row; it must never be counted as a lane.
printf 'date\trun_id\tmode\tmodel\tinput_chars\toutput_chars\tfindings\tcritical\twarning\tinfo\tduration\texit\tinput_file\tprovider\toutcome\tprovider_duration\tproject\n' >> "$LOG"
row byteplus-3 dola-seed-2.0-code ok 4 2 100s projA
row byteplus-3 dola-seed-2.0-code ok 2 0 200s projA
row byteplus-3 dola-seed-2.0-code timeout 0 0 500s projA
row byteplus glm-5.3-flash ok 1 1 50s projB
row openrouter qwen/qwen3.8-flash ok 3 0 10s projA
row byteplus-alt deepseek/deepseek-v4.1-flash-1017@InferenceNet ok 1 0 30s projA
row mock-success fake-model ok 9 9 1s projA
row codex-5.3 gpt-6-sol not-attempted 0 0 0s projA
printf '%s\t2020-01-01T00:00:00Z\tcode\tpartial\t5\t1\t503\tx\t0\n' "SUMMARY" >> "$LOG"
printf '2020-01-01T00:00:00Z\trid\tcode\told-model\t1\t1\t1\t1\t0\t0\t1s\t0\t/x\tbyteplus\tok\t1s\tprojA\n' >> "$LOG"

out="$("$TOOL" --log "$LOG" 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && pass "exits 0 on a normal log" || bad "exit $rc: $out"

# Assert on --markdown cells: a vendor name with a different word count must not shift the fields.
md0="$("$TOOL" --log "$LOG" --markdown 2>&1)"
cell() { # cell <lane> <column-number, 1-based: LANE MODEL PAYS RUNS OK% P50/P90 FIND CRIT TOK/RUN CACHE% TOKENS FIND/1M COST HOSTS FAILURES>
  printf '%s\n' "$md0" | awk -F' [|] ' -v lane="\`$1\`" -v n="$2" '{ sub(/^[|] /, ""); sub(/ [|]$/, "") } $1 == lane { print $n; exit }'
}
[ "$(cell byteplus-3 2)" = '`dola-seed-2.0-code`' ] && pass "a row names its lane AND its model" || bad "model cell: [$(cell byteplus-3 2)]"
[ "$(cell byteplus-3 3)" = "BytePlus ModelArk" ] && pass "a row names who pays" || bad "vendor cell: [$(cell byteplus-3 3)]"
# Bug caught: the BytePlus fallback's OpenRouter step (an OpenRouter model on a byteplus lane) billed to the plan.
# The old input name byteplus-alt is the canonical lane `deepseek` in the table.
[ "$(cell deepseek 3)" = "OpenRouter" ] && pass "a BytePlus-lane row with an OpenRouter model is billed to OpenRouter" \
  || bad "fallback vendor cell: [$(cell deepseek 3)]"
[ "$(cell byteplus-3 4)" = "3" ] && pass "RUNS counts every attempted invocation" || bad "RUNS: [$(cell byteplus-3 4)]"
[ "$(cell byteplus-3 5)" = "66%" ] && pass "OK% = floor(ok / runs): 2 of 3 is 66%, never rounded up" || bad "OK%: [$(cell byteplus-3 5)]"
[ "$(cell byteplus-3 6)" = "100/200s" ] && pass "P50/P90 uses successful reviews only" || bad "P50/P90: [$(cell byteplus-3 6)]"
[ "$(cell byteplus-3 7)" = "3.0" ] && [ "$(cell byteplus-3 8)" = "1.00" ] && pass "FIND/CRIT average over successful reviews only" \
  || bad "FIND/CRIT: [$(cell byteplus-3 7)]/[$(cell byteplus-3 8)]"
[ "$(cell byteplus-3 15)" = "timeout 1" ] && pass "failures are listed by outcome" || bad "FAILURES: [$(cell byteplus-3 15)]"
[ "$(cell byteplus-3 9)" = "-" ] && [ "$(cell byteplus-3 11)" = "-" ] && pass "rows written before the token columns show no token figures, not zero" \
  || bad "pre-token rows: TOK/RUN [$(cell byteplus-3 9)] TOKENS [$(cell byteplus-3 11)]"

case "$out" in *mock-success*|*fake-model*) bad "a mock lane was counted" ;; *) pass "mock lanes are never counted" ;; esac
case "$out" in *gpt-6-sol*) bad "a not-attempted row was counted" ;; *) pass "not-attempted rows are left out" ;; esac
case "$out" in *old-model*) bad "a row outside the window was counted" ;; *) pass "the window excludes old rows" ;; esac

case "$out" in *"https://console.byteplus.com/ark/region:ap-southeast-1/subscription/coding-plan"*)
  pass "the BytePlus billing link is printed under the table" ;; *) bad "BytePlus billing link missing" ;; esac
case "$out" in *"https://openrouter.ai/activity"*) pass "the OpenRouter billing link is printed" ;; *) bad "OpenRouter link missing" ;; esac
bl="$(printf '%s\n' "$out" | awk '/BytePlus ModelArk \(Coding Plan\)/ && /http/')"
case "$bl" in *byteplus-3*byteplus*) pass "the billing line lists the lanes it covers" ;; *) bad "billing line lacks lanes: [$bl]" ;; esac
case "$out" in *"Alibaba"*) bad "a vendor with no rows got a billing line" ;; *) pass "only vendors in the table get a billing line" ;; esac

outp="$("$TOOL" --log "$LOG" --project projB 2>&1)"
case "$outp" in *glm-5.3-flash*) case "$outp" in *dola-seed*) bad "--project leaked another project" ;; *) pass "--project filters rows" ;; esac ;;
  *) bad "--project dropped its own rows: $outp" ;; esac

md="$("$TOOL" --log "$LOG" --markdown 2>&1)"
case "$md" in *'| `byteplus-3` | `dola-seed-2.0-code` |'*) pass "--markdown keeps lane and model in adjacent cells" ;;
  *) bad "markdown row malformed: $md" ;; esac
case "$md" in *"coding-plan"*) pass "--markdown also ends with the billing links" ;; *) bad "markdown lacks billing links" ;; esac

refuses "a bad --since is refused (exit 1, the expected form named)" 1 "ERROR: --since must be YYYY-MM-DD, got 'not-a-date'" \
  --log "$LOG" --since not-a-date
outn="$("$TOOL" --log "$LOG" --project nope 2>&1)"; rcn=$?
# Exit 1 and the tool's own "no rows" line (a crash exits 1 too, and its header line names the project).
[ "$rcn" -eq 1 ] && case "$outn" in *"(no provider rows since "*"project nope"*) true ;; *) false ;; esac \
  && pass "a --project that matches nothing says so and exits non-zero" || bad "empty --project: rc=$rcn [$outn]"
day="${T%%T*}"   # the rows' own day, not "now": no flake when the suite crosses UTC midnight
outd="$("$TOOL" --log "$LOG" --since "$day" 2>&1)"
case "$outd" in *dola-seed*) pass "--since DAY keeps rows from that whole day" ;; *) bad "--since today dropped today's rows" ;; esac
refuses "a missing log is an error (exit 1, the path named)" 1 "ERROR: cannot read $TMP/missing" --log "$TMP/missing"

case "$out" in *"provider "*|*"unknown"*) bad "the header row was counted as a lane: $out" ;; *) pass "the log header row is not a lane" ;; esac
printf '%s\trid\tcode\tm\t1\t1\t1\t0\t0\t0\t1s\t0\t/x\tbyteplus\tok\tinf\tprojA\n' "$T" > "$TMP/inf.log"
"$TOOL" --log "$TMP/inf.log" >/dev/null 2>&1 && pass "an 'inf' duration does not crash the report" || bad "an 'inf' duration crashed the report"
printf '%s\trid\tcode\tm\t1\t1\t1\t0\t0\t0\t1s\t0\t/x\tbyteplus\tok\t-30s\tprojA\n' "$T" > "$TMP/neg.log"
negmd="$("$TOOL" --log "$TMP/neg.log" --markdown 2>&1)"
case "$negmd" in *"| 0/0s |"*) pass "a negative duration (clock step) is clamped to 0" ;; *) bad "negative duration leaked: $negmd" ;; esac
refuses "an impossible --since date is refused (exit 1)" 1 "ERROR: --since must be YYYY-MM-DD, got '2026-13-45'" \
  --log "$LOG" --since 2026-13-45
billing="$(python3 -c 'import runpy,sys; g=runpy.run_path(sys.argv[1], run_name="t"); print(g["billing_for"]("kimi-api")[0], "|", g["billing_for"]("kimi")[0], "|", g["billing_for"]("kimiX")[0])' "$TOOL")"
[ "$billing" = "Moonshot API (per token) | Moonshot Kimi Code | unknown" ] && pass "billing uses the longest prefix at a '-' boundary" || bad "billing_for: [$billing]"
printf 'SUMMARY\t%s\tcode\tpartial\t5\t1\t503\tcursor-agent, codex-5.3\t0\ngarbage line\n%s\trid\tcode\tm\t1\n' "$T" "$T" >> "$TMP/neg.log"
negout="$("$TOOL" --log "$TMP/neg.log" 2>&1)"
case "$negout" in *"1 truncated row"*) pass "a truncated dated row is counted; SUMMARY and undated lines are not" ;; *) bad "skip count wrong: $negout" ;; esac
case "$out" in *truncated*) bad "a normal log reported skipped rows: $out" ;; *) pass "a normal log (header + SUMMARY-free) reports no skipped rows" ;; esac
# A dated row cut at EXACTLY 14 columns ends right after the provider column: its outcome column does not
# exist. It is a truncated row like any shorter one — skipped and counted, never read past its end.
printf '%s\trid\tcode\tm\t1\t1\t1\t0\t0\t0\t1s\t0\t/x\tbyteplus\n%s\trid\tcode\tm\t1\t1\t1\t0\t0\t0\t1s\t0\t/x\tbyteplus\tok\t5s\tprojA\n' "$T" "$T" > "$TMP/cut14.log"
cut14="$("$TOOL" --log "$TMP/cut14.log" 2>&1)"; rc14=$?
[ "$rc14" -eq 0 ] && case "$cut14" in *Traceback*) false ;; *"1 truncated row"*) true ;; *) false ;; esac \
  && pass "a dated row cut right after the provider column is a skipped truncated row, not a crash" \
  || bad "14-column row: rc=$rc14 [$cut14]"
# A corrupt NEGATIVE findings/critical count adds 0: one bad row must not pull a lane's FIND/CRIT below what its
# successful reviews reported (4 findings and 2 criticals over 2 reviews = 2.0 / 1.00).
printf '%s\trid\tcode\tm\t1\t1\t4\t2\t0\t0\t1s\t0\t/x\tbyteplus\tok\t5s\tprojA\n%s\trid\tcode\tm\t1\t1\t-10\t-10\t0\t0\t1s\t0\t/x\tbyteplus\tok\t5s\tprojA\n' "$T" "$T" > "$TMP/negcount.log"
negc="$("$TOOL" --log "$TMP/negcount.log" --markdown 2>&1)"
case "$negc" in *'| `byteplus` | `m` | BytePlus ModelArk | 2 | 100% | 5/5s | 2.0 | 1.00 | - |'*)
  pass "a negative findings/critical count is clamped to 0" ;; *) bad "a negative count leaked into FIND/CRIT: $negc" ;; esac
outs="$("$TOOL" --log "$LOG" --since "${T}" 2>&1 | awk 'NR==1')"
case "$outs" in *"since ${T%%T*}T00:00:00Z"*) pass "--since accepts the tool's own timestamp form" ;; *) bad "--since timestamp: $outs" ;; esac
refuses "--days outside 1-3650 is refused (usage error, exit 2)" 2 "argument --days: must be 1-3650, got 0" --log "$LOG" --days 0
refuses "a huge --days is refused as a usage error, not an OverflowError" 2 "argument --days: must be 1-3650" --log "$LOG" --days 99999999

# The billing footer's two lines without a page: a lane no BILLING prefix matches, and a vendor we know
# with no usage page. Both are named, never dropped (a lane silently left out of the footer is a bill
# nobody checks).
printf '%s\trid\tcode\tm1\t1\t1\t1\t0\t0\t0\t1s\t0\t/x\tzz-newlane\tok\t5s\tprojA\n%s\trid\tcode\tm2\t1\t1\t1\t0\t0\t0\t1s\t0\t/x\tagy\tok\t5s\tprojA\n' "$T" "$T" > "$TMP/nourl.log"
nourl="$("$TOOL" --log "$TMP/nourl.log" 2>&1)"
[ "$(printf '%s\n' "$nourl" | awk 'index($0, "[zz-newlane]")')" = "  unknown  [zz-newlane]  lane not in BILLING — add its vendor to scripts/zuvo-home/adversarial-stats" ] \
  && pass "a lane no BILLING entry covers gets a billing line saying so" || bad "unknown-vendor billing line: $nourl"
[ "$(printf '%s\n' "$nourl" | awk 'index($0, "[gemini]")')" = "  Google Antigravity  [gemini]  this vendor has no usage page we know of" ] \
  && pass "a vendor with no usage page is named, with the page said to be unknown" || bad "no-URL billing line: $nourl"

# A model name is log data: a pipe must not split the markdown row.
LOG2="$TMP/pipe.log"
printf '%s\trid\tcode\tweird|model\t1\t1\t1\t0\t0\t0\t1s\t0\t/x\tbyteplus\tok\t5s\tprojA\n' "$T" > "$LOG2"
mdp="$("$TOOL" --log "$LOG2" --markdown 2>&1)"
case "$mdp" in *'weird\|model'*) pass "a pipe inside a model name is escaped in --markdown" ;; *) bad "pipe not escaped: $mdp" ;; esac

# Equal-run rows have a canonical order (lane, then model), whatever order the log wrote them in;
# plain cells escape Markdown too (an outcome is log data, like a model name).
printf '%s\trid\tcode\tm\t1\t1\t1\t0\t0\t0\t1s\t0\t/x\tmuse\ttime*out\t5s\tprojA\n%s\trid\tcode\tzz-model\t1\t1\t1\t0\t0\t0\t1s\t0\t/x\tagy\tok\t5s\tprojA\n%s\trid\tcode\taa-model\t1\t1\t1\t0\t0\t0\t1s\t0\t/x\tagy\tok\t5s\tprojA\n' "$T" "$T" "$T" > "$TMP/tie.log"
tie="$("$TOOL" --log "$TMP/tie.log" --markdown 2>&1)"
order="$(printf '%s\n' "$tie" | awk -F' [|] ' '/^[|] `/ { sub(/^[|] /, ""); print $1 "/" $2 }' | paste -sd, -)"
[ "$order" = '`gemini`/`aa-model`,`gemini`/`zz-model`,`muse`/`m`' ] && pass "rows with equal runs are ordered by lane, then model" \
  || bad "tie order: [$order]"
case "$tie" in *'time\*out 1'*) pass "plain markdown cells escape log data" ;; *) bad "plain cell not escaped: $tie" ;; esac

# --since is normalised: the compact form 20260101 must cut at the same place as 2026-01-01.
a="$("$TOOL" --log "$LOG" --since 2020-01-01 2>&1 | awk 'NR==1')"; b="$("$TOOL" --log "$LOG" --since 20200101 2>&1 | awk 'NR==1')"
[ "$a" = "$b" ] && pass "--since compact and dashed forms give the same cutoff" || bad "since forms differ: [$a] vs [$b]"

# The default log follows the writer: ZUVO_ADVERSARIAL_LOG_FILE, then $ZUVO_HOME.
# A clean HOME: with the real one, a tool ignoring the variable would still find rows in the
# host's ~/.zuvo/adversarial.log and pass.
mkdir -p "$TMP/emptyhome"
oute="$(env -u ZUVO_HOME HOME="$TMP/emptyhome" ZUVO_ADVERSARIAL_LOG_FILE="$LOG" "$TOOL" 2>&1)"
case "$oute" in *dola-seed*) pass "ZUVO_ADVERSARIAL_LOG_FILE is the default log" ;; *) bad "env log ignored: $oute" ;; esac
mkdir -p "$TMP/zh"; cp "$LOG" "$TMP/zh/adversarial.log"
outh="$(env -u ZUVO_ADVERSARIAL_LOG_FILE HOME="$TMP/emptyhome" ZUVO_HOME="$TMP/zh" "$TOOL" 2>&1)"
case "$outh" in *dola-seed*) pass "\$ZUVO_HOME/adversarial.log is the fallback default" ;; *) bad "ZUVO_HOME ignored: $outh" ;; esac

# Token columns 19-22. A failed call is billed too, so it counts toward TOK/RUN and TOKENS; FIND/1M divides
# findings by tokens over the SAME rows (successful reviews that reported usage) — a row with findings but no
# usage would otherwise inflate a lane's value; an empty cell is "not reported", never 0.
tokrow() { # outcome findings tin tcached tout
  printf '%s\trid\tcode\tm\t1\t1\t%s\t0\t0\t0\t1s\t0\t/x\tqwen\t%s\t5s\tprojA\thigh\t%s\t%s\t%s\t\n' "$T" "$2" "$1" "$3" "$4" "$5"
}
{ tokrow ok 3 1000 400 200; tokrow timeout 0 3000 0 600; tokrow ok 9 '' '' ''; } > "$TMP/tok.log"
md0="$("$TOOL" --log "$TMP/tok.log" --markdown 2>&1)"
[ "$(cell qwen 9)" = "2.0k/400" ] && pass "TOK/RUN averages over calls that reported usage, failed ones included" || bad "TOK/RUN: [$(cell qwen 9)]"
[ "$(cell qwen 10)" = "10%" ] && pass "CACHE% is cached / input tokens" || bad "CACHE%: [$(cell qwen 10)]"
[ "$(cell qwen 11)" = "4.8k" ] && pass "TOKENS totals input + output" || bad "TOKENS: [$(cell qwen 11)]"
# A lane that reports input but no cache figure has no CACHE%, not 0%; an odd digit ("²") is not a number, not a crash.
printf '%s\trid\tcode\tm\t1\t1\t1\t0\t0\t0\t1s\t0\t/x\tzai\tok\t5s\tprojA\t\t500\t\t50\t\n%s\trid\tcode\tm\t1\t1\t1\t0\t0\t0\t1s\t0\t/x\tzai\tok\t5s\tprojA\t\t\xc2\xb2\t\t50\t\n' "$T" "$T" > "$TMP/tok2.log"
md0="$("$TOOL" --log "$TMP/tok2.log" --markdown 2>&1)"
[ "$(cell glm 10)" = "-" ] && pass "CACHE% is - when no call reported a cache figure" || bad "CACHE% unreported: [$(cell glm 10)] $md0"
[ "$(cell glm 11)" = "600" ] && pass "a non-ASCII digit is unmeasured, the rest of the report stands" || bad "TOKENS with odd digit: [$(cell glm 11)] $md0"
md0="$("$TOOL" --log "$TMP/tok.log" --markdown 2>&1)"
[ "$(cell qwen 12)" = "2500.0" ] && pass "FIND/1M leaves out findings of reviews that reported no usage" || bad "FIND/1M: [$(cell qwen 12)]"

# Columns 23-25 (2026-10-24). Bug caught: OpenRouter's billed cost left out for a failed call (it was billed), a
# lane with no cost column shown as $0 instead of "-", or the hosts not counted per host.
orrow() { # outcome host cost
  printf '%s\trid\tcode\tm/x\t1\t1\t0\t0\t0\t0\t1s\t0\t/x\topenrouter-mini\t%s\t5s\tprojA\t\t10\t\t5\t\t%s\t%s\tgen-1\n' "$T" "$1" "$2" "$3"
}
{ orrow ok Parasail 0.0125; orrow empty GMICloud 0.0025; orrow ok Parasail ''; tokrow ok 1 10 0 5; } > "$TMP/or.log"
md0="$("$TOOL" --log "$TMP/or.log" --markdown 2>&1)"
[ "$(cell openrouter-mini 13)" = '\$0.0150' ] && pass "COST sums cost_usd over every row, the failed call included" || bad "COST: [$(cell openrouter-mini 13)] $md0"
[ "$(cell openrouter-mini 14)" = "\`Parasail 2, GMICloud 1\`" ] && pass "HOSTS counts each upstream host" || bad "HOSTS: [$(cell openrouter-mini 14)]"
[ "$(cell qwen 13)" = "-" ] && pass "a lane without cost_usd shows -, never \$0" || bad "COST non-OR: [$(cell qwen 13)]"
# Bug caught: a lane of fractional-cent calls printed as $0.0000 ("free"), and an out-of-range cost summed to $inf.
{ orrow ok Parasail 0.00000276; orrow ok Parasail 1e999; } > "$TMP/or2.log"
md0="$("$TOOL" --log "$TMP/or2.log" --markdown 2>&1)"
[ "$(cell openrouter-mini 13)" = '\$2.8e-06' ] && pass "a sub-cent lane total keeps its digits; a non-finite cost is ignored" || bad "COST tiny: [$(cell openrouter-mini 13)] $md0"

# Lane family names (Task 8). The old log rows stay as written; the table reads them as the canonical lane.
# merge-old-new — bug caught: one lane's runs and cost split across two rows (an `agy` row and a `gemini` row).
# Fixed dates, not the wall clock: the retirement cutoff decides which group a gemini row belongs to.
FIX=2026-11-01T00:00:00Z
gemrow() { # date lane cost
  printf '%s\trid\tcode\tgemini-m\t1\t1\t2\t0\t0\t0\t1s\t0\t/x\t%s\tok\t5s\tprojA\t\t10\t\t5\t\t\t%s\tgen-1\n' "$1" "$2" "$3" >> "$4"
}
gemrow "$FIX" agy 0.0125 "$TMP/merge.log"
gemrow "$FIX" gemini 0.0175 "$TMP/merge.log"
md0="$("$TOOL" --log "$TMP/merge.log" --since 2026-10-01 --markdown 2>&1)"
[ "$(cell gemini 4)" = "2" ] && [ "$(cell gemini 3)" = "Google Antigravity" ] && pass "merge-old-new: an agy row and a gemini row are one gemini group, runs 2" \
  || bad "merge-old-new: RUNS [$(cell gemini 4)] PAYS [$(cell gemini 3)] $md0"
[ "$(cell gemini 13)" = '\$0.0300' ] && pass "merge-old-new: the cost of both rows is summed in the one group" \
  || bad "merge-old-new: COST [$(cell gemini 13)] $md0"
case "$md0" in *'| `agy` |'*) bad "merge-old-new: the old name agy still has its own row" ;; *) pass "merge-old-new: no row is left under the old name" ;; esac
# retired-cli-split — catches gemini rows of the retired CLI merging into the Antigravity lane.
gemrow 2026-07-01T00:00:00Z gemini 0.0100 "$TMP/retired.log"
cat "$TMP/merge.log" >> "$TMP/retired.log"
md0="$("$TOOL" --log "$TMP/retired.log" --since 2026-06-01 --markdown 2>&1)"
[ "$(cell gemini-cli-retired 4)" = "1" ] && [ "$(cell gemini 4)" = "2" ] \
  && [ "$(cell gemini-cli-retired 3)" = "Google Gemini API (retired CLI)" ] \
  && pass "retired-cli-split: a gemini row before 2026-08-05 is its own group, its PAYS cell says retired CLI" \
  || bad "retired-cli-split: retired [$(cell gemini-cli-retired 4)] gemini [$(cell gemini 4)] $md0"
rfoot="$("$TOOL" --log "$TMP/retired.log" --since 2026-06-01 2>&1 | awk 'index($0, "[gemini-cli-retired]")')"
[ "$rfoot" = "  Google Gemini API (retired CLI)  [gemini-cli-retired]  this vendor has no usage page we know of" ] \
  && pass "retired-cli-split: the billing footer line bills the retired group as the retired CLI" \
  || bad "retired-cli-split: footer line [$rfoot]"
# route-billing — bug caught: a lane named after its model (deepseek, mimo, ling, glm) was billed "unknown".
: > "$TMP/route.log"
for l in deepseek mimo ling glm gpt-terra cursor-agent; do
  printf '%s\trid\tcode\tm\t1\t1\t1\t0\t0\t0\t1s\t0\t/x\t%s\tok\t5s\tprojA\n' "$T" "$l" >> "$TMP/route.log"
done
md0="$("$TOOL" --log "$TMP/route.log" --markdown 2>&1)"
route_bad=""
for pair in deepseek:BytePlus\ ModelArk mimo:OpenRouter ling:OpenRouter glm:Z.ai gpt-terra:OpenAI cursor-agent:Cursor; do
  [ "$(cell "${pair%%:*}" 3)" = "${pair#*:}" ] || route_bad="$route_bad ${pair%%:*}=[$(cell "${pair%%:*}" 3)]"
done
[ -z "$route_bad" ] && pass "route-billing: deepseek, mimo, ling, glm, gpt-terra and cursor-agent are billed by their route" \
  || bad "route-billing:$route_bad"
# missing-table-fails-loud — bug caught: stats run without zuvo_lanes.py beside it died in a traceback (or, worse,
# silently counted old and new names apart).
mkdir -p "$TMP/nolanes"; cp "$TOOL" "$TMP/nolanes/adversarial-stats"
nl_rc=0; "$TMP/nolanes/adversarial-stats" --log "$LOG" > "$TMP/nl.out" 2> "$TMP/nl.err" || nl_rc=$?
if [ "$nl_rc" = 1 ] && grep -qF "zuvo_lanes.py missing — reinstall" "$TMP/nl.err" && ! grep -q Traceback "$TMP/nl.err"; then
  pass "missing-table-fails-loud: no zuvo_lanes.py beside the script exits 1 with the reinstall message"
else bad "missing-table-fails-loud: rc=$nl_rc stderr: $(head -c 300 "$TMP/nl.err")"; fi

# Contracts: the column indices name the writer's fields; the docs table carries every BILLING vendor.
# The writer's LOG_HEADER is in a module: hand python the program as one text (driver + modules).
. "$ROOT/tests/lib/adversarial-driver.sh"
adv_driver_source "$ROOT/scripts/adversarial-review.sh" > "$TMP/driver-source.sh" \
  || bad "the program text could not be assembled (reason above) — the LOG_HEADER contract below has nothing to read"
contract="$(python3 - "$TOOL" "$TMP/driver-source.sh" "$ROOT/docs/adversarial-providers.md" <<'PY'
import re, runpy, sys
g = runpy.run_path(sys.argv[1], run_name="adversarial_stats_test")
src = open(sys.argv[2]).read()
# The program is driver + modules as one text: the writer's header must be defined exactly once in it,
# or "the first match" could be a copy that is not the one the run log is written with.
n_headers = len(re.findall(r'LOG_HEADER=\$\(printf ', src))
m = re.search(r'LOG_HEADER=\$\(printf [^\n]*\\\n((?:\s*"[^\n]*\n)+)', src) if n_headers == 1 else None
fields = re.findall(r'"([a-z_]+)"', m.group(1)) if m else []
want = {"C_DATE": "date", "C_MODEL": "model", "C_FIND": "findings", "C_CRIT": "critical", "C_DUR": "duration",
        "C_PROVIDER": "provider", "C_OUTCOME": "outcome", "C_PDUR": "provider_duration", "C_PROJECT": "project",
        "C_TIN": "tokens_in", "C_TCACHED": "tokens_cached", "C_TOUT": "tokens_out", "C_TREASON": "tokens_reasoning",
        "C_SERVED": "served_by", "C_COST": "cost_usd", "C_GEN": "gen_id"}
bad = ["%s=%s is %r" % (k, g[k], fields[g[k]] if g[k] < len(fields) else None) for k, v in want.items()
       if g[k] >= len(fields) or fields[g[k]] != v]
docs = open(sys.argv[3]).read()
for prefix, vendor, url in g["BILLING"]:
    if vendor not in docs or (url and url not in docs):
        bad.append("docs lack %s %s" % (vendor, url or ""))
print("OK" if fields and not bad else "; ".join(bad) or ("LOG_HEADER is defined %d times in the program, not once" % n_headers if n_headers != 1 else "no LOG_HEADER found"))
PY
)"
[ "$contract" = "OK" ] && pass "column indices match the writer's LOG_HEADER and the docs list every BILLING vendor" \
  || bad "contract: $contract"

# Bug caught: a lane on cooldown is invisible in the usage table (it has no rows while skipped), so the owner
# could not tell a cooled lane from an idle one. The same rule as the driver: 2 strikes, 30 min doubling, 4 h cap.
NOWS=$(date +%s)
printf 'cool-lane\tm1\t2\t%s\tempty\nover-lane\tm2\t2\t%s\ttimeout\nlong-lane\tm3\t4\t%s\tempty\nprobed-lane\tm4\t3\t%s\tprobe-ok\nfine-lane\tm5\t1\t%s\tempty\n' \
  "$NOWS" "$(( NOWS - 1900 ))" "$(( NOWS - 5400 ))" "$NOWS" "$NOWS" > "$TMP/health.tsv"
cd_out="$(env -u ZUVO_ADV_NO_COOLDOWN -u ZUVO_ADV_COOLDOWN_OFF -u ZUVO_ADV_COOLDOWN_BASE -u ZUVO_ADV_COOLDOWN_MAX \
  -u ZUVO_ADV_COOLDOWN_THRESHOLD "$TOOL" --log "$LOG" --health "$TMP/health.tsv" 2>&1)"
case "$cd_out" in *"cool-lane [m1]: cooldown until "*"(2 x empty)"*) pass "a fresh cooldown is listed with its end and reason" ;;
  *) bad "cooling lane not listed: $cd_out" ;; esac
case "$cd_out" in *"over-lane [m2]: cooldown over"*) pass "an expired one says it is re-probed next" ;; *) bad "expired lane: $cd_out" ;; esac
case "$cd_out" in *"long-lane [m3]: cooldown until "*) pass "4 strikes: the doubled (2 h) window still holds after 90 min" ;; *) bad "doubling: $cd_out" ;; esac
case "$cd_out" in *"probed-lane [m4]: re-probe answered"*) pass "a probe-ok row is shown running" ;; *) bad "probe-ok: $cd_out" ;; esac
case "$cd_out" in *fine-lane*) bad "a lane below the threshold is listed" ;; *) pass "a lane below the threshold is not listed" ;; esac

# Bug caught: the report keyed the ledger on raw lane names, so after the rename it disagreed with the driver —
# an old-name row and a new-name row listed as two lanes (or the older one shown), ZUVO_ADV_COOLDOWN_OFF=agy not
# exempting gemini, and the retired gemini CLI's row shown as a lane the driver never cools.
printf 'agy\tm6\t2\t%s\tempty\ngemini\tm6\t3\t%s\tempty\ngemini\tm7\t5\t1785000000\tauth\nzai\tm8\t2\t%s\tempty\n' \
  "$NOWS" "$(( NOWS - 7200 ))" "$NOWS" > "$TMP/health-alias.tsv"
al_out="$(env -u ZUVO_ADV_NO_COOLDOWN -u ZUVO_ADV_COOLDOWN_BASE -u ZUVO_ADV_COOLDOWN_MAX -u ZUVO_ADV_COOLDOWN_THRESHOLD \
  ZUVO_ADV_COOLDOWN_OFF= "$TOOL" --log "$LOG" --health "$TMP/health-alias.tsv" 2>&1)"
al_lines="$(printf '%s\n' "$al_out" | grep -cE '^ *(agy|gemini) \[m6\]' || true)"
case "$al_out" in *"gemini [m6]: cooldown until "*"(2 x empty)"*) [ "$al_lines" = 1 ] \
    && pass "an old-name and a new-name row are one lane, the newest row shown under the new name" \
    || bad "alias rows listed $al_lines times: $al_out" ;;
  *) bad "merged alias row: $al_out" ;; esac
case "$al_out" in *"m7"*) bad "the retired gemini CLI's row is listed: $al_out" ;; *) pass "the retired gemini CLI's row is not a lane" ;; esac
off_out="$(env -u ZUVO_ADV_NO_COOLDOWN -u ZUVO_ADV_COOLDOWN_BASE -u ZUVO_ADV_COOLDOWN_MAX -u ZUVO_ADV_COOLDOWN_THRESHOLD \
  ZUVO_ADV_COOLDOWN_OFF="agy,glm" "$TOOL" --log "$LOG" --health "$TMP/health-alias.tsv" 2>&1)"
case "$off_out" in *"gemini [m6]"*|*"glm [m8]"*|*"zai [m8]"*) bad "ZUVO_ADV_COOLDOWN_OFF by old/new names ignored: $off_out" ;;
  *) pass "ZUVO_ADV_COOLDOWN_OFF exempts a lane by either of its names" ;; esac

printf 'RESULT: PASS=%d FAIL=%d\n' "$npass" "$nfail"   # the verdict line mutation runners read
exit "$fail"
