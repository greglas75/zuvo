# shellcheck shell=bash
# adversarial-run.sh — the run's lifecycle around the dispatch: --doctor, the preflight and timeouts,
# --dry-run, the per-run state, failure evidence kept when nothing answered, cleanup and the signal
# traps, and the whole-run deadline watchdog (plus caffeinate on macOS).
# Sourced by scripts/adversarial-review.sh only; never executed.
#
# Phases: ar_run_doctor, ar_preflight, ar_dry_run, ar_init_run_state, ar_install_traps,
# ar_arm_deadline. Functions: suspended_seconds, preserve_failure_evidence, _ar_descendants, cleanup,
# _ar_run_tmpdir.
#
# Phase bodies sit at column 0, as the top-level code they were cut from: indenting them would change the
# multi-line prompt strings and heredocs several carry. Each runs once, from the driver's Main.
# Linted as part of the whole program: tests/hooks/test-adversarial-driver-modules.sh runs shellcheck on
# the driver with every module inlined (the repo's shellcheck gate skips files without a shebang).

# _ar_run_tmpdir — make this run's private temp dir and print it; status 2, nothing printed, when no dir
# can be made (callers: `JSON_TMPDIR=$(_ar_run_tmpdir) || exit 2`).
# An explicit template, because BSD/macOS `mktemp -d` with none ignores TMPDIR and uses the per-user Darwin
# temp dir: a caller's TMPDIR (a test's sandbox, a CI job's scratch) was honoured on Linux only. A TMPDIR
# that does not exist or cannot be written falls back — said on stderr — to the system default, with TMPDIR
# cleared for that call: GNU mktemp would read the same broken TMPDIR again. Never an empty JSON_TMPDIR,
# which would turn every "$JSON_TMPDIR/…" path below into one under /.
_ar_run_tmpdir() {
  local d
  if d="$(mktemp -d "${TMPDIR:-/tmp}/tmp.XXXXXXXX" 2>/dev/null)" && [[ -n "$d" && -d "$d" ]]; then
    printf '%s\n' "$d"; return 0
  fi
  if d="$(env -u TMPDIR mktemp -d 2>/dev/null)" && [[ -n "$d" && -d "$d" ]]; then
    echo "  WARN: ${TMPDIR:-/tmp} (TMPDIR) cannot hold a temp dir — using $(dirname "$d") for this run" >&2
    printf '%s\n' "$d"; return 0
  fi
  echo "ERROR: cannot create a temp dir (TMPDIR=${TMPDIR:-unset}, nor the system default)" >&2
  return 2
}

# Seconds of this run the host spent suspended. Args: <wall_elapsed> <whole_run_budget>.
# Prints an integer; 0 means "no suspension detected".
#
# The budget argument MUST be the ceiling for the WHOLE run, not one provider's timeout.
# --single and --rotate walk their candidates sequentially, so N slow providers legitimately
# take N × the per-provider budget; measuring the fallback against a single provider's budget
# reported three genuinely-timed-out mock providers as "host suspended for ~16s … safe to
# repeat" (reproduced with python3 off PATH — i.e. exactly the Windows/Git-Bash environment
# this release also targets). A false `suspended` is not cosmetic: the calling skills are
# documented to retry it once, so it buys a wasted full retry cycle.
suspended_seconds() {
  local wall="$1" budget="$2" mono_end drift
  if [[ -n "$MONO_START" ]]; then
    mono_end="$(mono_now)"
    if [[ -n "$mono_end" ]]; then
      drift=$(( wall - (mono_end - MONO_START) ))
      [[ "$drift" -lt 0 ]] && drift=0
      printf '%d\n' "$drift"
      return 0
    fi
  fi
  # No monotonic source: infer. With the hard kill (timeout -k), the honest ceiling on wall time is
  # the budget — anything at 2x+ was not spent computing. An estimate, never a measurement.
  if [[ "$budget" -gt 0 && "$wall" -gt $(( budget * 2 )) ]]; then
    printf '%d\n' $(( wall - budget ))
  else
    printf '0\n'
  fi
}

# ar_run_doctor — --doctor: probe every detected provider with a tiny prompt, then exit.
ar_run_doctor() {
# ─── Doctor mode: live auth probe of every detected provider ───
# `command -v <cli>` proves presence, NOT a working login (field lesson 2026-07-19:
# fleet bots had codex/agy/claude on PATH with expired/revoked tokens — every
# review burned full provider timeouts before discovering nothing could run).
# --doctor sends each detected provider a tiny prompt with a short timeout and
# reports WORKING / FAILED / TIMEOUT. Exit 0 if ≥1 provider works, else 1.

if [[ "$DOCTOR" == "true" ]]; then
  _doc_timeout="$(ar_env_int ZUVO_DOCTOR_TIMEOUT 60 1)"
  echo "PROVIDER DOCTOR (auth + dispatch probe, ${_doc_timeout}s timeout each)"
  REVIEW_PROMPT="Reply with exactly: PROVIDER-OK"
  PROVIDER_TIMEOUT="$_doc_timeout"
  working=0; _doc_ok=""
  _doc_list="${ALL_DETECTED_PROVIDERS:-$PROVIDERS}"
  _doc_total=$(printf '%s' "$_doc_list" | wc -w | tr -d ' ')
  # Every lane is probed at once, as --multi dispatches them, each into its own files; the report reads them
  # in list order. On exit — Ctrl-C and TERM included — the probes, their clients and the temp dir go too.
  _doc_pids=()
  _ar_doc_stop() {
    # Keeps the exit status it was called with: under errexit a kill of a finished probe would replace it.
    local rc=$? _p _t=""
    for _p in ${_doc_pids[@]+"${_doc_pids[@]}"}; do _t="$_t $(_ar_descendants "$_p" | tr '\n' ' ') $_p"; done
    # shellcheck disable=SC2086  # a list of pids, one per word
    [[ -z "${_t// /}" ]] || kill $_t 2>/dev/null || true
    wait 2>/dev/null || true   # as cleanup does: a probe still writing must not outlive the dir it writes to
    [[ -z "${JSON_TMPDIR:-}" ]] || rm -rf "$JSON_TMPDIR" || true
    return "$rc"
  }
  trap _ar_doc_stop EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  # The run_* functions need JSON_TMPDIR; ours is made once the traps that remove it are armed.
  JSON_TMPDIR=$(_ar_run_tmpdir) || exit 2
  for p in $_doc_list; do
    (
      p_rc=0; p_start=$(date +%s)
      if [[ "$p" == deepseek ]]; then
        REVIEW_PROMPT="Reply with exactly: READY"
      fi
      dispatch_provider "$p" > "$JSON_TMPDIR/doctor_$p.out" 2> "$JSON_TMPDIR/doctor_$p.err" || p_rc=$?
      printf '%s %s\n' "$p_rc" "$(( $(date +%s) - p_start ))" > "$JSON_TMPDIR/doctor_$p.status"
    ) &
    _doc_pids+=($!)
  done
  for _doc_pid in ${_doc_pids[@]+"${_doc_pids[@]}"}; do wait "$_doc_pid" 2>/dev/null || true; done
  _doc_pids=()   # reaped: the exit trap must not signal numbers the system may since have reused
  for p in $_doc_list; do
    # A failed probe is a REPORT line, never an abort; a missing status file reads as a failure.
    p_rc=1; p_secs="?"
    read -r p_rc p_secs < "$JSON_TMPDIR/doctor_$p.status" 2>/dev/null || true
    p_out="$(cat "$JSON_TMPDIR/doctor_$p.out" 2>/dev/null)" || p_out=""
    # R-17: WORKING requires a canary reply and a zero exit status. Reject echoed instructions.
    # DeepSeek has returned PROVID?ER-OK. Use a single word and require it to be the entire reply.
    if [[ $p_rc -eq 0 ]] && {
      [[ "$p" == deepseek && "$p_out" =~ ^[[:space:]]*READY[[:space:]]*$ ]] ||
      [[ "$p" != deepseek && "$p_out" == *"PROVIDER-OK"* && "$p_out" != *"$REVIEW_PROMPT"* ]];
    }; then
      printf '  %-14s WORKING (%ss, model: %s)\n' "$p" "$p_secs" "$(provider_model "$p")"
      working=$((working+1)); _doc_ok="${_doc_ok:+$_doc_ok,}$p:ok"
    elif [[ $p_rc -eq 0 && -n "$p_out" ]]; then
      printf '  %-14s SUSPECT (%ss, replied but without probe echo: %s)\n' "$p" "$p_secs" \
        "$(printf '%s' "$p_out" | _ar_quote_line first - "$LANE_ERR_QUOTE_CHARS")"
    elif [[ $p_rc -eq 124 ]]; then
      printf '  %-14s TIMEOUT after %ss\n' "$p" "$p_secs"
    else
      printf '  %-14s FAILED (exit %s): %s\n' "$p" "$p_rc" \
        "$(_ar_quote_line first "$JSON_TMPDIR/doctor_$p.err")"
    fi
  done
  # A lane that answers the probe is healthy NOW: it leaves the bench. 2026-10-18 the owner added a Cursor
  # account in cswap and cursor-agent answered the doctor in 12 s, yet stayed out of every review for hours —
  # 217 empties on the spent account had benched it. Only answers are recorded: a short probe that fails says
  # nothing a real review has not already said. A lane that fails its next real review is benched again
  # after the usual threshold.
  if [[ -n "$_doc_ok" && "${ZUVO_PROVIDER_BENCH:-1}" == "1" && -n "${PROVIDER_HEALTH_FILE:-}" ]]; then
    PROVIDER_OUTCOMES="$_doc_ok" record_provider_health
    echo "  (provider-health ledger: lanes that answered are recorded ok, off the bench)"
  fi
  # The lane cooldowns still standing after the probes (the lanes that answered just left theirs).
  if [[ "${ZUVO_ADV_NO_COOLDOWN:-0}" != 1 && "${ZUVO_PROVIDER_BENCH:-1}" == "1" && -s "${PROVIDER_HEALTH_FILE:-}" ]]; then
    _doc_cool="$(PROVIDERS="$_doc_list" _ar_cooldown_rows)"
    if [[ -n "$_doc_cool" ]]; then
      echo "  lane cooldowns (provider-health ledger):"
      _doc_off=" $(lanes_canon "$(printf '%s' "${ZUVO_ADV_COOLDOWN_OFF:-}" | tr ',' ' ')") "
      while IFS=$'\t' read -r _dl _ds _du _dr _dt; do
        [[ "$_doc_off" != *" $_dl "* ]] || continue   # exempt: the review never cools it
        if [[ "$_ds" == cool ]]; then echo "    $_dl: cooldown until $(_ar_epoch_text "$_du") ($_dr)"
        else echo "    $_dl: cooldown over ($_dr) — re-probed on the next review"; fi
      done <<< "$_doc_cool"
    fi
  fi
  echo "  ---"
  echo "  usable providers: $working / $_doc_total"
  [[ $working -ge 1 ]] && exit 0 || exit 1
fi
return 0
}

# ar_preflight — timeout and jq are required; PROVIDER_TIMEOUT.
ar_preflight() {
# ─── Preflight checks ──────────────────────────────────────────

command -v timeout &>/dev/null || { echo "ERROR: GNU timeout required. Install: brew install coreutils" >&2; exit 1; }
command -v jq &>/dev/null || { echo "ERROR: jq required. Install: brew install jq" >&2; exit 1; }

# 400, not 240. Measured 2026-08-29 on a size ladder (one real diff cut to 5/12/20/28 kB, both
# Gemini lanes, 2 reps): Gemini 3.1 Pro's wall clock scales 4.6x with input size — 52s at 5 kB,
# 169s at 12 kB, 238s at 20 kB, 239s at 28 kB — while 3.7 Flash stays flat at 60-90s. At 240s the
# Pro lane was therefore dying ON THE CLOCK, not on the work: the runs that DID finish came back
# at 212s and 229s, just under the ceiling, and half the 20 kB+ cells timed out. The fleet log
# agrees — in the 15-30 kB band, which is 54% of all runs, agy failed to answer 52% of the time.
# A timeout is supposed to catch a wedged provider, not to cut off a working one mid-answer.
DEFAULT_TIMEOUT=300
# 300, the owner's ceiling: a pass waits for its slowest lane, and holding every answered lane for one
# that rarely answers is paid on every pass of every agent. The 500s reasoning below is kept because it
# names the lanes 300 now cuts short.
# Flat, with no heavy-mode bump on top. The bump used to take those modes to 360 — below the
# base — and raising it proportionally would put the inner timeout ABOVE the outer `timeout`
# wrappers those very modes are invoked with, so the outer kill would fire first and the run
# would die with NO artifact: strictly worse than the timeout it was meant to replace.
#
# THE INVARIANT: PROVIDER_TIMEOUT + ZUVO_TIMEOUT_GRACE must stay under EVERY outer wrapper,
# with enough margin left for aggregation and writing the artifact. Raising this number alone
# silently eats that margin. Both moves kept it: 480 -> 540 with the 450 bump, and 540 -> 600
# with this one (500 + 15 + 85 margin) in skills/plan/SKILL.md and
# shared/includes/cross-provider-review.md; skills/write-tests keeps 590, which still clears
# 515 by 75s. If you change this number, change those.
#
# Why 500 (2026-09-09, was 450 since 09-06): the ceiling is what decides which models are
# usable at all, and the benchmark says the good ones sit just under it. Of 260 qwen3.8-flash
# production calls 30% died AT the ceiling while its SUCCESSFUL runs had p75 400s / p90 401s —
# a quarter finishing in the last second. Benchmarked head-room at 450s: qwen3.8-flash 336s
# average, deepseek-v4-flash 309s. 500s buys both of them a real margin instead of a coin flip;
# it is a clock problem, not a capability problem. Everything above ~420s average stays out.
PROVIDER_TIMEOUT="$(ar_env_int ZUVO_REVIEW_TIMEOUT "$DEFAULT_TIMEOUT" 1)"   # 0 would be `timeout 0`: no limit
# --mode blind-audit has its own per-lane budget (bap_timeout: default 480, at most 510 and short enough
# that timeout + kill grace + 60 stays <= 585, inside its caller's 600 s Bash call); ZUVO_REVIEW_TIMEOUT
# does not apply to it.
if [[ "$REVIEW_MODE" == blind-audit ]]; then PROVIDER_TIMEOUT="$(bap_timeout "$ZUVO_TIMEOUT_GRACE")"; fi
return 0
}

# ar_dry_run — --dry-run: print the prompt that would be sent and exit 0.
ar_dry_run() {
# ─── Dry run ───────────────────────────────────────────────────

if [[ "$DRY_RUN" == "true" ]]; then
  echo "=== DRY RUN — prompt that would be sent ===" >&2
  echo "Mode: $REVIEW_MODE | Input: ${#INPUT} chars | Format: $OUTPUT_FORMAT" >&2
  echo "Providers: $PROVIDERS" >&2
  echo "Timeout: ${PROVIDER_TIMEOUT}s" >&2
  echo "===" >&2
  printf '%s\n' "$REVIEW_PROMPT"
  exit 0
fi
return 0
}

# ar_init_run_state — the banner and the per-run state: counters, the outcome ledger, the temp dir, RUN_ID.
ar_init_run_state() {
echo "CROSS-PROVIDER REVIEW" >&2
echo "  Input: ${#INPUT} chars" >&2
echo "  Review: $REVIEW_MODE | Output: $OUTPUT_FORMAT | Dispatch: $MULTI_MODE" >&2

ALL_RESULTS=""
PROVIDERS_USED=""
PROVIDER_COUNT=0
# Per-provider outcome ledger: "claude:ok,agy:timeout,codex:auth,kimi:quota". Downstream gates read the
# artifact, not stderr — without this a one-provider artifact is indistinguishable from a
# deliberate single-provider run and a run where three providers silently died.
PROVIDER_OUTCOMES=""
# Providers actually DISPATCHED, as opposed to PROVIDERS (candidates). In --single the loop
# stops at the first success, so the remaining candidates were never asked — counting them as
# attempted is what makes a perfectly healthy single run report status=partial, and what makes
# the run log show four "failed" providers that no request was ever sent to.
DISPATCHED_LIST=""
FINAL_STATUS="ok"
TIMEOUT_COUNT=0
JSON_TMPDIR=$(_ar_run_tmpdir) || exit 2   # TMPDIR honoured on macOS too; see _ar_run_tmpdir
# One id for the whole invocation: the run log, the saved input diff and any preserved failure
# evidence must be correlatable. Previously each site minted its own `date +%s-$$`.
RUN_ID="$(date +%s)-$$"
DEADLINE_MARKER="$JSON_TMPDIR/.deadline-hit"
WATCHDOG_PID=""
CAFFEINATE_PID=""
FAILURE_EVIDENCE_DIR=""
FAILURE_EVIDENCE_STDERR=0   # 1 once a lane's stderr is in FAILURE_EVIDENCE_DIR (preserve_failure_evidence)
return 0
}

# Keep every provider's stderr when the run produced NO review at all. Today cleanup deletes
# the tmpdir and takes all of it with it, which is why 41 of the last 229 all-fail events —
# the ones rejected in under 30s, so auth or quota or rate limit — cannot be told apart now.
preserve_failure_evidence() {
  # PRUNE FIRST — before every early return below. The 7-day prune used to sit at the end of this
  # function, behind `PROVIDER_COUNT > 0 && return`, and almost never ran: a run in which ANY provider
  # answered left without pruning. On a healthy fleet that is nearly every run, which is why the
  # directory held 336 entries reaching back 8 days while a correct-looking 7-day prune sat in the source. A retention that only fires on total failure
  # is retention that fires when the fleet is broken and never when it works.
  #
  # Cheap and fail-open: one find over a few hundred entries. `2>/dev/null` swallows the MESSAGE,
  # `|| true` swallows the STATUS — and only the second one matters under `set -euo pipefail`.
  # Without it this was the single unguarded command in a function where every other fallible
  # line already carries `|| true`, and `find` is the final command after `&&`, so its failure is
  # NOT exempt. The caller at the "all providers failed" path runs with `-e` still active (the
  # only `set +e` lives inside `cleanup`), so a prune that lost a race with a concurrent run —
  # two reviews share ~/.zuvo/adversarial-failures — killed the script before it wrote the
  # diagnostic this whole path exists to produce. Reproduced: a failing find exits 1 and the
  # next line never runs.
  local _ev_root="${ZUVO_HOME:-$HOME/.zuvo}/adversarial-failures"
  [[ -d "$_ev_root" ]] && find "$_ev_root" -mindepth 1 -maxdepth 1 -type d \
    -mtime "+$(ar_env_int ZUVO_FAILURE_EVIDENCE_DAYS 7)" -exec rm -rf {} + 2>/dev/null || true
  [[ -n "$FAILURE_EVIDENCE_DIR" ]] && return 0   # already saved (fail path calls it early)
  [[ "${PROVIDER_COUNT:-0}" -gt 0 ]] && return 0
  [[ -d "$JSON_TMPDIR" ]] || return 0
  # Glob test, not `ls a* b*` — BSD ls exits non-zero when EITHER pattern misses, so with a
  # provider that produced err_ but no provider_ stderr (or vice versa) the guard would bail
  # and throw away the evidence it is here to keep.
  local f found=0
  for f in "$JSON_TMPDIR"/err_*.txt "$JSON_TMPDIR"/provider_*.stderr; do
    [[ -e "$f" ]] && { found=1; break; }
  done
  [[ "$found" -eq 1 ]] || return 0
  local evidence_root="${ZUVO_HOME:-$HOME/.zuvo}/adversarial-failures"
  local dest="$evidence_root/$RUN_ID"
  # 0700, both levels. This copies THIRD-PARTY CLI stderr verbatim and keeps it for a week; an
  # auth failure can print a token or a config dump, and until now that content died with the
  # tmpdir. Persisting it at the ambient umask would be a new, durable exposure.
  # `mkdir -m` sets the mode only on directories it CREATES — an evidence root left over from a
  # pre-0700 run would keep its looser mode forever, so tighten explicitly as well.
  # shellcheck disable=SC2174  # the chmod on the next line is exactly the -p fix SC2174 asks for
  mkdir -m 700 -p "$evidence_root" 2>/dev/null || return 0
  chmod 700 "$evidence_root" 2>/dev/null || true
  # shellcheck disable=SC2174
  mkdir -m 700 -p "$dest" 2>/dev/null || return 0
  chmod 700 "$dest" 2>/dev/null || true
  # `|| true` on both: only one of the two patterns matches in most runs, and an unmatched
  # glob reaches cp as a literal path. Under `set -e` that failure aborted the whole failure
  # path — the run died before it could report WHY it failed.
  cp "$JSON_TMPDIR"/err_*.txt "$dest/" 2>/dev/null || true
  cp "$JSON_TMPDIR"/provider_*.stderr "$dest/" 2>/dev/null || true
  {
    printf 'run_id=%s\n' "$RUN_ID"
    printf 'mode=%s\n' "$REVIEW_MODE"
    printf 'dispatch=%s\n' "${MULTI_MODE:-auto}"
    printf 'providers=%s\n' "$PROVIDERS"
    printf 'dispatched=%s\n' "${DISPATCHED_LIST:-}"
    # `none` used to mean two different things and the difference is the whole value of this
    # file. This function runs from the EXIT trap, so a run killed mid-flight — an outer
    # `timeout`, a reaped process group, Ctrl-C — lands here with PROVIDER_OUTCOMES still empty
    # and recorded `none`, identical to "every provider was tried and gave nothing".
    #
    # Measured 2026-09-23 over the saved evidence: 93 of 259 directories said `none`, and at
    # least one of them holds a provider stderr reporting 11088 input / 3175 output tokens —
    # real, paid work, discarded, filed as "nobody answered". Diagnosing a lane from that
    # ledger means diagnosing it from runs where the lane was never given a verdict.
    #
    # DISPATCHED_LIST is appended as each provider STARTS, in both the single and multi paths,
    # and is a plain global, so it survives into the trap. Non-empty outcomes + empty dispatch
    # list cannot happen; empty outcomes + non-empty dispatch list is exactly the kill case.
    if [[ -n "$PROVIDER_OUTCOMES" ]]; then
      printf 'provider_outcomes=%s\n' "$PROVIDER_OUTCOMES"
    elif [[ -n "${DISPATCHED_LIST:-}" ]]; then
      printf 'provider_outcomes=interrupted\n'
    else
      printf 'provider_outcomes=none\n'
    fi
    printf 'provider_timeout=%s\n' "$PROVIDER_TIMEOUT"
  } > "$dest/meta.txt" 2>/dev/null
  FAILURE_EVIDENCE_DIR="$dest"
  # Whether a non-empty lane stderr is in it, so _ar_evidence_note never points at a dir with nothing to read.
  for f in "$dest"/err_*.txt "$dest"/provider_*.stderr; do
    [[ -s "$f" ]] && { FAILURE_EVIDENCE_STDERR=1; break; }
  done
  return 0
}

PIDS=()   # not `declare -a`: global wherever this module is sourced from (in a function, declare makes a local)
CLEANED_UP=0
# DEADLINE_SLACK_SECONDS — what the whole-run deadline adds to the lanes' own budget (setup, the report): it
# must never fire on a merely slow provider, and must fire INSIDE the callers' own wrappers (plan,
# cross-provider-review, write-tests), so a wedged lane ends with this run's exit 124 and its evidence.
DEADLINE_SLACK_SECONDS=70
# _ar_descendants <pid> — every live descendant of <pid>, deepest first; nothing without pgrep.
_ar_descendants() {
  local c
  for c in $(pgrep -P "$1" 2>/dev/null); do _ar_descendants "$c"; printf '%s\n' "$c"; done
}

cleanup() {
  # Preserve the script's exit code — any non-zero return from kill/wait/rm here
  # would otherwise override an explicit `exit 124` (timeout) or `exit 0`. Locally
  # disable set -e so a stale PID kill (which returns 1) does not short-circuit
  # the return statement that propagates the original rc.
  local rc=$?
  # R-5 fix: guard against double-run. INT/TERM trap fires `cleanup` then `exit N`,
  # which triggers EXIT trap → `cleanup` again. Without this guard, kill/rm run
  # twice on already-dead PIDs / already-gone tmpdir — usually benign but creates
  # noisy debugging trails.
  [[ "$CLEANED_UP" -eq 1 ]] && return $rc
  CLEANED_UP=1
  set +e
  # Kill the watchdog AND its `sleep` child — killing the subshell alone reparents the sleep,
  # which then idles until the full deadline.
  if [[ -n "$WATCHDOG_PID" ]]; then
    pkill -P "$WATCHDOG_PID" 2>/dev/null
    kill "$WATCHDOG_PID" 2>/dev/null
  fi
  [[ -n "$CAFFEINATE_PID" ]] && kill "$CAFFEINATE_PID" 2>/dev/null
  # The lanes' CLIENTS, not only their dispatch subshells: a client runs a level or two below the subshell
  # in PIDS (under `timeout`, its own process group, or the shared runner) and would outlive it, spending,
  # until its own timeout. TERM goes to every descendant, deepest first; `timeout` forwards it to its group.
  # Every background job of the run as well as PIDS: a signal that lands between a lane's `&` and its
  # `PIDS=($!)` runs this with the lane missing from PIDS, and the `wait` below would then sit on it until
  # its own timeout.
  # `jobs -p` alone in its `$( )`: inside a pipeline it runs in a subshell that has no jobs.
  local _p _tree="" _all _jobs
  _jobs="$(jobs -p 2>/dev/null)" || _jobs=""
  _all="$(printf '%s\n' ${PIDS[@]+"${PIDS[@]}"} $_jobs | awk 'NF && !seen[$0]++')"
  if [[ -n "$_all" ]]; then
    for _p in $_all; do _tree="$_tree $(_ar_descendants "$_p" | tr '\n' ' ')"; done
    # shellcheck disable=SC2086  # lists of pids, one per word
    [[ -n "${_tree// /}" ]] && kill $_tree 2>/dev/null
    # shellcheck disable=SC2086
    kill $_all 2>/dev/null
  fi
  wait 2>/dev/null
  preserve_failure_evidence
  rm -rf "$JSON_TMPDIR" 2>/dev/null
  return $rc
}

# ar_install_traps — cleanup on EXIT; INT exits 130, TERM 143 (124 when the deadline fired).
ar_install_traps() {
# Right after ar_init_run_state, which creates JSON_TMPDIR and sets everything cleanup reads (PIDS,
# WATCHDOG_PID, …): a TERM or an exit before the run-log setup still removes the run's temp dir.
trap cleanup EXIT
# R-3 fix: distinct exit codes for signals vs timeout. INT=130 (standard 128+SIGINT),
# TERM=143 (standard 128+SIGTERM). Previously both mapped to 124, conflating user-cancel
# / orchestrator-kill with "all providers timed out". Callers branching on exit 124
# now reliably mean "timeout" only.
# The deadline watchdog below also delivers TERM, so the marker is read BEFORE cleanup
# removes the tmpdir — a self-inflicted deadline is a timeout (124), not an outside kill.
trap 'cleanup; exit 130' INT
_dl=0   # set by the TERM trap below; declared here so it is a known global
trap '_dl=0; [[ -f "$DEADLINE_MARKER" ]] && _dl=1; cleanup; [[ "$_dl" -eq 1 ]] && exit 124; exit 143' TERM
return 0
}

# ar_arm_deadline — RUN_DEADLINE and its watchdog; caffeinate on macOS.
ar_arm_deadline() {
# ─── Whole-run deadline ─────────────────────────────────────────
# Second line of defence behind `timeout -k`. If a provider wedges somewhere the per-provider
# kill cannot reach, nothing else bounds this script: the field log holds invocations of 1076s,
# 5998s and 34273s against a 240s budget. This turns "hangs until someone notices" into
# "exits 124 late". Generous on purpose — it must never fire on a merely slow provider.
if [[ "$REVIEW_MODE" == blind-audit ]]; then
  # timeout + grace + 60, never past 585 s: its callers wait in a 600 s Bash call (480 + 15 + 60 = 555).
  RUN_DEADLINE="$(bap_deadline "$PROVIDER_TIMEOUT" "$ZUVO_TIMEOUT_GRACE")"
  # ZUVO_RUN_DEADLINE is ignored here, same as ZUVO_REVIEW_TIMEOUT/ZUVO_REVIEW_MAX_PROVIDERS/
  # ZUVO_REVIEW_PROVIDER above: a larger value breaks the 585 s invariant this mode's callers rely
  # on (they wait in a 600 s Bash call); a smaller one SIGTERMs the panel before a lane can answer.
  if [[ -n "${ZUVO_RUN_DEADLINE:-}" ]]; then
    # Sanitized before it reaches stderr, same idiom as the model-id sanitizers above (tr -cd) plus
    # a length cap — this value is unvalidated env input, never echoed raw. LC_ALL=C keeps BSD tr
    # from aborting on an invalid byte sequence in a UTF-8 locale (it exits non-zero on "Illegal
    # byte sequence", which — under this script's `set -euo pipefail` — a bare failing command
    # substitution turns into a whole-run abort); `|| _rd_shown=""` is the same belt for any other
    # unexpected failure in the pipeline, so this can never take the run down with it.
    _rd_shown="$(printf '%s' "$ZUVO_RUN_DEADLINE" | LC_ALL=C tr -cd 'a-zA-Z0-9._-' | cut -c1-20)" || _rd_shown=""
    [[ -n "$_rd_shown" ]] || _rd_shown="(unprintable)"   # e.g. all-whitespace or non-ASCII input
    echo "  NOTE: ZUVO_RUN_DEADLINE='$_rd_shown' is ignored in --mode blind-audit (deadline is derived from the per-lane timeout)" >&2
    unset _rd_shown
  fi
elif [[ "$MULTI_MODE" == "multi" ]]; then
  RUN_DEADLINE=$(( PROVIDER_TIMEOUT + ZUVO_TIMEOUT_GRACE + DEADLINE_SLACK_SECONDS ))
else
  # single/rotate walk the candidates one after another — within ONE lane's budget, which
  # ar_dispatch_lanes shares out (LANE_WALK_BUDGET below), so the walk stays inside every caller's wrapper.
  RUN_DEADLINE=$(( PROVIDER_TIMEOUT + ZUVO_TIMEOUT_GRACE + DEADLINE_SLACK_SECONDS ))
fi
# ONE gate, ONE sanitizer: blind-audit's value (from bap_deadline) skips the env override but still
# passes through the same ar_decimal normaliser as every other mode — no separate sanitizer path.
# The COMPUTED deadline is normalised first and is ar_decimal's default for the override: an invalid
# ZUVO_RUN_DEADLINE (negative → WARN, or no digit at all) falls back to it. The default used to be "",
# so a negative override (" -3600", "-5") silently armed NO watchdog at all — the unbounded run this
# backstop exists to prevent. An explicit 0 is unchanged (valid digits; the gate below arms nothing).
# Without an override the normalised default IS the deadline — never normalised a second time.
_rd_default="$(ar_decimal "$RUN_DEADLINE" "" "$AR_NUM_CAP")"
if [[ "$REVIEW_MODE" == blind-audit || -z "${ZUVO_RUN_DEADLINE:-}" ]]; then RUN_DEADLINE="$_rd_default"
else RUN_DEADLINE="$(ar_decimal "$ZUVO_RUN_DEADLINE" "$_rd_default" "$AR_NUM_CAP")"; fi
unset _rd_default
# bap_deadline's contract is to always print positive digits, never more than the library's own
# ceiling (the mode's skill callers wait in a bounded Bash call) — this is unreachable by
# construction today. But a mode with NO watchdog at all (empty, zero, or somehow negative) would
# silently break that ceiling promise if it ever happened, so fall back to the library's PUBLIC
# accessor — never its private $_BAP_RUN_CEILING var directly, and never a hardcoded 585 — through
# the same ar_decimal normaliser as every other value here.
if [[ "$REVIEW_MODE" == blind-audit ]] && { [[ -z "$RUN_DEADLINE" ]] || [[ "$RUN_DEADLINE" -le 0 ]]; }; then
  echo "  WARN: blind-audit whole-run deadline could not be derived; using the ceiling $(bap_run_ceiling)s" >&2
  RUN_DEADLINE="$(ar_decimal "$(bap_run_ceiling)" "" "$AR_NUM_CAP")"
fi
[[ "$REVIEW_MODE" != blind-audit ]] || echo "  Blind audit: ${PROVIDER_TIMEOUT}s per lane, whole-run deadline ${RUN_DEADLINE:-none}${RUN_DEADLINE:+s}" >&2
# LANE_WALK_BUDGET — what --single/--rotate's lanes may take between them: the deadline less its slack
# (T + G unless ZUVO_RUN_DEADLINE says otherwise). Empty when no deadline is armed.
LANE_WALK_BUDGET=""
if [[ -n "$RUN_DEADLINE" && "$RUN_DEADLINE" -gt "$DEADLINE_SLACK_SECONDS" ]]; then
  LANE_WALK_BUDGET=$(( RUN_DEADLINE - DEADLINE_SLACK_SECONDS ))
fi
# The whole-run ceiling is also what the no-monotonic-clock suspend heuristic must measure
# against — see suspended_seconds(). Anything smaller misreads sequential dispatch as a sleep.
SUSPEND_BUDGET="${RUN_DEADLINE:-$PROVIDER_TIMEOUT}"
[[ -n "$SUSPEND_BUDGET" && "$SUSPEND_BUDGET" -gt 0 ]] || SUSPEND_BUDGET="$PROVIDER_TIMEOUT"
if [[ -n "$RUN_DEADLINE" && "$RUN_DEADLINE" -gt 0 ]]; then
  # The redirects are load-bearing, not tidiness: skills invoke this script as `out=$(...)`, and
  # a command substitution does not return until EVERY process holding the pipe closes it. A
  # watchdog that inherited stdout would keep the caller blocked for the whole deadline even
  # after the review finished — the exact hang this watchdog exists to prevent.
  ( sleep "$RUN_DEADLINE"; : > "$DEADLINE_MARKER" 2>/dev/null; kill -TERM $$ 2>/dev/null ) \
    </dev/null >/dev/null 2>&1 &
  WATCHDOG_PID=$!
fi

# Hold off IDLE and disk sleep for the duration (macOS). This does NOT stop a clamshell
# (lid-close) sleep on battery — no userspace process can — which is why the suspend
# DETECTION above exists instead of being replaced by this.
if [[ "${ZUVO_NO_CAFFEINATE:-}" != "1" ]] && command -v caffeinate >/dev/null 2>&1; then
  caffeinate -sim -w $$ >/dev/null 2>&1 &
  CAFFEINATE_PID=$!
fi
return 0
}
