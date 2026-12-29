#!/usr/bin/env bash
#
# write-review-artifact.sh — the ONLY way a skill writes the push-gate review artifact
# (memory/reviews/<base7>..<head7>-<slug>.md). Everything the gate reads is computed here
# from git and from the adversarial driver's proof; nothing is typed in by the caller.
#
# Why this exists: skills said "persist the artifact" but shipped no way to do it, so sub-agents
# wrote the file by hand with the Write tool (PR #441, PR #442). A hand-written artifact is
# indistinguishable from a real one, which is the whole point of the proof-of-work layer. This
# script refuses to write unless a real cross-model review stands behind the range.
#
# Usage:
#   write-review-artifact.sh --base <ref> --head <ref> --slug <slug> --proof <path> [--proof <path> ...]
#                            [--verdict <V>] [--repo <dir>] [--allow-single-provider]
#
#   --base <ref>    Start of the reviewed range. The range is merge-base(<ref>, <head>)..<head>,
#                   so `--base origin/main` works whether or not main moved on.
#   --head <ref>    End of the range (default HEAD). Must be a commit: review what is committed.
#   --slug <slug>   kebab-case scope slug: [a-z0-9][a-z0-9._-]*
#   --proof <path>  The driver output saved with `adversarial-review.sh --artifact <path>`
#                   (repo-relative; repeat the flag or comma-separate for several proofs).
#   --verdict <V>   APPROVE|CONDITIONAL|CHANGES|MUST-FIX-FOUND|RECOMMENDED-FOUND|PASS. Verdicts of a
#                   COMPLETED review only: a failed or INCOMPLETE run writes no artifact at all.
#   --repo <dir>    Any directory inside the checkout (default: the current directory).
#   --allow-single-provider
#                   Accept a proof from ONE provider, but only when the driver itself recorded why
#                   (a `single_provider_note=` line). Without it two distinct providers are required.
#
# Computed here, never taken from the caller: the full range and the base7/head7 of the file name,
# `files:` (every path a commit of the range touches plus the net diff, renames as delete+add,
# comma-separated), the
# `adversarial:` header, and a `generator:` stamp. Refused (exit 1, nothing written) unless:
#   - every proof is repo-relative, exists, and is a record the driver wrote: the full header
#     (artifact_kind, created_at, status, mode, providers_used, provider_count, input_truncated,
#     count_method, review_input_oid) closed by `---`, not a blind-audit, not truncated;
#   - the proofs hold REVIEW BY: lines from at least 2 distinct providers, each named in that
#     record's providers_used (REVIEW BY: lines in a review's BODY count for nothing here);
#   - the proofs cover the head's content: every file of the range has, at head, a blob listed in a proof's
#     reviewed_blob= (deleted, submodule, empty and content-unchanged files need none; a changed binary
#     is refused);
#   - the push gate's own proof verdict accepts the artifact, and `review-artifact-sync.sh --check`
#     passes on it after it is written.
# The artifact and its proofs are then archived (review-artifact-sync.sh --archive). Prints
# `ARTIFACT: <path>` on success. Exit 0 = written, 1 = refused, 2 = usage / environment error.
#
# This is a guardrail, not a security boundary: a proof file is still agent-writable. It raises the
# cost of a fake from one text edit to a convincing driver transcript.

WRA_VERSION=1

usage() { awk 'NR < 3 { next } !/^#/ { exit } { sub(/^# ?/, ""); print }' "$0"; }

case "${1:-}" in
  -h|--help) usage; exit 0 ;;
esac

_wra_dir="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd)"
unset PG_LIB_LOADED
# Answers for the LOCAL gate: the CI waiver for absent proofs and an inherited cutoff would let a
# missing or old proof read as accepted.
unset PG_PROOF_OPTIONAL PG_REVIEW_PROOF_CUTOFF
for _wra_c in "$_wra_dir/pipeline-gate-lib.sh" "$_wra_dir/lib/pipeline-gate-lib.sh" \
              "$_wra_dir/../hooks/lib/pipeline-gate-lib.sh" "$HOME/.claude/hooks/lib/pipeline-gate-lib.sh"; do
  if [ -r "$_wra_c" ]; then
    # shellcheck source=/dev/null
    . "$_wra_c"; break
  fi
done
if [ "${PG_LIB_LOADED:-}" != 1 ] || ! command -v path_contained >/dev/null 2>&1 \
   || ! command -v pg_artifact_proof_verdict >/dev/null 2>&1 \
   || ! command -v _pgl_clean >/dev/null 2>&1; then
  echo "write-review-artifact: pipeline-gate-lib.sh (with path-contain.sh) not found beside this script or in ~/.claude/hooks/lib; reinstall zuvo" >&2
  exit 2
fi

set -uo pipefail

BASE_IN=""; HEAD_IN="HEAD"; SLUG=""; VERDICT=""; REPO_IN="."; ALLOW_SINGLE=0
PROOFS_IN=""

die_usage() { echo "write-review-artifact: $1" >&2; usage >&2; exit 2; }
refuse() { echo "REFUSED: $1" >&2; exit 1; }
need_value() { [ "$2" -ge 2 ] || die_usage "missing value for $1"; }

while [ $# -gt 0 ]; do
  case "$1" in
    --base)    need_value "$1" "$#"; BASE_IN="$2"; shift 2 ;;
    --head)    need_value "$1" "$#"; HEAD_IN="$2"; shift 2 ;;
    --slug)    need_value "$1" "$#"; SLUG="$2"; shift 2 ;;
    --proof)   need_value "$1" "$#"; PROOFS_IN="${PROOFS_IN:+$PROOFS_IN,}$2"; shift 2 ;;
    --verdict) need_value "$1" "$#"; VERDICT="$2"; shift 2 ;;
    --repo)    need_value "$1" "$#"; REPO_IN="$2"; shift 2 ;;
    --allow-single-provider) ALLOW_SINGLE=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die_usage "unknown argument: $1" ;;
  esac
done

[ -n "$BASE_IN" ] || die_usage "--base is required"
[ -n "$SLUG" ] || die_usage "--slug is required"
[ -n "$PROOFS_IN" ] || die_usage "--proof is required (the saved output of adversarial-review.sh --artifact)"
case "$SLUG" in
  [a-z0-9]*) ;;
  *) die_usage "--slug must be kebab-case [a-z0-9][a-z0-9._-]*" ;;
esac
case "$SLUG" in
  *[!a-z0-9._-]*) die_usage "--slug must be kebab-case [a-z0-9][a-z0-9._-]*" ;;
esac
case "$SLUG" in
  *..*) die_usage "--slug must not contain '..'" ;;
esac
case "$VERDICT" in
  ''|APPROVE|CONDITIONAL|CHANGES|MUST-FIX-FOUND|RECOMMENDED-FOUND|PASS) ;;
  *) refuse "--verdict '$VERDICT' is not a success verdict (APPROVE|CONDITIONAL|CHANGES|MUST-FIX-FOUND|RECOMMENDED-FOUND|PASS) — a failed or INCOMPLETE run writes no artifact" ;;
esac

ROOT="$(cd "$REPO_IN" 2>/dev/null && git rev-parse --show-toplevel 2>/dev/null)" \
  || die_usage "not inside a git checkout: $REPO_IN"

# ── range ──
HEAD_SHA="$(git -C "$ROOT" rev-parse --verify -q "$HEAD_IN^{commit}")" || refuse "--head '$HEAD_IN' is not a commit"
BASE_TIP="$(git -C "$ROOT" rev-parse --verify -q "$BASE_IN^{commit}")" || refuse "--base '$BASE_IN' is not a commit"
BASE_SHA="$(git -C "$ROOT" merge-base "$BASE_TIP" "$HEAD_SHA" 2>/dev/null)" \
  || refuse "no merge base between '$BASE_IN' and '$HEAD_IN' — an unrelated history has no reviewable range"
[ "$BASE_SHA" != "$HEAD_SHA" ] || refuse "the range is empty ('$HEAD_IN' adds nothing over '$BASE_IN') — there is nothing to cover"
BASE7="${BASE_SHA:0:7}"; HEAD7="${HEAD_SHA:0:7}"   # exactly 7, whatever core.abbrev says
STEM="${BASE7}..${HEAD7}-${SLUG}"

# ── files: the range's changed paths, one per line ──
# files: the push gate starts from every path an un-pushed COMMIT touches, not the net diff
# (hooks/lib/pipeline-gate-lib.sh pg_changed_production), and then drops some it can prove unchanged.
# Listed here as a superset of that: each non-merge commit's paths, each merge's `-c` paths, and the net diff,
# all with renames as delete+add.
range_paths() {
  local m merges
  git -C "$ROOT" -c core.quotePath=false -c log.showSignature=false log --no-merges --no-renames \
    --format= --name-only -z "$BASE_SHA..$HEAD_SHA" || return 1
  merges="$(git -C "$ROOT" rev-list --merges "$BASE_SHA..$HEAD_SHA")" || return 1
  for m in $merges; do
    git -C "$ROOT" -c core.quotePath=false -c log.showSignature=false log -1 --format= --name-only -z -c "$m" || return 1
  done
  git -C "$ROOT" -c core.quotePath=false diff --name-only -z --no-renames "$BASE_SHA" "$HEAD_SHA"
}
LIST="$(mktemp)" || { echo "write-review-artifact: mktemp failed" >&2; exit 2; }
trap 'rm -f "$LIST"' EXIT
range_paths > "$LIST" 2>/dev/null || { echo "write-review-artifact: git could not list the files of ${BASE7}..${HEAD7}" >&2; exit 2; }
FILES_NL=""
while IFS= read -r -d '' _f; do
  [ -n "$_f" ] || continue
  # `files:` is comma-separated, one line, trimmed: a path the format cannot express can never be
  # covered. Say so — leaving it out silently would read as "reviewed".
  case "$_f" in
    *,*|*$'\n'*|' '*|*' '|*$'\t'*) refuse "'$_f' cannot be expressed in the comma-separated files: header, so the artifact could never cover it — rename it" ;;
  esac
  FILES_NL="$FILES_NL$_f"$'\n'
done < "$LIST"
rm -f "$LIST"
FILES_NL="$(printf '%s' "$FILES_NL" | LC_ALL=C sort -u)"
[ -n "$FILES_NL" ] || refuse "no changed files in ${BASE7}..${HEAD7}"
FILES_CSV=""
while IFS= read -r _f; do FILES_CSV="${FILES_CSV:+$FILES_CSV, }$_f"; done <<<"$FILES_NL"

# ── proofs ──
# One awk pass over the proof, header-scoped: a REVIEW BY: line counts only inside a driver record
# (artifact_kind=adversarial-review … closed by `---`), never in a review's body. Prints
# 'ERR <reason>' and stops, or P (start of pass), B (blob), O (omission) and R (comparison record)
# lines followed by 'OK'. Only parts of the same chunked pass share evidence.
scan_proof() {
  LC_ALL=C awk -v allow_single="$ALLOW_SINGLE" '
    function up(s) { gsub(/^[ \t]+|[ \t]+$/, "", s); return toupper(s) }
    function bad(msg) { print "ERR " msg; failed = 1; exit 1 }
    function reset(   k) {
      created = 0; status = ""; mode = ""; used = ""; pcount = ""; trunc = ""; cm = 0; note = 0; input = 0
      nb = 0; for (k in rev) delete rev[k]
      continuation = 0; chunk = ""; chunk_run = ""; nchunk = 0; nrun = 0; group_oid = 0; has_removal = 0
      split("", bb); skipped = 0; ne = 0
    }
    # A group with a removal record shares coverage only after all of its parts were reviewed.
    function check_removal_group(reviewed) {
      if (next_part) {
        if (!reviewed || nchunk != 1 || nrun != 1 || chunk_run != group_run || chunk != (next_part "/" group_total))
          bad("expected reviewed chunk " next_part "/" group_total " from the same run for removed-line evidence")
        next_part = (next_part == group_total ? 0 : next_part + 1)
        return
      }
      if (continuation && group_run != "") bad("extra chunk after complete removed-line evidence")
      group_run = ""
      if (!has_removal || !(nchunk || nrun || group_oid)) return
      if (!reviewed || nchunk != 1 || nrun != 1 || chunk !~ /^1\/([2-9]|[1-9][0-9]+)$/ ||
          chunk_run !~ /^chunks-[0-9]+-[0-9]+-[0-9]+$/)
        bad("removed-line evidence requires a complete chunk sequence from the same run")
      group_total = substr(chunk, 3)
      group_run = chunk_run
      next_part = 2
    }
    function finish(   k, n, parts, i, reviewed) {
      reviewed = !skipped && (status == "ok" || status == "partial")
      check_removal_group(reviewed && pcount + 0 > 0)
      if (!continuation) print "P"
      if (!reviewed) { inh = 0; return }
      if (!created) bad("a record has no created_at=<UTC timestamp> line")
      if (mode == "" ) bad("a record has no mode= line")
      if (mode == "blind-audit") bad("a blind-audit record is a coverage audit, not a review")
      if (used == "") bad("a record has no providers_used= line")
      if (pcount !~ /^[0-9]+$/) bad("a record has no numeric provider_count= line")
      if (trunc != "false") bad("a record has input_truncated=" trunc " — the reviewers never saw the whole change")
      if (!cm) bad("a record has no count_method= line")
      if (!input) bad("a record has no review_input_oid= line — not written by the current driver; re-run the review")
      n = split(used, parts, ",")
      for (i = 1; i <= n; i++) usedset[up(parts[i])] = 1
      n = 0
      for (k in rev) {
        n++
        if (!(k in usedset)) bad("REVIEW BY: " k " is not in the record'"'"'s providers_used=")
      }
      split("", usedset)
      if (n + 0 != pcount + 0) bad("provider_count=" pcount " but the record holds " n " REVIEW BY: line(s)")
      for (k in rev) allrev[k] = 1
      if (note) anynote = 1
      for (i = 1; i <= nb; i++) print "B " bb[i]
      for (i = 1; i <= ne; i++) print evidence[i]
      nrecords++
      inh = 0
    }
    { line = $0; sub(/\r$/, "", line) }
    inh == 0 && line == "artifact_kind=adversarial-review" && (NR == 1 || prev ~ /^=== APPENDED PASS [0-9T:Z-]+ ===$/) { inh = 1; reset(); prev = line; next }
    inh == 1 {
      if (line == "---") { finish(); prev = line; next }
      if (line ~ /^created_at=[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z$/) created = 1
      else if (line ~ /^status=/) status = substr(line, 8)
      else if (line ~ /^mode=/) mode = substr(line, 6)
      else if (line ~ /^providers_used=/) used = substr(line, 16)
      else if (line ~ /^provider_count=/) pcount = substr(line, 16)
      else if (line ~ /^input_truncated=/) trunc = substr(line, 17)
      else if (line ~ /^count_method=/) cm = 1
      else if (line ~ /^single_provider_note=/) note = 1
      else if (line ~ /^review_chunk=/) {
        nchunk++; chunk = substr(line, 14)
        continuation = (chunk ~ /^([2-9]|[1-9][0-9]+)\/[1-9][0-9]*$/)
      }
      else if (line ~ /^review_chunk_run=/) { nrun++; chunk_run = substr(line, 18) }
      else if (line ~ /^review_group_oid=/) group_oid = 1
      else if (line ~ /^REVIEW SKIPPED:/) skipped = 1
      else if (line ~ /^REVIEW BY: /) rev[up(substr(line, 12))] = 1
      else if (line ~ /^review_input_oid=/) input = 1
      else if (line ~ /^reviewed_blob=[0-9a-f]+$/) bb[++nb] = substr(line, 15)
      else if (line ~ /^input_omitted=/) evidence[++ne] = "O " substr(line, 15)
      else if (line ~ /^removed_line_record=/) { has_removal = 1; evidence[++ne] = "R " substr(line, 21) }
      else if (line ~ /^input_unsplittable=/) evidence[++ne] = "O " line
      prev = line; next
    }
    { prev = line }
    END {
      if (failed) exit 1
      if (inh == 1) { print "ERR the last record has no closing --- line (a truncated proof)"; exit 1 }
      if (next_part) bad("missing chunk " next_part "/" group_total " for removed-line evidence")
      if (nrecords + 0 == 0) { print "ERR no adversarial-review.sh record: the proof is not driver output (no artifact_kind=adversarial-review header with REVIEW BY: lines)"; exit 1 }
      np = 0; for (k in allrev) np++
      # Each proof must stand alone for the gate (it checks every cited proof on its own): two distinct
      # providers, or one with the single_provider_note= the driver wrote, and only when asked for.
      if (np < 2 && !(allow_single && anynote && np >= 1)) {
        print "ERR only " np " distinct provider(s) reviewed — need 2" (anynote ? " (--allow-single-provider accepts a driver-noted single-provider run)" : "")
        exit 1
      }
      print "OK"
    }' "$1"
}

PROOFS_REL=""; BLOBS=""; REMOVED_LINES=""
_oldifs="$IFS"; IFS=','
set -f   # split on commas only: a * in a path is not a glob
# shellcheck disable=SC2086
set -- $PROOFS_IN
set +f
IFS="$_oldifs"
for _p in "$@"; do
  _p="${_p#"${_p%%[![:space:]]*}"}"; _p="${_p%"${_p##*[![:space:]]}"}"
  [ -n "$_p" ] || continue
  case "$_p" in "$ROOT"/*) _p="${_p#"$ROOT"/}" ;; esac
  path_contained "$ROOT" "$_p" || refuse "proof '$_p' is absolute, has a .. segment or escapes the repo through a symlink — cite a repo-relative path inside the checkout"
  [ -f "$ROOT/$_p" ] && [ -r "$ROOT/$_p" ] || refuse "proof '$_p' does not exist in this checkout — run adversarial-review.sh --artifact $_p first"
  case "$_p" in *[[:space:]]*|*';'*|*'('*|*'|'*) refuse "proof path '$_p' holds whitespace or punctuation the gate reads as prose" ;; esac
  case ",$PROOFS_REL," in *",$_p,"*) continue ;; esac
  _scan="$(scan_proof "$ROOT/$_p")" || { refuse "proof '$_p': $(printf '%s\n' "$_scan" | sed -n 's/^ERR //p' | head -1)"; }
  [ "$(printf '%s\n' "$_scan" | tail -1)" = OK ] || refuse "proof '$_p': $(printf '%s\n' "$_scan" | sed -n 's/^ERR //p' | head -1)"
  if grep -qE '^[OR] ' <<<"$_scan"; then
    _records="$(cd "$ROOT" && printf '%s\n' "$_scan" | python3 "$_wra_dir/lib/compare-removed-json.py" \
      proof "$BASE_SHA" "$HEAD_SHA")" || refuse "proof '$_p': missing or mismatched removed-line evidence"
    if [ -n "$_records" ]; then
      REMOVED_LINES="$REMOVED_LINES$_records"$'\n'
    fi
  fi
  PROOFS_REL="${PROOFS_REL:+$PROOFS_REL,}$_p"
  BLOBS="$BLOBS$(printf '%s\n' "$_scan" | sed -n 's/^B //p')"$'\n'
done
[ -n "$PROOFS_REL" ] || refuse "no proof given"

# ── freshness: the proofs must have reviewed what the head now holds ──
# The driver records reviewed_blob=<oid> for the content of each file it actually sent to the providers
# (rebuilt from the reviewed patch, never read from HEAD). A file of the range is current when its blob at
# head is one of them. Nothing else needs a review: a file absent at head, a submodule entry, an empty
# file, or a path whose content at head is what it held at the base (mode change, edit then revert).
# A changed binary has no reviewable patch and a renamed or copied file has none either when git sends
# it as a rename: both are refused.
BLOBS_U="$(printf '%s' "$BLOBS" | sort -u | awk 'NF')"
[ -n "$BLOBS_U" ] || refuse "the proof records no reviewed_blob= — it cannot be tied to the head's content. Run adversarial-review.sh --diff <base> --artifact <proof> on the committed range (a truncated or partly omitted input records none)"
EMPTY_OID="$(git -C "$ROOT" hash-object -t blob --stdin </dev/null)"
STALE=""
while IFS= read -r _f; do
  [ -n "$_f" ] || continue
  _entry="$(git -C "$ROOT" --literal-pathspecs ls-tree "$HEAD_SHA" -- "$_f")" || refuse "cannot read '$_f' at head"
  [ -n "$_entry" ] || continue
  read -r _mode _type _oid _ <<<"$_entry"
  [ "$_type" = blob ] || continue
  [ "$_oid" != "$EMPTY_OID" ] || continue
  grep -qxF -- "$_oid" <<<"$BLOBS_U" && continue
  [ "$(git -C "$ROOT" rev-parse -q --verify "$BASE_SHA:$_f" 2>/dev/null)" != "$_oid" ] || continue   # mode change
  case "$(git -C "$ROOT" --literal-pathspecs diff --numstat --no-renames "$BASE_SHA" "$HEAD_SHA" -- "$_f")" in
    "-"*) _f="$_f (binary: no reviewer can see it)" ;;
  esac
  STALE="$STALE$_f"$'\n'
done <<<"$FILES_NL"
if [ -n "$(printf '%s' "$STALE" | awk 'NF')" ]; then
  _n="$(printf '%s' "$STALE" | awk 'NF { n++ } END { print n + 0 }')"
  echo "REFUSED: the proof does not cover the head's content — $_n file(s) of the range were changed after the review or never sent to it:" >&2
  printf '%s' "$STALE" | awk 'NF' | head -10 | sed 's/^/  /' >&2
  [ "$_n" -le 10 ] || echo "  ... and $((_n - 10)) more" >&2
  echo "Re-run adversarial-review.sh --artifact <proof> on the current head, then run this script again." >&2
  echo "A renamed or copied file: send it as delete+add — git diff --no-renames $BASE7 $HEAD7 | adversarial-review.sh ... --artifact <proof>" >&2
  exit 1
fi

# ── write: temp file beside the target (no .md suffix, so no gate reads it), gate verdict, move ──
# This checkout's own directory, also in a linked worktree without memory/: the gate reads it from there.
REVIEWS="$ROOT/memory/reviews"
mkdir -p "$REVIEWS" 2>/dev/null || { echo "write-review-artifact: cannot create $REVIEWS" >&2; exit 2; }
ART="$REVIEWS/$STEM.md"
TMP="$REVIEWS/.$STEM.md.tmp.$$"
BAK=""
# shellcheck disable=SC2329  # run by the EXIT trap
cleanup() { rm -f "$TMP" "$BAK" 2>/dev/null; }
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

{
  printf '<!-- zuvo-review -->\n'
  printf 'generator: write-review-artifact.sh %s\n' "$WRA_VERSION"
  printf 'range: %s..%s\n' "$BASE_SHA" "$HEAD_SHA"
  printf 'files: %s\n' "$FILES_CSV"
  printf 'adversarial: %s\n' "$(printf '%s' "$PROOFS_REL" | sed 's/,/, /g')"
  [ -z "$VERDICT" ] || printf 'verdict: %s\n' "$VERDICT"
  printf '\nWritten by scripts/write-review-artifact.sh from git and the adversarial driver proof. Do not edit by hand: re-run the script.\n'
  if [ -n "$REMOVED_LINES" ]; then printf '\n%s' "$REMOVED_LINES"; fi
} > "$TMP" || { echo "write-review-artifact: cannot write $TMP" >&2; exit 2; }

# The lint must exist BEFORE anything is published.
_ras=""
for _c in "$_wra_dir/review-artifact-sync.sh" "$HOME/.zuvo/review-artifact-sync.sh"; do
  [ -f "$_c" ] && { _ras="$_c"; break; }
done
[ -n "$_ras" ] || { echo "write-review-artifact: review-artifact-sync.sh not found beside this script or in ~/.zuvo — reinstall zuvo; nothing was written" >&2; exit 2; }

_verdict_out="$(pg_artifact_proof_verdict "$ROOT" "$TMP" 2>&1)" || {
  echo "REFUSED: the push gate's own proof verdict refuses this artifact:" >&2
  printf '%s\n' "$_verdict_out" | sed 's/^/  /' >&2
  exit 1
}

if [ -f "$ART" ]; then
  BAK="$ART.bak.$$"
  cp -p "$ART" "$BAK" 2>/dev/null || { BAK=""; echo "write-review-artifact: cannot back up the existing $ART — refusing to overwrite it" >&2; exit 2; }
fi
mv -f "$TMP" "$ART" || { echo "write-review-artifact: cannot move the artifact into place: $ART" >&2; exit 2; }

# The gate's own lint on the written file; a failure here removes what was just written.
if ! _chk="$(bash "$_ras" --check "$ROOT" --slug "$STEM.md" 2>&1)"; then
  printf '%s\n' "$_chk" >&2
  if [ -n "$BAK" ] && [ -f "$BAK" ]; then
    if mv -f "$BAK" "$ART"; then _undo="the previous artifact was restored"; else _undo="restoring the previous artifact failed, it is at $BAK"; fi
    BAK=""
  else rm -f "$ART"; _undo="it was removed"; fi
  echo "REFUSED: review-artifact-sync.sh --check rejects the artifact just written; $_undo" >&2
  exit 1
fi
printf '%s\n' "$_chk"
# Outside every checkout, so the pair survives `git worktree remove` (the Claude Code hook does
# this on a Write tool call; a script run from Bash never triggers it).
bash "$_ras" --archive "$ROOT" --slug "$STEM.md" >/dev/null 2>&1 \
  || echo "WARN: archiving the artifact pair failed — run: ~/.zuvo/review-artifact-sync.sh --archive . --slug \"$STEM\"" >&2
echo "ARTIFACT: $ART"
exit 0
