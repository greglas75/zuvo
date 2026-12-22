#!/usr/bin/env bash
# --exclude was a SCALAR, and that broke two independent things at once.
#
# 1. Repeated flags overwrote each other. `--exclude agy --exclude kimi` excluded only
#    kimi, so a rotation pass came back to a provider it had already used and burned a
#    full adversarial chunk producing findings the previous pass had produced. Reported
#    from a field run on 2026-08-11 ("pass 2 przypadkiem wrócił na kimi").
#
# 2. Worse, and not what was reported: the host auto-exclusion at ~line 1035 was guarded
#    by `-z "$EXCLUDE_PROVIDER"`, so passing --exclude for ANY unrelated reason turned
#    self-review prevention OFF. On a Cursor host, `--exclude kimi` left `cursor-agent`
#    in the provider list and Cursor audited its own output — silently, with no degraded
#    status anywhere in the report. Host exclusion is a safety property; a user flag
#    about rotation must not displace it.
#
# Both collapse to: a set was being modelled as a scalar. These cases pin the set.
set -u

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
ADV="$ROOT/scripts/adversarial-review.sh"
fail=0
pass() { printf 'PASS: %s\n' "$1"; }
bad()  { printf 'FAIL: %s\n' "$1"; fail=1; }

[ -x "$ADV" ] || { bad "adversarial-review.sh missing or not executable"; echo "SOME FAILED"; exit 1; }

# Every probe is a dry run (no client is ever called) over the TEST HARNESS's lanes, in a sandboxed HOME
# with every host signal cleared, so no case depends on the CLIs this machine has (on the farm or CI, fewer
# than two would turn each runtime case into a skip). The input is a real diff: the driver refuses a payload
# with no diff hunk (exit 5) and then prints no Providers line at all.
XS_DIFF='diff --git a/x.js b/x.js
--- a/x.js
+++ b/x.js
@@ -1 +1 @@
-const x = 1;
+const x = 2;
'
XS_T="$(mktemp -d)" || { bad "mktemp -d failed"; echo "SOME FAILED"; exit 1; }
trap 'rm -rf "$XS_T"' EXIT
mkdir -p "$XS_T/home/.zuvo" "$XS_T/tmp"
XS_LANES="gpt-terra cursor-agent gemini kimi claude"
# probe <tag> [VAR=value…] -- <driver args…> — a dry run from the CWD; output in $XS_T/<tag>.out; prints
# the exit code. The fan-out cap is lifted: since 0982d1d it SAMPLES lanes at random, and a dry run
# calls nothing, so every probe must see the whole set. XS_LIVE=1: no --dry-run — a real run that would
# dispatch, used only with spy lanes on PATH (case 6); ZUVO_CODEX_BIN/ZUVO_CLAUDE_BIN are cleared so no
# client can be resolved past PATH. XS_SINGLE=1: no --multi, for a probe that names one lane.
probe() {
  local tag="$1" rc=0 envs=() how=--dry-run multi=--multi; shift
  [ -z "${XS_LIVE:-}" ] || how=""
  [ -z "${XS_SINGLE:-}" ] || multi=""
  while [ $# -gt 0 ] && [ "$1" != "--" ]; do envs+=("$1"); shift; done
  [ $# -gt 0 ] && shift
  printf '%s' "$XS_DIFF" | env -u CLAUDECODE -u ANTIGRAVITY_SESSION_ID -u VSCODE_GIT_ASKPASS_MAIN -u QWEN_CODE \
      -u CODEX_SANDBOX -u CODEX_INTERNAL_ORIGINATOR_OVERRIDE -u CODEX_SHELL -u __CFBundleIdentifier \
      -u ZUVO_CODEX_BIN -u ZUVO_CLAUDE_BIN \
      HOME="$XS_T/home" ZUVO_HOME="$XS_T/home/.zuvo" TMPDIR="$XS_T/tmp" ZUVO_NO_CAFFEINATE=1 \
      ZUVO_ADVERSARIAL_TEST_HARNESS=1 ZUVO_REVIEW_TEST_PROVIDERS="$XS_LANES" ZUVO_REVIEW_MAX_PROVIDERS=99 \
      ${envs[@]+"${envs[@]}"} timeout 90 bash "$ADV" ${how:+"$how"} ${multi:+"$multi"} "$@" > "$XS_T/$tag.out" 2>&1 || rc=$?
  echo "$rc"
}
plist() { sed -n 's/^Providers: //p' "$XS_T/$1.out" | head -1 | sed 's/ *(.*//'; }
has() { printf '%s\n' "$1" | tr ' ' '\n' | grep -qFx "$2"; }
# probed <tag> <label> — the probe exited 0 and printed a Providers line; anything else fails the case,
# never skips it.
probed() {
  if [ "$(cat "$XS_T/$1.rc")" != 0 ] || [ -z "$(plist "$1")" ]; then
    bad "$2: the probe failed (exit $(cat "$XS_T/$1.rc")): $(tail -3 "$XS_T/$1.out" | tr '\n' ' ')"; return 1
  fi
}
run() { local tag="$1"; shift; probe "$tag" "$@" > "$XS_T/$tag.rc"; }
# survivors <tag> <label> <expected list> — the probe's Providers line is EXACTLY <expected list>: what a host
# exclusion must leave, not only what it must remove (an over-exclusion that dropped one more lane would pass
# every absence check).
survivors() {
  [ "$(plist "$1")" = "$3" ] && pass "$2: exactly [$3] remain" || bad "$2: [$(plist "$1")] remain, want exactly [$3]"
}
# announced <tag> <label> <line> — the probe's output holds <line> as a whole line, once.
announced() {
  local n; n="$(grep -cFx -- "$3" "$XS_T/$1.out")"
  [ "$n" = 1 ] && pass "$2: announced [$3]" || bad "$2: the line [$3] occurs $n time(s), want once — $(grep 'Host detected' "$XS_T/$1.out" | tr '\n' ' ')"
}

run base --
if probed base "the base probe"; then
  [ "$(plist base)" = "$XS_LANES" ] && pass "the base probe lists every harness lane" \
    || bad "the base probe lists [$(plist base)], not [$XS_LANES]"
fi

# 1. One --exclude removes exactly that provider.
run x1 -- --exclude gpt-terra
if probed x1 "single --exclude"; then
  [ "$(plist x1)" = "cursor-agent gemini kimi claude" ] && pass "single --exclude removes its provider, and only it" \
    || bad "single --exclude gpt-terra left [$(plist x1)]"
fi

# 2. THE BUG: two --exclude flags must remove BOTH, not just the last one.
run x2 -- --exclude gpt-terra --exclude cursor-agent
if probed x2 "repeated --exclude"; then
  if has "$(plist x2)" gpt-terra; then
    bad "--exclude gpt-terra --exclude cursor-agent left gpt-terra — the second flag overwrote the first (got: $(plist x2))"
  elif has "$(plist x2)" cursor-agent; then
    bad "--exclude gpt-terra --exclude cursor-agent left cursor-agent (got: $(plist x2))"
  elif [ "$(plist x2)" != "gemini kimi claude" ]; then
    bad "--exclude gpt-terra --exclude cursor-agent removed more than both: [$(plist x2)], want [gemini kimi claude]"
  else
    pass "repeated --exclude accumulates as a set (both removed, the rest kept)"
  fi
fi

# 3. An empty --exclude stays a documented noop and must not corrupt the set.
run x3 -- --exclude "" --exclude gpt-terra
if probed x3 "empty --exclude"; then
  [ "$(plist x3)" = "cursor-agent gemini kimi claude" ] && pass "empty --exclude is a noop and does not corrupt the set" \
    || bad "--exclude \"\" --exclude gpt-terra left [$(plist x3)]"
fi

# 4. THE SAFETY BUG: --exclude must not disable host auto-exclusion. A Cursor host (its terminal's askpass
#    path) with an unrelated --exclude: cursor-agent must still go.
run cur VSCODE_GIT_ASKPASS_MAIN=/Applications/Cursor.app/probe -- --exclude kimi
if probed cur "the Cursor-host probe"; then
  if has "$(plist cur)" cursor-agent; then
    bad "on a cursor host with --exclude, cursor-agent stayed in the list — self-review (got: $(plist cur))"
  elif has "$(plist cur)" kimi; then
    bad "on a cursor host, --exclude kimi was lost to the host exclusion (got: $(plist cur))"
  else
    pass "host auto-exclusion still applies when --exclude is passed (no self-review), and --exclude too"
  fi
  # Match the shape, not the exact wording: the line NAMES the excluded clients ("auto-excluding qwen
  # openrouter to prevent self-review") because a host can front several.
  grep -qE "auto-excluding.*to prevent self-review" "$XS_T/cur.out" \
    && pass "host exclusion is announced on stderr" \
    || bad "host exclusion happened silently — no 'auto-excluding' line"
  # ar_exclude_host_lanes (adversarial-providers.sh) — the host's lane is ADDED to --exclude's set; everything
  # else stays.
  survivors cur "Cursor host + --exclude kimi" "gpt-terra gemini claude"
  announced cur "Cursor host + --exclude kimi" "  Host detected: cursor-agent -- auto-excluding cursor-agent to prevent self-review"
fi

# 4a. The host's lane already named by --exclude (ar_exclude_host_lanes): nothing to add, and said so — the
#     set is not changed, and no "auto-excluding" claim is made for a lane the user already removed.
run curx VSCODE_GIT_ASKPASS_MAIN=/Applications/Cursor.app/probe -- --exclude cursor-agent
if probed curx "the Cursor-host probe with --exclude cursor-agent"; then
  survivors curx "Cursor host + --exclude cursor-agent" "gpt-terra gemini kimi claude"
  announced curx "Cursor host + --exclude cursor-agent" "  Host detected: cursor-agent -- already excluded by --exclude, no change"
  grep -q "auto-excluding" "$XS_T/curx.out" && bad "Cursor host + --exclude cursor-agent: an 'auto-excluding' line was printed for a lane --exclude already removed" \
    || pass "Cursor host + --exclude cursor-agent: no 'auto-excluding' line"
fi

# 4b. An Antigravity host reaches its Gemini model through the `gemini` lane; left eligible, it reviews its
#     own host's output.
run ag ANTIGRAVITY_SESSION_ID=probe --
if probed ag "the Antigravity-host probe"; then
  if has "$(plist ag)" gemini; then
    bad "on an Antigravity host the Gemini lane stayed eligible — self-review (got: $(plist ag))"
  else
    pass "Antigravity host excludes the gemini lane"
  fi
  survivors ag "Antigravity host" "gpt-terra cursor-agent kimi claude"
  announced ag "Antigravity host" "  Host detected: gemini -- auto-excluding gemini to prevent self-review"
fi
# …and when --exclude already names the host's lane by its old name, the host adds nothing (lanes_filter drop
# against the set so far, in ar_exclude_host_lanes) and says so.
run agx ANTIGRAVITY_SESSION_ID=probe -- --exclude agy
if probed agx "the Antigravity-host probe with --exclude agy"; then
  survivors agx "Antigravity host + --exclude agy" "gpt-terra cursor-agent kimi claude"
  announced agx "Antigravity host + --exclude agy" "  Host detected: gemini -- already excluded by --exclude, no change"
fi

# 4e. A Claude Code host KEEPS the claude lane (ar_exclude_host_lanes): run_claude reviews with the opposite
#     model, so it is cross-model, not self-review — announced as kept, nothing excluded.
run cc CLAUDECODE=1 --
if probed cc "the Claude-host probe"; then
  survivors cc "Claude host" "$XS_LANES"
  announced cc "Claude host" "  Host detected: claude -- KEPT as cross-model reviewer (run_claude flips Opus<->Sonnet)"
  grep -q "auto-excluding" "$XS_T/cc.out" && bad "Claude host: an 'auto-excluding' line was printed — the KEPT arm was not taken" \
    || pass "Claude host: nothing auto-excluded"
fi

# 4e2. A Codex run started from a Claude session inherits CLAUDECODE=1; the innermost host (Codex) wins, so the
#      panel must not announce a Claude host (which would keep every Codex lane and let Codex review itself).
run ccx CODEX_SHELL=1 CLAUDECODE=1 CODEX_MODEL=gpt-5.5 --
if probed ccx "the Codex-child-of-Claude probe"; then
  grep -q "Host detected: claude" "$XS_T/ccx.out" && bad "Codex child with an inherited CLAUDECODE=1 was detected as a Claude host" \
    || pass "Codex child with an inherited CLAUDECODE=1 is not a Claude host"
  grep -q "Host detected: codex-5.4" "$XS_T/ccx.out" && pass "Codex child with an inherited CLAUDECODE=1 is detected as a Codex host" \
    || bad "Codex child with an inherited CLAUDECODE=1: no 'Host detected: codex-5.4' line — $(grep 'Host detected' "$XS_T/ccx.out" | tr '\n' ' ')"
fi

# 4c. Source guard: detect_host_platform must keep returning both lanes for Antigravity.
# Source guards in 5 read the program as one text — driver + modules (tests/lib/adversarial-driver.sh).
. "$ROOT/tests/lib/adversarial-driver.sh"
# Here-strings, not `printf | grep -q`: if this file ever gains pipefail, grep's early exit on a match could
# SIGPIPE the writer and turn the absence checks in 5 into passes.
XS_OK=1; XS_SRC="$(adv_driver_source "$ADV")" || { XS_OK=0; bad "the program text could not be assembled (reason above) — the source guards in 5 are skipped"; }

# 4d. Splitting the set must WORD-SPLIT, not GLOB. `--exclude` takes arbitrary CLI text, so an unquoted
#     `$EXCLUDE_PROVIDER` expansion also does pathname expansion: run from a directory holding a file named
#     `claude`, `--exclude 'clau*'` would expand to that filename and exclude the claude provider nobody
#     asked to exclude. The mirror case is worse — a value that globs to nothing or to the wrong name leaves
#     the provider you DID name in the pool, so the host self-review guard reports "excluded" and does not
#     exclude. The split (lanes_filter) runs under `set -f` (CQ31); this case probes it through --exclude.
glob_dir="$XS_T/globdir"; mkdir -p "$glob_dir"; : > "$glob_dir/claude"
( cd "$glob_dir" && probe glob -- --exclude 'clau*' > "$XS_T/glob.rc" )
if probed glob "the glob probe"; then
  has "$(plist glob)" claude && pass "--exclude splits on whitespace only; a glob pattern does not expand against CWD" \
    || bad "--exclude 'clau*' removed claude by expanding against a CWD file — pathname expansion at the split site (got: $(plist glob))"
fi

# 5. Source guard: the scalar assignment must not come back. A future edit reverting to
#    `EXCLUDE_PROVIDER="$2"` would pass every check above on a single-provider machine.
if [ "$XS_OK" -eq 1 ]; then
  # Anywhere on a line, not only at its start: `[[ -n "$2" ]] && EXCLUDE_PROVIDER="$2"` is the same revert.
  if grep -qE '(^|[;&|[:space:]])EXCLUDE_PROVIDER="\$2"' <<< "$XS_SRC"; then
    bad "--exclude parsing reverted to a scalar assignment (EXCLUDE_PROVIDER=\"\$2\")"
  else
    pass "--exclude parsing still accumulates (no scalar assignment)"
  fi
  if grep -qE 'if \[\[ -n "\$HOST_PROVIDER" && -z "\$EXCLUDE_PROVIDER" \]\]' <<< "$XS_SRC"; then
    bad "host auto-exclusion is gated on -z EXCLUDE_PROVIDER again — --exclude disables self-review prevention"
  else
    pass "host auto-exclusion is not suppressed by --exclude"
  fi
fi

# 6. Every candidate excluded — the host's lane by the host, the rest by --exclude: the run stops in
#    ar_require_providers (adversarial-providers.sh) with exit 1 and an error that says which exclusion took
#    which lanes, before any lane runs. A REAL run (XS_LIVE=1): a dry run never dispatches, so "no lane ran"
#    would hold there vacuously. Every candidate is a spy on PATH that logs its name when invoked — the
#    host's own lane (cursor-agent, which run_cursor_agent calls) and two harness lanes (run_mock runs the
#    binary named like the lane) — so an exclusion that let one through shows as a call, never as a real client.
xs_spies="$XS_T/spies"; mkdir -p "$xs_spies"
for s in cursor-agent mock-spy-a mock-spy-b; do
  printf '#!/usr/bin/env bash\ncat > /dev/null\necho %s >> "%s"\necho %s\n' "$s" "$XS_T/spy.calls" "'{\"findings\":[]}'" > "$xs_spies/$s"
  chmod +x "$xs_spies/$s"
done
XS_ALLX_LANES="cursor-agent mock-spy-a mock-spy-b"
# allx <tag> <driver args…> — the live run on a Cursor host over the spy lanes, in a HOME of its own.
allx() {
  local tag="$1"; shift
  mkdir -p "$XS_T/home-$tag/.zuvo"; : > "$XS_T/spy.calls"
  XS_LIVE=1 run "$tag" VSCODE_GIT_ASKPASS_MAIN=/Applications/Cursor.app/probe ZUVO_REVIEW_TEST_PROVIDERS="$XS_ALLX_LANES" \
    HOME="$XS_T/home-$tag" ZUVO_HOME="$XS_T/home-$tag/.zuvo" PATH="$xs_spies:$PATH" -- "$@"
}
# error_block <tag> — the no-provider error, from its ERROR line up to the blank line before the install list,
# one line per |.
error_block() { sed -n '/^ERROR: No cross-provider review tool found\.$/,/^$/p' "$XS_T/$1.out" | sed '/^$/d' | tr '\n' '|'; }
# not_run <tag> <label> — no spy was invoked, no run log was opened, no Providers line was printed.
not_run() {
  [ -s "$XS_T/spy.calls" ] && bad "$2: a lane was run: $(tr '\n' ' ' < "$XS_T/spy.calls")" || pass "$2: no lane was run"
  [ -e "$XS_T/home-$1/.zuvo/adversarial.log" ] && bad "$2: the run log was written" || pass "$2: no run log was opened"
  grep -q '^Providers: ' "$XS_T/$1.out" && bad "$2: a Providers line was printed" || pass "$2: no Providers line"
}
allx allx --exclude mock-spy-a --exclude mock-spy-b
[ "$(cat "$XS_T/allx.rc")" = 1 ] && pass "all excluded (host + --exclude): exit 1" \
  || bad "all excluded (host + --exclude): exit $(cat "$XS_T/allx.rc"), want 1 — $(tail -3 "$XS_T/allx.out" | tr '\n' ' ')"
announced allx "all excluded (host + --exclude)" "  Host detected: cursor-agent -- auto-excluding cursor-agent to prevent self-review"
xs_want="ERROR: No cross-provider review tool found.|Host platform auto-excluded: cursor-agent (self-review prevention).|Excluded by --exclude: mock-spy-a mock-spy-b.|Every candidate ($XS_ALLX_LANES) was excluded — install a DIFFERENT vendor's CLI, or drop the exclusion:|"
[ "$(error_block allx)" = "$xs_want" ] && pass "all excluded (host + --exclude): the error names each exclusion by its source, exactly" \
  || bad "all excluded (host + --exclude): the error reads [$(error_block allx)], want [$xs_want]"
announced allx "all excluded (host + --exclude)" "Install one of these (in order of recommendation):"
not_run allx "all excluded (host + --exclude)"
# 6b. --exclude already names the host's lane: the host adds nothing (HOST_EXCLUDED empty), so every lane is
#     reported as --exclude's and no host line is printed (ar_require_providers).
allx allxu --exclude cursor-agent --exclude mock-spy-a --exclude mock-spy-b
[ "$(cat "$XS_T/allxu.rc")" = 1 ] && pass "all excluded by --exclude on a Cursor host: exit 1" \
  || bad "all excluded by --exclude on a Cursor host: exit $(cat "$XS_T/allxu.rc"), want 1 — $(tail -3 "$XS_T/allxu.out" | tr '\n' ' ')"
announced allxu "all excluded by --exclude on a Cursor host" "  Host detected: cursor-agent -- already excluded by --exclude, no change"
xs_want="ERROR: No cross-provider review tool found.|Excluded by --exclude: cursor-agent mock-spy-a mock-spy-b.|Every candidate ($XS_ALLX_LANES) was excluded — install a DIFFERENT vendor's CLI, or drop the exclusion:|"
[ "$(error_block allxu)" = "$xs_want" ] && pass "all excluded by --exclude on a Cursor host: every lane is --exclude's, no host line" \
  || bad "all excluded by --exclude on a Cursor host: the error reads [$(error_block allxu)], want [$xs_want]"
not_run allxu "all excluded by --exclude on a Cursor host"
# The control for not_run: the same live run with no --exclude (two lanes left, as --multi needs) DOES reach
# the spies — so "no lane was run" above is a real absence — and still never the host's own lane.
allx allxctl
xs_calls="$(sort "$XS_T/spy.calls" 2>/dev/null | tr '\n' ' ' | sed 's/ $//')"
[ "$(cat "$XS_T/allxctl.rc")" = 0 ] && [ "$xs_calls" = "mock-spy-a mock-spy-b" ] \
  && pass "control: the live run with two lanes left runs exactly those two (exit 0), never the host's" \
  || bad "control: exit $(cat "$XS_T/allxctl.rc"), calls [$xs_calls], want exit 0 and [mock-spy-a mock-spy-b] — not_run would prove nothing"
# (A live run prints the list comma-separated; the dry runs above print it space-separated.)
xs_plist="$(plist allxctl)"
[ "$xs_plist" = "mock-spy-a, mock-spy-b" ] && pass "control: …and prints its Providers line [mock-spy-a, mock-spy-b] (the line not_run looks for)" \
  || bad "control: the live run's Providers line is [$xs_plist], want [mock-spy-a, mock-spy-b] — not_run's absence check would prove nothing"
[ -s "$XS_T/home-allxctl/.zuvo/adversarial.log" ] && pass "control: …and writes the run log (what not_run requires to be absent)" \
  || bad "control: the live run wrote no run log — not_run's run-log check would prove nothing"

# 7. Old lane names at every entry point. Defect caught: after the rename an old name that comes from a caller's
#    earlier JSON (--exclude-last), a flag or an env list no longer matches its lane, so the exclusion, pin or
#    opt-in silently does nothing. The harness list itself is given in old names: it is an entry point too.
XO_OLD="codex-5.3 codex-5.4 agy cursor-agent kimi"
XO_NEW="gpt-terra gpt-luna gemini cursor-agent kimi"
# old <tag> [VAR=value…] -- <driver args…> — probe over the old-name harness list.
old() { local tag="$1"; shift; run "$tag" ZUVO_REVIEW_TEST_PROVIDERS="$XO_OLD" "$@"; }
# expect_list <tag> <label> <list> — the probe succeeded and its Providers line is exactly <list>.
expect_list() { if probed "$1" "$2"; then survivors "$1" "$2" "$3"; fi; }
old xo_base --
expect_list xo_base "old names in ZUVO_REVIEW_TEST_PROVIDERS" "$XO_NEW"
old xo_ex -- --exclude agy
expect_list xo_ex "--exclude agy" "gpt-terra gpt-luna cursor-agent kimi"
for xo_l in codex-5.4 gpt-luna; do
  old "xo_last_$xo_l" -- --exclude-last "$xo_l"
  expect_list "xo_last_$xo_l" "--exclude-last $xo_l" "gpt-terra gemini cursor-agent kimi"
done
XS_SINGLE=1 run xo_env ZUVO_REVIEW_PROVIDER=zai --
expect_list xo_env "ZUVO_REVIEW_PROVIDER=zai" "glm"
XS_SINGLE=1 run xo_gem -- --provider gemini
expect_list xo_gem "--provider gemini (Antigravity)" "gemini"
XS_SINGLE=1 run xo_pagy -- --provider agy
expect_list xo_pagy "--provider agy" "gemini"
XS_SINGLE=1 run xo_p54 -- --provider codex-5.4
expect_list xo_p54 "--provider codex-5.4" "gpt-luna"
XS_SINGLE=1 run xo_env53 ZUVO_REVIEW_PROVIDER=codex-5.3 --
expect_list xo_env53 "ZUVO_REVIEW_PROVIDER=codex-5.3" "gpt-terra"
XS_SINGLE=1 run xo_gapi -- --provider gemini-api
if [ "$(cat "$XS_T/xo_gapi.rc")" = 2 ] && grep -q "was removed on 2026-08-04" "$XS_T/xo_gapi.out"; then
  pass "--provider gemini-api: refused with the 2026-08-04 message (exit 2)"
else
  bad "--provider gemini-api: exit $(cat "$XS_T/xo_gapi.rc"), want 2 and the 2026-08-04 message — $(tail -2 "$XS_T/xo_gapi.out" | tr '\n' ' ')"
fi
# Two old-name pins fill both slots; the Fan-out line names the pins, which random sampling cannot fake.
old xo_pin ZUVO_REVIEW_MAX_PROVIDERS=2 ZUVO_REVIEW_PIN_PROVIDERS="agy codex-5.4" --
expect_list xo_pin "ZUVO_REVIEW_PIN_PROVIDERS=\"agy codex-5.4\" with two slots" "gpt-luna gemini"
grep -q "pinned: gpt-luna gemini," "$XS_T/xo_pin.out" && pass "pins agy codex-5.4: announced as pinned gpt-luna gemini" \
  || bad "pins agy codex-5.4: no 'pinned: gpt-luna gemini,' — $(grep 'Fan-out' "$XS_T/xo_pin.out")"
# A cooldown row for the gemini lane (pinned model, so the row's pair is the one the run keys): the control
# benches gemini, and ZUVO_ADV_COOLDOWN_OFF=agy exempts it.
# The harness keeps no ledger unless a case names one (ZUVO_PROVIDER_HEALTH_FILE).
xo_ledger="$XS_T/xo-health.tsv"
printf 'gemini\txo-model\t5\t%s\ttimeout\n' "$(date +%s)" > "$xo_ledger"
old xo_cool ZUVO_AGY_MODEL=xo-model ZUVO_PROVIDER_HEALTH_FILE="$xo_ledger" --
expect_list xo_cool "control: a gemini cooldown row benches gemini" "gpt-terra gpt-luna cursor-agent kimi"
printf 'gemini\txo-model\t5\t%s\ttimeout\n' "$(date +%s)" > "$xo_ledger"   # as the control saw it
old xo_off ZUVO_AGY_MODEL=xo-model ZUVO_PROVIDER_HEALTH_FILE="$xo_ledger" ZUVO_ADV_COOLDOWN_OFF=agy --
expect_list xo_off "ZUVO_ADV_COOLDOWN_OFF=agy" "$XO_NEW"
# The opt-in lane lists, through real detection (--list-providers; the harness list is cleared).
run xo_opt ZUVO_REVIEW_TEST_PROVIDERS= ZUVO_ADV_BYTEPLUS=1 BYTEPLUS_API_KEY=xo ZUVO_ADV_BYTEPLUS_LANES=byteplus-alt \
  ZUVO_ADV_OPENROUTER=1 OPENROUTER_API_KEY=xo ZUVO_ADV_OPENROUTER_LANES="openrouter-alt openrouter-3" \
  ZUVO_ADV_ZAI=1 ZAI_API_KEY=xo -- --list-providers
# The lane list proper: --list-providers prints one bare lane name per line (NOTE lines hold spaces).
xo_opt="$(grep -xE '[a-z][a-z0-9.-]*' "$XS_T/xo_opt.out" | tr '\n' ' ')"
for xo_w in deepseek mimo ling glm; do
  has "$xo_opt" "$xo_w" && pass "opt-in lists: $xo_w is listed" || bad "opt-in lists: $xo_w missing from [$xo_opt]"
done
for xo_w in byteplus-alt openrouter-alt openrouter-3 zai; do
  has "$xo_opt" "$xo_w" && bad "opt-in lists: old name $xo_w listed in [$xo_opt]" || pass "opt-in lists: old name $xo_w not listed"
done
# lane_env_suffix: a renamed lane reads the env variable its alias read. Defect caught: ZUVO_OR_SORT_MIMO looked
# up instead of ZUVO_OR_SORT_OPENROUTER_ALT, so an owner's per-lane setting silently stopped applying.
for xo_kv in deepseek=BYTEPLUS_ALT glm=ZAI mimo=OPENROUTER_ALT ling=OPENROUTER_3 byteplus-alt=BYTEPLUS_ALT; do
  xo_got="$(bash -c '. "$1" >/dev/null 2>&1; lane_env_suffix "$2"' _ "$ROOT/scripts/lib/adversarial-providers.sh" "${xo_kv%%=*}")"
  [ "$xo_got" = "${xo_kv#*=}" ] && pass "lane_env_suffix ${xo_kv%%=*} -> ${xo_kv#*=}" \
    || bad "lane_env_suffix ${xo_kv%%=*}: got [$xo_got], want [${xo_kv#*=}]"
done

echo "=== RESULT ==="
[ "$fail" -eq 0 ] && { echo "ALL PASS"; exit 0; } || { echo "SOME FAILED"; exit 1; }
