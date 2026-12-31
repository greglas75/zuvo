#!/usr/bin/env bash
# Backlog archive + both-file dedup contract.
#
# The rule this guards: the backlog namespace is TWO files (memory/backlog.md open,
# memory/backlog-done.md closed), an entry is defined in exactly ONE of them, and a candidate found
# in the archive is a REGRESSION — never a fresh entry under a fresh id. Without a probe, that rule
# is prose in an include, and the failure it prevents is silent: a closed 300-item archive turns
# itself back into an open backlog, one re-discovered finding at a time.
#
# Measured on the canonical backlog while this was written (and the reason A3 exists): five ids are
# currently defined in BOTH files. On those five pairs the id key matches 5/5 and the CONTENT key
# matches 0/5, because closing an entry rewrites its text into a description of the fix. So the id
# is the only thing that bridges open→archived, which is why `archive` mints one for any entry that
# lacks it, and why A3 asserts key stability rather than assuming it.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/../.." && pwd)"
HELPER="$ROOT/scripts/zuvo-home/backlog-archive.py"
INCLUDE="$ROOT/shared/includes/backlog-protocol.md"
SKILL="$ROOT/skills/backlog/SKILL.md"

PASS=0; FAIL=0
# A misspelled helper prints "command not found", returns 127 and moves no counter — a whole file of
# broken assertions then summarises as FAIL=0 (that happened in test-profile-session-tokens.sh).
command_not_found_handle(){ echo "  FAIL harness: unknown command '$1'"; FAIL=$((FAIL+1)); return 127; }
ok(){ echo "  PASS $1"; PASS=$((PASS+1)); }
no(){ echo "  FAIL $1"; FAIL=$((FAIL+1)); }

echo "== backlog archive + both-file dedup =="

# --- A8 first: no-substitution. A missing helper is a FAILURE, not a SKIP: python3 is a stated
# prerequisite of this repo, so there is no legitimate path on which this check does not run.
if [ -x "$HELPER" ]; then ok "(A8) helper present and executable"; else
  no "(A8) $HELPER missing or not executable — the rest cannot be checked"; echo "RESULT: PASS=$PASS FAIL=$FAIL"; exit 1
fi
H(){ "$HELPER" "$@"; }

# --- A1 contract, in BOTH copies (the include AND the skill that carries its own paraphrase) ------
for token in "backlog-done.md" "ARCHIVED" "ABSENT" "REGRESSION"; do
  grep -q -- "$token" "$INCLUDE" && ok "(A1) include names $token" || no "(A1) include never names $token"
done
grep -q "delete the row entirely" "$INCLUDE" \
  && no "(A1) include still says 'delete the row entirely' — the rule archiving replaces" \
  || ok "(A1) 'delete the row entirely' is gone from the include"
grep -q "delete the row entirely" "$SKILL" \
  && no "(A1) skills/backlog/SKILL.md still says 'delete the row entirely'" \
  || ok "(A1) 'delete the row entirely' is gone from skills/backlog/SKILL.md"
grep -q "Fingerprint column" "$INCLUDE" \
  && no "(A1) include still tells agents to search a 'Fingerprint column' that no backlog has" \
  || ok "(A1) the unexecutable 'Fingerprint column' instruction is gone"

FIX="$(mktemp -d "${TMPDIR:-/tmp}/stqa-backlog.XXXXXX")"
# Canonicalise once. On macOS $TMPDIR is /var/folders/... and /var is a symlink to /private/var,
# so the helper (which resolves real paths, correctly) answers /private/var/... while every
# comparison here would hold the unresolved form — A5 failed on the prefix alone, and only on
# macOS. Linux has no such symlink, which is why the farm never saw it.
FIX="$(cd "$FIX" && pwd -P)"
trap 'rm -rf "$FIX"' EXIT

mkfixture(){ # mkfixture <dir> — one open entry, one archived entry, one prose cross-reference
  mkdir -p "$1/memory"
  cat > "$1/memory/backlog.md" <<'EOF'
# Tech Debt Backlog

- [ ] B-FIXTURE-OPEN src/open.ts misses the orgId filter on the list query | conf: 70
- [ ] B-FIXTURE-PROSE src/other.ts see B-FIXTURE-ARCHIVED for the same class of bug | conf: 40
EOF
  cat > "$1/memory/backlog-done.md" <<'EOF'
## Archived from backlog.md on 2026-09-01 (1 completed item moved out)
- [x] B-FIXTURE-ARCHIVED [FIXED abc1234] src/foo.ts drops the orgId filter | conf: 70
EOF
}

# --- A2 THE PROBE: an id that exists only in the archive must not read as new -------------------
mkfixture "$FIX/a2"
out="$(H lookup --repo "$FIX/a2" B-FIXTURE-ARCHIVED)"; rc=$?
case "$out" in ARCHIVED*) ok "(A2) archived id reports ARCHIVED" ;; *) no "(A2) archived id reported: $out" ;; esac
[ "$rc" -eq 11 ] && ok "(A2) archived id exits 11" || no "(A2) archived id exit was $rc, want 11"
case "$out" in *ABSENT*) no "(A2) verdict contains ABSENT" ;; *) ok "(A2) verdict does not say ABSENT" ;; esac
case "$out" in *backlog-done.md:*) ok "(A2) verdict names the archive and line" ;; *) no "(A2) no archive:line in verdict" ;; esac
case "$out" in *"Archived from backlog.md on 2026-09-01"*) ok "(A2) verdict quotes the section heading" ;;
  *) no "(A2) section heading missing from verdict: $out" ;; esac

out="$(H lookup --repo "$FIX/a2" B-NEVER-SEEN-ANYWHERE)"; rc=$?
case "$out$rc" in ABSENT*0) ok "(A2) unknown id reports ABSENT, exit 0" ;; *) no "(A2) unknown id: $out rc=$rc" ;; esac
out="$(H lookup --repo "$FIX/a2" B-FIXTURE-OPEN)"; rc=$?
case "$out$rc" in OPEN*10) ok "(A2) open id reports OPEN, exit 10" ;; *) no "(A2) open id: $out rc=$rc" ;; esac

# --- A3 key stability across resolution ---------------------------------------------------------
# The same entry, open and closed. If the key moves, every archive lookup misses and the whole
# feature is a no-op that reads as working.
py(){ python3 -c "
import sys
sys.path.insert(0, '$ROOT/scripts/zuvo-home')
import zuvo_backlog_parse as z
$1"; }
if py "
o = z.entry_key('B-X src/foo.ts drops the orgId filter | conf: 70')
c = z.entry_key('B-X [done] — DONE — PR #834 squash 9178842d51 src/foo.ts drops the orgId filter')
sys.exit(0 if o == c else 1)"; then ok "(A3) id key is stable across resolution"; else no "(A3) id key CHANGED when the entry was closed"; fi
if py "
o = z.entry_key('src/foo.ts drops the orgId filter on the list query | conf: 70')
c = z.entry_key('[FIXED abc1234] src/foo.ts drops the orgId filter on the list query')
sys.exit(0 if o == c else 1)"; then ok "(A3) content key survives a marker-only closure"; else no "(A3) content key CHANGED on a marker-only closure"; fi
if py "
sys.exit(0 if z.entry_key('B-Y a.ts x').startswith('id:') and z.entry_key('a.ts x').startswith('fp:') else 1)"
then ok "(A3) key is id-preferred, content-fallback"; else no "(A3) key selection is wrong"; fi

# --- A4 disjointness, plus the false-positive control -------------------------------------------
mkfixture "$FIX/a4"
printf -- '- [x] B-FIXTURE-OPEN [FIXED deadbee] src/open.ts misses the orgId filter\n' >> "$FIX/a4/memory/backlog-done.md"
out="$(H verify --repo "$FIX/a4")"; rc=$?
{ [ "$rc" -eq 1 ] && case "$out" in *b-fixture-open*) true ;; *) false ;; esac; } \
  && ok "(A4) a key defined in both files is a VIOLATION, exit 1, named" \
  || no "(A4) duplicate not reported (rc=$rc): $out"
mkfixture "$FIX/a4b"
out="$(H verify --repo "$FIX/a4b")"; rc=$?
{ [ "$rc" -eq 0 ] && case "$out" in OK*) true ;; *) false ;; esac; } \
  && ok "(A4) a prose 'see B-X' reference is NOT a definition (no false positive)" \
  || no "(A4) prose cross-reference flagged as a duplicate (rc=$rc): $out"

# --- A12 a DECLARED regression shares an id legitimately -----------------------------------------
# The protocol's re-open path puts the same id in both files on purpose. A gate that called that a
# violation would punish the behaviour it mandates — and on the real backlog it flagged two genuine
# regressions, which is how a guard gets muted.
mkfixture "$FIX/a12"
printf -- '- [ ] B-FIXTURE-ARCHIVED [REGRESSION 2026-09-18 — closed FIXED abc1234] src/foo.ts drops the orgId filter\n' \
  >> "$FIX/a12/memory/backlog.md"
out="$(H verify --repo "$FIX/a12")"; rc=$?
{ [ "$rc" -eq 0 ] && case "$out" in *"declared regression"*) true ;; *) false ;; esac; } \
  && ok "(A12) a declared REGRESSION sharing an id is not a violation" \
  || no "(A12) declared regression flagged as a violation (rc=$rc): $out"
mkfixture "$FIX/a12b"
printf -- '- [ ] B-FIXTURE-ARCHIVED src/foo.ts drops the orgId filter again\n' >> "$FIX/a12b/memory/backlog.md"
out="$(H verify --repo "$FIX/a12b")"; rc=$?
[ "$rc" -eq 1 ] && ok "(A12) the same pair WITHOUT the marker is still a violation" \
  || no "(A12) an undeclared duplicate passed (rc=$rc): $out"

# --- A5 symlink safety: the archive belongs beside the REAL file, and the link survives ----------
mkdir -p "$FIX/a5/real" "$FIX/a5/alias/memory"
mkfixture "$FIX/a5/realrepo"
mv "$FIX/a5/realrepo/memory/backlog.md" "$FIX/a5/real/backlog.md"
mv "$FIX/a5/realrepo/memory/backlog-done.md" "$FIX/a5/real/backlog-done.md"
ln -s ../../real/backlog.md "$FIX/a5/alias/memory/backlog.md"
out="$(H path --repo "$FIX/a5/alias")"
case "$out" in *"$FIX/a5/real/backlog-done.md"*) ok "(A5) archive resolves beside the real file" ;;
  *) no "(A5) archive resolved to the wrong directory: $out" ;; esac
printf -- '- [x] B-A5-DONE [FIXED cafe123] src/five.ts leaks the tenant id\n' >> "$FIX/a5/real/backlog.md"
H archive --repo "$FIX/a5/alias" >/dev/null 2>&1
[ -L "$FIX/a5/alias/memory/backlog.md" ] && ok "(A5) the symlink is still a symlink after archiving" \
  || no "(A5) archiving REPLACED the symlink with a regular file — the 6-way fork"
[ -f "$FIX/a5/real/backlog-done.md" ] && ok "(A5) the real directory got the archive" \
  || no "(A5) no archive beside the real file"
[ -e "$FIX/a5/alias/memory/backlog-done.md" ] \
  && no "(A5) a second archive appeared beside the symlink" \
  || ok "(A5) no archive was created beside the symlink"

# --- A6 byte conservation -----------------------------------------------------------------------
mkfixture "$FIX/a6"
printf -- '- [x] B-A6-ONE [FIXED 1111111] src/one.ts double counts refunds\n' >> "$FIX/a6/memory/backlog.md"
printf -- '- [x] B-A6-TWO [WONTFIX — by design] src/two.ts logs the raw payload\n' >> "$FIX/a6/memory/backlog.md"
before_open=$(wc -l < "$FIX/a6/memory/backlog.md"); before_arch=$(wc -l < "$FIX/a6/memory/backlog-done.md")
H archive --repo "$FIX/a6" >/dev/null
after_open=$(wc -l < "$FIX/a6/memory/backlog.md"); after_arch=$(wc -l < "$FIX/a6/memory/backlog-done.md")
[ "$((before_open - after_open))" -eq 2 ] && ok "(A6) exactly the resolved lines left the open file" \
  || no "(A6) open file lost $((before_open - after_open)) lines, want 2"
[ "$((after_arch - before_arch))" -ge 2 ] && ok "(A6) the archive grew by the moved lines" \
  || no "(A6) archive grew by $((after_arch - before_arch))"
for id in B-A6-ONE B-A6-TWO; do
  grep -q "$id" "$FIX/a6/memory/backlog-done.md" && grep -qv "$id" "$FIX/a6/memory/backlog.md" \
    && ok "(A6) $id is in the archive and gone from the open file" \
    || no "(A6) $id was not moved cleanly"
done

# --- A7 an entry with a live sub-item is refused -------------------------------------------------
mkfixture "$FIX/a7"
printf -- '- [x] B-A7-PARENT [FIXED 2222222] src/p.ts fixed the parser | [ ] OPEN follow-up: add a test\n' \
  >> "$FIX/a7/memory/backlog.md"
H archive --repo "$FIX/a7" >/dev/null 2>&1
grep -q "B-A7-PARENT" "$FIX/a7/memory/backlog.md" \
  && ok "(A7) an entry carrying a live [ ] sub-item stays in the open file" \
  || no "(A7) archiving dragged a live sub-item out of sight"

# --- A11 an id behind emphasis/tag markup is still a DEFINITION ----------------------------------
# Measured prefixes in the canonical backlog: "**" (385 lines), "**[S] " (249), "**[M] " (165),
# "**[S]** **" (99). Reading those as "no id" made the archiver mint a SECOND id for an entry that
# already had one, and pushed its key onto the content fallback so a lookup by the real id missed.
# Caught by a --dry-run against the real file, which is why this assertion exists.
mkfixture "$FIX/a11"
printf -- '- [x] **[S] B-A11-TAGGED [P3][tests]** — [FIXED 5555555] src/eleven.ts covers nothing\n' \
  >> "$FIX/a11/memory/backlog.md"
out="$(H archive --repo "$FIX/a11" --dry-run)"
case "$out" in *"would mint an id for 0"*) ok "(A11) a tag-prefixed id is recognised, nothing minted" ;;
  *) no "(A11) would mint an id for an entry that has one: $out" ;; esac
H archive --repo "$FIX/a11" >/dev/null
out="$(H lookup --repo "$FIX/a11" B-A11-TAGGED)"; rc=$?
{ [ "$rc" -eq 11 ] && case "$out" in ARCHIVED*) true ;; *) false ;; esac; } \
  && ok "(A11) the archived tag-prefixed entry is findable by its real id" \
  || no "(A11) archived tag-prefixed entry not findable (rc=$rc): $out"

# --- A9 the threshold is not an excuse to invent a file -----------------------------------------
mkdir -p "$FIX/a9/memory"
printf -- '- [ ] B-A9-OPEN src/nine.ts drops the retry budget\n' > "$FIX/a9/memory/backlog.md"
out="$(H lookup --repo "$FIX/a9" B-A9-NOPE)"; rc=$?
case "$out$rc" in ABSENT*0) ok "(A9) missing archive answers ABSENT, exit 0" ;; *) no "(A9) $out rc=$rc" ;; esac
[ -e "$FIX/a9/memory/backlog-done.md" ] \
  && no "(A9) the lookup CREATED an archive so it would have something to check" \
  || ok "(A9) no archive was created by a lookup"

# --- A10 mode + ignore inheritance ---------------------------------------------------------------
mkfixture "$FIX/a10"
chmod 600 "$FIX/a10/memory/backlog.md"; rm -f "$FIX/a10/memory/backlog-done.md"
printf -- '- [x] B-A10-DONE [FIXED 3333333] src/ten.ts trusts the client clock\n' >> "$FIX/a10/memory/backlog.md"
H archive --repo "$FIX/a10" >/dev/null
mode=$(ls -l "$FIX/a10/memory/backlog-done.md" | cut -c1-10)
[ "$mode" = "-rw-------" ] && ok "(A10) a new archive inherits the source file mode" \
  || no "(A10) archive mode is $mode, source was 0600"

mkfixture "$FIX/a10b"
( cd "$FIX/a10b" && git init -q . && printf '/memory/backlog.md\n' > .gitignore ) >/dev/null 2>&1
rm -f "$FIX/a10b/memory/backlog-done.md"
printf -- '- [x] B-A10B [FIXED 4444444] src/eleven.ts swallows the error\n' >> "$FIX/a10b/memory/backlog.md"
out="$(H archive --repo "$FIX/a10b" 2>&1)"; rc=$?
{ [ "$rc" -ne 0 ] && case "$out" in *gitignore*) true ;; *) false ;; esac; } \
  && ok "(A10) refuses to publish a tracked archive beside an ignored backlog" \
  || no "(A10) archived into git beside an ignored backlog (rc=$rc): $out"
[ -e "$FIX/a10b/memory/backlog-done.md" ] \
  && no "(A10) the refused run still created the archive" \
  || ok "(A10) the refused run wrote nothing"


# --- A13 status: finished work in the open backlog is a finding at COUNT 1, not at a size ---------
# The threshold this replaced ("archive at >= 50 resolved or >100 KB") is why the feature went
# unused for its first two days: it asked someone to notice a size. One resolved entry must be
# enough to say OVERDUE, and the exit code is what lets a hook act without parsing prose.
mkdir -p "$FIX/a13/memory"
printf -- '- [ ] B-A13-OPEN src/thirteen.ts retries forever\n' > "$FIX/a13/memory/backlog.md"
out="$(H status --repo "$FIX/a13")"; rc=$?
{ [ "$rc" -eq 0 ] && case "$out" in OK*) true ;; *) false ;; esac; } \
  && ok "(A13) a backlog with nothing resolved is OK, exit 0" \
  || no "(A13) clean backlog reported as $out (rc=$rc)"

printf -- '- [x] B-A13-DONE [FIXED 1313131] src/thirteen.ts double-counts the budget\n' >> "$FIX/a13/memory/backlog.md"
out="$(H status --repo "$FIX/a13")"; rc=$?
{ [ "$rc" -eq 12 ] && case "$out" in OVERDUE*) true ;; *) false ;; esac; } \
  && ok "(A13) ONE resolved entry is already OVERDUE, exit 12" \
  || no "(A13) one resolved entry reported as $out (rc=$rc)"
case "$out" in *VERBATIM*|*verbatim*) ok "(A13) status says the entry moves verbatim, not deleted" ;;
  *) no "(A13) status never says the history is kept: $out" ;; esac

H archive --repo "$FIX/a13" >/dev/null 2>&1
out="$(H status --repo "$FIX/a13")"; rc=$?
{ [ "$rc" -eq 0 ] && case "$out" in OK*) true ;; *) false ;; esac; } \
  && ok "(A13) status is clean once the entry has been archived" \
  || no "(A13) still $out (rc=$rc) after archiving"

# A ticked entry with NO resolution marker also leaves the open backlog, but into its own section.
# Policy changed deliberately (2026-09-21): holding them back protected an unwritten "why" and kept
# 538 finished entries across 17 files in the list of what is LEFT, indefinitely, waiting for notes
# nobody was going to write. The safeguard is the HEADING, which must say the evidence is only a tick.
printf -- '- [x] B-A13-SILENT src/thirteen.ts sorts the wrong column\n' >> "$FIX/a13/memory/backlog.md"
out="$(H status --repo "$FIX/a13")"; rc=$?
{ [ "$rc" -eq 12 ] && case "$out" in *"ticked without one"*) true ;; *) false ;; esac; } \
  && ok "(A13) an unmarked tick is OVERDUE and counted separately" \
  || no "(A13) silent tick not reported as its own group: $out (rc=$rc)"
H archive --repo "$FIX/a13" >/dev/null 2>&1
grep -q -- "B-A13-SILENT" "$FIX/a13/memory/backlog.md" \
  && no "(A13) the unmarked entry is still in the open backlog" \
  || ok "(A13) the unmarked entry left the open backlog"
grep -q "ticked WITHOUT a recorded resolution" "$FIX/a13/memory/backlog-done.md" \
  && ok "(A13) it landed under a heading that states the reason is missing" \
  || no "(A13) archived without an honest heading — indistinguishable from a documented closure"
# and it must NOT be filed under the heading meant for documented closures
awk '/^## Archived/{h=$0} /B-A13-SILENT/{print h}' "$FIX/a13/memory/backlog-done.md" \
  | grep -q "WITHOUT a recorded resolution" \
  && ok "(A13) the two groups are in different sections" \
  || no "(A13) the unmarked entry sits under the documented-closure heading"

# --- A14 it happens by itself: the run-logger archives, and cannot block a run over housekeeping --
# Two days of zero uptake is the measurement behind this assertion. Prose in an include is not a
# trigger; append-runlog is the one path every skill takes.
RUNLOG="$ROOT/scripts/zuvo-home/append-runlog"
grep -q "backlog-archive.py\" archive --repo" "$RUNLOG" \
  && ok "(A14) append-runlog runs archive, not just verify" \
  || no "(A14) append-runlog never archives — the rule is prose again"
grep -q "ZUVO_NO_AUTO_ARCHIVE" "$RUNLOG" \
  && ok "(A14) the auto-archive has a named opt-out" \
  || no "(A14) no opt-out for the automatic write"
# The namespace gate above it exits 2 on violation; the archive block must not. Anything that can
# refuse to record a completed run over tidiness gets disabled, and then so does the tidiness.
sed -n '/backlog order: finished work/,/^# Skills exempted from retro gate/p' "$RUNLOG" | grep -q "exit " \
  && no "(A14) the auto-archive block can abort the run log" \
  || ok "(A14) auto-archive never blocks the run log"

# --- A15 the contract no longer sells a size threshold -------------------------------------------
for bad in ">= 50 resolved" "100 KB of resolved text"; do
  grep -q -- "$bad" "$INCLUDE" \
    && no "(A15) include still gates archiving on size: $bad" \
    || ok "(A15) include no longer gates archiving on \"$bad\""
done
grep -q "verbatim" "$INCLUDE" \
  && ok "(A15) include states the entry moves verbatim (history kept)" \
  || no "(A15) include never says the archived entry is kept verbatim"


# --- A16 archiving into an inconsistent namespace makes it WORSE, so it is refused ----------------
# verify compares the two files; it cannot see the archive holding the same id twice. So a stale open
# copy of an already-archived entry must not be allowed to move: afterwards both copies sit in the
# archive, verify reports OK, and the duplicate is invisible. This is the ordering rule that keeps
# the 23 real pairs in the canonical backlog a human decision instead of a silent merge.
mkfixture "$FIX/a16"
printf -- '- [x] B-A16-OPEN [FIXED 1616161] src/sixteen.ts loses the header\n' >> "$FIX/a16/memory/backlog.md"
printf -- '- [x] B-A16-OPEN [FIXED 0000000] src/sixteen.ts loses the header\n' >> "$FIX/a16/memory/backlog-done.md"
out="$(H archive --repo "$FIX/a16" 2>&1)"; rc=$?
{ [ "$rc" -ne 0 ] && case "$out" in *"BOTH files"*) true ;; *) false ;; esac; } \
  && ok "(A16) archive refuses while an id is defined in both files" \
  || no "(A16) archived on top of a violation (rc=$rc): $out"
grep -c -- "B-A16-OPEN" "$FIX/a16/memory/backlog-done.md" | grep -qx 1 \
  && ok "(A16) the archive did not gain a second copy" \
  || no "(A16) the archive now holds the id twice"
# the rehearsal must say the same thing as the real run
H archive --repo "$FIX/a16" --dry-run >/dev/null 2>&1 \
  && no "(A16) --dry-run promises a move the real run refuses" \
  || ok "(A16) --dry-run reports the same blocker"


# --- A17 an ordinal id is a POSITION, not an identity --------------------------------------------
# Measured on the first real fleet-wide archive run: B-1..B-9 (codesift-mcp) and B-70..B-79
# (QuotasMobi) each label two different entries, because a plain counter is reused for every fresh
# batch. Keying identity off them reported 14 violations that were not violations. A descriptive id
# must still be an identity, or the guard stops catching the stale copies it exists for.
mkdir -p "$FIX/a17/memory"
printf -- '- [ ] B-70 [robustness] chart-utils.ts pixelToDataIndex returns NaN for a non-finite clientX\n' \
  > "$FIX/a17/memory/backlog.md"
printf -- '- [x] B-70 [FIXED 7070707] src/lib/benchmark/semantic.ts ivfflat probe rejection leak\n' \
  > "$FIX/a17/memory/backlog-done.md"
out="$(H verify --repo "$FIX/a17" 2>&1)"; rc=$?
{ [ "$rc" -eq 0 ] && case "$out" in OK*) true ;; *) false ;; esac; } \
  && ok "(A17) the same ordinal on two different entries is NOT a violation" \
  || no "(A17) ordinal reuse still reads as a namespace violation: $out"

printf -- '- [ ] B-rev-sigterm-leak server-probe SIGTERM stops only the worker\n' >> "$FIX/a17/memory/backlog.md"
printf -- '- [x] B-rev-sigterm-leak (fixed ab753a3) scheduler stopped on SIGTERM via onDrain\n' >> "$FIX/a17/memory/backlog-done.md"
out="$(H verify --repo "$FIX/a17" 2>&1)"; rc=$?
{ [ "$rc" -eq 1 ] && case "$out" in *b-rev-sigterm-leak*) true ;; *) false ;; esac; } \
  && ok "(A17) a DESCRIPTIVE id in both files is still caught" \
  || no "(A17) descriptive id no longer caught (rc=$rc): $out"


# --- A18 drop-stale: the action verify asks for, with the open text kept ---------------------------
# verify says "stale open copy (remove it)" and, before this, offered no safe way to do it — which is
# how 31 real pairs accumulated. The risk it has to defuse: closing an entry REWRITES it into a
# description of the fix, so the open copy is often the only statement of the problem. Deleting it
# outright loses that; re-adding it as a bullet would create a duplicate definition the two-file
# verify cannot see. It is kept as an indented quote instead.
mkdir -p "$FIX/a18/memory"
printf -- '- [ ] B-A18-STALE checks/ssh.ts maps a null exit code to 0 so a killed command reads as success\n' \
  > "$FIX/a18/memory/backlog.md"
printf -- '- [ ] B-A18-LIVE untouched open entry\n' >> "$FIX/a18/memory/backlog.md"
printf -- '- [x] B-A18-STALE (fixed abc1234) null exit code now maps to exit_signal failure\n' \
  > "$FIX/a18/memory/backlog-done.md"
H drop-stale --repo "$FIX/a18" --id B-A18-STALE >/dev/null 2>&1
grep -q -- "B-A18-STALE" "$FIX/a18/memory/backlog.md" \
  && no "(A18) the stale open copy is still in backlog.md" \
  || ok "(A18) the stale open copy left backlog.md"
grep -q -- "B-A18-LIVE" "$FIX/a18/memory/backlog.md" \
  && ok "(A18) the unrelated open entry was not touched" \
  || no "(A18) removed more than the named id"
grep -q "killed command reads as success" "$FIX/a18/memory/backlog-done.md" \
  && ok "(A18) the open copy's problem text is kept in the archive" \
  || no "(A18) the problem statement was destroyed"
[ "$(grep -c -- '^- \[x\] B-A18-STALE' "$FIX/a18/memory/backlog-done.md")" = "1" ] \
  && ok "(A18) the archive did not gain a second definition of the id" \
  || no "(A18) the quoted copy was re-defined as a bullet"
H verify --repo "$FIX/a18" >/dev/null 2>&1 \
  && ok "(A18) the namespace is disjoint afterwards" \
  || no "(A18) verify still reports a violation after drop-stale"

# it must refuse the two shapes where "stale" is not established
printf -- '- [ ] B-A18-NOARCH src/x.ts open only\n' >> "$FIX/a18/memory/backlog.md"
H drop-stale --repo "$FIX/a18" --id B-A18-NOARCH >/dev/null 2>&1 \
  && no "(A18) removed an id the archive never recorded" \
  || ok "(A18) refuses an id that is not in the archive"
# An archived copy with no recorded reason is NOT a refusal any more — since 2026-09-21 bare ticks are
# archived too, so refusing left such a pair with no remedy at all and the open copy blocking every
# run. It proceeds and says what the decision rested on; the removed text is quoted in the archive.
printf -- '- [ ] B-A18-SILENT src/y.ts open copy\n' >> "$FIX/a18/memory/backlog.md"
printf -- '- [x] B-A18-SILENT src/y.ts ticked with no resolution marker\n' >> "$FIX/a18/memory/backlog-done.md"
out="$(H drop-stale --repo "$FIX/a18" --id B-A18-SILENT 2>&1)"
grep -q -- "B-A18-SILENT" "$FIX/a18/memory/backlog.md" \
  && no "(A18) a pair whose archived copy is a bare tick has no remedy — the open copy stays forever" \
  || ok "(A18) a bare-tick closure can still be settled"
case "$out" in *"BARE TICK"*) ok "(A18) it says the decision rested on a bare tick" ;;
  *) no "(A18) removed it without saying the evidence was only a checkbox: $out" ;; esac
# but an archive entry that is not ticked at all is not a closure
printf -- '- [ ] B-A18-OPENARCH src/z.ts open in both files\n' >> "$FIX/a18/memory/backlog.md"
printf -- '- [ ] B-A18-OPENARCH src/z.ts sitting in the archive but NOT ticked\n' >> "$FIX/a18/memory/backlog-done.md"
H drop-stale --repo "$FIX/a18" --id B-A18-OPENARCH >/dev/null 2>&1 \
  && no "(A18) treated an unticked archive entry as a closure" \
  || ok "(A18) refuses when the archived entry is not even ticked"


# --- A19 RUN the hook, do not grep it -------------------------------------------------------------
# A14 asserts the wiring exists; that was not enough. Executing the installed hook showed the block
# never ran for `backlog`, `deploy`, `canary`, `worktree`, `using-zuvo`, `benchmark` or
# `agent-benchmark`: the retro-gate exemption calls runs_append and exits 0 before reaching it. The
# same hole had silently disabled the namespace gate for those seven skills since it shipped — and
# `backlog` is the skill that writes the file. So this drives append-runlog for real, with ZUVO_HOME
# pointed at a throwaway state dir so the fleet's runs.log is not polluted.
RUNLOG_BIN="$ROOT/scripts/zuvo-home/append-runlog"
mkdir -p "$FIX/a19/memory" "$FIX/a19home"
( cd "$FIX/a19" && git init -q . ) 2>/dev/null
printf -- '- [ ] B-A19-OPEN src/nineteen.ts still broken\n' > "$FIX/a19/memory/backlog.md"
printf -- '- [x] B-A19-DONE [FIXED abc1234] src/nineteen.ts off-by-one — fixed\n' >> "$FIX/a19/memory/backlog.md"
row="$(printf '%s\tbacklog\ta19\t1/1 PASS\t1 files\tOK\t1\t1m\thook end-to-end\t-\t-\t-\t-' \
  "$(date -u '+%Y-%m-%dT%H:%M:%SZ')")"
( cd "$FIX/a19" && ZUVO_HOME="$FIX/a19home" ZUVO_BIN="$ROOT/scripts/zuvo-home" \
    sh "$RUNLOG_BIN" "$row" ) >/dev/null 2>&1
[ -s "$FIX/a19home/runs.log" ] \
  && ok "(A19) the hook logged the run to the throwaway state dir" \
  || no "(A19) the hook did not log at all — the fixture is wrong, not the gate"
grep -q -- "B-A19-DONE" "$FIX/a19/memory/backlog-done.md" 2>/dev/null \
  && ok "(A19) a retro-EXEMPT skill still archives (the early exit no longer skips it)" \
  || no "(A19) the resolved entry never moved — the gate sits after an early exit again"
grep -q -- "B-A19-OPEN" "$FIX/a19/memory/backlog.md" \
  && ok "(A19) the open entry stayed open" \
  || no "(A19) the hook moved an entry that is not resolved"
[ "$(awk -F"\t" "\$3==\"a19\"" "$HOME/.zuvo/runs.log" 2>/dev/null | wc -l | tr -d " ")" = "0" ] \
  && ok "(A19) the real runs.log was not touched by the test" \
  || no "(A19) the test polluted the fleet runs.log"


# --- A20 an archived entry that reappears in the open file is SEEN -------------------------------
# Measured an hour after auto-archive went live: tgm-pulse's archive held the same three entries
# TWICE, in two identical sections. A skill rewrote memory/backlog.md from a copy it had read earlier,
# the resolved entries came back, and the next run archived them again. Neither the both-files guard
# nor `verify` noticed, and the reason is subtle: archiving MINTS an id for an entry that lacks one,
# so the archived copy keys as `id:b-a2026…` while the returning open copy keys as `fp:<hash>` — two
# keys that had stopped describing the same thing. Identity now includes the pre-mint content key.
# Note what did NOT catch this: a conservation check that only looks for LOST lines passes happily
# while data is being duplicated.
mkfixture "$FIX/a20"
printf -- '- [x] src/twenty.ts rounds half-up where the spec says half-even — FIXED 2020202\n' \
  >> "$FIX/a20/memory/backlog.md"
H archive --repo "$FIX/a20" >/dev/null 2>&1
grep -q "B-A[0-9]\{8\}-" "$FIX/a20/memory/backlog-done.md" \
  && ok "(A20) the id-less entry got a minted id on the way in" \
  || no "(A20) fixture wrong: nothing was minted, so this asserts nothing"
# the skill puts it back, exactly as it was — without the minted id
printf -- '- [x] src/twenty.ts rounds half-up where the spec says half-even — FIXED 2020202\n' \
  >> "$FIX/a20/memory/backlog.md"
H verify --repo "$FIX/a20" >/dev/null 2>&1 \
  && no "(A20) the returning copy is invisible to verify — identity did not survive minting" \
  || ok "(A20) verify sees the returning copy as a both-files pair"
out="$(H archive --repo "$FIX/a20" 2>&1)"
case "$out" in *"BOTH files"*) ok "(A20) the second pass refuses instead of duplicating" ;;
  *) no "(A20) second pass did not refuse: $out" ;; esac
[ "$(grep -c "rounds half-up" "$FIX/a20/memory/backlog-done.md")" = "1" ] \
  && ok "(A20) the archive still holds exactly one copy" \
  || no "(A20) the archive holds $(grep -c 'rounds half-up' "$FIX/a20/memory/backlog-done.md") copies"

# --- A21 the resolution vocabulary matches what the fleet actually writes --------------------------
# 508 archived entries carried none of the original six markers. The tags on them showed why:
# "WYSLANE fala 5 — PR #83" (191 hits) means the finding went upstream, "[not a bug]" is a verdict,
# and so are ZROBIONE / ROZSTRZYGNIETE / OBALONE. The gap was not cosmetic — `drop-stale` refused a
# 20-id batch over "[not a bug]", and the archiver filed entries under "no recorded resolution" that
# recorded one. The false-positive direction is guarded too: "stale" is an ordinary English word, so
# it counts only inside brackets.
py_marker(){ python3 -c "
import sys; sys.path.insert(0, '$ROOT/scripts/zuvo-home')
import zuvo_backlog_parse as zb
print('YES' if zb.has_resolution_marker(sys.argv[1]) else 'NO')" "$1"; }
for form in "B-X ZROBIONE 2026-09-20 — komentarze poprawione" \
            "B-X [WYSLANE fala 5 — PR #83] moved upstream" \
            "B-X ROZSTRZYGNIETE Z KODU (2026-07-04): appka tworzy lite tylko przy ingest" \
            "B-X [not a bug] checked on develop, the helper does not spread defaults" \
            "B-X OBALONE 2026-09-20, wpis byl NIEPRAWDZIWY"; do
  [ "$(py_marker "$form")" = "YES" ] \
    && ok "(A21) recognised: ${form:0:34}" \
    || no "(A21) NOT recognised as a resolution: $form"
done
[ "$(py_marker "B-X the loader serves a stale cache entry after invalidation")" = "NO" ] \
  && ok "(A21) bare 'stale' in prose is not a resolution" \
  || no "(A21) prose containing 'stale' reads as resolved — unresolved work would be archived as done"
# The measured false positive that forced the wrapped verdicts to OPEN their clause. This exact entry
# was mislabelled by the first version of the widened vocabulary: \bstale\b matches inside
# "stale-index", and the clause was parenthesised, so prose about a bug read as a verdict.
[ "$(py_marker "B-R12 RankingHandler wired to use dragRanking (also fixes inline stale-index bug)")" = "NO" ] \
  && ok "(A21) a parenthesised mention of a stale-index BUG is not a verdict" \
  || no "(A21) prose in brackets reads as a resolution — this archived live work as done"
[ "$(py_marker "B-X [STALE — zweryfikowane w kodzie, fala 2] teza nie potwierdzona")" = "YES" ] \
  && ok "(A21) a clause that OPENS with the verdict still counts" \
  || no "(A21) the narrowing broke the real verdict form"


# --- A22 the archiver must not CREATE a both-files pair -------------------------------------------
# Measured on the canonical backlog, by the archive run itself: one id labelled TWO entries in the
# open file, one ticked and one still open (B-20260905-STAGE1-SMOKE-DRAINING). Moving the ticked one
# put that id in both files, so the very next run was blocked by a violation the archiver produced a
# second earlier. Refusing quietly is not enough either — the report has to say the id is doing two
# jobs, because that is the actual defect in the data.
mkdir -p "$FIX/a22/memory"
printf -- '- [x] B-A22-DUP [FIXED 2222222] src/a.ts first meaning, finished\n' > "$FIX/a22/memory/backlog.md"
printf -- '- [ ] B-A22-DUP src/b.ts second, unrelated meaning, still open\n' >> "$FIX/a22/memory/backlog.md"
printf -- '- [x] B-A22-OK [FIXED 3333333] src/c.ts unrelated finished entry\n' >> "$FIX/a22/memory/backlog.md"
out="$(H archive --repo "$FIX/a22" 2>&1)"
grep -q -- "B-A22-DUP" "$FIX/a22/memory/backlog.md" \
  && ok "(A22) the double-duty id stayed in the open backlog" \
  || no "(A22) archived an id that another open entry still uses"
grep -q -- "B-A22-OK" "$FIX/a22/memory/backlog-done.md" \
  && ok "(A22) the unrelated resolved entry was still archived" \
  || no "(A22) one bad id blocked the whole run"
case "$out" in *"double duty"*) ok "(A22) the report names the id doing two jobs" ;;
  *) no "(A22) skipped it silently: $out" ;; esac
H verify --repo "$FIX/a22" >/dev/null 2>&1 \
  && ok "(A22) the namespace is still disjoint after archiving" \
  || no "(A22) the archive run created the violation it is supposed to prevent"


# --- A23 the content key must not collapse when the path ENDS the line ----------------------------
# The signature was "basename + the 8 words AFTER the path", which is empty whenever the path closes
# the sentence — a very common shape: "no global secureHeaders() middleware (apps/api/src/app.ts)".
# Every entry naming that file then keyed as "app.ts|". Measured in tgmcontest: R-9 (no secureHeaders)
# and R-1 (CORP header too broad) collided and were reported as a both-files violation, so the guard
# was pointing at two unrelated findings. The plan for this feature listed fp: collisions as
# UNMEASURED; this is what the measurement found.
key_of(){ python3 -c "
import sys; sys.path.insert(0, '$ROOT/scripts/zuvo-home')
import zuvo_backlog_parse as zb
print(zb.entry_key(sys.argv[1]))" "$1"; }
k1="$(key_of "R-9 [NIT] pre-existing: no global secureHeaders() middleware (apps/api/src/app.ts)")"
k2="$(key_of "R-3 [NIT] request id header missing on error envelopes (apps/api/src/app.ts)")"
[ "$k1" != "$k2" ] \
  && ok "(A23) two different findings ending with the same path get different keys" \
  || no "(A23) both collapsed to $k1 — the guard would pair unrelated entries"
# and the key must still survive closure in that same shape
k3="$(key_of "R-9 [NIT] pre-existing: no global secureHeaders() middleware (apps/api/src/app.ts) — FIXED abc1234 PR #99")"
[ "$k1" = "$k3" ] \
  && ok "(A23) the key survives closure when the path ends the line" \
  || no "(A23) closing the entry changed its key ($k1 -> $k3) — ARCHIVED would never be found"

# --- A24 drop-stale can act on a content key, not only an id --------------------------------------
# `verify` reports `fp:…` for the 65% of entries with no id. Until this, the only command that settles
# a pair took --id, so the reported defect had no available remedy — which is how the pairs piled up.
mkdir -p "$FIX/a24/memory"
printf -- '- [x] src/twentyfour.ts drops the retry budget on the second attempt\n' > "$FIX/a24/memory/backlog.md"
printf -- '- [ ] src/other.ts unrelated open entry\n' >> "$FIX/a24/memory/backlog.md"
H archive --repo "$FIX/a24" >/dev/null 2>&1
printf -- '- [x] src/twentyfour.ts drops the retry budget on the second attempt\n' >> "$FIX/a24/memory/backlog.md"
key="$(H verify --repo "$FIX/a24" 2>&1 | awk '/^  fp:/{print $1; exit}')"
[ -n "$key" ] && ok "(A24) verify reports a content key for an id-less pair" \
  || no "(A24) fixture produced no fp: pair, so the rest asserts nothing"
H drop-stale --repo "$FIX/a24" --key "$key" >/dev/null 2>&1
grep -q "drops the retry budget" "$FIX/a24/memory/backlog.md" \
  && no "(A24) --key did not remove the stale open copy" \
  || ok "(A24) --key removed exactly that stale open copy"
grep -q "unrelated open entry" "$FIX/a24/memory/backlog.md" \
  && ok "(A24) the unrelated entry is untouched" \
  || no "(A24) --key removed more than the named key"
H drop-stale --repo "$FIX/a24" >/dev/null 2>&1 \
  && no "(A24) drop-stale ran with neither --id nor --key" \
  || ok "(A24) drop-stale refuses when nothing is named"


# --- A25 an entry is NOT one line ------------------------------------------------------------------
# The defect this closes was the worst of the lot, and it survived 92 assertions because every fixture
# above is single-line. Real entries are not: tgm-pulse's archive holds three entries across 108 lines
# (continuation prose, file lists, recipes). Moving only the bullet line left the remainder orphaned in
# the open backlog — the entry split across two files — and byte conservation stayed green THROUGHOUT,
# because every line still existed somewhere. Conservation per line cannot see this; only per entry can.
mkdir -p "$FIX/a25/memory"
{ printf -- '- [x] B-A25-DONE [FIXED 2525252] src/a.ts first line of the entry\n'
  printf -- '  continuation: why the recipe was wrong\n'
  printf -- '\n'
  printf -- '  Files: src/a.ts, src/b.ts\n'
  printf -- '- [ ] B-A25-OPEN src/c.ts an open entry\n'
  printf -- '  with a continuation of its own\n'; } > "$FIX/a25/memory/backlog.md"
H archive --repo "$FIX/a25" >/dev/null 2>&1
grep -q "continuation: why the recipe was wrong" "$FIX/a25/memory/backlog-done.md" \
  && ok "(A25) the entry's continuation moved WITH it" \
  || no "(A25) the continuation stayed behind — the entry is split across two files"
grep -q "Files: src/a.ts" "$FIX/a25/memory/backlog-done.md" \
  && ok "(A25) a paragraph after a blank line is part of the entry" \
  || no "(A25) the block ended at the blank line and lost the paragraph"
grep -q "continuation: why the recipe was wrong" "$FIX/a25/memory/backlog.md" \
  && no "(A25) the continuation is ALSO still in the open file (duplicated)" \
  || ok "(A25) nothing of the archived entry is left in the open file"
grep -q "with a continuation of its own" "$FIX/a25/memory/backlog.md" \
  && ok "(A25) the open entry kept its own continuation" \
  || no "(A25) the block ran past the next bullet and took the open entry's lines"
# the header counts ENTRIES, not lines: a real archive in the wild said "(106 completed items)" for 3
grep -q "(1 completed items moved out)" "$FIX/a25/memory/backlog-done.md" \
  && ok "(A25) the section header counts entries, not lines" \
  || no "(A25) header: $(grep -m1 '^## ' "$FIX/a25/memory/backlog-done.md")"

# drop-stale has the same shape and had the same defect
mkdir -p "$FIX/a25b/memory"
{ printf -- '- [x] B-A25B [FIXED 9999999] src/d.ts the archived version\n'; } > "$FIX/a25b/memory/backlog-done.md"
{ printf -- '- [ ] B-A25B src/d.ts stale open copy, first line\n'
  printf -- '  stale continuation that must go with it\n'
  printf -- '- [ ] B-A25B-KEEP src/e.ts unrelated\n'; } > "$FIX/a25b/memory/backlog.md"
H drop-stale --repo "$FIX/a25b" --id B-A25B >/dev/null 2>&1
grep -q "stale continuation" "$FIX/a25b/memory/backlog.md" \
  && no "(A25) drop-stale left the continuation orphaned in the open file" \
  || ok "(A25) drop-stale removed the whole entry"
grep -q "stale continuation" "$FIX/a25b/memory/backlog-done.md" \
  && ok "(A25) and kept its text in the archive" \
  || no "(A25) the removed continuation is nowhere — text lost"
grep -q "B-A25B-KEEP" "$FIX/a25b/memory/backlog.md" \
  && ok "(A25) the next entry survived" \
  || no "(A25) drop-stale ate the following entry"


# --- A26 the contract must forbid hand-archiving ---------------------------------------------------
# Measured in the wild, 2026-09-21 18:49, tgm-pulse: something other than the helper wrote that
# archive. It copied the heading format, counted LINES as items ("106 completed items" for three
# entries) and replaced the existing sections, dropping the quoted open copies an earlier drop-stale
# had preserved. A hand-written archive has no lock, no conservation check, no minted ids and no
# refusal when the archive would be git-tracked beside an ignored backlog.
# The phrase has to be the SPECIFIC prohibition. A bare `grep -qi "by hand"` was VACUOUS on the
# include: it already contained "By hand: tick the box (`- [x]`), append the resolution marker…" — an
# unrelated sentence about marking an item resolved — so that half of the assertion passed identically
# against the pre-change file and proved nothing. Caught by the CQ audit of this range (Q17).
grep -q "never by hand" "$INCLUDE" \
  && ok "(A26) the include carries the specific prohibition, not just the words 'by hand'" \
  || no "(A26) the include never says 'never by hand' — the old assertion passed on unrelated prose"
grep -qi "Never archive by hand" "$SKILL" \
  && ok "(A26) the skill carries the specific prohibition" \
  || no "(A26) the skill never forbids hand-archiving — agents will hand-roll it"
# Negative control. The first version of this was a tautology: it grepped a temp file it had just
# filled with prose lacking the phrase, so it could only pass and never touched $INCLUDE — it would
# have stayed green if the assertion were weakened back to the vacuous `grep -qi "by hand"`. Found by
# the post-fix adversarial pass of the same review.
#
# What must be demonstrated is that the OLD matcher and the NEW one differ on exactly the text that
# made the old one vacuous: the include's pre-existing, unrelated sentence about ticking a box. So the
# control runs BOTH matchers over that one line and asserts they disagree. (A git-based control reading
# the pre-change blob was tried first and is not portable — the test farm runs from a copied tree that
# does not carry this repo's history.)
vac="$(mktemp "${TMPDIR:-/tmp}/a26.XXXXXX")"
printf 'By hand: tick the box (`- [x]`), append the resolution marker.\n' > "$vac"
grep -qi "by hand" "$vac" \
  && ok "(A26) the OLD matcher passes on unrelated prose — which is why it proved nothing" \
  || no "(A26) premise wrong: the control text does not even contain 'by hand'"
grep -q "never by hand" "$vac" \
  && no "(A26) the NEW matcher also passes on unrelated prose — still vacuous" \
  || ok "(A26) the NEW matcher rejects that same prose, so it is load-bearing"
rm -f "$vac"
grep -qi "Never archive by hand" "$SKILL" \
  && ok "(A26) the skill carries the specific prohibition" \
  || no "(A26) the skill never forbids hand-archiving — agents will hand-roll it"
grep -q "backlog-archive.py archive" "$SKILL" \
  && ok "(A26) the skill names the command that does it" \
  || no "(A26) the skill forbids hand-editing without naming the alternative"


# --- A27 the vocabulary's false-POSITIVE direction, with the inputs that broke it -----------------
# Every string below came from an adversarial pass on this range, and each one was read as RESOLVED
# before the fix. That direction archives OPEN work as done, which is the one failure mode here that
# loses information rather than merely adding noise. Three separate causes:
#   1. OBALONE/OBALONY/WYSLANE sat in the BARE list while a comment claimed they were bracket-only.
#   2. Polish negates with a preceding word, so \bzrobione\b matches inside "nie zrobione".
#   3. The wrapped rule only required the marker to OPEN the clause: "(stale-index bug remains)".
# The discriminator that survives all three is CASE — a verdict is a shouted stamp, prose is not —
# which also had to keep working for the 191-occurrence form "[WYSLANE fala 5 — PR #83]" and for the
# real bare form "OBALONE 2026-09-20, wpis był NIEPRAWDZIWY" in tgm-pulse.
marker_is(){ # marker_is <expected YES|NO> <body>
  got="$(python3 -c "
import sys; sys.path.insert(0, '$ROOT/scripts/zuvo-home')
import zuvo_backlog_parse as zb
print('YES' if zb.has_resolution_marker(sys.argv[1]) else 'NO')" "$2")"
  if [ "$got" = "$1" ]; then ok "(A27) $1: ${2:0:56}"; else
    no "(A27) expected $1 got $got for: $2"; fi
}
marker_is NO  "B-X (stale-index bug remains unfixed)"
marker_is NO  "B-X (stale cache invalidation still broken)"
marker_is NO  "B-X teza obalony w akapicie trzecim"
marker_is NO  "B-X wyslane do przegladu ale nie zrobione"
marker_is NO  "B-X nie rozwiazane do dzis"
marker_is NO  "B-X (not a bug tracker feature request)"
marker_is YES "B-X [WYSLANE fala 5 — PR #83] moved upstream"
marker_is YES "B-X **P-FIKSTURA — OBALONE 2026-09-20, wpis byl NIEPRAWDZIWY**"
marker_is YES "B-X [STALE — zweryfikowane w kodzie, fala 2]"
marker_is YES "B-X [not a bug] checked on develop"
marker_is YES "B-X ZROBIONE 2026-09-20 — komentarze poprawione"

# --- A28 a path-only entry must not collapse to "basename|" ---------------------------------------
# The first fix for the collapse moved the word window to BEFORE the path. An adversarial pass then
# pointed out the remaining hole: when BOTH windows are empty the key falls back to "basename|" again,
# so two path-only entries naming the same file collide exactly as before.
sig_key(){ python3 -c "
import sys; sys.path.insert(0, '$ROOT/scripts/zuvo-home')
import zuvo_backlog_parse as zb
print(zb.entry_key(sys.argv[1]))" "$1"; }
k_a="$(sig_key "src/app.ts")"
k_b="$(sig_key "src/app.ts trailing note")"
k_c="$(sig_key "another finding about src/app.ts")"
[ "$k_a" != "$k_c" ] && ok "(A28) a path-only entry and a described one differ" \
  || no "(A28) both collapsed to $k_a"
[ "$k_b" != "$k_a" ] && ok "(A28) a trailing note changes the key" \
  || no "(A28) trailing note ignored ($k_b)"
# The property dedup actually RELIES on, which "different text → different key" does not imply: a
# regression to a per-entry unique key (a hash of the raw line, say) satisfies every assertion above
# while breaking dedup entirely. (post-fix adversarial pass, same review)
[ "$(sig_key "src/app.ts")" = "$(sig_key "src/app.ts")" ] \
  && ok "(A28) the same entry text always yields the same key" \
  || no "(A28) the key is not stable for identical input — dedup cannot work"
[ "$(sig_key "  src/app.ts  ")" = "$k_a" ] \
  && ok "(A28) surrounding whitespace does not change the key" \
  || no "(A28) whitespace changes the key, so a reformat breaks dedup"


# --- A29 a warning the archiver prints must SURVIVE the hook ---------------------------------------
# A19 proved the hook archives. It did not prove the hook REPORTS. The gap, found by the structure
# audit of this range: append-runlog filtered the archiver's stdout through an allowlist of three
# prefixes (moved|minted|HELD), while the archiver also prints "NOT MOVED, id does double duty: …" —
# a backlog-DATA defect, one id serving two entries (A22). Through the hook, which is the normal path
# for every skill run, that line was dropped and the run looked clean. An allowlist in bash has to be
# kept in sync with prints in python and nothing checked it; the filter is now a denylist of the one
# quiet line, so a message added later surfaces by default.
mkdir -p "$FIX/a29/memory" "$FIX/a29home"
( cd "$FIX/a29" && git init -q . ) 2>/dev/null
printf -- '- [x] B-A29-DUP [FIXED 2929292] src/a.ts first meaning, finished\n' > "$FIX/a29/memory/backlog.md"
printf -- '- [ ] B-A29-DUP src/b.ts second, unrelated meaning, still open\n' >> "$FIX/a29/memory/backlog.md"
row29="$(printf '%s\tbacklog\ta29\t1/1 PASS\t1 files\tOK\t1\t1m\thook reports warnings\t-\t-\t-\t-' \
  "$(date -u '+%Y-%m-%dT%H:%M:%SZ')")"
hook_err="$( ( cd "$FIX/a29" && ZUVO_HOME="$FIX/a29home" ZUVO_BIN="$ROOT/scripts/zuvo-home" \
    sh "$ROOT/scripts/zuvo-home/append-runlog" "$row29" ) 2>&1 >/dev/null )"
case "$hook_err" in *"double duty"*) ok "(A29) the double-duty warning reached the hook's stderr" ;;
  *) no "(A29) the hook swallowed a data-integrity warning: $hook_err" ;; esac
# and the quiet line must stay quiet, or every run prints noise
mkdir -p "$FIX/a29b/memory" "$FIX/a29bhome"
( cd "$FIX/a29b" && git init -q . ) 2>/dev/null
printf -- '- [ ] B-A29B src/c.ts nothing resolved here\n' > "$FIX/a29b/memory/backlog.md"
quiet_err="$( ( cd "$FIX/a29b" && ZUVO_HOME="$FIX/a29bhome" ZUVO_BIN="$ROOT/scripts/zuvo-home" \
    sh "$ROOT/scripts/zuvo-home/append-runlog" "$row29" ) 2>&1 >/dev/null )"
# Asserting the ABSENCE of a literal ("nothing to do") passes vacuously the moment that wording
# changes — and would also pass if the hook crashed and printed something else entirely. Assert the
# stream is empty, and separately that the hook did run. (post-fix adversarial pass, same review)
[ -z "$quiet_err" ] \
  && ok "(A29) a run with nothing to archive prints NOTHING on stderr" \
  || no "(A29) unexpected stderr on a quiet run: $quiet_err"
[ -s "$FIX/a29bhome/runs.log" ] \
  && ok "(A29) and the hook did run (row appended to the throwaway log)" \
  || no "(A29) the quiet assertion passed because the hook never ran at all"


# --- A30 a fenced code block inside an entry is content, not structure ----------------------------
# A25 made entries move whole. The behaviour audit of this range then found the boundary still breaks
# on a recipe: a flush-left "# comment" inside a ``` fence matched the heading rule, so the entry was
# cut there and the rest orphaned — the exact split A25 exists to prevent, reached by a different
# input, and INVISIBLE to both conservation checks because they verify what was moved, not where the
# boundary fell.
mkdir -p "$FIX/a30/memory"
{ printf -- '- [x] B-A30 [FIXED 3030303] memory leak in the worker pool\n'
  printf -- '\n'
  printf -- 'Recipe:\n'
  printf -- '```\n'
  printf -- '# restart cleanly before profiling\n'
  printf -- 'systemctl restart workers\n'
  printf -- '```\n'
  printf -- '\n'
  printf -- 'Confirmed clean after 3 runs.\n'
  printf -- '- [ ] B-A30-OPEN the second leak candidate is still open\n'; } > "$FIX/a30/memory/backlog.md"
H archive --repo "$FIX/a30" >/dev/null 2>&1
for needle in "restart cleanly before profiling" "systemctl restart workers" "Confirmed clean after 3 runs"; do
  grep -q "$needle" "$FIX/a30/memory/backlog-done.md" \
    && ok "(A30) moved with the entry: ${needle:0:34}" \
    || no "(A30) left behind in the open file: $needle"
done
grep -q "restart cleanly" "$FIX/a30/memory/backlog.md" \
  && no "(A30) the fenced recipe is ALSO still in the open file" \
  || ok "(A30) nothing of the fenced recipe stayed behind"
grep -q "B-A30-OPEN" "$FIX/a30/memory/backlog.md" \
  && ok "(A30) the following open entry survived" \
  || no "(A30) the block ran past the next bullet"

# --- A31 a CRLF backlog is archivable ------------------------------------------------------------
# The pre-write identity check compared lines[idx].rstrip("\n") against Entry.raw. splitlines() treats
# \r\n as ONE terminator and yields a \r-free line; keepends=True keeps the \r. So on a CRLF file every
# entry failed the check and archive/drop-stale refused FOREVER with "changed under the lock — re-run",
# a message that points at concurrency. Windows tooling and pasted content produce CRLF.
mkdir -p "$FIX/a31/memory"
printf -- '- [x] B-A31 [FIXED 3131313] src/a.ts done\r\n  its continuation line\r\n- [ ] B-A31-OPEN src/b.ts open\r\n' \
  > "$FIX/a31/memory/backlog.md"
out="$(H archive --repo "$FIX/a31" 2>&1)"
case "$out" in *"moved 1 entries"*) ok "(A31) a CRLF backlog archives" ;;
  *) no "(A31) CRLF refused: $out" ;; esac
grep -q "its continuation line" "$FIX/a31/memory/backlog-done.md" 2>/dev/null \
  && ok "(A31) the CRLF entry moved whole" \
  || no "(A31) CRLF continuation did not move"

# --- A32 drop-stale --id must find an ORDINAL id, which is filed under a content key --------------
# entry_key() files `B-70` under `fp:…` on purpose (an ordinal is a position, not an identity). The
# command built "id:b-70" by hand instead of asking, so the form its own usage line advertises always
# answered "not defined in backlog.md" about an entry sitting in the file. Two auditors found it
# independently; A18 never saw it because every id it uses is a real (non-ordinal) one.
mkdir -p "$FIX/a32/memory"
printf -- '- [x] B-70 src/seventy.ts loses the cursor position on resize\n' > "$FIX/a32/memory/backlog.md"
printf -- '- [ ] B-71 src/other.ts unrelated open entry\n' >> "$FIX/a32/memory/backlog.md"
H archive --repo "$FIX/a32" >/dev/null 2>&1
printf -- '- [x] B-70 src/seventy.ts loses the cursor position on resize\n' >> "$FIX/a32/memory/backlog.md"
H verify --repo "$FIX/a32" >/dev/null 2>&1 \
  && no "(A32) fixture produced no pair, so the rest asserts nothing" \
  || ok "(A32) verify reports the ordinal-id pair"
out="$(H drop-stale --repo "$FIX/a32" --id B-70 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && ok "(A32) --id with an ordinal id is accepted" \
  || no "(A32) --id B-70 refused an entry that exists: $out"
grep -q "loses the cursor position" "$FIX/a32/memory/backlog.md" \
  && no "(A32) the stale open copy is still in backlog.md" \
  || ok "(A32) the stale open copy was removed"
grep -q "unrelated open entry" "$FIX/a32/memory/backlog.md" \
  && ok "(A32) the neighbouring ordinal entry is untouched" \
  || no "(A32) --id B-70 removed B-71 as well"
H verify --repo "$FIX/a32" >/dev/null 2>&1 \
  && ok "(A32) verify is clean afterwards" || no "(A32) verify still reports a violation"
# An ordinal that names TWO open entries names neither: refuse, and point at --key.
mkdir -p "$FIX/a32b/memory"
printf -- '- [ ] B-5 src/five.ts first thing under a reused number\n- [ ] B-5 src/cinq.ts a different thing, same number\n' > "$FIX/a32b/memory/backlog.md"
cp "$FIX/a32b/memory/backlog.md" "$FIX/a32b/before"
out="$(H drop-stale --repo "$FIX/a32b" --id B-5 2>&1)" \
  && no "(A32) an ambiguous ordinal was acted on" \
  || { printf '%s' "$out" | grep -q -- "--key" && ok "(A32) an ambiguous ordinal is refused and names --key" \
       || no "(A32) refused, but without saying how to disambiguate: $out"; }
cmp -s "$FIX/a32b/before" "$FIX/a32b/memory/backlog.md" \
  && ok "(A32) the refusal changed nothing" || no "(A32) the refusal still rewrote backlog.md"

# --- A33 a candidate that normalizes to NOTHING is refused, never matched -----------------------
# Measured on the live backlog 2026-10-09 (B-20261009-DEDUP-EMPTY-QUERY-OPEN): `lookup ""` and
# `lookup "   "` both answered `rc=10 OPEN fp:3eb416223e9e - backlog.md:186`, and line 186 is a
# `**Closed:** 2026-08-18.` continuation line — a DIFFERENT, already-closed entry. The SKILL's
# contract for OPEN is "update that entry in place", so an agent whose candidate text carried no
# signature words was instructed to overwrite an unrelated closed entry.
#
# The cause is one key, not two bugs: `normalize_signature` returns "|" for anything that strips to
# nothing, so every such line hashes to the SAME fp. That is why the second half below exists — the
# collision is not confined to a hand-typed empty query. Across ~/DEV on 2026-10-13, 11 of 58043
# entries normalize to nothing, 8 of them in ONE archive (tgm-survey-platform), and the fixture here
# shows what that costs: `verify` calls two unrelated resolution lines the same entry and reports a
# namespace VIOLATION. `append-runlog` runs `verify` as a blocking gate, so that false violation
# stops run-log appends for the whole repo.
mkdir -p "$FIX/a33/memory"
cat > "$FIX/a33/memory/backlog.md" <<'A33OPEN'
# Backlog

- [ ] B-REAL-ONE src/alpha.ts the quota target is not clamped to the sample size | conf: 80
- [ ] **Closed:** 2026-08-18.
A33OPEN
cat > "$FIX/a33/memory/backlog-done.md" <<'A33DONE'
# Done

## Archived from backlog.md on 2026-09-01

- [x] 2026-10-04: PR #1692 (fb7720078b).
A33DONE
a33sum(){ cat "$FIX/a33/memory/backlog.md" "$FIX/a33/memory/backlog-done.md" | sha256sum | cut -d' ' -f1; }
A33_BEFORE="$(a33sum)"

# Every candidate that carries no signature: empty, whitespace-only, and the markers-only shape that
# produced the original report. Each must refuse with its OWN exit code — 0 would read as "file it as
# new" and 10 as "update that entry", and both are wrong answers to "this candidate has no content".
for q in "" "   " "**Closed:** 2026-08-18."; do
  out="$(H lookup --repo "$FIX/a33" "$q" 2>&1)"; rc=$?
  lbl="$(printf '%s' "$q" | sed 's/[^ -~]/?/g')"; [ -n "$lbl" ] || lbl="<empty>"
  case "$out" in OPEN*|ARCHIVED*) no "(A33) '$lbl' matched an entry: $out" ;;
                 *) ok "(A33) '$lbl' is not matched against any entry" ;; esac
  [ "$rc" -eq 13 ] && ok "(A33) '$lbl' exits 13" || no "(A33) '$lbl' exit was $rc, want 13 (0=ABSENT and 10=OPEN are both answers it must not give)"
  # The verdict TOKEN, not prose: `OPEN`/`ARCHIVED`/`ABSENT` are what a caller greps for, so the
  # refusal needs one of its own or it reads as a crash.
  case "$out" in NO-SIGNATURE*) ok "(A33) '$lbl' answers with the NO-SIGNATURE verdict" ;;
                 *) no "(A33) '$lbl' refuses without a verdict token: $out" ;; esac
done
# The refusal must name WHAT WAS STRIPPED, or the caller cannot tell a markers-only candidate from a
# genuinely empty one — the two need different fixes on the caller's side.
out="$(H lookup --repo "$FIX/a33" "**Closed:** 2026-08-18." 2>&1)"
case "$out" in *Closed*) ok "(A33) the markers-only refusal quotes the text it stripped" ;;
               *) no "(A33) the refusal does not show what was stripped: $out" ;; esac

# NARROW: the refusal must not swallow candidates that do carry a signature. A path with no words
# after it is the shape most likely to be caught by a sloppy guard, and it has a real key.
out="$(H lookup --repo "$FIX/a33" "src/alpha.ts" 2>&1)"; rc=$?
case "$rc" in 0|10|11) ok "(A33) a path-only candidate still gets a verdict (rc=$rc)" ;;
              *) no "(A33) a path-only candidate was refused too (rc=$rc): $out" ;; esac
out="$(H lookup --repo "$FIX/a33" B-REAL-ONE 2>&1)"; rc=$?
case "$out$rc" in OPEN*10) ok "(A33) a real open entry still reports OPEN, exit 10" ;;
                  *) no "(A33) the normal path regressed: $out rc=$rc" ;; esac

[ "$(a33sum)" = "$A33_BEFORE" ] && ok "(A33) the refusals wrote nothing" \
  || no "(A33) a refusing lookup rewrote the backlog files"

# The key itself, at the source: two DIFFERENT lines that both strip to nothing must not share an
# identity. Asserting this through `entry_key` rather than through `lookup` is deliberate — `verify`,
# `archive` and `index` all key the same way, and a fix confined to the lookup path would leave them
# agreeing that these two lines are one entry.
k1="$(python3 -c "
import sys; sys.path.insert(0, '$ROOT/scripts/zuvo-home')
import zuvo_backlog_parse as z; print(z.entry_key('**Closed:** 2026-08-18.'))")"
k2="$(python3 -c "
import sys; sys.path.insert(0, '$ROOT/scripts/zuvo-home')
import zuvo_backlog_parse as z; print(z.entry_key('2026-10-04: PR #1692 (fb7720078b).'))")"
[ -n "$k1" ] && [ "$k1" != "$k2" ] && ok "(A33) two different no-signature lines get different keys" \
  || no "(A33) both no-signature lines still key as '$k1' — the collision is unchanged"

# The verdict is a CONTRACT, so it lives in both copies of the contract — the include every skill
# loads and the skill that carries its own paraphrase. A code-only change here would leave agents
# reading "exit 10 / 11 / 0" and treating 13 as a crash. Same shape as A1 above.
for f in "$INCLUDE" "$SKILL"; do
  b="$(basename "$f")"
  grep -q "NO-SIGNATURE" "$f" && ok "(A33) $b documents the NO-SIGNATURE verdict" \
    || no "(A33) $b never mentions NO-SIGNATURE — the code answers something the contract does not"
  grep -q "13" "$f" && ok "(A33) $b names exit 13" || no "(A33) $b does not name exit 13"
done

# And the consequence that costs the most: `verify` is a blocking gate in append-runlog.
vout="$(H verify --repo "$FIX/a33" 2>&1)"; vrc=$?
[ "$vrc" -eq 0 ] && ok "(A33) verify is clean — two unrelated resolution lines are not one entry" \
  || no "(A33) verify still reports a violation between unrelated no-signature lines (rc=$vrc): ${vout%%$'\n'*}"


# --- A34 legacy pipe-table rows define their first-cell id (zuvo #390, RD-16330) -----------------
# Bug caught: `lookup <B-id>` answered ABSENT/0 for every `| B-… | … |` row in BOTH files — rdesigner's
# RD857-era backlog is ~5,500 such rows — so dedup re-filed archived findings as new.
mkdir -p "$FIX/a34/memory"
cat > "$FIX/a34/memory/backlog.md" <<'EOF'
# Backlog

| ID | Status | Key | Where | What |
|----|--------|-----|-------|------|
| B-RD16330-PROBE-LIVE | OPEN | a.ts\|BUG\|x | a.ts:1 | live row, same class as B-RD16330-MENTIONED-ONLY |
| B-238 | OPEN | b.ts\|BUG\|y | b.ts:2 | ordinal live row |
| see B-RD16330-NOT-A-DEFINITION | OPEN | c.ts\|BUG\|z | c.ts:3 | first cell is prose |

- [ ] B-RD16330-CHECKBOX checkbox control
EOF
cat > "$FIX/a34/memory/backlog-done.md" <<'EOF'
# Done

| ID | Status | Key | Where | What |
|----|--------|-----|-------|------|
| B-RD16330-PROBE-DONE | FIXED | d.ts\|BUG\|w | d.ts:4 | done row |
| B-239 | FIXED | e.ts\|BUG\|v | e.ts:5 | ordinal done row |
EOF
a34(){ # a34 <label> <id> <want-verdict> <want-rc>
  local out rc; out="$(H lookup --repo "$FIX/a34" "$2")"; rc=$?
  case "$out" in "$3"*) [ "$rc" -eq "$4" ] && ok "(A34) $1: $3/$4" || no "(A34) $1: exit $rc, want $4 ($out)" ;;
    *) no "(A34) $1: got '$out' rc=$rc, want $3/$4" ;; esac
}
a34 "legacy live row"            B-RD16330-PROBE-LIVE           OPEN     10
a34 "legacy done row"            B-RD16330-PROBE-DONE           ARCHIVED 11
a34 "ordinal live row"           B-238                          OPEN     10
a34 "ordinal done row"           B-239                          ARCHIVED 11
a34 "id in a later cell"         B-RD16330-MENTIONED-ONLY       ABSENT   0
a34 "id inside a prose 1st cell" B-RD16330-NOT-A-DEFINITION     ABSENT   0
a34 "checkbox control"           B-RD16330-CHECKBOX             OPEN     10

# --- A35 progress tags used to override the entry's own open box -------------------------------
mkdir -p "$FIX/a35/memory"
cat > "$FIX/a35/open" <<'EOF'
- [ ] [FIXED ON develop abc1234; awaiting push] B-open-one a.ts - still open
- [ ] [DONE PR #1] B-open-two b.ts - half done
EOF
cp "$FIX/a35/open" "$FIX/a35/memory/backlog.md"
out="$(H archive --repo "$FIX/a35" --min-resolved 1)"; rc=$?
[ "$rc" -eq 0 ] && cmp -s "$FIX/a35/open" "$FIX/a35/memory/backlog.md" \
  && [ ! -e "$FIX/a35/memory/backlog-done.md" ] \
  && ok "(A35) leading progress tags leave both open entries intact" \
  || no "(A35) archive moved or rewrote open work: $out"
held="$(printf '%s\n' "$out" | grep '^HELD ')"
[[ "$held" == "HELD 2 "*"unticked [ ]"* && "$held" != *$'\n'* ]] \
  && ok "(A35) archive explains the skipped entries once, even below the move threshold" \
  || no "(A35) missing or incorrect open-box summary: $out"

# --- A36 a real closure behind a long status tag must keep its original identity ----------------
mkdir -p "$FIX/a36/memory"
cp "$FIX/a35/open" "$FIX/a36/memory/backlog.md"
closed='- [x] [FIXED ON develop abc1234; pushed] B-closed c.ts - finished'
printf '%s\n' "$closed" >> "$FIX/a36/memory/backlog.md"
out="$(H status --repo "$FIX/a36")"; rc=$?
[ "$rc" -eq 12 ] && [[ "$out" == *"1 resolved entries"*"2 genuinely open"* ]] \
  && ok "(A36) status counts only the ticked entry as resolved" \
  || no "(A36) status counted progress as completion: $out (rc=$rc)"
out="$(H archive --repo "$FIX/a36" --min-resolved 1)"; rc=$?
[ "$rc" -eq 0 ] && grep -Fxq -- "$closed" "$FIX/a36/memory/backlog-done.md" \
  && ok "(A36) a long status tag does not cause a second id to be minted" \
  || no "(A36) closure missing or rewritten: $out"
out="$(H verify --repo "$FIX/a36")"; rc=$?
[ "$rc" -eq 0 ] && [ "$out" = "OK disjoint: 2 open, 1 archived" ] \
  && ok "(A36) verify agrees with the open and archived counts after the move" \
  || no "(A36) verify disagrees with the expected partition: $out (rc=$rc)"

# --- A37 the pre-mint lookup key is an alias for the same archived entry -----------------------
mkdir -p "$FIX/a37/memory"
printf -- '- [x] src/quota.ts repair the quota check\n' > "$FIX/a37/memory/backlog.md"
H archive --repo "$FIX/a37" --min-resolved 1 >/dev/null \
  && out="$(H verify --repo "$FIX/a37")" && [ "$out" = "OK disjoint: 0 open, 1 archived" ] \
  && ok "(A37) verify counts a minted entry once" \
  || no "(A37) verify counted the pre-mint alias as another entry: $out"

# --- A38 a bracketed id before a status tag used to lose to an id mentioned after the tag --------
mkdir -p "$FIX/a38/memory"
printf -- '- [x] [B-real] [FIXED ON develop abc1234; pushed] B-related is tracked separately\n- [ ] B-related d.ts - still open\n' \
  > "$FIX/a38/memory/backlog.md"
out="$(H archive --repo "$FIX/a38" --min-resolved 1)"; rc=$?
[ "$rc" -eq 0 ] && grep -Fq -- '[B-real]' "$FIX/a38/memory/backlog-done.md" 2>/dev/null \
  && ok "(A38) the entry keeps its own bracketed id, not the one it mentions" \
  || no "(A38) the mentioned id was taken for the entry's own: $out (rc=$rc)"

# A39: A B- prefix in a status is not a definition. Nested brackets belong to the tag.
mkdir -p "$FIX/a39/memory"
cat > "$FIX/a39/memory/backlog.md" <<'EOF'
- [ ] [B-team triage] B-real a.ts - open
- [ ] [triage [team]] B-nested b.ts - open
- [ ] [B-owner] B-related c.ts - reference
- [ ] [triage [team]] see B-mention
- [ ] [B-noted, P1] B-other d.ts - annotated id
EOF
a39() {
  local out rc
  out=$(H lookup --repo "$FIX/a39" "$1"); rc=$?
  if [ "$rc" = "$2" ]; then ok "(A39) $1: $out"
  else no "(A39) $1: $out (rc=$rc, expected $2)"; fi
}
a39 B-real 10
a39 B-team 0
a39 B-nested 10
a39 B-owner 10
a39 B-related 0
a39 B-mention 0
a39 B-noted 10
a39 B-other 0

# --- A40 B-prefixed tags, long nested labels, and backtrack guard on DEF_ID_RE / BODY_ID_RE -------
if py "
def def_id(body):
    m = z.DEF_ID_RE.match('- [ ] ' + body)
    return m.group(1) if m else ''
def body_id(body):
    m = z.BODY_ID_RE.match(body)
    return m.group(1) if m else ''
cases = [
    ('[B-team triage] B-real', 'B-real'),
    ('[B-team triage] prose', ''),
    ('[B-team triage] see B-other', ''),
    ('[triage [nested label well over twenty chars]] B-real', 'B-real'),
    ('[B-topic: x] B-real', 'B-real'),
    ('[B-topic: x] prose', ''),
    ('[B-area/x] B-real', 'B-real'),
    ('[B-area/x] prose', ''),
    ('[B-x] [FIXED abc] B-y', 'B-x'),
    ('[B-x, note] trailing text', 'B-x'),
    ('[B-x; note] B-y', 'B-x'),
    ('[B-x]: text', 'B-x'),
    ('see B-x', ''),
]
bad = [(s, want, def_id(s), body_id(s)) for s, want in cases if def_id(s) != want or body_id(s) != want]
if bad:
    print(bad)
    sys.exit(1)
"; then ok "(A40) DEF_ID_RE and BODY_ID_RE handle B-prefixed tags, long nested labels, and reserved ids"
else no "(A40) DEF_ID_RE / BODY_ID_RE mismatch on id-vs-tag cases"; fi

echo "RESULT: PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ] || exit 1
