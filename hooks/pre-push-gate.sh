#!/usr/bin/env bash
# Pre-push gate — PRIMARY local enforcement of pipeline entry.
#
# Two invocation modes (auto-detected from stdin):
#
#   1. GIT-NATIVE pre-push hook (the canonical path). git feeds one line per
#      pushed ref on stdin: "<local_ref> <local_sha> <remote_ref> <remote_sha>".
#      This range is EXACT and immune to pull/checkout/worktree/compaction.
#      For each pushed range: if the invocation is an AGENT and the range is
#      substantial AND definitively NOT review-covered AND no adhoc escape →
#      BLOCK the push (exit 1). Human pushes are exempt.
#
#   2. LEGACY PreToolUse-Bash hook (Claude/Codex/Antigravity). stdin = tool-input
#      JSON containing the command. Preserves the original runs.log review check
#      for "git push" / "gh pr create" so existing wiring keeps working.
#
# DRY RUN: `pre-push-gate.sh --check` judges what a push of the current branch would be judged on (the
# same range and coverage code as mode 1), for agents and humans alike, and writes no bypass log.
# Exit 0 = evaluated and would pass, 1 = would block, 2 = NOT EVALUATED (never a pass). It does not read
# stdin; `--check --stdin` judges the ref lines given there instead of the current branch.
#
# FAIL-OPEN: missing lib / no repo / malformed input / git failure → exit 0.
# The CI gate (server-side, unbypassable) is the backstop if a local fail-open
# lets something slip.

set -uo pipefail   # deliberately NOT -e: a benign error must never opaque-block

# git passes the remote's name and URL as arguments, so the dry run is these two exact forms only
# (no remote name starts with a dash).
CHECK=0; CHECK_STDIN=0
case "$#:${1:-}:${2:-}" in
  1:--check:) CHECK=1 ;;
  2:--check:--stdin) CHECK=1; CHECK_STDIN=1 ;;
  # A mistyped dry run would reach the hook below, whose exit 0 reads as "would pass".
  *:--*) echo "zuvo pre-push: NOT EVALUATED — usage: pre-push-gate.sh --check [--stdin]" >&2; exit 2 ;;
esac
INPUT=""
# An open, idle pipe is normal in an agent harness: the dry run must not wait on it.
if [ "$CHECK" -eq 0 ] || [ "$CHECK_STDIN" -eq 1 ]; then INPUT=$(cat 2>/dev/null || true); fi

# FAST PATH (2026-09-27): this also runs as a PreToolUse hook on EVERY Bash call, and sourced the
# ~40 KB gate library plus two helpers before looking at the command. A PreToolUse payload is a
# JSON object; unless it mentions a push or a PR, gate_legacy returns 0 without reading anything
# else — so decide that before paying for the source. Git-native stdin (ref lines) never starts
# with `{` and takes the full path unchanged.
_ppg_lead="${INPUT%%[![:space:]]*}"
[ "$CHECK" -eq 1 ] || case "${INPUT#"$_ppg_lead"}" in
  "{"*) case "$INPUT" in *"git push"*|*"gh pr create"*) ;; *) exit 0 ;; esac ;;
esac

# Locate + source the shared lib (fail-open if absent).
_self_dir="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd)"
if [ -r "$_self_dir/lib/pipeline-gate-lib.sh" ]; then
  # shellcheck source=/dev/null
  . "$_self_dir/lib/pipeline-gate-lib.sh"
fi

# ---- mode detection --------------------------------------------------------
looks_native() {
  # A git pre-push stdin line: 4 fields, fields 2 & 4 are hex SHAs (or zeros).
  printf '%s\n' "$INPUT" \
    | grep -qE '^[^[:space:]]+ [0-9a-f]{7,64} [^[:space:]]+ [0-9a-f]{7,64}([[:space:]]*)$'
}

# ---- dry run ---------------------------------------------------------------
_ppg_say() { [ "$CHECK" -eq 0 ] || echo "pre-push dry run: $*" >&2; }

# The ref line git would feed this hook for a push of the current branch.
dry_run_input() {
  local root head ref rsha
  root="$(pg_repo_root 2>/dev/null)" || return 1
  head="$(git -C "$root" rev-parse -q --verify 'HEAD^{commit}' 2>/dev/null)" || return 1
  ref="$(git -C "$root" symbolic-ref -q HEAD)" || ref=HEAD
  rsha="$(git -C "$root" rev-parse -q --verify '@{push}^{commit}' 2>/dev/null)" \
    || rsha=0000000000000000000000000000000000000000
  printf '%s %s %s %s\n' "$ref" "$head" "$ref" "$rsha"
}

gate_check() {
  if [ "${PG_LIB_LOADED:-}" != "1" ]; then
    _ppg_say "NOT EVALUATED — the gate library is missing beside this hook"; return 2
  fi
  if [ "$CHECK_STDIN" -eq 0 ]; then
    INPUT="$(dry_run_input)" || { _ppg_say "NOT EVALUATED — no git repository with a commit here"; return 2; }
  elif ! looks_native; then
    _ppg_say "NOT EVALUATED — stdin holds no ref line"; return 2
  elif ! git -C "$(pg_repo_root 2>/dev/null)" rev-parse --git-dir >/dev/null 2>&1; then
    _ppg_say "NOT EVALUATED — no git repository here"; return 2
  fi
  local _dangling _nohook=0 _rc
  if _dangling="$(pg_dangling_hooks_path)"; then
    _ppg_say "core.hooksPath (${_dangling%% *} config) is ${_dangling#* }, which does not exist: git would run no hook for this push"
    _nohook=1
    if [ "${_dangling%% *}" = worktree ]; then
      _ppg_say "BLOCKED — fix: git config --worktree --unset core.hooksPath"; return 1
    fi
  fi
  pg_is_agent_env || _ppg_say "note: a human push is exempt; this is the verdict an agent push gets"
  ! pg_allow_adhoc || _ppg_say "note: ZUVO_ALLOW_ADHOC=1 is set, so a real push would skip this verdict"
  gate_native; _rc=$?
  if [ "$_rc" -eq 0 ] && [ "$_nohook" -eq 1 ]; then
    _ppg_say "NOT EVALUATED — a real push runs no gate at all, so this is not a pass"; return 2
  fi
  return "$_rc"
}

# ---- mode 1: git-native canonical-range gate -------------------------------
gate_native() {
  [ "${PG_LIB_LOADED:-}" = "1" ] || return 0          # no lib → fail-open
  [ "$CHECK" -eq 1 ] || pg_is_agent_env || return 0    # human push exempt (G8)
  if [ "$CHECK" -eq 0 ] && pg_allow_adhoc; then
    local _adhoc_log
    if _adhoc_log="$(pg_log_adhoc pre-push "$INPUT")"; then
      echo "zuvo pre-push: ZUVO_ALLOW_ADHOC=1 set — pipeline gate bypassed (logged to $_adhoc_log)." >&2
    else
      echo "zuvo pre-push: ZUVO_ALLOW_ADHOC=1 set — pipeline gate bypassed (NOT logged: the bypass log is not writable)." >&2
    fi
    return 0
  fi

  local root db blocked=0 lref lsha rsha range rr base evaluated=0 unknown=0
  root="$(pg_repo_root 2>/dev/null)" || return 0       # no repo → fail-open
  db="$(pg_default_branch)"

  while read -r lref lsha _ rsha; do
    [ -n "${lref:-}" ] || continue
    # The dry run skips nothing silently: a line it cannot judge means no pass.
    if [ "$CHECK" -eq 1 ] && { [ -z "${lsha:-}" ] || [ -z "${rsha:-}" ] || [[ "$lsha" == *[!0-9a-f]* ]]; }; then
      _ppg_say "${lref}: not a ref line, not judged"; unknown=1; continue
    fi
    case "$lsha" in *[!0-9a-f]*) continue ;; esac      # non-hex local sha → skip
    [ -z "${lsha//0/}" ] && continue                   # all-zero local sha = deleted ref → skip

    if [ -z "${rsha//0/}" ]; then
      # new branch (no remote tracking). Gate only commits NOT already on a remote —
      # merge-base(default) would drag in a long-lived integration branch (develop far
      # ahead of main) that was reviewed in its own sessions, falsely blocking the push.
      range="$(pg_unpushed_range "$lsha" 2>/dev/null)"; ur=$?
      case "$ur" in
        0) : ;;                                     # base..lsha of genuinely-new commits
        3) _ppg_say "${lref}: nothing to push — no commit outside the remotes"; continue ;;
        *) # no remotes at all → merge-base(default); orphan/brand-new history → EMPTY TREE
           # base so the ROOT commit's files are gated too (a plain root^..lsha would silently
           # exclude the root commit's payload).
           base="$(git -C "$root" merge-base "$lsha" "$db" 2>/dev/null)"
           [ -n "$base" ] || base="$(git -C "$root" hash-object -t tree /dev/null 2>/dev/null)"
           [ -n "$base" ] || { _ppg_say "${lref}: no base to compare with"; unknown=1; continue; }
           range="$base..$lsha" ;;
      esac
    else
      # EXISTING branch. `$rsha..$lsha` is right for a fast-forward and WRONG the moment the push
      # contains a MERGE of the integration branch: the two-dot range then carries every file that
      # merge brought with it, so a routine "merge develop, resolve, push" is asked to re-review
      # work that was reviewed in its own PRs before it ever landed on develop. Measured
      # 2026-09-18 on tgm-survey-platform: 1375 files demanded, 14 of them this push's own content.
      # SMOKE1 missed it because it publishes the branch for the FIRST time, which takes the
      # new-branch path above; SMOKE3 covers the already-pushed shape.
      #
      # `@unpushed` is the sentinel this library already provides for exactly that — `git log -c
      # --not --remotes`, which keeps merge conflict RESOLUTIONS while excluding the merged-in
      # content, across every topology. On a plain fast-forward it names the same commits
      # `$rsha..$lsha` does, so this only ever narrows to what the push contributes.
      range="$(pg_unpushed_range "$lsha" 2>/dev/null)"; ur=$?
      case "$ur" in
        0) : ;;                    # @unpushed..lsha — this push's own contribution
        3) _ppg_say "${lref}: nothing to push — no commit outside the remotes"; continue ;;
        *) range="$rsha..$lsha" ;; # no remotes / unknown → previous behaviour, fail-closed
      esac
    fi

    if [ "$CHECK" -eq 1 ]; then
      # An empty range or a failing diff reads as "not substantial": never report that as a pass.
      if [ "$(git -C "$root" rev-parse -q --verify "${range%%..*}^{commit}" 2>/dev/null)" = "$lsha" ]; then
        _ppg_say "${lref}: the range $range holds no commit"; continue
      fi
      if ! pg_changed_production "$range" >/dev/null 2>&1; then
        _ppg_say "${lref}: cannot read the changes of $range"; unknown=1; continue
      fi
    fi
    if ! pg_is_substantial "$range"; then
      evaluated=$((evaluated + 1)); _ppg_say "PASS — $range is below the review threshold"; continue
    fi
    pg_range_reviewed "$range"; rr=$?
    case "$rr" in
      0) evaluated=$((evaluated + 1)); _ppg_say "PASS — $range is covered by review" ;;
      1) evaluated=$((evaluated + 1)) ;;
      *) unknown=1; _ppg_say "${lref}: review coverage of $range could not be computed (a real push lets it through; CI decides)" ;;
    esac
    # LOCAL gate blocks only on a DEFINITIVE not-reviewed (rr==1).
    # unknown(2) fails open here — the CI gate (fail-closed) is the backstop.
    if [ "$rr" -eq 1 ]; then
      {
        echo "BLOCKED: pushing substantial unreviewed work ($range)."
        echo "  This range changes >=${ZUVO_GATE_MIN_FILES:-3} production files or >=${ZUVO_GATE_MIN_LINES:-150} lines"
        echo "  and has no covering review in memory/reviews/ (content-keyed)."
        if command -v pg_explain_uncovered >/dev/null 2>&1; then
          echo "  Why, per file (each reason has a DIFFERENT fix — read before re-reviewing):"
          pg_explain_uncovered "$range"
        fi
        echo "  Fix: run  zuvo:build  or  zuvo:review  on this range, then push."
        echo "       The review writes the covering artifact that unlocks the push."
        echo "  Escape (logged): ZUVO_ALLOW_ADHOC=1 git push   (use with a reason)"
        echo "  Note: the CI gate will also fail this on the PR if pushed by another path."
      } >&2
      blocked=1
    fi
  done <<EOF
$INPUT
EOF

  [ "$blocked" -eq 1 ] && return 1
  if [ "$CHECK" -eq 1 ] && { [ "$unknown" -eq 1 ] || [ "$evaluated" -eq 0 ]; }; then
    _ppg_say "NOT EVALUATED — this is not a pass"; return 2
  fi
  return 0
}

# ---- mode 2: PreToolUse (Claude/Codex) — content-keyed block via merge-base ---
# git-native stdin (canonical ref range) isn't available here, so we evaluate the
# branch's work as merge-base(HEAD, default)..HEAD. With the content-keyed lib this
# blocks an agent's `git push` of substantial unreviewed work on BOTH Claude and
# Codex (Codex has no Stop hook, so this is its main local block). Coverage is
# per-file-content, so already-pipeline-reviewed work + multi-agent shared branches
# pass; only genuinely unreviewed file content blocks. Falls back to the legacy
# runs.log check only when the lib is unavailable.
gate_legacy() {
  case "$INPUT" in
    *"git push"*|*"gh pr create"*) ;;
    *) return 0 ;;
  esac

  if [ "${PG_LIB_LOADED:-}" = "1" ]; then
    pg_is_agent_env || return 0          # human push exempt (G8)
    # Before the escape valve: ZUVO_ALLOW_ADHOC waives the review, not every hook the push would skip.
    # Only a per-worktree value blocks: a repo-wide one (husky's `.husky/_`, generated by `npm install`) is shared
    # with the main checkout, so unsetting it is the wrong fix — that case only warns.
    local _dangling
    if _dangling="$(pg_dangling_hooks_path)" && [ "${_dangling%% *}" != worktree ]; then
      echo "zuvo pre-push: WARNING core.hooksPath (${_dangling%% *} config) is ${_dangling#* }, which does not exist: git runs no hook for this push. If it is husky's, install the dependencies here (npm install) to create it." >&2
    elif [ -n "$_dangling" ]; then
      {
        echo "BLOCKED: core.hooksPath (${_dangling%% *} config) is ${_dangling#* }, which does not exist,"
        echo "  so git runs NO hook for this push: the zuvo gates and the repository's own hooks are off."
        echo "  It was most likely copied from the worktree this one was created in (git worktree add copies"
        echo "  config.worktree), and that worktree is gone. Fix, then push again:"
        echo "    git config --worktree --unset core.hooksPath"
      } >&2
      return 1
    fi
    if pg_allow_adhoc; then
      local _adhoc_log
      if _adhoc_log="$(pg_log_adhoc pre-push-tool "$(pg_unpushed_range 2>/dev/null)")"; then
        echo "zuvo pre-push: ZUVO_ALLOW_ADHOC=1 set — pipeline gate bypassed (logged to $_adhoc_log)." >&2
      else
        echo "zuvo pre-push: ZUVO_ALLOW_ADHOC=1 set — pipeline gate bypassed (NOT logged: the bypass log is not writable)." >&2
      fi
      return 0
    fi
    local range rr _ur
    # Prefer the un-pushed range so already-pushed history (reviewed elsewhere; its
    # memory/reviews/ artifacts may live in another checkout) is not re-blocked.
    range="$(pg_unpushed_range 2>/dev/null)"; _ur=$?
    case "$_ur" in
      0) : ;;
      1) range="$(pg_mergebase_range 2>/dev/null)" || return 0 ;;   # no remotes → merge-base
      *) return 0 ;;                                                # all pushed → nothing to block
    esac
    [ -n "$range" ] || return 0
    pg_is_substantial "$range" || return 0
    pg_range_reviewed "$range"; rr=$?
    if [ "$rr" -eq 1 ]; then              # definitively NOT content-reviewed → block
      {
        echo "BLOCKED: pushing substantial unreviewed work ($range)."
        echo "  Some changed production file's content has no covering review in memory/reviews/."
        if command -v pg_explain_uncovered >/dev/null 2>&1; then
          echo "  Why, per file (each reason has a DIFFERENT fix — read before re-reviewing):"
          pg_explain_uncovered "$range"
        fi
        echo "  Fix: run zuvo:build / zuvo:review on it (a producing pipeline writes the covering"
        echo "       artifact), OR isolate your work in a worktree so the range is clean."
        echo "  Escape (logged): ZUVO_ALLOW_ADHOC=1 git push"
        echo "  Note: the CI gate enforces the same check server-side."
      } >&2
      return 1
    fi
    return 0                              # reviewed, or unknown(2) → fail-open (CI is backstop)
  fi

  # --- legacy fallback (lib unavailable): runs.log review check ---
  local PROJECT BRANCH LOG
  PROJECT=$(basename "$(git rev-parse --show-toplevel 2>/dev/null || pwd)")
  BRANCH=$(git branch --show-current 2>/dev/null || echo "unknown")
  LOG="$HOME/.zuvo/runs.log"
  if [ ! -f "$LOG" ]; then
    echo "WARNING: No ~/.zuvo/runs.log found. Run zuvo:review before pushing for full enforcement." >&2
    return 0
  fi
  if awk -F'\t' -v proj="$PROJECT" -v branch="$BRANCH" \
    '$2 == "review" && $3 == proj && $10 == branch { found=1 } END { exit !found }' "$LOG"; then
    return 0
  fi
  echo "BLOCKED: zuvo:review not found in runs.log for ${PROJECT}/${BRANCH}." >&2
  echo "Run /review or zuvo:review before pushing." >&2
  return 1
}

# ---- dispatch --------------------------------------------------------------
if [ "$CHECK" -eq 1 ]; then
  gate_check; exit $?
elif looks_native; then
  gate_native; exit $?
else
  gate_legacy; exit $?
fi
