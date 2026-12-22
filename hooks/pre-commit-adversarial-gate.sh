#!/usr/bin/env bash
# Pre-commit gate for zuvo:execute + best-effort pipeline-entry NUDGE.
#
# TWO responsibilities:
#   1. adversarial_gate (UNCHANGED, BLOCKING): during an active zuvo:execute run,
#      block git commit when the current task has no captured adversarial artifact,
#      or the artifact is older than staged edits.
#   2. pipeline_nudge (NEW, NON-BLOCKING): when an agent is committing substantial
#      unreviewed work (merge-base..HEAD + staged), print a loud stderr nudge to
#      run zuvo:build/review — but ALWAYS exit 0. This is a best-effort early
#      warning; the guarantee is the pre-push gate + CI (which DO block). Staging
#      tricks bypass this by design — acceptable because it is not the guarantee.
#
# FAIL-OPEN throughout (no repo / bad input / missing lib → exit 0). NOT set -e.

set -uo pipefail

INPUT=$(cat 2>/dev/null || true)

case "$INPUT" in
  *"git commit"*) ;;
  *) exit 0 ;;
esac

# Source the shared lib for the nudge (fail-open if absent).
_self_dir="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd)"
if [ -r "$_self_dir/lib/pipeline-gate-lib.sh" ]; then
  # shellcheck source=/dev/null
  . "$_self_dir/lib/pipeline-gate-lib.sh"
fi
# refactor-gate-lib for _ap_status (B-gate-1): execution-state.md exists in TWO dialects in the
# wild — plain `status: in-progress` and `<!-- status: in-progress -->` — roughly half and half
# across live repos. This gate used to grep the HTML-comment form literally and therefore missed
# every plain-dialect run. _ap_status parses both (and, since B-gate-7, an indented third form).
if [ -r "$_self_dir/lib/refactor-gate-lib.sh" ]; then
  # shellcheck source=/dev/null
  . "$_self_dir/lib/refactor-gate-lib.sh"
fi

# A RECENT adversarial artifact for this repo (B-driftguard-bounded-age).
#
# The two state-drift guards below used to ask `ls "$CTX_DIR"/adversarial-task-*.txt` — does ANY
# artifact exist. That is a fail-safe with no expiry: one artifact from a run that finished weeks
# ago disables the guard permanently, and the longer a repo is used the more certain it is that
# such a file exists. The guard's whole purpose is to notice that a live execute marker has no
# matching review, so "some file from some past run" is exactly the evidence it must not accept.
#
# Bounded by the SAME $GATE_GRACE window that decides whether the marker itself is live, so the two
# halves of the comparison age together instead of one of them being immortal.
_recent_artifact_exists() {
  local dir="$1" grace="$2" f now mt
  [ -d "$dir" ] || return 1
  now=$(date +%s)
  for f in "$dir"/adversarial-task-*.txt; do
    [ -e "$f" ] || continue
    mt="$(stat -c %Y "$f" 2>/dev/null || stat -f %m "$f" 2>/dev/null || echo 0)"
    mt="$(printf '%s' "$mt" | tr -cd '0-9')"; [ -n "$mt" ] || mt=0
    [ "$mt" -gt 0 ] || continue
    # BOTH directions. `now - mt <= grace` alone bounds only staleness: a FUTURE mtime makes the
    # difference negative, which is always <= grace, so one `touch -d "@9999999999"` decoy satisfies
    # the guard forever. Verified: a year-2100 zero-byte file was accepted as "recent".
    #
    # That is this entry's own bug restored by the fix for it. The guard exists because "some file
    # from some past run" must not count as evidence; a file from a future run is the same claim
    # with the sign flipped, and it is cheaper to forge. A small forward tolerance absorbs clock
    # skew between the writer and this check without admitting a hand-set date.
    _age=$(( now - mt ))
    [ "$_age" -le "$grace" ] && [ "$_age" -ge -300 ] && return 0
  done
  return 1
}

# ===========================================================================
# 1. adversarial_gate — preserved execute-run blocking logic. Returns 0|1.
# ===========================================================================
adversarial_gate() {
  local ZUVO_DIR CTX_DIR STATE_FILE REPO_ROOT MARKER_DIR GATE_GRACE active_exec_marker
  ZUVO_DIR="${ZUVO_OUTPUT_DIR:-$(git -C "$PWD" rev-parse --show-toplevel 2>/dev/null || echo "$PWD")/zuvo}"
  CTX_DIR="$ZUVO_DIR/context"
  [ -d "$CTX_DIR" ] || CTX_DIR="$PWD/.zuvo/context"
  STATE_FILE="$CTX_DIR/execution-state.md"

  REPO_ROOT=$(git -C "$PWD" rev-parse --show-toplevel 2>/dev/null || echo "$PWD")
  MARKER_DIR="${ZUVO_HOME:-$HOME/.zuvo}/run-markers"
  GATE_GRACE="${ZUVO_GATE_GRACE:-21600}"   # 6h; matches retro-stub sweep grace
  active_exec_marker=""
  if [ -d "$MARKER_DIR" ]; then
    for _m in "$MARKER_DIR"/execute-*.marker; do
      [ -e "$_m" ] || continue
      _mrepo=$(sed -n 's/^repo_root=//p' "$_m" 2>/dev/null | head -1)
      if [ -n "$_mrepo" ]; then
        [ "$_mrepo" = "$REPO_ROOT" ] || continue
      else
        case "$(basename "$_m")" in *"$(basename "$REPO_ROOT")"*) ;; *) continue ;; esac
      fi
      _mts=$(sed -n 's/^start_ts=//p' "$_m" 2>/dev/null | head -1)
      _se=$(date -u -j -f '%Y-%m-%dT%H:%M:%SZ' "$_mts" +%s 2>/dev/null || date -u -d "$_mts" +%s 2>/dev/null || echo "")
      if [ -n "$_se" ] && [ "$(( $(date +%s) - _se ))" -le "$GATE_GRACE" ]; then
        active_exec_marker="$_m"; break
      fi
    done
  fi

  if [ ! -f "$STATE_FILE" ]; then
    if [ -n "$active_exec_marker" ] && ! _recent_artifact_exists "$CTX_DIR" "$GATE_GRACE"; then
      echo "BLOCKED: active zuvo:execute run-marker for this repo, but no execution-state.md" >&2
      echo "and no adversarial artifact in $CTX_DIR — execute state-drift (gate would be bypassed)." >&2
      echo "  Marker: $active_exec_marker" >&2
      echo "Fix: run Step 7b adversarial review before committing." >&2
      echo "     If this marker is stale (run already finished/abandoned), clear it:" >&2
      echo "       rm \"$active_exec_marker\"" >&2
      return 1
    fi
    return 0
  fi

  # Dialect-agnostic (B-gate-1). Falls back to the old literal grep only if the lib is absent,
  # so a missing lib degrades to the previous behaviour instead of to "no check at all".
  if command -v _ap_status >/dev/null 2>&1; then
    _pcag_status="$(_ap_status "$STATE_FILE" 2>/dev/null)"
  else
    _pcag_status=""
    grep -q '<!-- status: in-progress -->' "$STATE_FILE" 2>/dev/null && _pcag_status="in-progress"
  fi
  if [ "$_pcag_status" != "in-progress" ]; then
    if [ -n "$active_exec_marker" ] && ! _recent_artifact_exists "$CTX_DIR" "$GATE_GRACE"; then
      echo "BLOCKED: young zuvo:execute run-marker for this repo, but execution-state.md is" >&2
      echo "not in-progress and no adversarial artifact exists — execute state-drift." >&2
      echo "  Marker: $active_exec_marker" >&2
      echo "Fix: run Step 7b adversarial review, or clear a stale marker: rm \"$active_exec_marker\"" >&2
      return 1
    fi
    return 0
  fi

  local task_id artifact_path artifact_rel artifact_mtime latest_staged_mtime path path_mtime
  task_id=$(awk -F': ' '/^next-task:/ {print $2; exit}' "$STATE_FILE" | tr -d '[:space:]')
  if ! [[ "$task_id" =~ ^[0-9]+$ ]]; then
    echo "BLOCKED: active zuvo:execute session has malformed next-task in $STATE_FILE." >&2
    echo "Fix the state file before committing." >&2
    return 1
  fi

  artifact_path="$CTX_DIR/adversarial-task-${task_id}.txt"
  artifact_rel="${artifact_path#"$PWD"/}"

  if [[ ! -s "$artifact_path" ]]; then
    echo "BLOCKED: missing adversarial artifact for execute task ${task_id}." >&2
    echo "Expected: $artifact_rel" >&2
    echo "Run Step 7b before commit." >&2
    echo "Build the review patch with the scoped helper (it NEVER stages / touches the index):" >&2
    cat >&2 <<EOF
  if [ -x "\$HOME/.zuvo/build-review-patch" ]; then
    _prc=0; _patch=\$("\$HOME/.zuvo/build-review-patch") || _prc=\$?   # || not ; — survives set -e
    if [ "\$_prc" -eq 3 ]; then echo "adversarial review: skipped (no changes)"
    elif [ "\$_prc" -ne 0 ]; then echo "BLOCKED: build-review-patch failed (rc=\$_prc). Adversarial review did NOT run; do NOT proceed to commit and do NOT report this skill complete" >&2; exit 1
    else printf '%s\n' "\$_patch" | adversarial-review --mode code --artifact "$artifact_rel"; fi
  else
    adversarial-review --mode code --artifact "$artifact_rel" --files "<changed files>"
  fi
EOF
    echo "Use --mode security or --mode migrate when the diff is high-risk." >&2
    return 1
  fi

  # GNU first, BSD second, sanitized. `stat -f` on GNU means --file-system, so the BSD probe
  # SUCCEEDS on Linux and this returned a filesystem value instead of an mtime — see the long
  # note on _mtime in hooks/lib/refactor-gate-lib.sh for what that cost.
  file_mtime() {
    local path="$1" v
    v="$(stat -c %Y "$path" 2>/dev/null || stat -f %m "$path" 2>/dev/null || echo 0)"
    v="$(printf '%s' "$v" | tr -cd '0-9')"; [ -n "$v" ] || v=0
    printf '%s' "$v"
  }

  artifact_mtime=$(file_mtime "$artifact_path")
  latest_staged_mtime=0
  # -z: NUL-delimited, UNquoted paths — so filenames with spaces/specials are
  # checked, not silently skipped (git quotes them without -z).
  while IFS= read -r -d '' path; do
    [[ -z "$path" ]] && continue
    if [[ -e "$PWD/$path" || -L "$PWD/$path" ]]; then
      path_mtime=$(file_mtime "$PWD/$path")
    else
      # staged but deleted from the working tree → can't trust an old mtime;
      # treat as just-now so a stale artifact does not slip through.
      path_mtime=$(date +%s)
    fi
    if [[ "$path_mtime" -gt "$latest_staged_mtime" ]]; then latest_staged_mtime="$path_mtime"; fi
  done < <(git diff --cached --name-only --diff-filter=ACMRT -z 2>/dev/null || true)

  if [[ "$latest_staged_mtime" -gt 0 && "$artifact_mtime" -lt "$latest_staged_mtime" ]]; then
    echo "BLOCKED: adversarial artifact for task ${task_id} is stale." >&2
    echo "Re-run adversarial review after the latest staged edits and overwrite $artifact_rel." >&2
    return 1
  fi

  # --- CONTENT BINDING (B-noverify-hardening #3) ------------------------------------------------
  # The mtime comparison above is a proxy, and a weak one: it asks "is the artifact newer than the
  # newest staged PATH in the working tree?", while the commit takes BLOBS FROM THE INDEX. A path's
  # working-tree mtime says nothing about what its index entry holds — `git add` an older file, or
  # restore an mtime, and a review of entirely different bytes satisfies the check. Same class as
  # the pipeline gate's own move to content keying.
  #
  # So when the artifact records what it reviewed (`reviewed_blob=<oid>`, written by
  # adversarial-review.sh), every blob this commit is about to stage must be one of them.
  # Only legacy artifacts can lack both fields. A current review without a
  # verifiable post-image must reject every staged blob, even with fresh mtime.
  local reviewed_blobs staged_oid unreviewed=0
  # Only a complete header in a successful pass can prove coverage. Entries in
  # a failed pass or quoted by the provider must not leak into an appended one.
  if ! reviewed_blobs="$(LC_ALL=C awk '
    { sub(/\r$/, "") }
    /^=== APPENDED PASS [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z ===$/ {
      start=NR+1; header=0; next
    }
    NR==1 || NR==start {
      header=($0=="artifact_kind=adversarial-review")
      created=status=mode=count=answered=invalid=size=0
      next
    }
    !header { next }
    /^---$/ {
      if (created && status && mode && count && answered && !invalid) {
        valid=1
        for (i=1; i<=size; i++) print blobs[i]
      }
      header=0; next
    }
    /^created_at=/ {
      if (created++ || $0 !~ /^created_at=[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z$/) invalid=1
      next
    }
    /^status=/ { if (status++ || $0 !~ /^status=(ok|partial)$/) invalid=1; next }
    /^mode=/ { if (mode++ || $0 !~ /^mode=(code|test|tests|migrate|security)$/) invalid=1; next }
    /^provider_count=/ { if (count++ || $0 !~ /^provider_count=[1-9][0-9]*$/) invalid=1; next }
    /^REVIEW BY: [^[:space:]]+$/ { answered=1; next }
    /^input_omitted=|^input_truncated=true$/ { invalid=1; next }
    /^review_input_oid=|^review_group_oid=/ { modern=1; next }
    /^reviewed_blob=/ {
      modern=1; oid=substr($0,length("reviewed_blob=")+1)
      if (oid ~ /^[0-9a-f]+$/ && (length(oid)==40 || length(oid)==64)) blobs[++size]=oid
      next
    }
    !/^[a-z_][a-z0-9_]*=/ { invalid=1 }
    END {
      if (!valid) exit 1
      if (modern) print "content-bound"
    }
  ' "$artifact_path" 2>/dev/null)"; then
    echo "BLOCKED: adversarial artifact for task ${task_id} has no completed review." >&2
    return 1
  fi
  if [[ -n "$reviewed_blobs" ]]; then
    local staged_raw old_mode
    if ! staged_raw="$(git diff --cached --raw --no-abbrev --diff-filter=ACMRT 2>/dev/null)"; then
      echo "BLOCKED: could not read the staged objects for task ${task_id}." >&2
      return 1
    fi
    while read -r old_mode _ _ staged_oid _; do
      [[ -n "$old_mode" ]] || continue
      if [[ ! "$staged_oid" =~ ^([0-9a-f]{40}|[0-9a-f]{64})$ ]]; then
        echo "BLOCKED: invalid object in the staged diff." >&2
        return 1
      fi
      grep -qxF "$staged_oid" <<< "$reviewed_blobs" || unreviewed=$((unreviewed + 1))
    done <<< "$staged_raw"
    if [[ "$unreviewed" -gt 0 ]]; then
      echo "BLOCKED: $unreviewed staged blob(s) for task ${task_id} were never adversarially reviewed." >&2
      echo "  The artifact is newer than the files on disk, but the CONTENT being committed is not" >&2
      echo "  content it reviewed — mtimes and index blobs are different things." >&2
      echo "Re-run adversarial review against what is actually staged, then overwrite $artifact_rel." >&2
      return 1
    fi
  fi

  return 0
}

# ===========================================================================
# 2. pipeline_nudge — best-effort, NON-BLOCKING. Always returns 0.
# ===========================================================================
staged_substantial() {
  # substantial in the STAGED diff alone (the commit crossing the threshold)
  local root f a d p nfiles=0 lines=0
  root="$(pg_repo_root)" || return 1
  # --no-renames: a rename from an excluded dir into production reports as
  # delete(old)+add(new) with clean paths, so the new production code is counted.
  while IFS= read -r -d '' f; do
    [ -n "$f" ] || continue; pg_is_production "$f" && nfiles=$((nfiles+1))
  done < <(git -C "$root" -c core.quotePath=false diff --cached --name-only --no-renames --diff-filter=ACMRT -z 2>/dev/null)
  [ "$nfiles" -ge "$(pg_min_files)" ] && return 0
  while IFS=$'\t' read -r a d p; do
    [ -n "$p" ] || continue; pg_is_production "$p" || continue
    [ "$a" = "-" ] && a=0; [ "$d" = "-" ] && d=0
    case "$a$d" in *[!0-9]*) continue ;; esac
    lines=$((lines+a+d))
  done < <(git -C "$root" -c core.quotePath=false diff --cached --numstat --no-renames 2>/dev/null)
  [ "$lines" -ge "$(pg_min_lines)" ] && return 0
  return 1
}

pipeline_nudge() {
  [ "${PG_LIB_LOADED:-}" = "1" ] || return 0      # no lib → no nudge
  pg_is_agent_env || return 0                      # humans commit freely
  pg_allow_adhoc && return 0                       # escape → silent

  local range substantial=1 reviewed
  # un-pushed local work first (ignores already-pushed history reviewed elsewhere);
  # merge-base only when there are no remotes; empty when everything is already pushed
  # (the staged-diff check below still fires on genuinely new staged work).
  range="$(pg_unpushed_range 2>/dev/null)"; case "$?" in
    0) : ;;
    1) range="$(pg_mergebase_range 2>/dev/null)" || range="" ;;
    *) range="" ;;
  esac

  # substantial if committed-since-merge-base OR the staged diff is substantial
  if [ -n "$range" ] && pg_is_substantial "$range"; then
    substantial=0
  elif staged_substantial; then
    substantial=0
  fi
  [ "$substantial" -eq 0 ] || return 0             # nothing substantial → silent

  # reviewed coverage over the committed range (best-effort signal)
  reviewed=2
  if [ -n "$range" ]; then pg_range_reviewed "$range"; reviewed=$?; fi
  [ "$reviewed" -eq 0 ] && return 0                # already covered → silent

  {
    echo ""
    echo "⚠ zuvo: you are committing SUBSTANTIAL work that is not review-covered."
    [ -n "$range" ] && echo "  range: $range (+ staged)"
    echo "  This is a NUDGE, not a block — the commit proceeds. But the pre-push"
    echo "  gate and the CI gate WILL block this until it is reviewed."
    echo "  Do now:  run  zuvo:build  or  zuvo:review  on this work (writes the"
    echo "           covering memory/reviews/ artifact that unlocks push + CI)."
    echo "  Escape (logged): ZUVO_ALLOW_ADHOC=1"
    echo ""
  } >&2
  return 0
}

# ===========================================================================
# dispatch
# ===========================================================================
if ! adversarial_gate; then
  exit 1            # execute-run block preserved exactly
fi
pipeline_nudge
exit 0
