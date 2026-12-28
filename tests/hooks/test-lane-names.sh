#!/usr/bin/env bash
# Contract for the lane-name tables: scripts/lib/adversarial-providers.sh (LANE_ALIASES, LANE_ROUTES,
# lane_canon, lanes_canon, lane_route, lane_history_canon) and its Python mirror
# scripts/zuvo-home/zuvo_lanes.py. Lanes are named after their models; old names stay accepted forever.
#
# bash 3.2-compatible (macOS default).
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
MOD="$ROOT/scripts/lib/adversarial-providers.sh"
PYDIR="$ROOT/scripts/zuvo-home"
fail=0; npass=0; nfail=0
pass() { printf 'PASS: %s\n' "$1"; npass=$((npass + 1)); }
bad()  { printf 'FAIL: %s\n' "$1"; fail=1; nfail=$((nfail + 1)); }
eq()   { if [ "$2" = "$3" ]; then pass "$1"; else bad "$1 — got [$2], want [$3]"; fi; }

command -v python3 >/dev/null 2>&1 || { echo "SKIP: python3 not available"; exit 0; }

# The module defines functions when sourced; its tables are plain data strings.
# shellcheck disable=SC1090
source "$MOD" 2>/dev/null
if ! type lane_canon >/dev/null 2>&1; then
  bad "lane_canon is not defined by $MOD"
  printf 'RESULT: PASS=%d FAIL=%d\n' "$npass" "$nfail"; exit 1
fi

# py <python statement(s)> [argv...] — runs with the Python mirror importable as `z`; argv arrive as sys.argv[2:].
py() { python3 -I -c "import sys; sys.path.insert(0, sys.argv[1]); import zuvo_lanes as z; $1" "$PYDIR" "${@:2}"; }

# (a) Bug caught: the two tables drift, so Bill/stats group lanes differently from the driver.
table_from_module() { sed -n "s/^$1=\"\\(.*\\)\"\$/\\1/p" "$MOD" | head -1; }
for t in ALIASES ROUTES; do
  b="$(table_from_module "LANE_$t" | tr ' ' '\n' | LC_ALL=C sort | tr '\n' ' ')"
  p="$(py "print('\\n'.join(f'{k}={v}' for k, v in z.$t.items()))" 2>&1 | LC_ALL=C sort | tr '\n' ' ')"
  eq "(a) $t: bash table equals the Python mirror" "$p" "$b"
done
# Bug caught: the cutoffs drift, so Python readers file a gemini row under the retired CLI that the driver does not.
eq "(a) gemini CLI cutoff: bash date equals the Python mirror" "$(py "print(z.GEMINI_CLI_RETIRED_BEFORE)" 2>&1)" "${LANE_GEMINI_CLI_CUTOFF_DATE:-unset}"

# (b) Bug caught: an alias collides with a canonical name, or an old name maps to a chain (a -> b -> c),
# so the same lane is counted under two names.
while IFS='=' read -r old new; do
  [ -n "$old" ] || continue
  eq "(b) lane_canon $old" "$(lane_canon "$old")" "$new"
  eq "(b) lane_canon is idempotent on $new (no chain)" "$(lane_canon "$new")" "$new"
  eq "(b) python canon $old" "$(py "print(z.canon(sys.argv[2]))" "$old")" "$new"
done <<'PAIRS'
agy=gemini
codex-5.3=gpt-terra
codex-5.4=gpt-luna
byteplus-alt=deepseek
zai=glm
openrouter-alt=mimo
openrouter-3=ling
PAIRS
# Bug caught: chains hidden from the fixed fixture: every value of the real table is checked.
for pair in $LANE_ALIASES; do
  eq "(b) alias value ${pair#*=} is canonical (no chain)" "$(lane_canon "${pair#*=}")" "${pair#*=}"
done
# Bug caught: two old names mapped to one lane — lane_env_suffix takes the FIRST alias of a lane, so the second
# name's ZUVO_MODEL_* pin silently stops steering it.
eq "(b) every alias names a different lane" \
  "$(printf '%s\n' $LANE_ALIASES | sed 's/.*=//' | LC_ALL=C sort | uniq -d | tr '\n' ' ')" ""
# Bug caught: a name that is not a lane (gemini-api is refused elsewhere; mock-* is the test harness) gets rewritten.
for n in gemini-api mock-gemini mock-success kimi qwen muse claude openai-api cursor-agent some-unknown; do
  eq "(b) lane_canon passes $n through" "$(lane_canon "$n")" "$n"
done
eq "(b) mock-* routes to mock" "$(lane_route mock-success)" "mock"
eq "(b) python mock-* routes to mock" "$(py "print(z.route('mock-success'))")" "mock"
eq "(b) unknown name routes to itself" "$(lane_route gemini-api)" "gemini-api"
eq "(b) route works on an OLD name" "$(lane_route codex-5.3)" "codex"

# (c) Bug caught: a lane with a wrong or missing route (glm=codex) skips or misapplies the plan-host guard.
# Every LANE_ROUTES key is listed, so a new lane without an expectation here fails the coverage check.
EXPECTED_ROUTES="gpt-terra=codex gpt-luna=codex gemini=agy byteplus=byteplus deepseek=byteplus byteplus-3=byteplus glm=zai
openrouter=openrouter mimo=openrouter ling=openrouter openrouter-4=openrouter openrouter-mini=openrouter openrouter-5=openrouter"
eq "(c) expected routes cover every LANE_ROUTES key" \
  "$(printf '%s\n' $EXPECTED_ROUTES | LC_ALL=C sort | tr '\n' ' ')" \
  "$(table_from_module LANE_ROUTES | tr ' ' '\n' | LC_ALL=C sort | tr '\n' ' ')"
for pair in $EXPECTED_ROUTES; do
  eq "(c) lane_route ${pair%%=*}" "$(lane_route "${pair%%=*}")" "${pair#*=}"
  eq "(c) python route ${pair%%=*}" "$(py "print(z.route(sys.argv[2]))" "${pair%%=*}")" "${pair#*=}"
done
# Bug caught: an OLD route-sensitive name falls back to its own name and skips the guard.
for pair in agy=agy codex-5.3=codex codex-5.4=codex byteplus-alt=byteplus zai=zai openrouter-alt=openrouter openrouter-3=openrouter; do
  eq "(c) lane_route old name ${pair%%=*}" "$(lane_route "${pair%%=*}")" "${pair#*=}"
done

# (d) Bug caught: an unquoted word list in the canonicalizer globs "*" against the cwd.
# Both temp dirs under ONE trap: a second `trap … EXIT` would replace this one and leak $tmp.
tmp="$(mktemp -d)"; PT="$(mktemp -d "${TMPDIR:-/tmp}/lane-names-p.XXXXXX")"; trap 'rm -rf "$tmp" "$PT"' EXIT
cd "$tmp" && : > agyX
eq "(d) lanes_canon does not glob" "$(lanes_canon "agy *")" "gemini *"
eq "(d) lanes_canon maps a whole list in order" "$(lanes_canon "agy kimi codex-5.3 zai")" "gemini kimi gpt-terra glm"
lanes_canon "agy *" >/dev/null
case $- in *f*) bad "(d) lanes_canon left noglob set on the caller" ;; *) pass "(d) lanes_canon restores globbing" ;; esac
# Bug caught: the restore turns globbing ON for a caller that had it off.
set -f; lanes_canon "agy" >/dev/null; _lane_kv "$LANE_ALIASES" agy >/dev/null
case $- in *f*) pass "(d) set -f stays on when the caller had it on" ;; *) bad "(d) lanes_canon/_lane_kv turned noglob off for the caller" ;; esac
set +f

# history_canon. Bug caught: gemini rows before the cutoff belong to the retired CLI and must not be
# merged into the lane that carries the name now.
eq "history_canon: old gemini row is the retired CLI" "$(lane_history_canon gemini 2026-07-01T00:00:00Z)" "gemini-cli-retired"
eq "history_canon: gemini on 2026-08-05 is the lane" "$(lane_history_canon gemini 2026-08-05T00:00:00Z)" "gemini"
eq "history_canon: agy row after the cutoff" "$(lane_history_canon agy 2026-11-01T00:00:00Z)" "gemini"
eq "history_canon: agy row before the cutoff still agy->gemini" "$(lane_history_canon agy 2026-07-01T00:00:00Z)" "gemini"
eq "history_canon: other old names map" "$(lane_history_canon zai 2026-07-01T00:00:00Z)" "glm"
eq "python history_canon: old gemini row" "$(py "print(z.history_canon('gemini','2026-07-01T00:00:00Z'))")" "gemini-cli-retired"
eq "python history_canon: gemini on cutoff day" "$(py "print(z.history_canon('gemini','2026-08-05T00:00:00Z'))")" "gemini"
eq "python history_canon: agy" "$(py "print(z.history_canon('agy','2026-11-01T00:00:00Z'))")" "gemini"
# awk_hist <lane> <date> — the awk reader's verdict (LANE_AWK, used by the ledger and the findings-log readers).
# LC_ALL=C as in every product caller: in a UTF-8 locale macOS awk aborts on the full-width digits below.
awk_hist() { LC_ALL=C awk -v aliases="$LANE_ALIASES" "$LANE_AWK"' BEGIN { hl_init(); print lane_hist_date(ARGV[1], ARGV[2]); exit }' "$1" "$2"; }
# Bug caught: a missing or garbage date crashes the reader or lands in the retired bucket — in any of the three
# readers (bash, Python, awk), which must agree on every row.
for d in "" "garbage" "0000" "2026-7-1" "2026-13-01" "2026-00-10" "2026-07-01X" "２０２６-07-01"; do
  eq "history_canon: gemini with date [$d] counts as the lane" "$(lane_history_canon gemini "$d")" "gemini"
  eq "python history_canon: gemini with date [$d] counts as the lane" "$(py "print(z.history_canon('gemini', sys.argv[2]))" "$d")" "gemini"
  eq "awk lane_hist_date: gemini with date [$d] counts as the lane" "$(awk_hist gemini "$d")" "gemini"
done
# Bug caught: a valid timestamp in the usual form is not recognised, so retired-CLI rows merge into the lane.
for d in "2026-07-01T00:00:00Z" "2026-07-01 12:00:00" "2026-07-01" "2026-02-30"; do
  eq "history_canon: gemini dated [$d] is the retired CLI" "$(lane_history_canon gemini "$d")" "gemini-cli-retired"
  eq "python history_canon: gemini dated [$d] is the retired CLI" "$(py "print(z.history_canon('gemini', sys.argv[2]))" "$d")" "gemini-cli-retired"
  eq "awk lane_hist_date: gemini dated [$d] is the retired CLI" "$(awk_hist gemini "$d")" "gemini-cli-retired"
done
eq "awk lane_hist_date: gemini on the cutoff day is the lane" "$(awk_hist gemini 2026-08-05T00:00:00Z)" "gemini"
eq "awk lane_hist_date: agy before the cutoff is the lane" "$(awk_hist agy 2026-07-01)" "gemini"
# Only the raw name `gemini` is the retired CLI: the old name agy stays the lane (deliberate).
eq "history_canon: agy before the cutoff is the lane, never the retired CLI" "$(lane_history_canon agy 2026-07-01)" "gemini"
eq "python history_canon: agy before the cutoff is the lane" "$(py "print(z.history_canon('agy', '2026-07-01'))")" "gemini"
# Bug caught: shopt nocasematch makes a lane compare case-insensitively (AGY would become gemini).
shopt -s nocasematch
eq "nocasematch: lane_canon AGY stays AGY" "$(lane_canon AGY)" "AGY"
eq "nocasematch: lane_route MOCK-x is not the harness" "$(lane_route MOCK-x)" "MOCK-x"
eq "nocasematch: a lowercase t is not a date separator" "$(lane_history_canon gemini 2026-07-01t00)" "gemini"
eq "nocasematch: dated gemini still retired" "$(lane_history_canon gemini 2026-07-01T00:00:00Z)" "gemini-cli-retired"
shopt -q nocasematch && pass "nocasematch is restored to the caller's setting" || bad "nocasematch was switched off for the caller"
shopt -u nocasematch
eq "python history_canon: zai" "$(py "print(z.history_canon('zai','2026-07-01T00:00:00Z'))")" "glm"

# Bug caught: a blind-audit host whose lane spelling is missing from the route table lost its vendor, so the host
# audited its own work. Route first, the old name globs as the fallback.
eq "host vendor: gpt-terra (route codex)" "$(_ar_host_vendor gpt-terra)" "codex"
eq "host vendor: an unmapped codex-* spelling is still codex" "$(_ar_host_vendor codex-9.9)" "codex"
eq "host vendor: agy gemini is antigravity" "$(_ar_host_vendor 'agy gemini')" "antigravity"
eq "host vendor: qwen openrouter is qwen" "$(_ar_host_vendor 'qwen openrouter')" "qwen"
eq "host vendor: an unknown host has none" "$(_ar_host_vendor nobody)" ""

# (p) Bug caught: the --provider allowlist (derived from LANES_DIRECT and LANE_ROUTES) losing a lane, accepting a
# non-lane word, a glob or several words, or no longer naming gemini-api as removed. The table is the set the
# hand-written allowlist accepted before it was derived.
printf 'diff --git a/x b/x\n@@ -1 +1 @@\n-a\n+b\n' > "$PT/diff"
# provider_verdict <name> — from a --dry-run with --provider <name>: `accepted <lane>` only on exit 0 with the dry
# run's `Providers:` line (the lane that would run); `removed` / `unknown` only on exit 2 with that refusal;
# anything else is `other (exit N)`, which no expectation below matches.
provider_verdict() {
  local e rc=0 p
  e="$(env -i HOME="$PT" ZUVO_HOME="$PT/.zuvo" TMPDIR="$PT" PATH="$PATH" \
    bash "$ROOT/scripts/adversarial-review.sh" --provider "$1" --dry-run < "$PT/diff" 2>&1 >/dev/null)" || rc=$?
  p="$(printf '%s\n' "$e" | sed -n 's/^Providers: //p' | head -1)"
  if [ "$rc" -eq 0 ] && [ -n "$p" ]; then echo "accepted $p"
  elif [ "$rc" -eq 2 ] && printf '%s\n' "$e" | grep -q "^ERROR: provider '.*' was removed"; then echo removed
  elif [ "$rc" -eq 2 ] && printf '%s\n' "$e" | grep -q "^ERROR: unknown provider '"; then echo unknown
  else echo "other (exit $rc)"; fi
}
for n in gpt-terra gpt-luna gemini cursor-agent kimi kimi-api codestral claude muse qwen openai-api anthropic-api \
         openrouter mimo ling openrouter-4 openrouter-mini openrouter-5 byteplus deepseek byteplus-3 glm \
         agy codex-5.3 codex-5.4 byteplus-alt zai openrouter-alt openrouter-3; do
  eq "(p) --provider $n is accepted as $(lane_canon "$n")" "$(provider_verdict "$n")" "accepted $(lane_canon "$n")"
done
eq "(p) --provider gemini-api is refused as removed" "$(provider_verdict gemini-api)" removed
# A glob, a prefix and a second word are not a lane; nor is a harness mock followed by one.
for n in codex gpt gem nope "gemini nope" '*' 'g*' 'gemini*' "mock-success x"; do
  eq "(p) --provider '$n' is refused as unknown" "$(provider_verdict "$n")" unknown
done
eq "(p) --provider mock-success (the harness namespace) is accepted" "$(provider_verdict mock-success)" "accepted mock-success"
# Bug caught: lanes_filter keep matching a single word by containment or as a pattern.
eq "(p) lanes_filter keep: a prefix of a lane is not the lane" "$(lanes_filter keep "$(lanes_known)" gem)" ""
eq "(p) lanes_filter keep: a glob is not every lane" "$(lanes_filter keep "$(lanes_known)" 'g*')" ""
eq "(p) lanes_filter keep: a whole lane name is kept once" "$(lanes_filter keep "$(lanes_known)" gemini)" "gemini"

# (q) Bug caught: shopt nocasematch in the caller merging GEMINI with gemini (two words, one lane).
shopt -s nocasematch
eq "(q) lanes_uniq under nocasematch keeps words that differ only by case" "$(lanes_uniq "Gemini gemini GEMINI gemini")" "Gemini gemini GEMINI"
eq "(q) lanes_filter under nocasematch is case-exact" "$(lanes_filter keep "GEMINI gemini" gemini)" "gemini"
shopt -u nocasematch

# (r) Bug caught: a lane added to LANES_DIRECT without a model or a dispatch arm (it is accepted, then fails as
# "all providers failed"), or a dispatch arm the allowlist does not name (unreachable by --provider).
DISP="$ROOT/scripts/lib/adversarial-dispatch.sh"
# arms <file> <function> <indent> — the case-arm labels at exactly <indent> spaces inside <function>.
arms() {
  awk -v fn="$2" -v ind="$3" '
    $0 ~ "^" fn "\\(\\)" { in_fn = 1; next }
    in_fn && /^}/ { exit }
    in_fn { pad = ""; for (i = 0; i < ind; i++) pad = pad " "
            if (index($0, pad) == 1 && substr($0, ind + 1, 1) != " " && match(substr($0, ind + 1), /^[a-z0-9*-]+\)/))
              print substr($0, ind + 1, RLENGTH - 1) }' "$1"
}
model_arms=" $(arms "$MOD" lane_model 4 | tr '\n' ' ') "
name_arms=" $(arms "$DISP" _dispatch_provider_inner 4 | tr '\n' ' ') "
route_arms=" $(arms "$DISP" _dispatch_provider_inner 8 | tr '\n' ' ') "
case "$name_arms" in *" gpt-terra "*) pass "(r) premise: the dispatch arms were read" ;; *) bad "(r) premise: no dispatch arms read [$name_arms]" ;; esac
case "$route_arms" in *" byteplus "*) pass "(r) premise: the route arms were read" ;; *) bad "(r) premise: no route arms read [$route_arms]" ;; esac
for l in $LANES_DIRECT; do
  case "$model_arms" in *" $l "*) pass "(r) LANES_DIRECT $l has a lane_model arm" ;; *) bad "(r) LANES_DIRECT $l has no lane_model arm" ;; esac
  case "$name_arms" in *" $l "*) pass "(r) LANES_DIRECT $l has a dispatch arm" ;; *) bad "(r) LANES_DIRECT $l has no dispatch arm" ;; esac
done
for w in $LANE_ROUTES; do
  k="${w%%=*}"; r="${w#*=}"
  case "$model_arms" in *" $k "*) pass "(r) LANE_ROUTES $k has a lane_model arm" ;; *) bad "(r) LANE_ROUTES $k has no lane_model arm" ;; esac
  case "$name_arms$route_arms" in *" $k "*|*" $r "*) pass "(r) LANE_ROUTES $k is dispatched (by name or route $r)" ;;
    *) bad "(r) LANE_ROUTES $k: neither it nor its route $r has a dispatch arm" ;; esac
done
known=" $(lanes_known) "
set -f   # the arms hold `*` and `mock-*`, and the cwd holds files
for a in $name_arms; do
  case "$a" in mock-\*|\*) continue ;; esac
  case "$known" in *" $a "*) pass "(r) dispatch arm $a is a known lane" ;; *) bad "(r) dispatch arm $a is in neither LANES_DIRECT nor LANE_ROUTES" ;; esac
done
set +f

# (s) Bug caught: a lane added to LANE_ROUTES/LANES_DIRECT but not to the hand-written lists other readers keep —
# the blind-audit panel (isolation, vendor exclusion), the reviewer preflight's binary map, the stats billing table.
# The lane then runs un-isolated or self-reviews its own vendor, gets no canary, or bills as "unknown".
# shellcheck disable=SC1090
source "$ROOT/scripts/lib/blind-audit-panel.sh" 2>/dev/null
# shellcheck disable=SC1090
pf_src="$(awk '/^pf_map_lane\(\) \{/,/^}/' "$ROOT/scripts/reviewer-preflight.sh")"
eval "$pf_src"
type bap_vendor_excluded >/dev/null 2>&1 && type pf_map_lane >/dev/null 2>&1 \
  && pass "(s) premise: the panel and preflight functions were loaded" || bad "(s) premise: bap_vendor_excluded/pf_map_lane not loaded"
iso=" ${_BAP_ISOLATED:-} "
for w in $LANE_ROUTES; do
  k="${w%%=*}"; r="${w#*=}"
  case "$r" in
    openrouter|byteplus)
      case "$iso" in *" $k "*) pass "(s) $k (route $r) is in the blind-audit isolated list" ;; *) bad "(s) $k (route $r) is missing from _BAP_ISOLATED" ;; esac
      case " $(bap_vendor_excluded "$r") " in *" $k "*) pass "(s) a $r host excludes $k" ;; *) bad "(s) a $r host does not exclude $k — same-vendor review" ;; esac ;;
    codex|agy)
      eq "(s) preflight maps $k to the $r binary" "$(pf_map_lane "$k")" "$r" ;;
  esac
done
billing_unknown="$(python3 -I - "$ROOT/scripts/zuvo-home/adversarial-stats" $LANE_ROUTES $LANES_DIRECT <<'PY' 2>&1
import importlib.machinery, importlib.util, sys
path = sys.argv[1]
loader = importlib.machinery.SourceFileLoader("adversarial_stats", path)
spec = importlib.util.spec_from_loader("adversarial_stats", loader)
m = importlib.util.module_from_spec(spec); loader.exec_module(m)
print(" ".join(l for l in (a.split("=")[0] for a in sys.argv[2:]) if m.billing_for(l)[0] == "unknown"))
PY
)"
eq "(s) every lane has a billing vendor in adversarial-stats" "$billing_unknown" ""

printf 'RESULT: PASS=%d FAIL=%d\n' "$npass" "$nfail"
exit "$fail"
