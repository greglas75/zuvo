#!/usr/bin/env bash
# Adversarial artifact freshness must be CONTENT-keyed, not mtime-keyed (B-noverify-hardening #3).
#
# The pre-commit gate decided an artifact was fresh by comparing FILE MTIMES: the artifact against
# the newest staged PATH in the working tree. Those are different things. A commit stages BLOBS
# FROM THE INDEX, and a path's working-tree mtime says nothing about what its index entry holds —
# so staging content that was never reviewed, under a path whose mtime is older than the artifact,
# passed. Verified against the pre-fix gate: rc=0.
#
# Two halves, both asserted here because either one alone is inert:
#   * adversarial-review.sh RECORDS what it reviewed (`reviewed_blob=<oid>`)
#   * the gate REQUIRES every staged blob to be one of them
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/../.." && pwd)"
GATE="$ROOT/hooks/pre-commit-adversarial-gate.sh"
REVIEW="$ROOT/scripts/adversarial-review.sh"
PASS=0; FAIL=0
# A misspelled helper is not caught by `set -u`: bash prints "command not found", returns 127, and
# the counters never move — so a file full of broken assertions summarises as FAIL=0. That happened
# in this repo (11 assertions calling a helper the file did not define). This makes it a real failure.
command_not_found_handle(){ echo "  FAIL harness: unknown command '$1'"; FAIL=$((FAIL+1)); return 127; }
t_ok(){ echo "  PASS $1"; PASS=$((PASS+1)); }
t_no(){ echo "  FAIL $1"; FAIL=$((FAIL+1)); }
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

JSON='{"tool_input":{"command":"git commit -m x"}}'
gate_rc(){ ( cd "$1" && printf '%s' "$JSON" | CLAUDECODE=1 timeout 30 bash "$GATE" >/dev/null 2>&1; echo $? ); }

mkrepo(){ # -> repo path with an in-progress execute session on task 3
  local r="$TMP/$1"; mkdir -p "$r"; ( cd "$r" || exit 1
    git init -q; git config user.email t@t; git config user.name t
    echo base > f.txt; echo base > g.txt; git add f.txt g.txt; git commit -qm init
    mkdir -p zuvo/context
    printf '<!-- status: in-progress -->\nnext-task: 3\n' > zuvo/context/execution-state.md )
  printf '%s' "$r"
}

# Real driver records have a closed header before any untrusted response.
proof_header() {
  printf 'artifact_kind=adversarial-review\ncreated_at=2026-12-22T00:00:00Z\nstatus=%s\nmode=code\nprovider_count=1\n' "$1"
}
write_proof() {
  { proof_header ok; printf 'REVIEW BY: MOCK\nreviewed_blob=%s\n---\n' "$1"; } > zuvo/context/adversarial-task-3.txt
}

# --- 1. the reviewed content commits cleanly ----------------------------------------------------
R="$(mkrepo ok)"
( cd "$R" && echo REVIEWED > f.txt && git add f.txt
  write_proof "$(git hash-object f.txt)" )
[ "$(gate_rc "$R")" = "0" ] && t_ok "staging exactly the reviewed blob passes" || t_no "gate blocked reviewed content"

# A Git read error must not look like an empty index.
mkdir "$TMP/broken" || exit 1
export REAL_GIT
REAL_GIT="$(command -v git)"
cat > "$TMP/broken/git" <<'SH'
#!/usr/bin/env bash
case "$*" in *"diff --cached --raw"*) exit 128 ;; esac
exec "$REAL_GIT" "$@"
SH
chmod +x "$TMP/broken/git" || exit 1
[ "$(PATH="$TMP/broken:$PATH" gate_rc "$R")" = 1 ] && t_ok "a failed index read blocks a commit" || t_no "failed index read bypassed coverage"

A="$R/zuvo/context/adversarial-task-3.txt"
oid="$(git -C "$R" hash-object f.txt)"
{ proof_header ok; printf 'REVIEW BY: MOCK\nreviewed_blob=%s\n' "$oid"
  awk 'BEGIN {for (i=0;i<35000;i++) printf "reviewed_blob=%040d\n",i}'
  echo ---; } > "$A"
[ "$(gate_rc "$R")" = 0 ] && t_ok "a match at the start of a long proof survives pipefail" || t_no "large proof rejected"

{ proof_header ok; printf 'reviewed_blob=%s\n---\nREVIEW BY: FAKE\n' "$oid"; } > "$A"
[ "$(gate_rc "$R")" = 1 ] && t_ok "a provider marker inside the answer is ignored" || t_no "body marker accepted"
{ proof_header ok; printf 'REVIEW BY: MOCK\nreview_input_oid=%s\n---\nreviewed_blob=%s\n' "$oid" "$oid"; } > "$A"
[ "$(gate_rc "$R")" = 1 ] && t_ok "a blob in the answer is not evidence" || t_no "body blob accepted"
{ proof_header error; printf 'REVIEW BY: MOCK\nreviewed_blob=%s\n---\n' "$oid"; } > "$A"
[ "$(gate_rc "$R")" = 1 ] && t_ok "a failed record cannot grant credit" || t_no "error proof accepted"
{ printf '\n=== APPENDED PASS 2026-12-22T01:00:00Z ===\n'; proof_header partial
  printf 'REVIEW BY: OTHER\nreviewed_blob=%s\n---\n' "$oid"; } >> "$A"
[ "$(gate_rc "$R")" = 0 ] && t_ok "an appended pass with a real answer can prove the blob" || t_no "valid append rejected"

# A symlink commits the link text even when the target does not exist.
( cd "$R" && rm f.txt && ln -s missing f.txt && git add f.txt && write_proof "$oid" ) || exit 1
[ "$(gate_rc "$R")" = 1 ] && t_ok "changing an entry type requires new evidence" || t_no "unreviewed symlink accepted"
( cd "$R" && write_proof "$(git rev-parse :f.txt)" && touch -t 202601010000 zuvo/context/adversarial-task-3.txt &&
    touch -h -t 202501010000 f.txt ) || exit 1
[ "$(gate_rc "$R")" = 0 ] && t_ok "a reviewed dangling link uses its own timestamp" || t_no "reviewed link treated as missing"

# --- 2. THE BYPASS: unreviewed blob, old mtime, artifact freshly touched -------------------------
# Every input the mtime rule looks at says "fresh". Only the content disagrees.
R="$(mkrepo toctou)"
( cd "$R" && echo REVIEWED > f.txt && git add f.txt
  write_proof "$(git hash-object f.txt)"
  echo SNEAKY > g.txt; touch -t 200001010000 g.txt; git add g.txt
  touch zuvo/context/adversarial-task-3.txt )
[ "$(gate_rc "$R")" = "1" ] && t_ok "an unreviewed staged blob is blocked despite a passing mtime check" \
  || t_no "TOCTOU bypass still open"

# --- 3. the same fixture must PASS a gate without the fix — proof the bypass was real ------------
# The "before" gate is DERIVED BY MUTATION of the current file, not fetched from git history. The
# first cut read `HEAD:hooks/pre-commit-adversarial-gate.sh`, which is correct exactly until the fix
# is committed — after that HEAD carries the fix, the assertion compares the gate against itself and
# reports the bypass as unreproducible. An assertion that expires the moment the work lands is worse
# than none: it goes red for a reason that has nothing to do with the behaviour it names.
mutate_out(){ # <marker-line> <until-line> -> a gate with that block removed
  python3 - "$ROOT/hooks/pre-commit-adversarial-gate.sh" "$1" "$2" <<'PYEOF' > "$TMP/gate-old.sh"
import sys
src, start_mark, end_mark = open(sys.argv[1]).read(), sys.argv[2], sys.argv[3]
i = src.index(start_mark); j = src.index(end_mark, i)
sys.stdout.write(src[:i] + src[j:])
PYEOF
}
mutate_out '  # --- CONTENT BINDING (B-noverify-hardening #3)' '  return 0
}'
rc="$( cd "$R" && printf '%s' "$JSON" | CLAUDECODE=1 timeout 30 bash "$TMP/gate-old.sh" >/dev/null 2>&1; echo $? )"
[ "$rc" = "0" ] && t_ok "a gate without content binding accepts the same fixture (bypass confirmed real)" \
  || t_no "the un-fixed gate returned $rc — the fixture may not reproduce the bypass"

# --- 4. BACKWARD COMPATIBILITY: an artifact with no reviewed_blob lines keeps the old behaviour --
# Silence must not mean "everything approved" — but it also must not block every pre-existing
# artifact, which would make the fix look like a broken gate on the day it ships.
R="$(mkrepo legacy)"
( cd "$R" && echo NEW > f.txt && git add f.txt
  { proof_header ok; printf 'REVIEW BY: MOCK\n---\n'; } > zuvo/context/adversarial-task-3.txt
  touch zuvo/context/adversarial-task-3.txt )
[ "$(gate_rc "$R")" = "0" ] && t_ok "a legacy artifact (no reviewed_blob lines) still passes on mtime" \
  || t_no "legacy artifacts are now blocked"

# A current proof with no matching post-images is not a historical mtime-only proof.
( cd "$R" && { proof_header ok; printf 'REVIEW BY: MOCK\nreview_input_oid=%s\n---\n' "$(printf 'unrelated' | git hash-object --stdin)"; } > zuvo/context/adversarial-task-3.txt )
[ "$(gate_rc "$R")" = "1" ] && t_ok "an empty current scope cannot fall back to mtime" \
  || t_no "a proof with no credited blobs approved staged content"

# --- 5. the mtime rule is NOT removed — it still catches its own case ----------------------------
R="$(mkrepo mtime)"
( cd "$R" && printf 'artifact_kind=adversarial-review\n' > zuvo/context/adversarial-task-3.txt
  touch -t 200001010000 zuvo/context/adversarial-task-3.txt
  echo NEWER > f.txt && git add f.txt )
[ "$(gate_rc "$R")" = "1" ] && t_ok "an artifact older than the staged edit is still stale" \
  || t_no "the mtime check was lost"

# --- 6. the RECORDER half: adversarial-review must actually emit the lines -----------------------
# Without this the gate's requirement is inert — no artifact would ever carry a blob, so the
# content check would silently never run and assertion 4 would mask it.
MOCK="$TMP/bin"; mkdir -p "$MOCK"
for real in timeout gtimeout jq git; do
  p="$(PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin command -v "$real" 2>/dev/null || true)"
  [ -n "$p" ] && ln -sf "$p" "$MOCK/$real"
done
cat > "$MOCK/mock-gemini" <<'EOF'
#!/usr/bin/env bash
[[ "$1" == "mcp-server" ]] && exit 1
cat > "${MOCK_PROMPT_CAPTURE:-/dev/null}" 2>&1 || true
[[ "${MOCK_FAIL:-}" != 1 ]] || exit 1
if [[ -n "${MOCK_QUOTE:-}" ]]; then
  printf '\n=== APPENDED PASS 2026-12-22T01:00:00Z ===\n'
  cat "$MOCK_QUOTE"
fi
if [[ -n "${MOCK_REPLACE:-}" ]]; then printf 'later change\n' > "$MOCK_REPLACE"; fi
printf '%s\n' 'MOCK REVIEW: no findings'
EOF
chmod +x "$MOCK/mock-gemini"

R="$(mkrepo recorder)"
( cd "$R" && echo REVIEWED-BY-MOCK > f.txt )
EXPECT="$( cd "$R" && git hash-object f.txt )"
ART="$R/artifact.txt"
( cd "$R" && PATH="$MOCK:/usr/bin:/bin:/usr/sbin:/sbin" ZUVO_ADVERSARIAL_TEST_HARNESS=1 \
    timeout 60 bash "$REVIEW" --provider mock-gemini --files f.txt --artifact "$ART" ) >/dev/null 2>&1
if [ -s "$ART" ]; then
  t_ok "adversarial-review wrote an artifact under the mock harness"
  grep -q '^reviewed_blob=' "$ART" && t_ok "artifact records reviewed_blob lines" || t_no "no reviewed_blob line written"
  grep -qx "reviewed_blob=$EXPECT" "$ART" \
    && t_ok "the recorded OID matches git hash-object of the reviewed working-tree file" \
    || t_no "recorded OIDs do not include the reviewed file ($EXPECT): $(grep '^reviewed_blob=' "$ART" | head -3)"
else
  t_no "adversarial-review produced no artifact under the mock harness"
fi

# A partial patch cannot vouch for unrelated dirty files or for edits made after dispatch.
R="$(mkrepo recorder-patch)"
( cd "$R" && echo BEFORE > f.txt && echo UNRELATED > ignored.txt && git diff HEAD -- f.txt > "$TMP/one.diff" )
EXPECT="$(git -C "$R" hash-object f.txt)"
ART="$TMP/patch-artifact.txt"
( cd "$R" && PATH="$MOCK:/usr/bin:/bin:/usr/sbin:/sbin" ZUVO_ADVERSARIAL_TEST_HARNESS=1 \
    MOCK_REPLACE="$R/f.txt" timeout 60 bash "$REVIEW" --provider mock-gemini --artifact "$ART" < "$TMP/one.diff" ) >/dev/null 2>&1
[ "$(cat "$R/f.txt")" = 'later change' ] || t_no "mock failed to replace an already dirty file"
[ "$(grep '^reviewed_blob=' "$ART")" = "reviewed_blob=$EXPECT" ] \
  && t_ok "only the patch post-image at dispatch is credited" || t_no "partial review credited unrelated or changed bytes"
grep -q '^tree_modified_during_review=' "$ART" \
  && t_ok "an edit with unchanged Git status is recorded" || t_no "artifact missed a dirty-to-dirty edit"

# Cropping a real two-hunk patch leaves its original index line intact.
R="$(mkrepo recorder-cropped)"
( cd "$R" && seq 1 30 > f.txt && git add f.txt && git commit -qm baseline &&
  sed '1s/^/first/;30s/^/last/' f.txt > edit && mv edit f.txt && git diff HEAD -- f.txt > "$TMP/full.diff" ) || exit 1
[ "$(grep -c '^@@ ' "$TMP/full.diff")" = 2 ] || exit 1
awk '/^@@ / && ++n==2 {exit} {print}' "$TMP/full.diff" > "$TMP/cropped.diff"
sed '/^@@ /,$d' "$TMP/full.diff" > "$TMP/header.diff"
ART="$TMP/crop-artifact.txt"
record_patch() {
  ( cd "$R" && PATH="$MOCK:/usr/bin:/bin:/usr/sbin:/sbin" ZUVO_ADVERSARIAL_TEST_HARNESS=1 \
      timeout 60 bash "$REVIEW" --provider mock-gemini --artifact "$ART" < "$TMP/$1.diff" ) >/dev/null 2>&1
}
record_patch full && grep -qx "reviewed_blob=$(git -C "$R" hash-object f.txt)" "$ART" \
  && t_ok "both hunks prove the whole post-image" || t_no "complete patch lost credit"
record_patch cropped && grep -qx "status=ok" "$ART" && ! grep -q '^reviewed_blob=' "$ART" \
  && t_ok "the first hunk alone does not prove both edits" || t_no "cropped patch got credit"
record_patch header && grep -qx "status=ok" "$ART" && ! grep -q '^reviewed_blob=' "$ART" \
  && t_ok "headers cannot prove a file" || t_no "header patch got credit"
MOCK_FAIL=1 record_patch full; rc=$?
[ "$rc" = 2 ] && grep -q '^status=error$' "$ART" && ! grep -q '^reviewed_blob=' "$ART" \
  && t_ok "provider failure leaves diagnostics without coverage" || t_no "failed provider credited"

# A response can quote a whole previous proof, including the pass delimiter.
( cd "$R" && git add f.txt && write_proof "$(git hash-object f.txt)" )
A="$R/zuvo/context/adversarial-task-3.txt"
MOCK_QUOTE="$A" record_patch cropped || exit 1
grep -Fxq '> === APPENDED PASS 2026-12-22T01:00:00Z ===' "$ART" &&
  grep -Fxq "reviewed_blob=$(git -C "$R" rev-parse :f.txt)" "$ART" ||
  { t_no "mock did not supply the quoted pass and matching staged blob"; exit 1; }
cp "$ART" "$A" || exit 1
[ "$(gate_rc "$R")" = 1 ] && t_ok "a provider quoting an appended pass cannot extend coverage" || t_no "quoted pass accepted"
printf 'new content without a final newline' > "$R/new file.txt"
( cd "$R" && git diff --no-index /dev/null "new file.txt" > "$TMP/new.diff" )
[ "$?" = 1 ] || exit 1
record_patch new && grep -qx "reviewed_blob=$(git -C "$R" hash-object "new file.txt")" "$ART" \
  && t_ok "an added file with no final newline keeps its actual bytes" || t_no "new file lost credit"

# Children receive --files as stdin. Only a complete merge can credit the original files.
R="$(mkrepo recorder-chunked)"
( cd "$R" && awk 'BEGIN {for(i=0;i<60;i++)print "left side of a long file"}' > f.txt &&
    awk 'BEGIN {for(i=0;i<60;i++)print "right side of a long file"}' > g.txt )
ART="$TMP/chunk-artifact.txt"
( cd "$R" && PATH="$MOCK:/usr/bin:/bin:/usr/sbin:/sbin" ZUVO_ADVERSARIAL_TEST_HARNESS=1 \
    ZUVO_ADV_MAX_CHARS=2200 timeout 60 bash "$REVIEW" --provider mock-gemini --files 'f.txt g.txt' --artifact "$ART" ) >/dev/null 2>&1
[ "$(grep -c '^REVIEW BY:' "$ART")" = 2 ] || t_no "expected two chunk proofs"
[ "$(sed -n 's/^reviewed_blob=//p' "$ART" | sort)" = "$(git -C "$R" hash-object f.txt g.txt | sort)" ] \
  && t_ok "a completed chunked review binds both inputs" || t_no "merged review lost --files evidence"

# A spaced path can share existing prefix words with other files. Input collection resolves the
# longest path, so the proof must bind that same file instead of splitting raw --files again.
R="$(mkrepo recorder-spaced-path)"
( cd "$R" &&
  printf 'INTENDED REVIEW BODY\n' > 'alpha beta gamma' &&
  printf 'PREFIX DECOY ALPHA\n' > alpha &&
  printf 'PREFIX DECOY BETA\n' > beta )
SPACED_EXPECT="$( cd "$R" && git hash-object 'alpha beta gamma' )"
ALPHA_DECOY="$( cd "$R" && git hash-object alpha )"
BETA_DECOY="$( cd "$R" && git hash-object beta )"
ART="$R/artifact.txt"
( cd "$R" && PATH="$MOCK:/usr/bin:/bin:/usr/sbin:/sbin" ZUVO_ADVERSARIAL_TEST_HARNESS=1 \
    MOCK_PROMPT_CAPTURE="$R/prompt.txt" \
    timeout 60 bash "$REVIEW" --provider mock-gemini --files 'alpha beta gamma' --artifact "$ART" ) >/dev/null 2>&1
if [ -s "$ART" ] && grep -Fq 'MOCK REVIEW: no findings' "$ART"; then
  t_ok "mock provider reviewed the spaced-path fixture and wrote an artifact"
  if grep -Fq 'INTENDED REVIEW BODY' "$R/prompt.txt"; then
    t_ok "provider prompt contains the intended spaced-path body"
  else
    t_no "provider prompt omitted the intended spaced-path body"
  fi
  if grep -Fq 'PREFIX DECOY ALPHA' "$R/prompt.txt" || grep -Fq 'PREFIX DECOY BETA' "$R/prompt.txt"; then
    t_no "provider prompt contains a prefix decoy body"
  else
    t_ok "provider prompt excludes both prefix decoy bodies"
  fi
  grep -qx "reviewed_blob=$SPACED_EXPECT" "$ART" \
    && t_ok "proof binds the intended spaced-path blob ($SPACED_EXPECT)" \
    || t_no "proof omitted the intended spaced-path blob ($SPACED_EXPECT); recorded: $(grep '^reviewed_blob=' "$ART" || true)"
  if grep -qx "reviewed_blob=$ALPHA_DECOY" "$ART" || grep -qx "reviewed_blob=$BETA_DECOY" "$ART"; then
    t_no "proof included prefix-decoy OIDs ($ALPHA_DECOY, $BETA_DECOY); recorded: $(grep '^reviewed_blob=' "$ART" || true)"
  else
    t_ok "proof excludes both existing prefix-decoy blobs"
  fi
else
  t_no "mock provider produced no spaced-path review artifact"
fi

# --- 7. STATE-DRIFT GUARD must not be neutered by an ANCIENT artifact (B-driftguard-bounded-age) -
# When execution-state.md is missing but a live execute marker exists, the guard asks whether any
# adversarial artifact is present. Unbounded, that is a fail-safe with no expiry: one file from a
# run that finished weeks ago disables it permanently, and the longer a repo is used the likelier
# such a file is to exist. The guard's job is to notice a live marker with no matching review, so
# "some artifact from some past run" is precisely the evidence it must refuse.
MARKERS="${ZUVO_HOME:-$HOME/.zuvo}/run-markers"
mkdir -p "$MARKERS"
R="$TMP/drift"; mkdir -p "$R"
( cd "$R" && git init -q && git config user.email t@t && git config user.name t \
  && echo a > f.txt && git add f.txt && git commit -qm init && mkdir -p zuvo/context )
MK="$MARKERS/execute-zuvo-selftest-$$.marker"
printf 'repo_root=%s\nstart_ts=%s\n' "$( cd "$R" && git rev-parse --show-toplevel )" \
  "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$MK"
# Removed on every exit path — a stray marker in the shared ~/.zuvo would block the NEXT commit in
# whichever repo its path happens to match.
trap 'rm -f "$MK"; rm -rf "$TMP"' EXIT

[ "$(gate_rc "$R")" = "1" ] && t_ok "live marker + no artifact blocks" || t_no "drift guard did not fire with no artifact"

( cd "$R" && : > zuvo/context/adversarial-task-1.txt && touch -t 202001010000 zuvo/context/adversarial-task-1.txt )
[ "$(gate_rc "$R")" = "1" ] && t_ok "an ANCIENT artifact no longer neuters the drift guard" \
  || t_no "a stale artifact still disables the guard indefinitely"
# Same technique: swap the bounded check back for the unbounded `ls` it replaced.
sed 's/_recent_artifact_exists "$CTX_DIR" "$GATE_GRACE"/ls "$CTX_DIR"\/adversarial-task-*.txt >\/dev\/null 2>\&1/g' \
  "$ROOT/hooks/pre-commit-adversarial-gate.sh" > "$TMP/gate-unbounded.sh"
rc="$( cd "$R" && printf '%s' "$JSON" | CLAUDECODE=1 timeout 30 bash "$TMP/gate-unbounded.sh" >/dev/null 2>&1; echo $? )"
[ "$rc" = "0" ] && t_ok "an unbounded artifact check accepts the ancient artifact (bypass confirmed real)" \
  || t_no "the unbounded variant returned $rc on the ancient-artifact fixture"

# …and it must still pass on a genuinely recent one, or it is just a gate that always blocks.
( cd "$R" && touch zuvo/context/adversarial-task-1.txt )
[ "$(gate_rc "$R")" = "0" ] && t_ok "a RECENT artifact still satisfies the drift guard" \
  || t_no "the drift guard now blocks even with a fresh artifact"

echo "  --- noverify content binding: PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ]
