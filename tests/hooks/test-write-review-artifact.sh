#!/usr/bin/env bash
# test-write-review-artifact.sh — scripts/write-review-artifact.sh is the only way a skill writes the
# push-gate artifact. Bug classes caught here:
#   (1) a skill that "persists" the artifact has no executable way to do it, so agents hand-write it
#       (PR #441, #442): the script must write one the REAL gate accepts, from a REAL driver proof;
#   (2) the script writes for a missing proof, a one-provider proof, a hand-forged proof (REVIEW BY
#       lines typed into a file, in the body or with a faked header), a proof the driver did not stamp
#       with review_input_oid=, or a proof older than the head's content — each is refused, nothing written;
#   (3) the written artifact names the wrong range / files, or lacks the generator stamp.
# Standalone dialect (pass()/bad(), final ALL PASS). bash 3.2-safe.
set -u

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
WRA="$ROOT/scripts/write-review-artifact.sh"
ADV="$ROOT/scripts/adversarial-review.sh"
RAS="$ROOT/scripts/review-artifact-sync.sh"
PUF="$ROOT/scripts/zuvo-home/pg-uncovered-files"
fail=0
pass() { printf 'PASS: %s\n' "$1"; }
bad()  { printf 'FAIL: %s\n' "$1"; fail=1; }
die()  { printf 'FAIL: setup: %s\n' "$1"; echo "SOME FAILED"; exit 1; }

TMP="$(mktemp -d)" || die "mktemp"
trap 'rm -rf "$TMP"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY
export GIT_CONFIG_GLOBAL=/dev/null HOME="$TMP/home" ZUVO_HOME="$TMP/home/.zuvo"
mkdir -p "$ZUVO_HOME"
unset ZUVO_ADV_CHUNK PG_REPO_ROOT PG_PROOF_OPTIONAL PG_REVIEW_PROOF_CUTOFF ZUVO_OUTPUT_DIR ZUVO_ALLOW_ADHOC

# Two mock review lanes: each reads the prompt and answers with no findings.
BIN="$TMP/bin"; mkdir -p "$BIN"
printf '#!/usr/bin/env bash\ncat >/dev/null\necho '"'"'{"findings":[]}'"'"'\n' > "$BIN/mock-a" || die "mock lane"
cp "$BIN/mock-a" "$BIN/mock-b" && chmod +x "$BIN/mock-a" "$BIN/mock-b" || die "mock lane b"

# A repo with a base commit on main and a feature commit that adds a file and edits another.
R="$TMP/repo"
mkdir -p "$R" || die "mkdir"
(
  cd "$R" || exit 1
  git init -q -b main 2>/dev/null || { git init -q && git symbolic-ref HEAD refs/heads/main; } || exit 1
  git config user.email t@t.t && git config user.name t && git config commit.gpgsign false || exit 1
  printf 'zuvo/\nmemory/reviews/\n' > .gitignore
  echo base > a.txt; printf 'PNG\000\001' > run.png
  git add -A && git commit -qm base || exit 1
  git checkout -q -b feat || exit 1
  for i in $(seq 1 40); do echo "line $i of the new module with enough words to be reviewable by a provider"; done > mod.sh
  echo changed >> a.txt
  git add -A && git commit -qm feat || exit 1
) >/dev/null 2>&1 || die "fixture repo"
BASE="$(git -C "$R" rev-parse main)"; HEAD_SHA="$(git -C "$R" rev-parse HEAD)"
mkdir -p "$R/zuvo/proofs" || die "proofs dir"

# driver <out> [lanes] [extra args] — a real driver run over main..HEAD, as the review skill runs it.
driver() {
  local out="$1" lanes="${2:-mock-a mock-b}"; shift 2
  ( cd "$R" && PATH="$BIN:$PATH" ZUVO_ADVERSARIAL_TEST_HARNESS=1 ZUVO_REVIEW_TEST_PROVIDERS="$lanes" \
      bash "$ADV" --mode code --diff main --artifact "$out" "$@" >/dev/null 2>"$TMP/adv.err" )
}
driver zuvo/proofs/good.txt "mock-a mock-b" --multi || die "driver run failed: $(tail -3 "$TMP/adv.err" | tr '\n' '|')"
driver zuvo/proofs/one.txt "mock-a" --single || die "single-provider driver run failed: $(tail -3 "$TMP/adv.err" | tr '\n' '|')"

# wra <args...> — the script from inside the fixture repo; sets OUT and RC.
wra() { OUT="$(cd "$R" && bash "$WRA" --base main --head HEAD "$@" 2>&1)"; RC=$?; }
REVIEWS="$R/memory/reviews"
count_arts() { ls "$REVIEWS"/*.md 2>/dev/null | awk 'END { print NR + 0 }'; }

# (1) Bug: no executable way to persist the artifact, or one the gate does not accept.
wra --slug fixture --proof zuvo/proofs/good.txt --verdict PASS
ART="$REVIEWS/$(printf '%.7s' "$BASE")..$(printf '%.7s' "$HEAD_SHA")-fixture.md"
if [ "$RC" = 0 ] && [ -f "$ART" ]; then
  pass "(1a) a real two-provider driver proof writes the artifact (rc 0)"
else
  bad "(1a) rc=$RC, artifact present=$([ -f "$ART" ] && echo yes || echo no), output: $(printf '%s' "$OUT" | tr '\n' '|')"
fi
CHK="$(cd "$R" && bash "$RAS" --check . --slug fixture 2>&1)"; CHK_RC=$?
if [ "$CHK_RC" = 0 ] && printf '%s\n' "$CHK" | grep -q '^OK '; then
  pass "(1b) review-artifact-sync.sh --check, the gate's own verdict, accepts it"
else
  bad "(1b) --check rc=$CHK_RC: $(printf '%s' "$CHK" | tr '\n' '|')"
fi
UNC="$(cd "$R" && bash "$PUF" "main..HEAD" 2>&1)"; UNC_RC=$?
if [ "$UNC_RC" = 0 ] && [ -z "$UNC" ]; then
  pass "(1c) pg-uncovered-files reports every production file of main..HEAD covered"
else
  bad "(1c) pg-uncovered-files rc=$UNC_RC, uncovered: $(printf '%s' "$UNC" | tr '\n' '|')"
fi

# (3) Bug: wrong range, wrong file set, no generator stamp.
if [ -f "$ART" ] \
   && [ "$(sed -n 1p "$ART")" = "<!-- zuvo-review -->" ] \
   && grep -qx "range: $BASE..$HEAD_SHA" "$ART" \
   && grep -qx 'files: a.txt, mod.sh' "$ART" && ! grep -q '^not-reviewed:' "$ART" \
   && grep -qx 'adversarial: zuvo/proofs/good.txt' "$ART" \
   && grep -qx 'verdict: PASS' "$ART" \
   && grep -q '^generator: write-review-artifact.sh [0-9]' "$ART"; then
  pass "(3) header: marker first, full range, files from git diff, proof path, verdict, generator stamp"
else
  bad "(3) header wrong: $(sed -n 1,7p "$ART" 2>/dev/null | tr '\n' '|')"
fi

# (2) Bug: the script writes although no real review stands behind the range.
rm -f "$REVIEWS"/*.md   # case 1 is done: from here on a refusal must leave NO artifact behind
refused_none() { # same as refused, but nothing may exist
  if [ "$RC" = 1 ] && [ "$(count_arts)" = 0 ] && printf '%s' "$OUT" | grep -qF -- "$2"; then
    pass "$1"
  else
    bad "$1 — rc=$RC (want 1), artifacts=$(count_arts) (want 0), want reason containing [$2], got: $(printf '%s' "$OUT" | tr '\n' '|')"
  fi
}

wra --slug fixture --proof zuvo/proofs/absent.txt
refused_none "(2a) a missing proof is refused" "does not exist"

wra --slug fixture --proof zuvo/proofs/one.txt
refused_none "(2b) a one-provider proof is refused" "distinct provider"

wra --slug fixture --proof zuvo/proofs/one.txt --allow-single-provider
if [ "$RC" = 0 ] && [ "$(count_arts)" = 1 ]; then
  pass "(2c) --allow-single-provider accepts a one-provider proof that carries the driver's own single_provider_note"
else
  bad "(2c) rc=$RC artifacts=$(count_arts): $(printf '%s' "$OUT" | tr '\n' '|')"
fi
rm -f "$REVIEWS"/*.md

# Forged proofs: REVIEW BY lines typed into a file, never produced by the driver.
printf 'REVIEW BY: CODEX\nREVIEW BY: GEMINI\nlooked fine to me\n' > "$R/zuvo/proofs/forged-bare.txt"
wra --slug fixture --proof zuvo/proofs/forged-bare.txt
refused_none "(2d) a hand-typed proof without the driver's record is refused" "not driver output"

# The driver's header, copied by hand, but the REVIEW BY lines only in the body: the gate's raw line count
# would accept this; the script reads the header only.
{ printf 'artifact_kind=adversarial-review\ncreated_at=2026-12-22T06:00:00Z\nstatus=ok\nmode=code\n'
  printf 'review_input_oid=abc\nproviders_used=codex, gemini\nprovider_count=2\ninput_truncated=false\ncount_method=severity-records\n---\n'
  printf 'REVIEW BY: CODEX\nREVIEW BY: GEMINI\n'; } > "$R/zuvo/proofs/forged-body.txt"
wra --slug fixture --proof zuvo/proofs/forged-body.txt
refused_none "(2e) REVIEW BY lines in a proof's body, not its header, are refused" "provider_count=2 but the record holds 0"

# A faked full header with real-looking REVIEW BY lines but no review_input_oid=: the marker
# the current driver stamps. Nothing ties it to this head.
{ printf 'artifact_kind=adversarial-review\ncreated_at=2026-12-22T06:00:00Z\nstatus=ok\nmode=code\n'
  printf 'providers_used=codex, gemini\nprovider_count=2\nREVIEW BY: CODEX\nREVIEW BY: GEMINI\n'
  printf 'input_truncated=false\ncount_method=severity-records\n---\nlooks fine\n'; } > "$R/zuvo/proofs/forged-header.txt"
wra --slug fixture --proof zuvo/proofs/forged-header.txt
refused_none "(2f) a faked driver header without the review_input_oid= line is refused" "review_input_oid="

# Truncated and blind-audit records are not reviews (the gate refuses them too).
sed 's/^input_truncated=false$/input_truncated=true/' "$R/zuvo/proofs/good.txt" > "$R/zuvo/proofs/trunc.txt"
wra --slug fixture --proof zuvo/proofs/trunc.txt
refused_none "(2g) a truncated review is refused" "input_truncated=true"

# A proof outside the repo (path escape) is refused before it is read.
wra --slug fixture --proof ../good.txt
refused_none "(2h) a proof path with a .. segment is refused" "escapes the repo"

# A failed run's verdict never becomes an artifact.
wra --slug fixture --proof zuvo/proofs/good.txt --verdict INCOMPLETE
refused_none "(2i) a non-success verdict is refused" "not a success verdict"

# (2j) Bug: a proof older than the head's content — a file edited after the review — still stands behind it.
git -C "$R" checkout -q -b later || die "branch"
echo "an edit after the review" >> "$R/mod.sh"
git -C "$R" commit -qam "edit after review" || die "commit"
wra --slug fixture --proof zuvo/proofs/good.txt
refused_none "(2j) a proof older than a file's content at head is refused, naming the file" "mod.sh"

# ...and a fresh review of the new head is accepted again.
driver zuvo/proofs/fresh.txt "mock-a mock-b" --multi || die "fresh driver run failed"
wra --slug fixture --proof zuvo/proofs/fresh.txt
HEAD2="$(git -C "$R" rev-parse HEAD)"
if [ "$RC" = 0 ] && [ -f "$REVIEWS/$(printf '%.7s' "$BASE")..$(printf '%.7s' "$HEAD2")-fixture.md" ]; then
  pass "(2k) a proof of the new head is accepted"
else
  bad "(2k) rc=$RC: $(printf '%s' "$OUT" | tr '\n' '|')"
fi

# (2l) Bug: a review of the last commit only stands behind the whole range.
git -C "$R" rm -q a.txt || die "rm"
echo "a second module" > "$R/two.sh"
git -C "$R" add two.sh && git -C "$R" commit -qm two || die "commit two"
( cd "$R" && PATH="$BIN:$PATH" ZUVO_ADVERSARIAL_TEST_HARNESS=1 ZUVO_REVIEW_TEST_PROVIDERS="mock-a mock-b" \
    bash "$ADV" --mode code --multi --diff HEAD~1 --artifact zuvo/proofs/narrow.txt >/dev/null 2>"$TMP/adv.err" ) || die "narrow driver run failed"
rm -f "$REVIEWS"/*.md
wra --slug fixture --proof zuvo/proofs/narrow.txt
refused_none "(2l) a review of only the last commit does not cover the range, naming the unreviewed file" "mod.sh"
wra --slug fixture --proof zuvo/proofs/fresh.txt,zuvo/proofs/narrow.txt
if [ "$RC" = 0 ]; then
  pass "(2m) two proofs that together cover the head are accepted; a deleted file needs none"
else
  bad "(2m) rc=$RC: $(printf '%s' "$OUT" | tr '\n' '|')"
fi

HEAD2="$(git -C "$R" rev-parse HEAD)"; rm -f "$REVIEWS"/*.md
wra --slug fixture --proof zuvo/proofs/fresh.txt,zuvo/proofs/narrow.txt
[ "$RC" = 0 ] || die "re-writing the artifact for case 4: $OUT"
# (4) Bug: the generator stamp is invisible, so a hand-written artifact cannot be told from a written one.
WARN="$(cd "$R" && bash "$RAS" --check . --slug fixture 2>&1)"
if printf '%s\n' "$WARN" | grep -q '^WARN'; then
  bad "(4a) an artifact WITH the generator stamp drew a warning: $WARN"
else
  pass "(4a) an artifact written by the script draws no generator warning"
fi
sed '/^generator:/d' "$REVIEWS/$(printf '%.7s' "$BASE")..$(printf '%.7s' "$HEAD2")-fixture.md" > "$REVIEWS/hand-written.md"
HW="$(cd "$R" && bash "$RAS" --check . --slug hand-written 2>&1)"; HW_RC=$?
if printf '%s\n' "$HW" | grep -q '^WARN .*generator' && [ "$HW_RC" = 0 ]; then
  pass "(4b) --check warns, without failing on that alone, about an artifact that has no generator stamp"
else
  bad "(4b) rc=$HW_RC output: $(printf '%s' "$HW" | tr '\n' '|')"
fi

# Cases 5-8 each start a fresh branch off main.
fresh_branch() { git -C "$R" checkout -q -f -b "$1" main || die "branch $1"; rm -rf "$REVIEWS"; }
commit_all() { git -C "$R" add -A && git -C "$R" commit -qm "$1" || die "commit $1"; }
art_path() { printf '%s/%s..%s-%s.md' "$REVIEWS" "$(printf '%.7s' "$BASE")" "$(git -C "$R" rev-parse --short=7 HEAD)" "$1"; }

# (5) Bug: files: from the net diff misses a file one commit edits and a later one reverts; the push
# gate counts every file an un-pushed commit touches, so it refused the push the artifact was for.
git -C "$R" update-ref refs/remotes/origin/main main || die "remote ref"
fresh_branch revert
cp "$R/a.txt" "$TMP/a.orig"
echo "touched" >> "$R/a.txt"; echo "a third module" > "$R/three.sh"; commit_all edit
cp "$TMP/a.orig" "$R/a.txt"; commit_all revert
driver zuvo/proofs/revert.txt "mock-a mock-b" --multi || die "revert driver run failed"
wra --slug revert --proof zuvo/proofs/revert.txt
ART="$(art_path revert)"
if [ "$RC" = 0 ] && grep -qx 'files: a.txt, three.sh' "$ART"; then
  pass "(5a) a file edited and then reverted inside the range is listed"
else
  bad "(5a) rc=$RC files: $(grep '^files:' "$ART" 2>/dev/null) output: $(printf '%s' "$OUT" | tr '\n' '|')"
fi
UNC="$(cd "$R" && bash "$PUF" "@unpushed..HEAD" 2>&1)"; UNC_RC=$?
if [ "$UNC_RC" = 0 ] && [ -z "$UNC" ]; then
  pass "(5b) the gate's un-pushed file set is fully covered by that artifact"
else
  bad "(5b) rc=$UNC_RC uncovered: $(printf '%s' "$UNC" | tr '\n' '|')"
fi

# (6) Bug: a changed binary no reviewer ever saw was listed as reviewed.
fresh_branch binary
printf 'MZ\000\001\002' > "$R/tool.bin"; echo "a fourth module" > "$R/four.sh"; commit_all binary
driver zuvo/proofs/binary.txt "mock-a mock-b" --multi || die "binary driver run failed"
wra --slug binary --proof zuvo/proofs/binary.txt
refused_none "(6a) a changed binary the gate counts as production is refused, by name" "tool.bin (binary"

# Bug: one image or font in a range made its artifact impossible, however well the code was reviewed.
fresh_branch media
printf 'PNG\000\001\002' > "$R/logo.png"; printf 'wOF2\000\001' > "$R/body.woff2"
echo "a module beside media" > "$R/media.sh"; commit_all media
driver zuvo/proofs/media.txt "mock-a mock-b" --multi || die "media driver run failed"
wra --slug media --proof zuvo/proofs/media.txt
ART="$(art_path media)"
UNC="$(cd "$R" && bash "$PUF" "main..HEAD" 2>&1)" || UNC="rc=$? $UNC"
if [ "$RC" = 0 ] && [ -z "$UNC" ] && grep -qx 'files: media.sh' "$ART" && grep -qx 'not-reviewed: body.woff2, logo.png' "$ART"; then
  pass "(6b) images and fonts do not block the artifact or the gate, and it names them as not reviewed"
else
  bad "(6b) rc=$RC uncovered: $UNC header: $(sed -n 1,8p "$ART" 2>/dev/null | tr '\n' '|') output: $OUT"
fi
rm -f "$REVIEWS"/*.md

# Bug: a range of media only got an artifact with an empty `files:`, or advice to re-run a review that cannot help.
fresh_branch onlymedia
printf 'PNG\000\003' > "$R/logo.png"; commit_all "media only"
driver zuvo/proofs/onlymedia.txt "mock-a mock-b" --multi || die "media-only driver run failed"
wra --slug onlymedia --proof zuvo/proofs/onlymedia.txt
refused_none "(6c) a range of media only is refused as needing no artifact" "needs no artifact"

# Bug: a script saved over an image slips through as media: git reports the pair as binary.
fresh_branch disguised
echo 'echo readable text' > "$R/run.png"; commit_all "text under an image name"
wra --slug disguised --proof zuvo/proofs/media.txt
refused_none "(6d) text saved over an image still needs a review" "run.png"
# Bug: a proof that names no reviewed content was taken as covering a range that needs a review.
wra --slug disguised --proof zuvo/proofs/onlymedia.txt
refused_none "(6e) a proof of a review that saw no file covers nothing" "records no reviewed_blob="

# (7) Bug: a new path with the content of a file the range removes passed although no lane saw it.
fresh_branch moved
git -C "$R" mv a.txt moved.sh || die "mv"; echo "a fifth module" > "$R/five.sh"; commit_all move
driver zuvo/proofs/moved.txt "mock-a mock-b" --multi || die "move driver run failed"
wra --slug moved --proof zuvo/proofs/moved.txt
refused_none "(7a) a file that matches one deleted in the range needs its own review" "moved.sh"
git -C "$R" diff --no-renames main HEAD > "$TMP/moved.patch" || die "patch"
( cd "$R" && PATH="$BIN:$PATH" ZUVO_ADVERSARIAL_TEST_HARNESS=1 ZUVO_REVIEW_TEST_PROVIDERS="mock-a mock-b" \
    bash "$ADV" --mode code --multi --artifact zuvo/proofs/moved-full.txt < "$TMP/moved.patch" >/dev/null 2>"$TMP/adv.err" ) || die "stdin driver run failed"
wra --slug moved --proof zuvo/proofs/moved-full.txt
if [ "$RC" = 0 ]; then
  pass "(7b) reviewing the move as delete+add, as the refusal says, is accepted"
else
  bad "(7b) rc=$RC: $(printf '%s' "$OUT" | tr '\n' '|')"
fi

# (8) Bug: from a linked worktree without memory/, the artifact went into the main checkout.
git -C "$R" checkout -q -f feat || die "checkout feat"
mkdir -p "$R/memory/reviews" || die "main reviews"
WT="$TMP/wt"
git -C "$R" worktree add -q "$WT" revert || die "worktree add"
mkdir -p "$WT/zuvo/proofs" && cp "$R/zuvo/proofs/revert.txt" "$WT/zuvo/proofs/" || die "worktree proof"
OUT="$(cd "$WT" && bash "$WRA" --base main --head HEAD --slug wt --proof zuvo/proofs/revert.txt 2>&1)"; RC=$?
if [ "$RC" = 0 ] && ls "$WT"/memory/reviews/*-wt.md >/dev/null 2>&1 && ! ls "$R"/memory/reviews/*-wt.md >/dev/null 2>&1; then
  pass "(8) in a linked worktree the artifact lands in the worktree's own memory/reviews/"
else
  bad "(8) rc=$RC: $(printf '%s' "$OUT" | tr '\n' '|')"
fi

# (9) Bug: a review of a frozen range got an artifact for HEAD instead of the range it covered.
git -C "$R" checkout -q -f -b frozen revert || die "branch frozen"; rm -rf "$REVIEWS"
FROZEN="$(git -C "$R" rev-parse HEAD)"
git -C "$R" commit -q --allow-empty -m later || die "commit after the review"
wra --slug frozen --proof zuvo/proofs/revert.txt --head "$FROZEN"
if [ "$RC" = 0 ] && grep -qx "range: $BASE..$FROZEN" "$REVIEWS/$(printf '%.7s' "$BASE")..$(printf '%.7s' "$FROZEN")-frozen.md"; then
  pass "(9) --head names the reviewed commit, not HEAD"
else
  bad "(9) rc=$RC: $(printf '%s' "$OUT" | tr '\n' '|')"
fi

if [ "$fail" = 0 ]; then echo "ALL PASS"; exit 0; fi
echo "SOME FAILED"; exit 1
