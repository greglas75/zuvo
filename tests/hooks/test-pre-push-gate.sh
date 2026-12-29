#!/usr/bin/env bash
# Task 4 — pre-push gate. Feeds synthetic git-native pre-push stdin
# ("<localref> <localsha> <remoteref> <remotesha>") and asserts exit codes.
# Agent cases force ZUVO_AGENT=1 for determinism; the human case strips env.
set -u
# This suite exercises the CONTENT-KEY logic; the adversarial proof-of-work layer (added
# 2026-07-23) is covered by test-review-proof-gate.sh. Grandfather it off here so these
# fixtures test content-keying in isolation, exactly as they did before that layer existed.
export PG_REVIEW_PROOF_CUTOFF=99999999999

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
GATE="$ROOT/hooks/pre-push-gate.sh"
fail=0
pass() { printf 'PASS: %s\n' "$1"; }
bad()  { printf 'FAIL: %s\n' "$1"; fail=1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
(
  cd "$TMP" || exit 1
  git init -q -b main 2>/dev/null || { git init -q; git symbolic-ref HEAD refs/heads/main; }
  git config user.email t@t.t; git config user.name t; git config commit.gpgsign false
  echo base > base.txt; git add -A; git commit -qm base
) || { bad "fixture init"; echo "SOME FAILED"; exit 1; }
cd "$TMP" || exit 1
MAIN=$(git rev-parse HEAD)

# substantial feature: 3 prod files
git checkout -q -b feature
mkdir -p src; echo a > src/a.sh; echo b > src/b.sh; echo c > src/c.sh
git add -A; git commit -qm feat
FHEAD=$(git rev-parse HEAD)

# small: 1 prod file
echo tiny > src/tiny.sh; git add -A; git commit -qm tiny
SMALL=$(git rev-parse HEAD)

# docs-only (200 lines)
mkdir -p docs; for i in $(seq 1 200); do echo "l$i" >> docs/big.md; done
git add -A; git commit -qm docs
DOCS=$(git rev-parse HEAD)

ZEROS=0000000000000000000000000000000000000000

agent_gate() { ZUVO_AGENT=1 PG_REPO_ROOT="$TMP" bash "$GATE"; }     # stdin via pipe
human_gate() { env -i PATH="$PATH" PG_REPO_ROOT="$TMP" bash "$GATE"; }

# (a) substantial + unreviewed → exit 1
printf 'refs/heads/feature %s refs/heads/feature %s\n' "$FHEAD" "$MAIN" | agent_gate >/dev/null 2>&1
[ "$?" -eq 1 ] && pass "(a) substantial unreviewed push BLOCKED (exit 1)" || bad "(a) should block (exit 1)"

# An early match must survive a ref list much larger than a pipe buffer.
{
  printf 'refs/heads/feature %s refs/heads/feature %s\n' "$FHEAD" "$MAIN"
  awk -v zero="$ZEROS" -v base="$MAIN" 'BEGIN {for (i=1; i<=20000; i++) print "refs/heads/old" i, zero, "refs/heads/old" i, base}'
} | agent_gate >/dev/null 2>&1
[ "$?" -eq 1 ] && pass "large native input still blocks the unreviewed push" \
  || bad "large native input bypassed the push gate"

# (f) new branch (remote all-zeros) → merge-base..head, still evaluates → 1
printf 'refs/heads/feature %s refs/heads/feature %s\n' "$FHEAD" "$ZEROS" | agent_gate >/dev/null 2>&1
[ "$?" -eq 1 ] && pass "(f) new-branch uses merge-base, blocks unreviewed (exit 1)" || bad "(f) new-branch should evaluate+block"

# (e) escape valve → 0
printf 'refs/heads/feature %s refs/heads/feature %s\n' "$FHEAD" "$MAIN" | ZUVO_ALLOW_ADHOC=1 ZUVO_AGENT=1 PG_REPO_ROOT="$TMP" bash "$GATE" >/dev/null 2>&1
[ "$?" -eq 0 ] && pass "(e) ZUVO_ALLOW_ADHOC=1 → pass (exit 0)" || bad "(e) adhoc escape should pass"

# (e2) the bypass is really logged: the gate said "(logged)" while nothing was written, so 24 caretaker
# bypasses in rdesigner (B-307, 2026-10-23) could not be audited from any log.
ADHOC_LOG="$TMP/adhoc/bypass.log"
printf 'refs/heads/feature %s refs/heads/feature %s\n' "$FHEAD" "$MAIN" \
  | ZUVO_ADHOC_LOG="$ADHOC_LOG" ZUVO_ADHOC_REASON="take review ran in step 3a" ZUVO_ALLOW_ADHOC=1 ZUVO_AGENT=1 PG_REPO_ROOT="$TMP" bash "$GATE" 2>"$TMP/adhoc.err" >/dev/null
if [ "$(wc -l <"$ADHOC_LOG" 2>/dev/null)" -eq 1 ] && awk -F'\t' -v h="$FHEAD" '$3=="pre-push" && index($7,h) && $8=="take review ran in step 3a"' "$ADHOC_LOG" | grep -q . \
  && grep -q "logged to $ADHOC_LOG" "$TMP/adhoc.err"; then
  pass "(e2) ZUVO_ALLOW_ADHOC=1 writes one bypass line with the pushed ref and the reason"
else bad "(e2) adhoc bypass not logged: $(cat "$ADHOC_LOG" "$TMP/adhoc.err" 2>&1)"; fi
# (e3) an unwritable log still lets the push through, and the message no longer claims it was logged
printf 'refs/heads/feature %s refs/heads/feature %s\n' "$FHEAD" "$MAIN" \
  | ZUVO_ADHOC_LOG="/dev/null/nope/bypass.log" ZUVO_ALLOW_ADHOC=1 ZUVO_AGENT=1 PG_REPO_ROOT="$TMP" bash "$GATE" 2>"$TMP/adhoc.err" >/dev/null
[ "$?" -eq 0 ] && grep -q "NOT logged" "$TMP/adhoc.err" && pass "(e3) unwritable bypass log → pass, says NOT logged" || bad "(e3) unwritable log: $(cat "$TMP/adhoc.err")"

# (g) human push (no agent env) → 0 even though substantial+unreviewed
printf 'refs/heads/feature %s refs/heads/feature %s\n' "$FHEAD" "$MAIN" | human_gate >/dev/null 2>&1
[ "$?" -eq 0 ] && pass "(g) human push exempt (exit 0)" || bad "(g) human push should pass"

# now make it reviewed: artifact covering the REAL range MAIN..FHEAD + files a/b/c
mkdir -p memory/reviews
cat > memory/reviews/cov.md <<ART
<!-- zuvo-review -->
range: $MAIN..$FHEAD
files: src/a.sh, src/b.sh, src/c.sh
verdict: PASS
-->
ART
# (b) reviewed → 0
printf 'refs/heads/feature %s refs/heads/feature %s\n' "$FHEAD" "$MAIN" | agent_gate >/dev/null 2>&1
[ "$?" -eq 0 ] && pass "(b) reviewed range → pass (exit 0)" || bad "(b) reviewed should pass"

# (c) small range → 0
printf 'refs/heads/feature %s refs/heads/feature %s\n' "$SMALL" "$FHEAD" | agent_gate >/dev/null 2>&1
[ "$?" -eq 0 ] && pass "(c) small (1-file) range → pass (exit 0)" || bad "(c) small range should pass"

# (d) docs-only → 0
printf 'refs/heads/feature %s refs/heads/feature %s\n' "$DOCS" "$SMALL" | agent_gate >/dev/null 2>&1
[ "$?" -eq 0 ] && pass "(d) docs-only range → pass (exit 0)" || bad "(d) docs-only should pass"

# (h1) malformed stdin (not native, not 'git push') → fail-open 0
printf 'this is garbage not a pre-push line\n' | agent_gate >/dev/null 2>&1
[ "$?" -eq 0 ] && pass "(h1) malformed stdin → fail-open (exit 0)" || bad "(h1) malformed should fail-open"

# (h2) native format but non-existent repo → fail-open 0
printf 'refs/heads/x %s refs/heads/x %s\n' "$FHEAD" "$MAIN" | ZUVO_AGENT=1 PG_REPO_ROOT="$TMP/nope-zzz" bash "$GATE" >/dev/null 2>&1
[ "$?" -eq 0 ] && pass "(h2) non-existent repo → fail-open (exit 0)" || bad "(h2) no-repo should fail-open"

# (h3) garbled local sha (non-hex) → skip line → 0
printf 'refs/heads/feature NOTAHEXSHA refs/heads/feature %s\n' "$MAIN" | agent_gate >/dev/null 2>&1
[ "$?" -eq 0 ] && pass "(h3) garbled sha line skipped → fail-open (exit 0)" || bad "(h3) garbled sha should skip"

# --- PreToolUse mode (Claude/Codex): content-keyed via merge-base..HEAD ---
# HEAD = the 3-prod-file commit, so merge-base(main)..HEAD = src/a,b,c only.
git checkout -q -B ptu "$FHEAD" 2>/dev/null
rm -f memory/reviews/cov.md
pj() { printf '{"command":"git push origin ptu"}'; }

# (p1) agent + substantial unreviewed → BLOCK (works for Claude AND Codex via PreToolUse)
pj | env ZUVO_AGENT=1 PG_REPO_ROOT="$TMP" bash "$GATE" >/dev/null 2>&1
[ "$?" -eq 1 ] && pass "(p1) PreToolUse: agent push substantial unreviewed → BLOCK (exit 1)" || bad "(p1) should block"

# (p2) content-covering artifact → pass (no redundant review)
mkdir -p memory/reviews
cat > memory/reviews/cov.md <<ART
<!-- zuvo-review -->
range: $MAIN..$FHEAD
files: *
verdict: PASS
-->
ART
pj | env ZUVO_AGENT=1 PG_REPO_ROOT="$TMP" bash "$GATE" >/dev/null 2>&1
[ "$?" -eq 0 ] && pass "(p2) PreToolUse: content-covered → pass (exit 0)" || bad "(p2) covered should pass"

# (p3) ZUVO_ALLOW_ADHOC → pass
rm -f memory/reviews/cov.md
pj | env ZUVO_ALLOW_ADHOC=1 ZUVO_AGENT=1 PG_REPO_ROOT="$TMP" bash "$GATE" >/dev/null 2>&1
[ "$?" -eq 0 ] && pass "(p3) PreToolUse: ZUVO_ALLOW_ADHOC=1 → pass (exit 0)" || bad "(p3) adhoc should pass"

# (p4) human (no agent env) → pass even though unreviewed (G8)
pj | env -i PATH="$PATH" PG_REPO_ROOT="$TMP" bash "$GATE" >/dev/null 2>&1
[ "$?" -eq 0 ] && pass "(p4) PreToolUse: human push exempt (exit 0)" || bad "(p4) human should pass"

# (p5) legacy fallback when lib unavailable: point at a dir with no hooks/lib → runs.log path
NOLIB="$TMP/nolibhome"; mkdir -p "$NOLIB"
cp "$GATE" "$NOLIB/pre-push-gate.sh"   # copied alone → no sibling lib/ → PG_LIB_LOADED unset
printf '{"command":"git push origin ptu"}\n' | env HOME="$TMP/fakehome" ZUVO_AGENT=1 PG_REPO_ROOT="$TMP" bash "$NOLIB/pre-push-gate.sh" >/dev/null 2>&1
[ "$?" -eq 0 ] && pass "(p5) lib-absent → legacy runs.log fallback (no runs.log → warn+pass)" || bad "(p5) legacy fallback regressed"

# (p6) a worktree created inside a hooks-private worktree inherits its core.hooksPath (git copies config.worktree);
# once that worktree is gone git runs no hook at all (2026-10-24: 5 tgm-survey-platform worktrees) → BLOCK even
# under ZUVO_ALLOW_ADHOC, naming the fix; the unset restores the push.
git config extensions.worktreeConfig true
git worktree add -q --detach "$TMP/owner" ptu
git -C "$TMP/owner" config --worktree core.hooksPath "$TMP/owner-hooks"
mkdir -p "$TMP/owner-hooks"
git -C "$TMP/owner" worktree add -q --detach "$TMP/copy" ptu
rm -rf "$TMP/owner-hooks"
out=$(pj | env ZUVO_ALLOW_ADHOC=1 ZUVO_AGENT=1 PG_REPO_ROOT="$TMP/copy" bash "$GATE" 2>&1)
[ "$?" -eq 1 ] && case "$out" in *"git config --worktree --unset core.hooksPath"*) true ;; *) false ;; esac \
  && pass "(p6) PreToolUse: inherited core.hooksPath to a missing dir → BLOCK with the fix" || bad "(p6) dangling hooksPath should block: $out"
git -C "$TMP/copy" config --worktree --unset core.hooksPath
pj | env ZUVO_ALLOW_ADHOC=1 ZUVO_AGENT=1 PG_REPO_ROOT="$TMP/copy" bash "$GATE" >/dev/null 2>&1
[ "$?" -eq 0 ] && pass "(p6b) after the unset the push goes through" || bad "(p6b) unset should restore the push"

# (p6c) a repo-wide relative hooksPath missing in this worktree (husky's .husky/_ before npm install) is shared with
# the main checkout: unsetting it would be the wrong fix, so it only warns and the push goes on
git config --local core.hooksPath .husky/_
out=$(pj | env ZUVO_ALLOW_ADHOC=1 ZUVO_AGENT=1 PG_REPO_ROOT="$TMP/copy" bash "$GATE" 2>&1)
[ "$?" -eq 0 ] && case "$out" in *"WARNING core.hooksPath (local config)"*) true ;; *) false ;; esac \
  && pass "(p6c) repo-wide missing hooksPath → warning, push allowed" || bad "(p6c) repo-wide missing hooksPath should only warn: $out"
git config --local --unset core.hooksPath

# (c) --check is a dry run of the push of the current branch. It exited 0 and said nothing (empty stdin fell
# into the PreToolUse path), which read as a pass for work a real push blocks.
export GIT_CONFIG_GLOBAL=/dev/null
CK="$TMP/ck"; git init -q --bare "$TMP/ck.git"
git init -q -b main "$CK" 2>/dev/null || { git init -q "$CK"; git -C "$CK" symbolic-ref HEAD refs/heads/main; }
git -C "$CK" config user.email t@t.t; git -C "$CK" config user.name t; git -C "$CK" config commit.gpgsign false
git -C "$CK" remote add origin "$TMP/ck.git"
echo base > "$CK/base.txt"; git -C "$CK" add -A; git -C "$CK" commit -qm base; git -C "$CK" push -q -u origin main 2>/dev/null
# check [env...] — runs the dry run in the fixture; sets rc and out.
check() { out="$(cd "$CK" && env ZUVO_AGENT=1 PG_REPO_ROOT="$CK" "$@" bash "$GATE" --check </dev/null 2>&1)"; rc=$?; }
says() { case "$out" in *"$1"*) true ;; *) false ;; esac; }
check
[ "$rc" -eq 2 ] && says "nothing to push" && says "NOT EVALUATED" && ! says "PASS" \
  && pass "(c1) --check with nothing un-pushed: exit 2, says so, no pass" || bad "(c1) rc=$rc out=$out"
git -C "$CK" checkout -q -b feature; echo tiny > "$CK/tiny.sh"; git -C "$CK" add -A; git -C "$CK" commit -qm tiny
check
[ "$rc" -eq 0 ] && says "PASS — @unpushed.." && pass "(c2) --check below the threshold: passes and names the range" || bad "(c2) rc=$rc out=$out"
mkdir -p "$CK/src"; echo a > "$CK/src/a.sh"; echo b > "$CK/src/b.sh"; echo c > "$CK/src/c.sh"
git -C "$CK" add -A; git -C "$CK" commit -qm feat
check
[ "$rc" -eq 1 ] && says "BLOCKED" && pass "(c3) --check on unreviewed work: BLOCKED, as the push would be" || bad "(c3) rc=$rc out=$out"
real="$(cd "$CK" && printf 'refs/heads/feature %s refs/heads/feature %s\n' "$(git rev-parse HEAD)" "$ZEROS" \
  | ZUVO_AGENT=1 PG_REPO_ROOT="$CK" bash "$GATE" 2>&1)"; rrc=$?
[ "$rrc" -eq 1 ] && [ "$(grep -o 'unreviewed work ([^)]*)' <<<"$real")" = "$(grep -o 'unreviewed work ([^)]*)' <<<"$out")" ] \
  && pass "(c4) --check and the real push judge the same range" || bad "(c4) real rc=$rrc: $real / check: $out"
check ZUVO_ALLOW_ADHOC=1 ZUVO_ADHOC_LOG="$TMP/ck-adhoc.log"
[ "$rc" -eq 1 ] && says "would skip this verdict" && [ ! -e "$TMP/ck-adhoc.log" ] \
  && pass "(c5) --check under ZUVO_ALLOW_ADHOC: same verdict, nothing logged as a bypass" || bad "(c5) rc=$rc out=$out"
out="$(cd "$CK" && env -i PATH="$PATH" PG_REPO_ROOT="$CK" bash "$GATE" --check </dev/null 2>&1)"; rc=$?
[ "$rc" -eq 1 ] && says "human push is exempt" && pass "(c6) --check from a human shell still evaluates" || bad "(c6) rc=$rc out=$out"
git -C "$CK" push -q origin feature 2>/dev/null
check
[ "$rc" -eq 2 ] && ! says "PASS" && pass "(c7) --check after the push: not evaluated, not a pass" || bad "(c7) rc=$rc out=$out"
mkdir -p "$TMP/norepo"
out="$(cd "$TMP/norepo" && env ZUVO_AGENT=1 GIT_CEILING_DIRECTORIES="$TMP" bash "$GATE" --check </dev/null 2>&1)"; rc=$?
[ "$rc" -eq 2 ] && says "NOT EVALUATED" && pass "(c8) --check outside a repository: exit 2" || bad "(c8) rc=$rc out=$out"
# git itself runs the hook with the remote's name and URL, and with empty stdin when there is nothing to push.
out="$(cd "$CK" && ZUVO_AGENT=1 PG_REPO_ROOT="$CK" bash "$GATE" origin "$TMP/ck.git" </dev/null 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && [ -z "$out" ] && pass "(c9) git-native with nothing to push stays silent exit 0" || bad "(c9) rc=$rc out=$out"

# (d) exit 0 only ever means "evaluated and would pass".
line="refs/heads/x $(git -C "$CK" rev-parse HEAD) refs/heads/x $ZEROS"
out="$(cd "$TMP/norepo" && printf '%s\n' "$line" | env ZUVO_AGENT=1 GIT_CEILING_DIRECTORIES="$TMP" bash "$GATE" --check --stdin 2>&1)"; rc=$?
[ "$rc" -eq 2 ] && pass "(d1) ref lines outside a repository: exit 2" || bad "(d1) rc=$rc out=$out"

git -C "$CK" checkout -q -b dangling main; echo t > "$CK/t.sh"; git -C "$CK" add -A; git -C "$CK" commit -qm t
git -C "$CK" config --local core.hooksPath .nohooks
check
[ "$rc" -eq 2 ] && says "runs no gate" && pass "(d2) repo-wide dangling hooksPath: never exit 0" || bad "(d2) rc=$rc out=$out"
git -C "$CK" config --local --unset core.hooksPath

# (d3) two refs, one passing and one with no base to compare with (no remotes, orphan, no empty tree).
NR="$TMP/nr"; git init -q -b main "$NR"; git -C "$NR" config user.email t@t; git -C "$NR" config user.name t
git -C "$NR" config commit.gpgsign false
echo b > "$NR/b.txt"; git -C "$NR" add -A; git -C "$NR" commit -qm base
git -C "$NR" checkout -q -b small; echo s > "$NR/s.sh"; git -C "$NR" add -A; git -C "$NR" commit -qm s; SM=$(git -C "$NR" rev-parse HEAD)
git -C "$NR" checkout -q --orphan lone; git -C "$NR" commit -qm lone; LONE=$(git -C "$NR" rev-parse HEAD)
mkdir -p "$TMP/nobase-bin"
printf '#!/bin/sh\nfor a in "$@"; do [ "$a" = hash-object ] && exit 1; done\nexec %s "$@"\n' "$(command -v git)" > "$TMP/nobase-bin/git"
chmod +x "$TMP/nobase-bin/git"
out="$(cd "$NR" && printf 'refs/heads/small %s refs/heads/small %s\nrefs/heads/lone %s refs/heads/lone %s\n' "$SM" "$ZEROS" "$LONE" "$ZEROS" \
  | env PATH="$TMP/nobase-bin:$PATH" ZUVO_AGENT=1 PG_REPO_ROOT="$NR" bash "$GATE" --check --stdin 2>&1)"; rc=$?
[ "$rc" -eq 2 ] && says "no base to compare with" && pass "(d3) a ref with no base is not hidden by a passing one" || bad "(d3) rc=$rc out=$out"

# `dangling` still holds one small commit: evaluated, exit 0. A hang shows as 124, a missing `timeout` as 127.
out="$(cd "$CK" && env ZUVO_AGENT=1 PG_REPO_ROOT="$CK" timeout 10 bash "$GATE" --check 2>&1 < <(sleep 20))"; rc=$?
[ "$rc" -eq 0 ] && says "PASS — @unpushed.." && pass "(d4) --check does not wait on an open idle stdin" || bad "(d4) rc=$rc out=$out"
# A mistyped dry run must not fall through to the hook, whose exit 0 reads as "would pass".
for args in "--check some-url" "--check --verbose" "--check --stdin extra" "--check=1" "--chekc"; do
  # shellcheck disable=SC2086
  out="$(cd "$CK" && env ZUVO_AGENT=1 PG_REPO_ROOT="$CK" bash "$GATE" $args </dev/null 2>&1)"; rc=$?
  [ "$rc" -eq 2 ] && says "NOT EVALUATED" && pass "(d5) '$args': exit 2, not a pass" || bad "(d5) '$args': rc=$rc out=$out"
done
out="$(cd "$CK" && printf 'garbage\n%s\n' "$line" | env ZUVO_AGENT=1 PG_REPO_ROOT="$CK" bash "$GATE" --check --stdin 2>&1)"; rc=$?
[ "$rc" -eq 2 ] && says "not a ref line" && pass "(d6) a line that is not a ref line is not hidden by a good one" || bad "(d6) rc=$rc out=$out"

if [ "$fail" -eq 0 ]; then echo "ALL PASS"; else echo "SOME FAILED"; exit 1; fi
