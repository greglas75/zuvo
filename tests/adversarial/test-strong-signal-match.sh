#!/usr/bin/env bash
# test-strong-signal-match.sh — Plan Task 4 (SC2, SC5, G-SUPER, lock).
# The gate must match ONLY a FULL retro (canonical predicate) with
# skill+project AND (SHA7==HEAD or ts>=run-start). A stale retro or a stub
# must NOT satisfy a fresh completed run. Happy path must not regress.

ADV="$ROOT/scripts/zuvo-home/append-runlog"
_s4_root=$(mktemp -d)
_s4c(){ rm -rf "$_s4_root" 2>/dev/null; }; trap _s4c EXIT INT TERM
_z(){ mktemp -d "$_s4_root/z.XXXXXX"; }
# The farm mirrors source files without .git. Create a commit so the SHA
# signal is exercised on every host.
G=$(_z)
git init -q "$G"
git -C "$G" -c user.name=Test -c user.email=test@example.invalid commit -q --allow-empty -m fixture
H=$(git -C "$G" rev-parse --short HEAD)
RUN='2026-05-18T12:00:00Z\tplan\tdemo\t-\t-\tPASS\t3\t3-phase\tx\tmain\t'"$H"'\t-\tdefault'
_call(){ ( cd "$G" && ZUVO_HOME="$1" bash -c 'printf "%b\n" "'"$RUN"'" | "'"$ADV"'"' >/dev/null 2>&1 ); }
# Same call, stderr captured. Exit 2 alone does NOT prove the gate refused: bash also exits 2 on
# a SYNTAX error, so when an apostrophe inside the single-quoted awk program broke the parse
# (2026-09-21), every "must be refused" case below kept passing off a script that never ran its
# gate. A refusal is only a refusal if the gate said so.
# shellcheck disable=SC2069  # deliberate: stderr is duplicated to the caller's stdout FIRST,
# then the command's own stdout is dropped. That is the "capture stderr, discard stdout" idiom
# this helper exists for; the order shellcheck suggests would return the wrong stream.
_call_err(){ ( cd "$G" && ZUVO_HOME="$1" bash -c 'printf "%b\n" "'"$RUN"'" | "'"$ADV"'"' 3>&1 >/dev/null 2>&3 3>&- ); }

start_test "T4.0 the helper parses at all (exit 2 below must mean REFUSED, not SYNTAX ERROR)"
bash -n "$ADV" 2>/dev/null; assert_exit_code 0 "$?" "bash -n append-runlog"

start_test "T4.a stale FULL retro (old SHA, 30d old) does NOT satisfy a fresh run"
Z=$(_z)
printf 'RETRO: 2026-04-18T00:00:00Z\tplan\tdemo\tMIXED\tpipeline-heavy\t-\tnone\t0\t1\t0\t0\tmain\t0ldldld\tnot_run\tclean\tindexed\tok\n' >> "$Z/retros.log"
_call "$Z"; assert_exit_code 2 "$?" "stale full retro -> RETRO_REQUIRED (exit 2)"
assert_contains "$(_call_err "$Z")" "RETRO_REQUIRED" "the refusal is the gate speaking, not a parse error"

start_test "T4.b fresh FULL retro at HEAD SHA satisfies the run"
printf 'RETRO: 2026-05-18T11:59:00Z\tplan\tdemo\tMIXED\tpipeline-heavy\t-\tnone\t0\t9\t2\t1\tmain\t%s\tnot_run\tclean\tindexed\tok\n' "$H" >> "$Z/retros.log"
_call "$Z"; rc=$?
assert_exit_code 0 "$rc" "fresh full retro -> appended (exit 0)"
[ -s "$Z/runs.log" ] && pass "runs.log written" || fail "T4.b" "runs.log not written"

start_test "T4.c a STUB at HEAD SHA never satisfies a fresh completed run (SC2/G-SUPER)"
Z=$(_z)
printf 'RETRO: 2026-05-18T11:59:00Z\tplan\tdemo\tOTHER\tabandoned\t-\tnone\t0\t1\t0\t0\tmain\t%s\tnot_run\tnot_run\tN/A\tN/A\n' "$H" >> "$Z/retros.log"
_call "$Z"; assert_exit_code 2 "$?" "stub (field5=abandoned) at HEAD SHA -> still RETRO_REQUIRED"
assert_contains "$(_call_err "$Z")" "RETRO_REQUIRED" "stub refusal is the gate speaking, not a parse error"
[ ! -s "$Z/runs.log" ] && pass "runs.log NOT written for stub-only" || fail "T4.c" "runs.log written off a stub"

start_test "T4.d ZUVO_MATCH_LOOSE=1 lets a stale full retro satisfy"
Z=$(_z)
printf 'RETRO: 2026-04-18T00:00:00Z\tplan\tdemo\tMIXED\tpipeline-heavy\t-\tnone\t0\t1\t0\t0\tmain\t0ldldld\tnot_run\tclean\tindexed\tok\n' >> "$Z/retros.log"
( cd "$G" && ZUVO_HOME="$Z" ZUVO_MATCH_LOOSE=1 bash -c 'printf "%b\n" "'"$RUN"'" | "'"$ADV"'"' >/dev/null 2>&1 )
assert_exit_code 0 "$?" "loose override accepts stale full retro"

start_test "T4.e happy-path regression: full retro + run line same SHA -> exit 0 + write"
Z=$(_z)
printf 'RETRO: 2026-05-18T11:59:30Z\tplan\tdemo\tMIXED\tpipeline-heavy\t-\tnone\t0\t9\t2\t1\tmain\t%s\tnot_run\tclean\tindexed\tok\n' "$H" >> "$Z/retros.log"
_call "$Z"; rc=$?
assert_exit_code 0 "$rc" "canonical completed flow still gates green (SC5)"
grep -q . "$Z/runs.log" 2>/dev/null && pass "runs.log line present" || fail "T4.e" "runs.log empty"

start_test "T4.k malformed/column-drifted RETRO line is SKIPPED (fail-safe)"
Z=$(_z)
# A line with EXTRA tabs (column drift) carrying the right skill/project but
# garbage where $13 lands must NOT satisfy the gate (it is skipped, not
# misaligned-matched). Only a well-formed 17-field full retro counts.
printf 'RETRO: 2026-05-18T11:59:00Z\tplan\tdemo\tMIXED\tpipeline-heavy\tEXTRA\tTABS\tHERE\t-\tnone\t0\t9\t2\t1\tmain\t%s\tnot_run\tclean\tindexed\tok\n' "$H" >> "$Z/retros.log"
_call "$Z"; assert_exit_code 2 "$?" "malformed (NF!=17) retro does NOT satisfy the gate"
# adding a well-formed one alongside the malformed one then DOES satisfy
printf 'RETRO: 2026-05-18T11:59:10Z\tplan\tdemo\tMIXED\tpipeline-heavy\t-\tnone\t0\t9\t2\t1\tmain\t%s\tnot_run\tclean\tindexed\tok\n' "$H" >> "$Z/retros.log"
_call "$Z"; assert_exit_code 0 "$?" "well-formed retro alongside malformed still works (scan continues)"

start_test "T4.j gate append lock held -> non-zero, bounded, no silent drop"
Z=$(_z)
printf 'RETRO: 2026-05-18T11:59:00Z\tplan\tdemo\tMIXED\tpipeline-heavy\t-\tnone\t0\t9\t2\t1\tmain\t%s\tnot_run\tclean\tindexed\tok\n' "$H" >> "$Z/retros.log"
mkdir "$Z/.runlog.lock.d"; touch "$Z/.runlog.lock.d"
start=$(date +%s)
( cd "$G" && ZUVO_HOME="$Z" ZUVO_LOCK_WAIT=2 bash -c 'printf "%b\n" "'"$RUN"'" | "'"$ADV"'"' >/dev/null 2>&1 )
rc=$?; el=$(( $(date +%s) - start ))
rmdir "$Z/.runlog.lock.d" 2>/dev/null
assert_ne 0 "$rc" "lock-busy exits non-zero (not a silent drop / not a false success)"
assert_le 6 "$el" "returned within bounded wait (no indefinite hang)"

# ─── a commit made AFTER the retro (live test 2026-11-29, write-tests w4) ────────────────────────
# Defect caught: the retro carried the pre-commit sha7; the closing commit moved HEAD; the run line
# was refused RETRO_REQUIRED although the retro was this run's, and the executor wrote a second one.
G2=$(_z)
git init -q "$G2"
git -C "$G2" -c user.name=Test -c user.email=test@example.invalid commit -q --allow-empty -m first
H1=$(git -C "$G2" rev-parse --short HEAD)
git -C "$G2" -c user.name=Test -c user.email=test@example.invalid commit -q --allow-empty -m second
H2=$(git -C "$G2" rev-parse --short HEAD)
# The run line is stamped NOW, after the retro, so `ts >= run-start` cannot rescue the retro and its
# sha7 is not HEAD: only the ancestor-within-window branch can accept it. (A future date would be
# refused as a forged timestamp before the gate runs.)
_ago(){ date -u -d "@$(( $(date +%s) - $1 ))" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$(( $(date +%s) - $1 ))" +%Y-%m-%dT%H:%M:%SZ; }
RUN2="$(_ago 0)"'\tplan\tdemo\t-\t-\tPASS\t3\t3-phase\tx\tmain\t'"$H2"'\t-\tdefault'
_call2(){ ( cd "$G2" && ZUVO_HOME="$1" bash -c 'printf "%b\n" "'"$RUN2"'" | "'"$ADV"'"' >/dev/null 2>&1 ); }
_call2_err(){ ( cd "$G2" && ZUVO_HOME="$1" bash -c 'printf "%b\n" "'"$RUN2"'" | "'"$ADV"'"' 3>&1 >/dev/null 2>&3 3>&- ); }

start_test "T4.l a retro written for an ANCESTOR of HEAD shortly before the HEAD commit satisfies the run"
Z=$(_z)
printf 'RETRO: %s\tplan\tdemo\tMIXED\tpipeline-heavy\t-\tnone\t0\t9\t2\t1\tmain\t%s\tnot_run\tclean\tindexed\tok\n' "$(_ago 60)" "$H1" >> "$Z/retros.log"
out=$(_call2_err "$Z")
[ -s "$Z/runs.log" ] && pass "retro @ first commit, HEAD moved on -> run line written, no second retro needed" \
  || fail "T4.l" "run line refused: $out"
assert_contains "$out" "ancestor of HEAD" "and it says which branch accepted it"

start_test "T4.m an ancestor-sha retro from HOURS before the HEAD commit is stale and refused"
Z=$(_z)
printf 'RETRO: %s\tplan\tdemo\tMIXED\tpipeline-heavy\t-\tnone\t0\t9\t2\t1\tmain\t%s\tnot_run\tclean\tindexed\tok\n' "$(_ago 10800)" "$H1" >> "$Z/retros.log"
_call2 "$Z"; assert_exit_code 2 "$?" "3h-old retro at an ancestor sha does NOT license a new run"
assert_contains "$(_call2_err "$Z")" "RETRO_REQUIRED" "the refusal is the gate speaking"

start_test "T4.n a recent retro at a sha that is NOT an ancestor of HEAD is refused"
Z=$(_z)
printf 'RETRO: %s\tplan\tdemo\tMIXED\tpipeline-heavy\t-\tnone\t0\t9\t2\t1\tmain\tdeadbee\tnot_run\tclean\tindexed\tok\n' "$(_ago 60)" >> "$Z/retros.log"
_call2 "$Z"; assert_exit_code 2 "$?" "a retro for another history never satisfies this run"

start_test "T4.o a retro stays good only while HEAD is recent: a HEAD commit 3h old does not license a run now"
# Defect caught: the window was anchored on the HEAD commit alone, so a retro written just before an
# old commit licensed every later run for as long as HEAD did not move.
G3=$(_z)
git init -q "$G3"
OLD="$(( $(date +%s) - 10800 )) +0000"
GIT_COMMITTER_DATE="$OLD" GIT_AUTHOR_DATE="$OLD" git -C "$G3" -c user.name=Test -c user.email=test@example.invalid commit -q --allow-empty -m first
H3a=$(git -C "$G3" rev-parse --short HEAD)
OLD2="$(( $(date +%s) - 10700 )) +0000"
GIT_COMMITTER_DATE="$OLD2" GIT_AUTHOR_DATE="$OLD2" git -C "$G3" -c user.name=Test -c user.email=test@example.invalid commit -q --allow-empty -m second
H3b=$(git -C "$G3" rev-parse --short HEAD)
Z=$(_z)
printf 'RETRO: %s\tplan\tdemo\tMIXED\tpipeline-heavy\t-\tnone\t0\t9\t2\t1\tmain\t%s\tnot_run\tclean\tindexed\tok\n' "$(_ago 10790)" "$H3a" >> "$Z/retros.log"
RUN3="$(_ago 0)"'\tplan\tdemo\t-\t-\tPASS\t3\t3-phase\tx\tmain\t'"$H3b"'\t-\tdefault'
( cd "$G3" && ZUVO_HOME="$Z" bash -c 'printf "%b\n" "'"$RUN3"'" | "'"$ADV"'"' >/dev/null 2>&1 ); assert_exit_code 2 "$?" "a retro from a 3h-old HEAD does not license a run made now"
