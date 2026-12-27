# shellcheck shell=bash
# adversarial-providers.sh — which lanes run: the run's auth-failure cache, host detection (no lane
# reviews its own host), client detection in measured priority order, the candidate set and every
# exclusion applied to it (--exclude, host, --exclude-last, auth cache, health bench), the fan-out cap,
# each lane's model and review access, and the dispatch mode (multi/single/rotate, the D3 refusal).
# Sourced by scripts/adversarial-review.sh only; never executed.
#
# Phases: ar_init_failure_cache, ar_exclude_host_lanes, ar_list_providers_if_asked,
# ar_resolve_candidates, ar_apply_excludes, ar_apply_exclude_last, ar_skip_auth_cached,
# ar_bench_failing_lanes, ar_cap_fanout, ar_require_providers, ar_resolve_dispatch_mode.
#
# Phase bodies sit at column 0, as the top-level code they were cut from: indenting them would change the
# multi-line prompt strings and heredocs several carry. Each runs once, from the driver's Main.
# Linted as part of the whole program: tests/hooks/test-adversarial-driver-modules.sh runs shellcheck on
# the driver with every module inlined (the repo's shellcheck gate skips files without a shebang).

# ar_init_failure_cache — PROVIDER_FAIL_CACHE — the run-scoped auth-failure cache a rotation's invocations share.
# lanes_filter keep|drop <list> <names> — the words of <list> that are (keep) or are not (drop) among <names>,
# whole names only, in order; never globbed (`clau*` must not match a file named claude). Call it in $( ).
lanes_filter() {
  local how="$1" list="$2" names="$3" l n hit out="" noglob=0 IFS=$' \t\n'   # split on blanks, whatever IFS the caller has
  case $- in *f*) noglob=1 ;; esac
  set -f
  for l in $list; do
    hit=0
    for n in $names; do [ "$l" = "$n" ] && { hit=1; break; }; done   # `[`: shopt nocasematch must not fold case
    if [[ "$how" == keep ]]; then [[ "$hit" -eq 0 ]] || out="${out:+$out }$l"
    else [[ "$hit" -eq 1 ]] || out="${out:+$out }$l"; fi
  done
  [[ "$noglob" -eq 1 ]] || set +f
  printf '%s' "$out"
}

# lanes_uniq <list> — the words of <list>, each once (case-exact), first occurrence kept, in order; never globbed.
lanes_uniq() {
  local l o seen out="" noglob=0 IFS=$' \t\n'
  case $- in *f*) noglob=1 ;; esac
  set -f
  for l in $1; do
    seen=0
    for o in $out; do [ "$o" = "$l" ] && { seen=1; break; }; done   # `[`, not case: nocasematch folds case patterns
    [ "$seen" -eq 1 ] || out="${out:+$out }$l"
  done
  [[ "$noglob" -eq 1 ]] || set +f
  printf '%s' "$out"
}

# Old names stay accepted (lane_canon); transport asks lane_route. zuvo_lanes.py mirrors LANE_ALIASES and LANE_ROUTES.
LANE_ALIASES="agy=gemini codex-5.3=gpt-terra codex-5.4=gpt-luna byteplus-alt=deepseek zai=glm openrouter-alt=mimo openrouter-3=ling"
# Rows under the raw name `gemini` older than this are the retired gemini CLI's (lane_history_canon, LANE_AWK).
# The epoch is the date at 00:00 UTC; a test checks the two agree.
LANE_GEMINI_CLI_CUTOFF_DATE="2026-08-05"
LANE_GEMINI_CLI_CUTOFF_EPOCH=1785888000
LANE_ROUTES="gpt-terra=codex gpt-luna=codex gemini=agy byteplus=byteplus deepseek=byteplus byteplus-3=byteplus glm=zai openrouter=openrouter mimo=openrouter ling=openrouter openrouter-4=openrouter openrouter-mini=openrouter openrouter-5=openrouter"
# LANES_DIRECT — the lanes dispatched by name, not by route (test-lane-names.sh (r) keeps it in step with the arms).
LANES_DIRECT="gpt-terra gpt-luna gemini cursor-agent kimi kimi-api codestral claude muse qwen openai-api anthropic-api"
# lanes_known — every lane, LANES_DIRECT then the LANE_ROUTES keys, each once: the --provider allowlist.
lanes_known() {
  local w out="$LANES_DIRECT" noglob=0 IFS=$' \t\n'
  case $- in *f*) noglob=1 ;; esac
  set -f
  for w in $LANE_ROUTES; do out="$out ${w%%=*}"; done
  [[ "$noglob" -eq 1 ]] || set +f
  lanes_uniq "$out"
}

# _lane_kv <table> <key> — the value of <key> in a `k=v k=v` table; status 1 when absent.
_lane_kv() {
  local w noglob=0 rc=1 IFS=$' \t\n'
  case $- in *f*) noglob=1 ;; esac
  set -f
  for w in $1; do
    [ "${w%%=*}" = "$2" ] && { printf '%s' "${w#*=}"; rc=0; break; }
  done
  [[ "$noglob" -eq 1 ]] || set +f
  return "$rc"
}

lane_canon() { _lane_kv "$LANE_ALIASES" "$1" || printf '%s' "$1"; }

# lanes_canon <list> — lane_canon over a space-separated list; "agy *" stays two words.
lanes_canon() {
  local l out="" noglob=0 IFS=$' \t\n'
  case $- in *f*) noglob=1 ;; esac
  set -f
  for l in $1; do out="${out:+$out }$(lane_canon "$l")"; done
  [[ "$noglob" -eq 1 ]] || set +f
  printf '%s' "$out"
}

# lane_route <lane> — a TRANSPORT (mock-* -> mock), never a lane identity: do not pass it to per-lane lookups.
# An unknown lane routes to itself, matching no transport rule.
lane_route() {
  local c
  c="$(lane_canon "$1")"
  [ "${c:0:5}" = "mock-" ] && { printf 'mock'; return 0; }
  _lane_kv "$LANE_ROUTES" "$c" || printf '%s' "$c"
}

# lane_env_suffix <lane> — the <LANE> of ZUVO_OR_SORT_<LANE> etc.: the lane's alias if any (deepseek -> BYTEPLUS_ALT).
lane_env_suffix() {
  local c w old="" noglob=0 IFS=$' \t\n'
  c="$(lane_canon "$1")"
  case $- in *f*) noglob=1 ;; esac
  set -f
  for w in $LANE_ALIASES; do [ "${w#*=}" = "$c" ] && { old="${w%%=*}"; break; }; done
  [[ "$noglob" -eq 1 ]] || set +f
  printf '%s' "${old:-$c}" | tr 'a-z.-' 'A-Z__'
}

# _lane_before_cutoff <date> — true for a full ASCII YYYY-MM-DD (then end, `T` or a space) before the cutoff.
_lane_before_cutoff() {
  local LC_ALL=C nocase=0 re='^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])($|[T ])' rc=1
  shopt -q nocasematch && nocase=1
  shopt -u nocasematch
  [[ "$1" =~ $re ]] && [[ "${1:0:10}" < "$LANE_GEMINI_CLI_CUTOFF_DATE" ]] && rc=0
  [[ "$nocase" -eq 0 ]] || shopt -s nocasematch
  return "$rc"
}

# lane_history_canon <lane> <iso-date> — only the raw name `gemini` before the cutoff is the retired CLI
# (the old name `agy` is the Antigravity lane at any date). A missing or malformed date counts as after it.
lane_history_canon() {
  if [ "$1" = gemini ] && _lane_before_cutoff "${2:-}"; then printf 'gemini-cli-retired'; return 0; fi
  lane_canon "$1"
}

# LANE_AWK — awk functions for history readers; the program takes -v aliases="$LANE_ALIASES", calls hl_init(), and
# runs under LC_ALL=C. The cutoff is lane_history_canon's: a date in the findings log, an epoch in the health ledger.
# hl_load: one row per canonical (lane, model), the newest epoch winning the whole row. At equal epochs the row
# already under the canonical name wins, else the first row read (two rows of one spelling: newest, then first).
# An old name of gemini (agy) dated before the cutoff is stored at the cutoff, so a rewritten row is never read back
# as the retired CLI's. HL_RENAMED: some row's lane is not its canonical name. HL_READ_ERR: the read failed (or the
# file is missing): what was loaded may be partial.
LANE_AWK='
function hl_init(   n, i, a, kv) {
  n = split(aliases, a, " "); for (i = 1; i <= n; i++) { split(a[i], kv, "="); HL_A[kv[1]] = kv[2] }
  HL_CUT_DATE = "'"$LANE_GEMINI_CLI_CUTOFF_DATE"'"; HL_CUT_EPOCH = '"$LANE_GEMINI_CLI_CUTOFF_EPOCH"'
}
function lane_canon_awk(l) { return (l in HL_A) ? HL_A[l] : l }
# Findings-log dates are written in UTC (date -u), so comparing the date part needs no offset.
function lane_date_before_cutoff(d,   r) {
  r = substr(d, 11, 1)
  return (substr(d, 1, 10) ~ /^[0-9][0-9][0-9][0-9]-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$/) && (r == "" || r == "T" || r == " ") && (substr(d, 1, 10) < HL_CUT_DATE)
}
function lane_epoch_before_cutoff(e) { return e ~ /^[0-9]+$/ && e + 0 < HL_CUT_EPOCH }
function lane_hist_date(l, d) { return (l == "gemini" && lane_date_before_cutoff(d)) ? "gemini-cli-retired" : lane_canon_awk(l) }
function lane_hist_epoch(l, e) { return (l == "gemini" && lane_epoch_before_cutoff(e)) ? "gemini-cli-retired" : lane_canon_awk(l) }
function hl_load(file,   l, n, f, c, k, e, i, rc) {
  while ((rc = (getline l < file)) > 0) {
    n = split(l, f, "\t"); if (n < 4) continue
    c = lane_hist_epoch(f[1], f[4]); k = c SUBSEP f[2]; e = f[4] + 0
    if (f[1] != c) HL_RENAMED = 1
    if ((k in HL_ROW) && (e < HL_E[k] || (e == HL_E[k] && !(HL_RAW[k] != c && f[1] == c)))) continue
    # Compared on the epoch as written; only the emitted row carries the clamped one.
    if (f[1] != "gemini" && c == "gemini" && lane_epoch_before_cutoff(f[4])) f[4] = HL_CUT_EPOCH
    l = c; for (i = 2; i <= n; i++) l = l "\t" f[i]
    HL_ROW[k] = l; HL_E[k] = e; HL_RAW[k] = f[1]
  }
  if (rc < 0) HL_READ_ERR = 1
  close(file)
}
'

ar_init_failure_cache() {
# Run-scoped provider-failure cache. A rotation is N separate invocations of this script, so a
# provider whose auth/subscription is dead costs the full per-provider timeout on EVERY pass
# unless the failure is remembered between them. Keyed by ZUVO_RUN_ID when the caller sets one,
# else by the repository (a digest of its path). Entries expire after ZUVO_AUTH_CACHE_TTL (_ar_auth_cached_lanes).
# No date component: a rotation that straddles UTC midnight would otherwise silently get a fresh
# key and re-probe every provider it had just proven dead. The dir is per-boot temp storage, so it
# is naturally short-lived without a date in the name.
# `|| pwd` is load-bearing, not defensive noise. `git rev-parse --show-toplevel`
# exits 128 outside a work tree; `set -o pipefail` propagates that through the
# `| tr` pipeline and `set -e` then kills the script — right here, before a
# single byte of output. The `2>/dev/null` here made it WORSE by hiding git's own
# "not a git repository" message, so the whole run looked like a silent rc=128
# with empty stdout AND empty stderr, on every invocation from a non-repo CWD.
# Measured 2026-08-04: reproduced identically on macOS and on burst-i9, and it is
# why that host's adversarial.log showed `provider=none / all-failed` — the run
# never reached provider detection at all, so a year of "the CI box has no
# providers" was a misdiagnosis. The --mode plan budget's repo key (ar_check_plan_budget) already had the
# `|| pwd` fallback; this line did not.
# The path is HASHED, not slash-substituted. `tr / _` is not injective: `/a/b`
# and `/a_b` both become `_a_b`, and the later `${...//[^A-Za-z0-9._-]/_}`
# collapses more characters still — so two unrelated project roots could share
# one PROVIDER_FAIL_CACHE and one project's "this provider is dead" verdict would
# suppress probing in the other. Hashing also bounds the filename: the raw
# fallback embedded the entire CWD, which outside a repo is arbitrarily deep and
# can exceed NAME_MAX on a long path. Four reviewers flagged the collision
# independently. A short hex digest is collision-safe enough for a per-boot
# diagnostic cache and is a fixed 16 chars regardless of input.
# The final `printf` is what makes this statement UNFAILABLE, and that is the
# whole point. `git || pwd` still dies if BOTH fail — and `pwd` does fail, on a
# deleted or unmounted CWD, which is a real condition on CI boxes with tmpdir
# reapers or dropped network mounts. Under `set -euo pipefail` a failing command
# substitution kills the assignment, reproducing the exact rc/empty-output shape
# this line was rewritten to eliminate. A guard that only covers the failure you
# already knew about is the defect class, not the fix for it.
_ar_path_for_key="$(ar_repo_root)"
# ar_digest16 (the driver's bootstrap) cannot fail either, even with no hash tool at all; the `nokey` guard
# below covers a real digest that sanitizes to empty. The --mode plan budget keys its file through it too.
_ar_digest="$(ar_digest16 "${_ar_path_for_key:-unknown}")"
_ar_cache_key="${ZUVO_RUN_ID:-$_ar_digest}"
[ -n "$_ar_cache_key" ] || _ar_cache_key="nokey$$"
# Own the directory before writing into it. A predictable name under a world-writable /tmp lets
# another user on the host pre-create it as a SYMLINK, and then `>>` appends to — or `: >`
# truncates — whatever it points at (CWE-59). zuvo runs on shared VPS hosts where that is a real
# neighbour, not a theoretical one. `mkdir -p` succeeds on an existing path, so the checks after it refuse
# one that is a symlink, not a directory, or someone else's: a hostile pre-create turns the cache OFF for
# the run rather than writing through it — never to a private mktemp dir, which the rotation's next
# invocation could not share.
_ar_cache_dir="${TMPDIR:-/tmp}/zuvo-adv-$(id -u)"
# shellcheck disable=SC2174  # tightened unconditionally by the chmod below the fi
if ! mkdir -m 700 -p "$_ar_cache_dir" 2>/dev/null \
   || [ -L "$_ar_cache_dir" ] || [ ! -d "$_ar_cache_dir" ] || [ ! -O "$_ar_cache_dir" ]; then
  echo "  NOTE: $_ar_cache_dir is not this user's private directory — the run's auth-failure cache is off" >&2
  _ar_cache_dir=""
fi
# `mkdir -m` only sets the mode on what it creates, so a directory surviving from a pre-0700
# release keeps its looser mode and passes every check above. Tighten unconditionally.
[ -n "$_ar_cache_dir" ] && chmod 700 "$_ar_cache_dir" 2>/dev/null
PROVIDER_FAIL_CACHE="${_ar_cache_dir:+$_ar_cache_dir/}failed-providers.${_ar_cache_key//[^A-Za-z0-9._-]/_}"
# No private dir => no cache, rather than a write to a guessable path.
[ -n "$_ar_cache_dir" ] || PROVIDER_FAIL_CACHE="/dev/null"
return 0
}

# ─── Host platform detection (prevent self-review) ────────────────

detect_host_platform() {
  # Returns the provider name that matches the HOST IDE/CLI.
  # Self-review (Gemini reviewing Gemini, Codex reviewing Codex) produces
  # low-value findings and can cause auth/process conflicts.

  # Codex CLI / Codex Desktop — any of the four host signals (zms_is_codex_host). Without the shared
  # runner the codex lanes cannot run at all, so there is nothing to exclude.
  if [[ -n "$ZMS_LOADED" ]] && zms_is_codex_host; then
    # The marker `codex`, then every lane that may run the host's model on any route (lane_models_reachable,
    # including codex_cli_guard's lowered model). Unknown host model: every codex lane and every OpenAI-model lane.
    # gemini, claude and anthropic-api never run an OpenAI model.
    local hm hk m lane hit out="codex" noglob=0 IFS=$' \t\n'
    hm="$(zms_codex_host_model)" || hm=""
    hk="$(model_key "$hm")"
    case $- in *f*) noglob=1 ;; esac
    set -f
    for lane in $(lanes_known); do
      case "$lane" in gemini|claude|anthropic-api) continue ;; esac
      hit=0
      [ -n "$hm" ] || [ "$(lane_route "$lane")" != codex ] || hit=1
      while IFS= read -r m; do
        [ -n "$m" ] || continue
        if [ -n "$hm" ]; then [ "$(model_key "$m")" != "$hk" ] || hit=1
        elif model_is_openai "$m"; then hit=1; fi
      done < <(lane_models_reachable "$lane")
      [ "$hit" -eq 0 ] || out="$out $lane"
    done
    [[ "$noglob" -eq 1 ]] || set +f
    [ -n "$hm" ] || echo "  NOTE: codex host model unknown (no CODEX_MODEL / no top-level model= in config.toml) — excluding every codex lane and every lane that may run an OpenAI model. Export CODEX_MODEL to keep the lanes on another model." >&2
    echo "$out" && return
  fi

  # Claude Code: sets CLAUDECODE=1. Checked AFTER the Codex signals on purpose: CLAUDECODE is inherited by
  # every process a Claude session starts, so a Codex run launched from Claude still carries it, and the
  # innermost host (the one actually reviewing) is the Codex one. The reverse nesting is not supported.
  [[ "${CLAUDECODE:-}" == "1" ]] && echo "claude" && return

  # Qwen Code: its shell tool exports QWEN_CODE=1 into every command it runs (read from the
  # v0.20.0 bundle, the same env block that sets TERM). A review launched from inside Qwen Code
  # must not hand the diff back to Qwen. This function answers with the FIRST host it recognises,
  # so the order is the rule: a CLI's own variable (CLAUDECODE, the Codex signals, QWEN_CODE) names
  # the process that is actually running and outranks both the IDE terminal it may sit in (the
  # VSCODE_GIT_ASKPASS_MAIN checks below — Qwen Code run inside a Cursor terminal used to be
  # reported as Cursor, so qwen was never excluded) and the Kimi PATH heuristic.
  # Like the Antigravity and Kimi hosts below, every lane that reaches the host's model goes: the
  # `openrouter` lane's default model is a Qwen model, and through it Qwen would review Qwen.
  if [[ "${QWEN_CODE:-}" == "1" ]]; then
    # Matched by model FAMILY anywhere in the id, any case — an author prefix other than `qwen/`
    # still serves a Qwen model.
    case "$(lane_model openrouter)" in
      *[Qq][Ww][Ee][Nn]*) echo "qwen openrouter" ;;
      *)                  echo "qwen" ;;
    esac
    return
  fi

  # Antigravity (Google IDE): VS Code fork with Antigravity in app paths. The host's own model is
  # Gemini. A host is a SET of clients, not one name, so this returns every lane that could reach
  # that model: one lane, `gemini` (the agy CLI).
  if [[ "${VSCODE_GIT_ASKPASS_MAIN:-}" == *"Antigravity"* ]] \
     || [[ "${VSCODE_GIT_ASKPASS_MAIN:-}" == *"antigravity"* ]] \
     || [[ -n "${ANTIGRAVITY_SESSION_ID:-}" ]]; then
    echo "gemini" && return
  fi

  # Cursor: VS Code fork with Cursor in app paths
  if [[ "${VSCODE_GIT_ASKPASS_MAIN:-}" == *"Cursor"* ]] \
     || [[ "${VSCODE_GIT_ASKPASS_MAIN:-}" == *"cursor"* ]]; then
    echo "cursor-agent" && return
  fi

  # Kimi Code: unlike every other host, it exports NO identifying variable into the tool
  # subprocess — verified empirically 2026-08-12 by dumping `env` from inside its own Bash
  # tool (v0.35.0): the ONLY difference is that it prepends its bin dir to PATH. So that is
  # the signal, checked last because it is the weakest one.
  #
  # BOTH kimi lanes are excluded, not just `kimi`. Naming one and leaving the other is the
  # self-review hole of excluding one client of a model; `kimi-api` reaches the same model by a different route.
  #
  # Known false-positive, accepted deliberately: a user with ~/.kimi-code/bin in their login
  # PATH is detected as Kimi anywhere. That costs one reviewer and can NEVER cause
  # self-review — the failure this whole function exists to prevent — so it errs safe.
  case ":${PATH}:" in
    *":$HOME/.kimi-code/bin:"*) echo "kimi kimi-api" && return ;;
  esac

  echo ""
}

# _ar_host_vendor <host lanes> — the blind-audit vendor of the host's first lane, empty when none. By route first, so
# either spelling of a codex or Antigravity lane counts; then by name, so a host spelling the route table lacks
# still has its vendor excluded. Without lane_route only the names decide.
_ar_host_vendor() {
  local first="${1%% *}" route=""
  declare -F lane_route >/dev/null && route="$(lane_route "$first")"
  case "$route" in
    claude) echo claude; return ;;  codex) echo codex; return ;;  agy) echo antigravity; return ;;
  esac
  case "$first" in
    claude) echo claude ;;  codex|codex-*) echo codex ;;  agy*) echo antigravity ;;
    cursor-agent) echo cursor ;;  kimi*) echo kimi ;;  qwen*) echo qwen ;;
  esac
}

# ar_exclude_host_lanes — HOST_PROVIDER and the lanes excluded so the host never reviews itself.
ar_exclude_host_lanes() {
HOST_PROVIDER=$(detect_host_platform)
# --mode blind-audit excludes the host's whole VENDOR (bap_vendor_excluded): the audit is cross-vendor,
# so a Claude host drops claude as well — the Opus<->Sonnet flip below is for the review modes only.
_host_lanes="$HOST_PROVIDER"; HOST_EXCLUDED=""
if [[ "$REVIEW_MODE" == blind-audit && -n "$HOST_PROVIDER" ]]; then
  _ba_host="$(_ar_host_vendor "$HOST_PROVIDER")"
  # The vendor's lanes ADD to the lanes detection named, never replace them: a Qwen host also names
  # `openrouter` while that lane serves a Qwen model, and the vendor table alone would let it audit.
  if [[ -n "$_ba_host" ]]; then _host_lanes="$HOST_PROVIDER $(bap_vendor_excluded "$_ba_host")"
  else echo "  WARN: blind audit: host '$HOST_PROVIDER' has no vendor mapping — excluding only its own lane (fail closed)" >&2; fi
fi
# NB: this used to also require `-z "$EXCLUDE_PROVIDER"`, so passing --exclude for an
# unrelated reason (rotation) silently turned self-review prevention OFF and let the host
# audit its own output. Host exclusion is a safety property, not a default to be displaced
# by a user flag — it now ADDS to the set. ar_apply_excludes already documented this as the
# intended behaviour ("host auto-exclusion + --exclude flag").
if [[ -n "$HOST_PROVIDER" ]]; then
  if [[ "$HOST_PROVIDER" == "claude" && "$REVIEW_MODE" != blind-audit ]]; then
    # KEEP claude on a Claude host: run_claude reviews with the OPPOSITE model
    # (Opus author -> Sonnet reviewer, and vice versa), so it is genuinely cross-model,
    # NOT self-review. Excluding it threw away the local Opus<->Sonnet independent check
    # and degraded to single_provider_only when external CLIs were down. gemini/codex/cursor
    # DO review with the same model as their host IDE, so those stay auto-excluded below.
    echo "  Host detected: claude -- KEPT as cross-model reviewer (run_claude flips Opus<->Sonnet)" >&2
  else
    # HOST_PROVIDER may name SEVERAL clients (a Qwen host names `qwen openrouter`), so
    # iterate — a scalar test here would compare against the literal "qwen openrouter".
    # The codex marker is not a lane; a lane named by both the host and its vendor table is excluded once.
    _host_lanes="$(lanes_uniq "$(lanes_filter drop "$_host_lanes" codex)")"
    _added="$(lanes_filter drop "$_host_lanes" "$EXCLUDE_PROVIDER")"
    EXCLUDE_PROVIDER="${EXCLUDE_PROVIDER:+$EXCLUDE_PROVIDER${_added:+ }}$_added"
    HOST_EXCLUDED="$_added"   # appended AFTER --exclude's lanes: the no-provider message splits on that
    if [[ -n "$_added" ]]; then
      echo "  Host detected: $HOST_PROVIDER -- auto-excluding $_added to prevent self-review" >&2
    elif [[ -z "$_host_lanes" ]]; then
      echo "  Host detected: $HOST_PROVIDER -- no lane runs the host's model, nothing to exclude" >&2
    else
      echo "  Host detected: $HOST_PROVIDER -- already excluded by --exclude, no change" >&2
    fi
  fi
fi
return 0
}

# ─── Provider detection ─────────────────────────────────────────

detect_providers() {
  # Test-only escape hatch (must be first): when BOTH ZUVO_ADVERSARIAL_TEST_HARNESS=1
  # AND ZUVO_REVIEW_TEST_PROVIDERS are set, bypass CLI auto-detection and return the
  # configured list verbatim. Two-variable guard prevents accidental activation by a
  # single leaked/compromised env var. Used only by tests/adversarial/ harness.
  if [[ "${ZUVO_ADVERSARIAL_TEST_HARNESS:-}" == "1" && -n "${ZUVO_REVIEW_TEST_PROVIDERS:-}" ]]; then
    lanes_canon "$ZUVO_REVIEW_TEST_PROVIDERS"; echo
    return 0
  fi

  # The available lanes in priority order, which --single and --rotate follow; per-lane numbers: `adversarial-stats`.
  local providers=""

  # 1. cursor-agent — highest yield AND highest reliability AND fast (p50 53s)
  command -v cursor-agent &>/dev/null && providers="cursor-agent"

  # 2. Google Gemini — the `gemini` lane: the agy Antigravity CLI (paid). The free `gemini` CLI is dead for
  #    individuals (IneligibleTierError: UNSUPPORTED_CLIENT -> "migrate to Antigravity") and the
  #    gemini-api curl fallback needs a billing-enabled GEMINI_API_KEY that nothing in this fleet
  #    provisions — both lanes were pure dead weight, removed 2026-08-04. agy is now the ONLY
  #    Gemini path, so the self-review guard collapses to excluding just that one provider: on an
  #    Antigravity host (HOST_PROVIDER=gemini) skip it. Densest CRITICALs of any provider (1.42/ok) — worth its 38% empty rate.
  if [[ "${HOST_PROVIDER:-}" != "gemini" ]] && command -v agy &>/dev/null; then
    providers="${providers:+$providers }gemini"
  fi

  # 3. No codex lane in the review modes: over openai-api's sol they add noise-level coverage (model-registry.sh).
  #    Blind audit has no openai-api candidate, so gpt-terra is its OpenAI reviewer.
  if [[ "${REVIEW_MODE:-}" == blind-audit ]] && client_available codex; then
    providers="${providers:+$providers }gpt-terra"
  fi

  # 4. openrouter — PAID, and therefore opt-in by an explicit env flag, never by key presence.
  # A key file on disk is not consent to spend on every review: this one exists because of a
  # benchmark, and auto-detecting on it would silently turn a free pipeline into a metered one.
  # ZUVO_ADV_OPENROUTER=1 is a deliberate act a human performs once; the key alone is not.
  # Default roster: openrouter-alt (mimo-v2.6-flash) and openrouter-3 (deepseek-v4.1-flash) — models from
  # model-registry.sh. openrouter-4 (gpt-oss) is out of it (the note at the end of this block).
  # glm-5.3 is in NEITHER — it is reachable only by ZUVO_MODEL_OPENROUTER_ALT=z-ai/glm-5.3
  # with an explicit --provider. It cost $0.134 per call against muse's $0.035 and, at 363s
  # against the ceiling, 36% of those calls were metered and returned nothing.
  # Removing a model from the PRIMARY slot does not remove it from the run — the alt slot is
  # a second list and has to be checked too. That mistake kept glm billing for two extra days.
  #
  # Cost, measured in PRODUCTION rather than in the benchmark (2026-09-05, one day):
  #   glm-5.3   143 calls, 72% returned findings, $12.10 billed
  #   qwen3.8   91 calls,  35% returned findings (46 empty, 13 timeouts)
  # glm earns its findings and costs too much to leave always on; qwen is cheap and mostly
  # does not answer, because it averages 336s against this script's 400s PROVIDER_TIMEOUT.
  # Hence: the flag stays OFF by default fleet-wide and is set per run when a review earns it.
  # The benchmark rated qwen a bargain because it ran under a 900s ceiling — a benchmark
  # ceiling looser than production turns a latency problem into an invisible one.
  # 2026-09-23: the lane list narrowed from four to TWO, because two of the four stopped being
  # worth their price the moment the same models became reachable without a meter:
  #   openrouter      qwen/qwen3.8-flash        $0.0331/call  -> DROPPED: the `qwen` lane runs
  #                                                              Qwen directly on the owner's
  #                                                              Alibaba plan (ZUVO_ADV_QWEN=1).
  #   openrouter-alt  deepseek/deepseek-v4.1-flash $0.0241/call -> DROPPED: byteplus-alt runs
  #                                                              deepseek inside the prepaid
  #                                                              BytePlus plan, at no meter.
  #   openrouter-3    inception/mercury-2.5-preview $0.0007/call -> KEPT
  #   openrouter-4    openai/gpt-oss-120b           $0.0008/call -> KEPT
  # The two kept lanes each contribute 13 defects the free set does not find, for less than a
  # tenth of a cent per call. Their precision (28-32%) is bad and does not disqualify them here:
  # a false positive dies in triage, a missed defect ships, and at this price the asymmetry is
  # the whole argument. The two dropped lanes were paying a meter for coverage already owned.
  #
  # ZUVO_ADV_OPENROUTER_LANES="openrouter openrouter-alt openrouter-3 openrouter-4" brings `openrouter` back for a run.
  # 2026-10-07: openrouter-alt is back in the default roster with a NEW model, xiaomi/mimo-v2.6-flash —
  # +17 defects over the production lineup at ~$0.0063 per review (benchmark 2026-10-04/05, 92%/83%
  # precision). The two ultra-cheap lanes stay: they are coverage, and a third lane does not replace them.
  # The cheap high-noise lanes (gpt-oss as openrouter-4, mercury as openrouter-3) are OUT, by the owner's
  # decision: "a false positive dies in triage" did not hold — each lane-reported CRITICAL sends an agent into
  # a fix and another pass. openrouter-4 is reachable by --provider or ZUVO_ADV_OPENROUTER_LANES; mercury by
  # ZUVO_MODEL_OPENROUTER_3. openrouter-3 runs deepseek-v4.1-flash, which answers within 300 s only part of
  # the time: watch its timeout rate in `adversarial-stats` first if the lane disappoints.
  # 2026-10-16: openrouter-3 is OUT of the default roster again, by the owner's decision. Back in it on
  # 2026-10-15, deepseek ran on ~1,700 reviews a day and the key spent $32 that day and $146 that week —
  # more than two months of normal OpenRouter use. Deepseek and glm belong on the plans that do not meter
  # per call (byteplus-alt on BytePlus, the qwen lane's Token Plan); OpenRouter keeps only the cheap lane.
  # 2026-10-16, later: four cheap OpenRouter lanes so the pool never runs dry (models: model-registry.sh), all
  # behind the daily spend cap ZUVO_OPENROUTER_DAILY_USD (openrouter_budget_ok) — the cap bounds the bill.
  # 2026-10-17: openrouter (glm-5.3-flashx) and openrouter-4 (inkling-small) left the default again, by the owner's
  # decision: in their first production hour they cost $2.32 and $1.22 — glm runs on the zai plan anyway. Kept: mimo
  # ($0.11/h) and ling-3.1-flash ($0.35/h). Both others stay reachable by ZUVO_ADV_OPENROUTER_LANES or --provider.
  # openrouter-mini ran minimax-m3.1-flash:free from 2026-10-20; the free id left OpenRouter on 2026-10-22, and since
  # 2026-10-24 the lane runs the PAID minimax-m3.1-flash on pinned hosts (owner's decision: +28 defects over the rest
  # of the roster, the best marginal coverage measured). A `:free` model set by hand is still rationed, not billed
  # (openrouter_free_quota_*). 2026-10-24: openrouter-5 (inception/mercury-3, cheap and fast) joins the default,
  # under a per-model in-flight cap (openrouter_inflight_cap) because its only host answers 429 to overlapping calls.
  # 2026-10-30: openrouter-mini left the default (owner's decision): in production (Bill, 7 days) 14% precision
  # against 28% for deepseek-v4.1-flash on byteplus-alt, the same real findings per call, and ~$17/day per host.
  # It stays reachable by ZUVO_ADV_OPENROUTER_LANES or --provider. 2026-10-30, same decision for openrouter-5
  # (mercury-3): 27% precision but 15.3 real findings per 100 calls and 4.3 no other lane found, against 22.1 and
  # 8.8 for byteplus-alt; ~$34/week, ~$0.10 per real finding, 12% empty answers.
  # 2026-12-02: mimo left the default (owner's decision): 1,744 reviews and $13.14 on ryzen-dev in one day — the PR
  # review host's volume turned its "~$0.0063 per review" into a meter. Reachable by ZUVO_ADV_OPENROUTER_LANES or --provider.
  # 2026-12-02, later: ling left too (owner's decision: 93 empty answers in a row, on cooldown) — no OpenRouter lane
  # is in the default any more. ZUVO_ADV_OPENROUTER=1 alone adds nothing; name the lanes in ZUVO_ADV_OPENROUTER_LANES.
  if [[ "${ZUVO_ADV_OPENROUTER:-0}" == "1" ]]; then
    if [[ -z "${ZUVO_ADV_OPENROUTER_LANES:-}" ]]; then
      echo "  NOTE: ZUVO_ADV_OPENROUTER=1 but no default OpenRouter lane since 2026-12-02 — set ZUVO_ADV_OPENROUTER_LANES (e.g. \"ling\")" >&2
    elif [[ -n "${OPENROUTER_API_KEY:-}" || -f "$HOME/.zuvo/openrouter.key" ]]; then
      providers="${providers:+$providers }$(lanes_uniq "$(lanes_canon "$ZUVO_ADV_OPENROUTER_LANES")")"   # "mimo openrouter-alt" is one lane
    else
      echo "  NOTE: ZUVO_ADV_OPENROUTER=1 but no key (env OPENROUTER_API_KEY or ~/.zuvo/openrouter.key) — lane skipped" >&2
    fi
  fi

  # 4b. BytePlus ModelArk Coding Plan — a PREPAID subscription, not metered, so the cost shape
  # is the opposite of OpenRouter's: a review costs nothing extra until the plan's quota runs
  # out, and then it hard-stops rather than spilling onto the account balance ("Other packages
  # or account balances will not be consumed" — the vendor's FAQ). Still opt-in by an explicit
  # flag, for a different reason than price: that quota is SHARED with whatever the owner points
  # at the same plan (their own Claude Code, Cursor, …), and a fleet doing hundreds of reviews a
  # day would be spending someone's coding allowance without being asked.
  # Headroom, from the plan's own limits: Lite ~1,200 requests / 5h, Pro ~6,000. Measured fleet
  # peak is 640 agy calls in a day, so Lite carries a standing lane with room to spare — unlike
  # Antigravity, whose ~12 calls / 5h made it a fallback only.
  if [[ "${ZUVO_ADV_BYTEPLUS:-0}" == "1" ]]; then
    if [[ -n "${BYTEPLUS_API_KEY:-}" || -f "${ZUVO_BYTEPLUS_KEY_FILE:-$HOME/.zuvo/byteplus.key}" ]]; then
      # While the plan's quota is spent run_byteplus runs glm and deepseek on the Alibaba Token Plan, then on pinned
      # OpenRouter endpoints, and leaves dola-seed out. glm (`byteplus`) is no longer a default lane: the owner has its own
      # Z.ai account for glm-5.3-flash (lane `glm`), and on the plan it timed out 87 of 94 calls.
      # ZUVO_ADV_BYTEPLUS_LANES="byteplus deepseek byteplus-3" brings it back.
      # byteplus-3 (dola-seed-2.0-code) is out of the default too: about every second finding it raises is false
      # (model-registry.sh has the bench). --provider byteplus-3 or the variable above still run it.
      providers="${providers:+$providers }$(lanes_uniq "$(lanes_canon "${ZUVO_ADV_BYTEPLUS_LANES:-deepseek}")")"   # "deepseek byteplus-alt" is one lane
    else
      echo "  NOTE: ZUVO_ADV_BYTEPLUS=1 but no key (~/.zuvo/byteplus.key) — lane skipped" >&2
    fi
  fi

  # 4b'. Z.ai GLM Coding Plan — prepaid like BytePlus and opt-in for the same reason: the quota (5-hour
  # and weekly windows) is shared with whatever else the owner points at the plan. Its key works ONLY on
  # /api/coding/paas/v4; run_openrouter refuses any other z.ai/bigmodel.cn path (_plan_endpoint). One
  # spill it cannot see: an account that enables Z.ai's "extra usage" pays for requests past the window
  # from its balance — that is an account setting, not something a base URL decides.
  if [[ "${ZUVO_ADV_ZAI:-0}" == "1" ]]; then
    if [[ -n "${ZAI_API_KEY:-}" || -f "${ZUVO_ZAI_KEY_FILE:-$HOME/.zuvo/zai.key}" ]]; then
      providers="${providers:+$providers }glm"
    else
      echo "  NOTE: ZUVO_ADV_ZAI=1 but no key (env ZAI_API_KEY or ~/.zuvo/zai.key) — lane skipped" >&2
    fi
  fi

  # 4b''. The OpenAI "sol" slot — opt-in: the API credits are a monthly allowance, and a key on disk is not consent
  # to spend it. Since 2026-12-05 (owner's call) the review modes fill it with ONE gpt-6.2-sol reviewer per run,
  # drawn at random between openai-api (plain HTTP on the owner's API keys) and gpt-terra (codex CLI on the ChatGPT
  # subscription), so the two share the load. Never both: the same model twice is one opinion counted as two.
  # Blind audit keeps gpt-terra (step 3) and takes openai-api only when step 3 added no gpt-terra (no codex client):
  # both run gpt-6.2-sol now, so the pair would be the same double count there too.
  if [[ "${ZUVO_ADV_OPENAI_API:-0}" == "1" ]]; then
    if [[ "${REVIEW_MODE:-}" == blind-audit ]]; then
      if [[ " $providers " == *" gpt-terra "* ]]; then :
      elif _sol_has_key; then providers="${providers:+$providers }openai-api"
      else echo "  NOTE: ZUVO_ADV_OPENAI_API=1 but no key (env ZUVO_OPENAI_API_KEY or ~/.zuvo/openai.key) — lane skipped" >&2; fi
    else
      local sol; sol="$(_sol_slot_draw)"
      [[ -z "$sol" ]] || providers="${providers:+$providers }$sol"
    fi
  fi

  # 4b'''. Claude API on the owner's prepaid Anthropic credits — opt-in for the same reason as openai-api. Plain HTTP
  # (run_anthropic_api): the credits pay for the API, not for a Claude subscription the `claude` lane runs on.
  if [[ "${ZUVO_ADV_ANTHROPIC_API:-0}" == "1" ]]; then
    if [[ -n "${ZUVO_ANTHROPIC_API_KEY:-}" || -f "${ZUVO_ANTHROPIC_KEY_FILE:-$HOME/.zuvo/anthropic.key}" ]]; then
      providers="${providers:+$providers }anthropic-api"
    else
      echo "  NOTE: ZUVO_ADV_ANTHROPIC_API=1 but no key (env ZUVO_ANTHROPIC_API_KEY or ~/.zuvo/anthropic.key) — lane skipped" >&2
    fi
  fi

  # 4. claude — opposite-model reviewer (Anthropic; run_claude flips Opus<->Sonnet). Most
  #    reliable client on the box, but the lowest-yield reviewer and the usual wall-clock setter.
  client_available claude && providers="${providers:+$providers }claude"

  # 4c. Muse Code (`muse`) — a CLI, so no metered hop and no key to manage. Its model family
  # measured 73% precision and +15 unique defects on the shared 20-diff bench (third best in the
  # field), which is well above every lane below it here. Placed after the free/plan lanes and
  # before kimi on that number. No self-review guard is needed: no host in this fleet runs under
  # Muse, and it is a distinct vendor from claude/codex/cursor/agy.
  command -v muse &>/dev/null && providers="${providers:+$providers }muse"

  # 5. Moonshot Kimi — strict priority: kimi CLI (OAuth subscription, K3) > kimi-api (curl,
  #    needs MOONSHOT_API_KEY). Distinct vendor/model family from every host we run under
  #    (claude/codex/cursor/agy) — no self-review guard. Last: returns nothing 41% of the time.
  if command -v kimi &>/dev/null; then
    providers="${providers:+$providers }kimi"
  elif [[ -n "${MOONSHOT_API_KEY:-}" ]]; then
    providers="${providers:+$providers }kimi-api"
  fi

  # 6. Qwen Code CLI on an Alibaba Model Studio plan (Token Plan or Coding Plan) — opt-in, never
  #    by presence alone. Two reasons, and price is not one of them (both plans are prepaid and
  #    hard-stop when spent):
  #      * Coding Plan's terms: "Do not use the plan's API key for automated scripts … or any
  #        non-interactive, batch-calling scenarios. Such use … may result in the suspension of
  #        your subscription or the disabling of your API key." Going through the vendor's own
  #        coding CLI is the least-bad route, not a sanctioned one — that is the owner's call to
  #        make once, not something a `qwen` binary on PATH should decide for them;
  #        (Token Plan's docs carry no such clause, but the lane cannot tell which plan it is on.)
  #      * the quota is shared with the owner's interactive use.
  if [[ "${ZUVO_ADV_QWEN:-0}" == "1" ]]; then
    if command -v qwen &>/dev/null; then
      providers="${providers:+$providers }qwen"
    else
      echo "  NOTE: ZUVO_ADV_QWEN=1 but no qwen CLI on PATH (npm i -g @qwen-code/qwen-code) — lane skipped" >&2
    fi
  fi

  # Manual-only providers (use --provider <name>):
  # gpt-terra, gpt-luna — the codex lanes (item 3; blind audit adds gpt-terra)
  # codestral — requires CODESTRAL_API_KEY, weaker findings

  echo "$providers"
}

# ar_list_providers_if_asked — --list-providers (review modes): print the detected clients and exit 0.
ar_list_providers_if_asked() {
# Single source of client detection, exposed as a query. reviewer-preflight.sh kept
# its own hand-written `for candidate in codex gemini agy claude`, which knew nothing
# about cursor-agent or kimi and nothing about the /Applications/Codex.app fallback —
# so the blind audit could reach fewer reviewers than the adversarial pass on the SAME
# machine. Model IDs were unified into shared/includes/model-registry.sh long ago;
# client DETECTION never was. Placed here because bash needs the function defined
# before it is called, and input collection above already skips for this flag.
# (--mode blind-audit lists AFTER its exclusions instead — below: its candidates are the panel's.)
if [[ "$LIST_PROVIDERS" == "true" && "$REVIEW_MODE" != blind-audit ]]; then
  detect_providers | tr ' ' '\n' | sed '/^$/d'
  exit 0
fi
return 0
}

# _ar_unknown_provider — refuse --provider $PROVIDER, naming every lane it could have been; exit 2.
_ar_unknown_provider() {
  echo "ERROR: unknown provider '$PROVIDER'." >&2
  echo "  Valid: $(lanes_known | sed 's/ /, /g')" >&2
  exit 2
}

# ar_resolve_candidates — PROVIDERS from a validated --provider or from detection; DETECTED_PROVIDERS.
ar_resolve_candidates() {
if [[ -n "$PROVIDER" ]]; then
  # Before any arm: `mock-success x` is two names, and lanes_filter would match each word on its own.
  [[ "$PROVIDER" != *[[:space:]]* ]] || _ar_unknown_provider
  # Reject an unknown provider HERE, loudly, instead of letting it flow into
  # dispatch where the `*)` arm just `return 1`s and the run reports the generic
  # "all providers failed". That message sends you looking for an auth or network
  # problem when the real cause is a typo — or the removed `gemini-api`, which is named and redirected.
  case "$PROVIDER" in
    gemini-api)
      echo "ERROR: provider '$PROVIDER' was removed on 2026-08-04." >&2
      echo "  Google discontinued the free gemini CLI for individuals; use 'gemini'" >&2
      echo "  (the Antigravity lane), which is the sanctioned Gemini channel." >&2
      exit 2 ;;
    # `mock-*` is the test harness's provider namespace (tests/adversarial/mocks/,
    # reachable only under ZUVO_ADVERSARIAL_TEST_HARNESS). The first cut of this
    # allowlist omitted it and broke D3.4, which drives `--provider mock-success`
    # directly — a validation that rejects the suite exercising it is a worse bug
    # than the typo it was added to catch.
    mock-*) ;;
    *) [[ -n "$(lanes_filter keep "$(lanes_known)" "$PROVIDER")" ]] || _ar_unknown_provider ;;
  esac
  PROVIDERS="$PROVIDER"
else
  PROVIDERS=$(detect_providers)
fi
DETECTED_PROVIDERS="$PROVIDERS"   # before any exclusion: the no-provider message names what was excluded
return 0
}

# ARGV_PROMPT_LANES — lanes whose client takes the review prompt, and so the diff, as an ARGUMENT (neither CLI
# reads one from a file), readable through ps by every user of the host. ZUVO_SHARED_HOST=1 leaves them out.
ARGV_PROMPT_LANES="gemini kimi"

# ar_apply_excludes — drop the --exclude and host-excluded lanes from PROVIDERS.
ar_apply_excludes() {
# Apply EXCLUDE_PROVIDER globally (host auto-exclusion + --exclude flag).
# Previously only applied in --rotate mode — now filters in ALL modes.
if [[ -n "$EXCLUDE_PROVIDER" && -n "$PROVIDERS" ]]; then
  # EXCLUDE_PROVIDER is a SET (space-separated), matched by whole name (names hold regex-active characters:
  # codex-5.4); excluding EVERY candidate leaves an empty list for the no-provider message below.
  PROVIDERS="$(lanes_filter drop "$PROVIDERS" "$EXCLUDE_PROVIDER")"
fi
if [[ "${ZUVO_SHARED_HOST:-0}" == "1" && -n "$PROVIDERS" ]]; then
  _ar_argv="$(lanes_filter keep "$PROVIDERS" "$ARGV_PROMPT_LANES")"
  if [[ -n "$_ar_argv" ]]; then
    PROVIDERS="$(lanes_filter drop "$PROVIDERS" "$ARGV_PROMPT_LANES")"
    echo "  NOTE: ZUVO_SHARED_HOST=1 — not running $_ar_argv (the client takes the diff as an argument, readable through ps)" >&2
  fi
fi
return 0
}

# ar_apply_exclude_last — --exclude-last: drop the provider the previous rotation pass used.
ar_apply_exclude_last() {
# D4: --exclude-last filters out the named provider for cross-call rotation
# (caller threads providers_used[0] from prior JSON output back as --exclude-last).
# Validates: if non-empty and not in current PROVIDERS, log stderr warning but
# proceed (allows stale rotation state to not break the call).
if [[ -n "$EXCLUDE_LAST" && -n "$PROVIDERS" ]]; then
  if [[ -n "$(lanes_filter keep "$PROVIDERS" "$EXCLUDE_LAST")" ]]; then
    PROVIDERS="$(lanes_filter drop "$PROVIDERS" "$EXCLUDE_LAST")"
    echo "  Excluding from rotation: $EXCLUDE_LAST (--exclude-last)" >&2; EXCLUDE_LAST_APPLIED="$EXCLUDE_LAST"
  else
    echo "  WARN: --exclude-last value not in current provider list: $EXCLUDE_LAST (proceeding with full set)" >&2
  fi
fi
return 0
}

# ar_skip_auth_cached — drop lanes this run already found unauthenticated (never every lane).
ar_skip_auth_cached() {
# Run-scoped auth-failure cache: drop providers already proven unauthenticated in THIS run.
# A rotation is N invocations; without this, a dead subscription burns the full per-provider
# timeout on every one of them. Never filters down to zero — if every candidate is cached as
# failed, the cache is stale (subscription restored, token refreshed), so ignore it and retry:
# a slow review beats a review that silently stops running.
CACHED_FAILED=""
_fresh_auth="$(_ar_auth_cached_lanes)" || _fresh_auth=""
if [[ -n "$_fresh_auth" && -n "$PROVIDERS" ]]; then
  _kept="$(lanes_filter drop "$PROVIDERS" "$_fresh_auth")"
  if [[ -n "$_kept" ]]; then
    CACHED_FAILED="$(lanes_filter keep "$PROVIDERS" "$_fresh_auth")"
    [[ -n "$CACHED_FAILED" ]] && echo "  Skipping (auth failed earlier this run): $CACHED_FAILED" >&2
    PROVIDERS="$_kept"
  else
    echo "  WARN: every provider is in the run's auth-failure cache — ignoring it and retrying all." >&2
    : > "$PROVIDER_FAIL_CACHE"
  fi
fi
return 0
}

# Which Claude reviews. Opus only when the author is provably NOT Opus; Sonnet otherwise.
#   * host is another vendor (codex, kimi, qwen, cursor-agent, agy) -> the author is not a Claude
#     model at all, so Opus cannot be self-review. Until 2026-09-25 this case was never checked:
#     the rule looked only at CLAUDE_MODEL, which nobody sets, so every one of 850 claude-lane
#     calls on record went to Sonnet — including reviews launched from Codex, where the
#     strongest reviewer measured (Opus 5.5 high: +40 / 88% on the 20-input bench) was safe.
#   * CLAUDE_MODEL names sonnet/haiku -> Sonnet/Haiku author, Opus reviews.
#   * otherwise (Claude Code host, CLAUDE_MODEL unset) -> assume the common Opus author and review
#     with Sonnet: the safe default, since Opus-reviews-Opus is self-review.
# Prints "<model>" or "<model>\t<effort>". Used by run_claude AND provider_model, so the log row
# names the model that actually ran.
#
# Defined at module scope, so it exists before any phase reaches it through provider_model.
claude_reviewer_model() {
  if { [[ -n "${HOST_PROVIDER:-}" && "${HOST_PROVIDER}" != "claude" ]]; } \
     || [[ "${CLAUDE_MODEL:-}" == *sonnet* || "${CLAUDE_MODEL:-}" == *haiku* ]]; then
    printf '%s\n' "${ZUVO_MODEL_CLAUDE_REVIEWER_OPUS:-claude-opus-5-5}"
  else
    printf '%s\n' "${ZUVO_CLAUDE_REVIEWER_MODEL:-${ZUVO_MODEL_CLAUDE_REVIEWER_SONNET:-claude-sonnet-5-5}}"
  fi
}

# review_access — fills the CALLER's `access` array for a codex/claude review lane (bash scopes the
# assignment to the caller's `local access`). `read` needs a root: the repository the review runs in,
# or this directory outside one. Unknown values fall to `read`, the safer of the two non-defaults:
# whoever set the variable wanted the reviewer held back.
review_access() {
  case "${ZUVO_REVIEW_ACCESS:-agent}" in
    agent) access=(--access agent) ;;
    none)  access=(--access none) ;;
    read)  access=(--access read --read-root "$(ar_repo_root)") ;;
    *)     access=(--access read --read-root "$(ar_repo_root)") ;;
  esac
}
review_access_name() {
  case "${ZUVO_REVIEW_ACCESS:-agent}" in agent|none|read) echo "${ZUVO_REVIEW_ACCESS:-agent}" ;; *) echo read ;; esac
}

# agy_pinned_model — the one model a caller pinned the agy lane to (ZUVO_AGY_MODEL, else ZUVO_MODEL_AGY), or nothing.
# A pin turns the rotation below off: the model bench measures one model per label and sets one of these.
agy_pinned_model() { printf '%s' "${ZUVO_AGY_MODEL:-${ZUVO_MODEL_AGY:-}}"; }

# agy_model_pool — the models the agy lane rotates between when nothing pins it, one per line, from the
# '|'-separated ZUVO_MODEL_AGY_POOL (model-registry.sh says why these two). Entries are trimmed, blank ones
# dropped; split by `read -a`, never an unquoted expansion, so an entry with * ? or [ stays literal. A pool
# with no entry left yields the one default, so every caller sees the same model (status always 0).
agy_model_pool() {
  local pool="${ZUVO_MODEL_AGY_POOL:-gemini-4-hydrogen-medium|gemini-4-neon-medium}" m n=0
  local -a parts=()
  pool="${pool//$'\n'/|}"   # read reads ONE line: a newline in the value separates entries too
  IFS='|' read -r -a parts <<< "$pool" || true
  for m in ${parts[@]+"${parts[@]}"}; do
    m="${m#"${m%%[![:space:]]*}"}"; m="${m%"${m##*[![:space:]]}"}"
    [[ -n "$m" ]] || continue
    printf '%s\n' "$m"; n=$((n + 1))
  done
  [[ "$n" -gt 0 ]] || printf '%s\n' "gemini-4-hydrogen-medium"
  return 0
}

# _agy_draw_pool — a random pool entry not on quota cooldown (all cooling -> any). ZUVO_TEST_AGY_PICK fixes it in tests.
_agy_draw_pool() {
  local -a pool=() live=()
  local m i
  while IFS= read -r m; do pool+=("$m"); done < <(agy_model_pool)
  if declare -F _agy_on_cooldown >/dev/null; then
    for m in "${pool[@]}"; do _agy_on_cooldown "$m" 2>/dev/null || live+=("$m"); done
    [[ ${#live[@]} -eq 0 ]] || pool=("${live[@]}")
  fi
  i=$(( RANDOM % ${#pool[@]} ))
  if [[ "${ZUVO_ADVERSARIAL_TEST_HARNESS:-}" == "1" && "${ZUVO_TEST_AGY_PICK:-}" =~ ^[0-9]+$ ]]; then
    i=$(( ZUVO_TEST_AGY_PICK % ${#pool[@]} ))
  fi
  printf '%s\n' "${pool[$i]}"
}

# _sol_has_key — status 0 when the openai-api lane has a key (env or key file).
_sol_has_key() { [[ -n "${ZUVO_OPENAI_API_KEY:-}" || -s "${ZUVO_OPENAI_KEY_FILE:-$HOME/.zuvo/openai.key}" ]]; }

# _sol_slot_draw — the lane that fills this run's sol slot in the review modes: openai-api or gpt-terra, one random
# draw among those this run can use (a key / the codex client, and not excluded by the host or --exclude, so the
# draw never lands on a lane that is dropped later), and without a known stop (_ar_lane_stop: a spent daily cap, a
# quota stop). Nothing, with a NOTE, when neither can run. gpt-terra runs what
# codex_cli_guard leaves of its model: gpt-6.2-sol on codex CLI >=0.174, an older OpenAI model below it.
# ZUVO_TEST_SOL_PICK (harness only) fixes the draw: an index into the usable list, in the order openai-api gpt-terra.
_sol_slot_draw() {
  local -a cands=()
  local i
  if _sol_has_key && [[ -z "$(lanes_filter keep openai-api "${EXCLUDE_PROVIDER:-}")" ]]; then cands+=(openai-api); fi
  if client_available codex && [[ -z "$(lanes_filter keep gpt-terra "${EXCLUDE_PROVIDER:-}")" ]]; then cands+=(gpt-terra); fi
  if [[ ${#cands[@]} -gt 0 ]] && declare -F _ar_lane_stop >/dev/null; then
    local -a live=(); local c why
    for c in "${cands[@]}"; do
      if why="$(_ar_lane_stop "$c" 2>/dev/null)"; then echo "  NOTE: sol slot: $c left out of the draw — $why" >&2
      else live+=("$c"); fi
    done
    cands=(${live[@]+"${live[@]}"})
  fi
  if [[ ${#cands[@]} -eq 0 ]]; then
    echo "  NOTE: ZUVO_ADV_OPENAI_API=1 but neither openai-api (no key: env ZUVO_OPENAI_API_KEY or ~/.zuvo/openai.key) nor gpt-terra (no codex client) can run here, or both are excluded or stopped — sol slot empty" >&2
    return 0
  fi
  i=$(( RANDOM % ${#cands[@]} ))
  if [[ "${ZUVO_ADVERSARIAL_TEST_HARNESS:-}" == "1" && "${ZUVO_TEST_SOL_PICK:-}" =~ ^[0-9]+$ ]]; then
    i=$(( 10#$ZUVO_TEST_SOL_PICK % ${#cands[@]} ))
  fi
  echo "  sol slot: ${cands[$i]} (drawn from: ${cands[*]})" >&2
  printf '%s\n' "${cands[$i]}"
}

# ar_draw_agy_model — this run's ONE draw, taken in the main shell once every module is loaded (the quota stops
# live in the lanes module). One per run, not per call: the health bench keys the (lane, model) pair through
# ledger_model before the run, so it must ask about the model the run then records.
ar_draw_agy_model() { _AGY_DRAW="$(_agy_draw_pool)"; }

# agy_pick_model — the pin (read at call time), else this run's draw; outside the driver a fresh draw.
agy_pick_model() {
  local pin
  pin="$(agy_pinned_model)"
  if [[ -n "$pin" ]]; then printf '%s\n' "$pin"; return 0; fi
  if [[ -n "${_AGY_DRAW:-}" ]]; then printf '%s\n' "$_AGY_DRAW"; else _agy_draw_pool; fi
}

# lane_model <lane> — the model a lane is CONFIGURED to run: its env variable, which model-registry.sh sets to
# the measured default (and says why), else the fallback written here for a run whose registry did not load.
# The lanes, the router and provider_model all read it.
lane_model() {
  case "$(lane_canon "$1")" in
    gpt-luna)     echo "${ZUVO_MODEL_CODEX_ALT:-gpt-6-luna}" ;;
    gpt-terra)    echo "${ZUVO_MODEL_CODEX_53:-gpt-6.2-sol}" ;;
    gemini)       agy_pick_model ;;
    openrouter)   echo "${ZUVO_OPENROUTER_MODEL:-${ZUVO_MODEL_OPENROUTER:-z-ai/glm-5.3-flashx}}" ;;
    mimo)         echo "${ZUVO_MODEL_OPENROUTER_ALT:-xiaomi/mimo-v2.6-flash}" ;;
    ling)         echo "${ZUVO_MODEL_OPENROUTER_3:-inclusionai/ling-3.1-flash}" ;;
    openrouter-4) echo "${ZUVO_MODEL_OPENROUTER_4:-thinkingmachines/inkling-small}" ;;
    openrouter-mini) echo "${ZUVO_MODEL_OPENROUTER_MINI:-minimax/minimax-m3.1-flash}" ;;
    openrouter-5) echo "${ZUVO_MODEL_OPENROUTER_5:-inception/mercury-3}" ;;
    byteplus)     echo "${ZUVO_MODEL_BYTEPLUS:-glm-5.3-flash}" ;;
    deepseek)     echo "${ZUVO_MODEL_BYTEPLUS_ALT:-deepseek-v4-1-flash-260910}" ;;
    byteplus-3)   echo "${ZUVO_MODEL_BYTEPLUS_3:-dola-seed-2.0-code}" ;;
    glm)          echo "${ZUVO_ZAI_MODEL:-${ZUVO_MODEL_ZAI:-glm-5.3-flash}}" ;;
    openai-api)   echo "${ZUVO_OPENAI_MODEL:-${ZUVO_MODEL_OPENAI_API:-gpt-6.2-sol}}" ;;
    anthropic-api) if [[ -n "${ZUVO_ANTHROPIC_MODEL:-}" ]]; then echo "$ZUVO_ANTHROPIC_MODEL"; else claude_reviewer_model; fi ;;
    muse)        echo "${ZUVO_MUSE_MODEL:-${ZUVO_MODEL_MUSE:-muse-spark-1.3}}" ;;
    qwen)         echo "${ZUVO_QWEN_MODEL:-${ZUVO_MODEL_QWEN:-qwen3.8-flash}}" ;;
    codestral)    echo "${ZUVO_CODESTRAL_MODEL:-codestral-latest}" ;;
    kimi-api)     echo "${ZUVO_KIMI_MODEL:-${ZUVO_MODEL_KIMI:-kimi-k2.6}}" ;;
    kimi)         echo "${ZUVO_KIMI_CLI_MODEL:-${ZUVO_MODEL_KIMI_CLI:-kimi-code/k3-256k}}" ;;
    cursor-agent) echo "${ZUVO_CURSOR_MODEL:-${ZUVO_MODEL_CURSOR:-composer-2.5-fast}}" ;;
    claude)       claude_reviewer_model ;;
    *)            echo "unknown" ;;
  esac
}

# model_key <id> — the id lowercased, without path prefix, :variant or @endpoint (x/openai/GPT-6.2-sol:nitro -> gpt-6.2-sol).
model_key() {
  local m="${1##*/}"
  m="${m%%:*}"; m="${m%%@*}"
  printf '%s' "$m" | LC_ALL=C tr 'A-Z' 'a-z'
}

# model_is_openai <id> — an openai/ author in the path, or a gpt-*, o<digit>* or codex-* id.
model_is_openai() {
  local raw k
  raw="$(printf '%s' "$1" | LC_ALL=C tr 'A-Z' 'a-z')"; k="$(model_key "$1")"
  case "/$raw" in */openai/*) return 0 ;; esac
  case "$k" in gpt-*|o[0-9]*|codex-*) return 0 ;; esac
  return 1
}

# lane_models_reachable <lane> — every model <lane> may run, one per line: lane_model, plus a codex lane's model after
# codex_cli_guard and a BytePlus lane's fallback steps. openai-api and OpenRouter lanes have no model fallback.
lane_models_reachable() {
  local c m step
  c="$(lane_canon "$1")"; m="$(lane_model "$c")"
  printf '%s\n' "$m"
  case "$(lane_route "$c")" in
    codex)
      if declare -F codex_cli_guard >/dev/null; then printf '%s\n' "$(codex_cli_guard "$m" 2>/dev/null)"; fi ;;
    byteplus)
      if declare -F byteplus_fallback_model >/dev/null; then byteplus_fallback_model "$c" "$m"; fi
      if declare -F byteplus_or_fallback >/dev/null; then
        step="$(byteplus_or_fallback "$m")"
        [ -z "$step" ] || printf '%s\n' "${step%%$'\t'*}"
      fi ;;
  esac
}

# record_lane_effort <lane> <effort> — the effort the lane runs at, for the log's effort column. A FILE (lanes run in
# subshells); an empty <effort> removes it, so an earlier attempt's value is not kept.
record_lane_effort() {
  [[ -n "${JSON_TMPDIR:-}" && -n "${1:-}" ]] || return 0
  if [[ -n "$2" ]]; then printf '%s' "$2" > "$JSON_TMPDIR/effort-$1" 2>/dev/null || true
  else rm -f -- "$JSON_TMPDIR/effort-$1" 2>/dev/null || true; fi
}

# effort_in_model_name <model> — the level an agy model id ("gemini-4-neon-medium" → medium) or display name
# ("Gemini 3.8 Flash (Medium)" → Medium) ends with.
effort_in_model_name() {
  if [[ "$1" =~ \((Low|Medium|High|XHigh)\)$ || "$1" =~ -(low|medium|high|xhigh)$ ]]; then
    printf '%s\n' "${BASH_REMATCH[1]}"
  fi
  return 0
}

# provider_effort <lane> — the effort a lane recorded running at; empty when it sets none or did not run.
# Lowercased; a value that is then not [a-z][a-z0-9_-]{0,15} prints "?": it goes into a TSV column, and an
# env-supplied effort could hold a tab.
provider_effort() {
  local e=""
  if [[ -n "${JSON_TMPDIR:-}" && -f "$JSON_TMPDIR/effort-$1" ]]; then
    e="$(cat "$JSON_TMPDIR/effort-$1" 2>/dev/null)" || e=""
  fi
  e="$(printf '%s' "$e" | tr 'A-Z' 'a-z')"
  [[ -z "$e" || "$e" =~ ^[a-z][a-z0-9_-]{0,15}$ ]] || e="?"
  printf '%s\n' "$e"
}

# provider_model <lane> — the model a lane RAN, as it recorded it, else lane_model (before it runs: the bench, --doctor).
provider_model() {
  local c
  c="$(lane_canon "$1")"
  case "$c" in
    gpt-luna|gpt-terra)
                  # What codex_cli_guard left of the configured model, as run_codex recorded it.
                  _ar_recorded_model "codex-effective-model-$c" && return 0 ;;
    gemini)       # The lane can switch models mid-run when the primary is out of quota, and the
                  # log row, the health ledger and every future bench are keyed on the MODEL. A
                  # run that fell back and still recorded the primary would read as "Gemini
                  # answered ok in 12s" while Gemini was out of quota for 17 hours and Opus 4.6
                  # wrote the review — measured 2026-09-22, the first live run after the fallback
                  # shipped. Passed through a FILE, not a variable: providers are dispatched in
                  # subshells, so an exported name set inside run_agy never reaches this caller.
                  _ar_recorded_model agy-effective-model && return 0 ;;
    byteplus|deepseek|byteplus-3)
                  # Same reason: with the plan out of quota the review ran on the Token Plan or on OpenRouter as
                  # <model>@<provider> (_byteplus_fallback).
                  _ar_recorded_model "byteplus-effective-model-$c" && return 0 ;;
  esac
  lane_model "$c"
}

# _ar_recorded_model <file> — the model a lane recorded once it ran; status 1 if none, blank or with a control char.
_ar_recorded_model() {
  local m
  [[ -n "${JSON_TMPDIR:-}" ]] || return 1
  m="$(cat "$JSON_TMPDIR/$1" 2>/dev/null)" || return 1
  [[ -n "${m//[[:space:]]/}" && "$m" != *[[:cntrl:]]* ]] || return 1
  printf '%s\n' "$m"
}

# ledger_model <lane> — the model the health ledger keys a lane on, read by the bench BEFORE the run and the
# record AFTER: the model that ran (provider_model), except for codex, whose configured model codex_cli_guard
# lowers the same way on every run of this host — a bench before the run knows only the configured one.
ledger_model() {
  case "$(lane_canon "$1")" in
    gpt-luna|gpt-terra) lane_model "$1" ;;
    *)                   provider_model "$1" ;;
  esac
}

# lane_model_ok <lane> <id> — an id that is empty, flag-like (a leading -) or has characters outside
# [a-zA-Z0-9._/@:-] is refused with a WARN, status 1 — never repaired into a model the label does not name.
lane_model_ok() {
  case "$2" in
    ""|-*|*[!a-zA-Z0-9._/@:-]*)
      echo "  WARN: $1 model id '${2//[[:cntrl:]]/?}' is empty, flag-like or has characters outside [a-zA-Z0-9._/@:-] — refusing" >&2
      return 1 ;;
  esac
}

# ─── Lane cooldown: the health ledger's default bench ─────────────────────────────────────────────
# WHY: a lane in a dead state (a spent account, an endpoint that hangs) cost a whole PROVIDER_TIMEOUT on every
# review. Measured on the Mac fleet log 2026-10-14..20: after an empty/timeout, the same lane's next call within
# 60 min failed again 44-94% of the time on the failing lanes (byteplus-alt 94%, kimi 82%, openrouter-mini 77%,
# cursor-agent 77%), ~280 lane-hours of repeat failures in the week; the old bench needed 3 strikes and then
# held a lane 45 min or 6 h with no cheap way back.
#
#   * ZUVO_ADV_COOLDOWN_THRESHOLD (2) consecutive lane-side failures put a (lane, model) pair on cooldown for
#     ZUVO_ADV_COOLDOWN_BASE (1800 s), doubled per further failure, capped at ZUVO_ADV_COOLDOWN_MAX (14400 s); a
#     pair at the threshold whose last failure was auth takes the cap at once. Counted in the same provider-health ledger (writes
#     under its lock; the decision reads an unlocked snapshot, and the re-probe re-reads the row under the pair's lock); the parts
#     of one chunked review are one strike (the ledger's strike group).
#   * A lane on cooldown is not dispatched: one line "<lane>: cooldown until <t> (<reason>)". It gets no outcome,
#     so neither the ledger nor the run log counts the skip as a failure.
#   * When the window has passed, the next run sends the lane the --doctor canary (ZUVO_ADV_COOLDOWN_PROBE_TIMEOUT,
#     30 s) before the fan-out: an answer marks the row probe-ok and the lane runs; anything else is one more
#     strike — a longer window. One lock per pair: concurrent runs and chunks probe once, the others read the
#     result. Only a real review answer resets the count, so a lane that answers canaries but not reviews still
#     backs off. (--doctor, run by hand, still records its answering lanes ok: an owner's deliberate check.)
#   * Input-side failures (outcome `input`: a prompt over the lane's context) never count (record_provider_health).
#   * Never every lane: when all are cooling, the ledger is ignored and all retried (as the bench always did).
#   * ZUVO_ADV_COOLDOWN_OFF="<lane> ..." exempts lanes; ZUVO_PROVIDER_BENCH=0 turns the ledger off;
#     ZUVO_ADV_NO_COOLDOWN=1 restores the old bench (3 strikes, 45 min / 6 h, no canary).

# _ar_cooldown_cap — ZUVO_ADV_COOLDOWN_MAX, never below ZUVO_ADV_COOLDOWN_BASE: the one cap the ledger and agy's
# quota stop share.
_ar_cooldown_cap() {
  local base max
  base="$(ar_env_int ZUVO_ADV_COOLDOWN_BASE 1800 1)"; max="$(ar_env_int ZUVO_ADV_COOLDOWN_MAX 14400 1)"
  (( max >= base )) || max=$base
  echo "$max"
}

# _ar_cooldown_rows — one line per candidate pair the ledger holds at or over the threshold and not probe-ok:
# <lane> TAB cool|probe TAB <until epoch> TAB <reason> TAB <row epoch>. Reads $PROVIDERS and the ledger.
_ar_cooldown_rows() {
  local thr base max pairs="" p
  thr="$(ar_env_int ZUVO_ADV_COOLDOWN_THRESHOLD 2 1)"
  base="$(ar_env_int ZUVO_ADV_COOLDOWN_BASE 1800 1)"
  max="$(_ar_cooldown_cap)"
  for p in $PROVIDERS; do pairs="${pairs}${p}	$(ledger_model "$p")
"; done
  printf '%s' "$pairs" | LC_ALL=C awk -F'\t' -v thr="$thr" -v base="$base" -v max="$max" -v now="$(date +%s)" \
      -v hf="$PROVIDER_HEALTH_FILE" -v aliases="$LANE_ALIASES" "$LANE_AWK"'
    BEGIN{ hl_init(); hl_load(hf)
           for(k in HL_ROW){ n=split(HL_ROW[k], f, "\t")
             if(f[3]+0 < thr) continue
             last = (n>=5 ? f[5] : "")
             # A row dated after now (the clock was set back) cools nothing.
             if(last == "probe-ok" || f[4]+0 > now) continue
             w = base; for(i = thr; i < f[3]+0 && w < max; i++) w *= 2
             if(w > max || last == "auth") w = max
             st[k] = ((now - f[4]) < w) ? "cool" : "probe"; un[k] = f[4] + w; ts[k] = f[4]+0
             rs[k] = (f[3]+0) " x " (last == "" ? "failure" : last) } }
    NF>=2 { k = lane_canon_awk($1) SUBSEP $2; if (k in st) print $1 "\t" st[k] "\t" un[k] "\t" rs[k] "\t" ts[k] }'
}

# _ar_cooldown_row_now <lane> — the pair's ledger row as it is NOW: "<count> TAB <epoch> TAB <last>".
_ar_cooldown_row_now() {
  LC_ALL=C awk -F'\t' -v l="$1" -v m="$(ledger_model "$1")" -v hf="$PROVIDER_HEALTH_FILE" -v aliases="$LANE_ALIASES" "$LANE_AWK"'
    BEGIN { hl_init(); hl_load(hf); k = lane_canon_awk(l) SUBSEP m
            if (k in HL_ROW) { split(HL_ROW[k], f, "\t"); print f[3] "\t" f[4] "\t" f[5] } }'
}

# _ar_cooldown_slug <lane> — the (lane, model) pair as a file-name part: lock and result files.
# The readable part is cut and sanitised, so a checksum of the whole pair keeps two pairs from sharing a file.
_ar_cooldown_slug() {
  local pair; pair="$(printf '%s@%s' "$1" "$(ledger_model "$1")")"
  printf '%s-%s' "$(printf '%s' "$pair" | LC_ALL=C tr -c 'A-Za-z0-9._@-' '-' | cut -c1-100)" \
    "$(printf '%s' "$pair" | cksum | awk '{ print $1 }')"
}

# _ar_cooldown_probe <lane> <out file> — the canary for a lane whose window has passed, under the pair's probe
# lock. Writes "keep" or "cool <until> <reason>" / "probe-failed <outcome>" to <out file>. The holder leaves its
# verdict beside the lock (<pair>.verdict: "<epoch> <verdict>"); a run that waited on the lock takes a verdict
# written after it started waiting — no second canary, whatever the canary found (a quota marker leaves the row
# as it was, so the row alone cannot tell). A row another run's REVIEW changed meanwhile is judged as it is now.
_ar_cooldown_probe() {
  local lane="$1" out="$2" t lock vfile d rc=0 ans before after cnt ts last cr since v verdict
  t="$(ar_env_int ZUVO_ADV_COOLDOWN_PROBE_TIMEOUT 30 1)"
  lock="${PROVIDER_HEALTH_FILE}.probe-$(_ar_cooldown_slug "$lane").lock"; vfile="${lock%.lock}.verdict"
  before="$(_ar_cooldown_row_now "$lane")"; since="$(date +%s)"
  if ! _ar_lock "$lock" $(( t + 15 )); then
    # The holder is stuck past its own timeout: its verdict if it wrote one, else the row, else a minute out.
    { [[ -f "$vfile" ]] && read -r v verdict < "$vfile"; } 2>/dev/null || v=0
    if [[ "${v:-0}" =~ ^[0-9]+$ && "$v" -ge "$since" && -n "$verdict" ]]; then echo "$verdict" > "$out"; return 0; fi
    IFS=$'\t' read -r cnt ts last <<< "$(_ar_cooldown_row_now "$lane")"
    if [[ "$last" == probe-ok || "$last" == ok ]]; then echo keep > "$out"
    else echo "cool $(( $(date +%s) + 60 )) re-probe held by another run" > "$out"; fi
    return 0
  fi
  { [[ -f "$vfile" ]] && read -r v verdict < "$vfile"; } 2>/dev/null || v=0
  if [[ "${v:-0}" =~ ^[0-9]+$ && "$v" -ge "$since" && -n "$verdict" ]]; then
    echo "$verdict" > "$out"; _ar_unlock "$lock"; return 0
  fi
  after="$(_ar_cooldown_row_now "$lane")"
  IFS=$'\t' read -r cnt ts last <<< "$after"
  if [[ "$last" == probe-ok || "$last" == ok || -z "$after" ]]; then
    echo keep > "$out"; _ar_unlock "$lock"; return 0
  fi
  if [[ "$after" != "$before" ]]; then
    # Another run's review wrote the row while this one waited: judge the row as it is now, by the same rule.
    cr="$(_ar_cooldown_rows | awk -F'\t' -v l="$lane" '$1==l { print $2 "\t" $3 "\t" $4; exit }')"
    case "$cr" in
      "") echo keep > "$out"; _ar_unlock "$lock"; return 0 ;;
      cool$'\t'*) IFS=$'\t' read -r _ cnt ts <<< "$cr"   # cnt = until, ts = reason here
        echo "cool $cnt $ts, re-probed by another run" > "$out"; _ar_unlock "$lock"; return 0 ;;
    esac   # still past its window: probe it here
  fi
  d="$(_ar_run_tmpdir)" || { _ar_unlock "$lock"; echo keep > "$out"; return 0; }
  ( JSON_TMPDIR="$d"; REVIEW_PROMPT="Reply with exactly: PROVIDER-OK"; PROVIDER_TIMEOUT="$t"
    dispatch_provider "$lane" ) > "$d/probe.out" 2> "$d/probe.err" < /dev/null || rc=$?
  ans="$(cat "$d/probe.out" 2>/dev/null)" || ans=""
  if [[ -e "$d/quota_$lane" ]]; then
    # A spent plan: the same strike a review's quota outcome is, and no full review to learn it twice.
    ZUVO_ADV_CHUNK="" PROVIDER_OUTCOMES="$lane:quota" record_provider_health
    verdict="probe-failed quota"
  elif [[ -e "$d/nokey_$lane" || -e "$d/norunner_$lane" ]]; then
    # No key, no runner: not the lane's health (no strike), but nothing to dispatch to either — out for this run.
    verdict="cool $(( $(date +%s) + 60 )) canary found no key or no runner"
  elif [[ $rc -eq 0 && "$ans" == *PROVIDER-OK* && "$ans" != *"Reply with exactly: PROVIDER-OK"* ]]; then
    ZUVO_ADV_CHUNK="" PROVIDER_OUTCOMES="$lane:probe-ok" record_provider_health
    verdict=keep
  else
    [[ $rc -eq 124 ]] && last=timeout || last=empty
    ZUVO_ADV_CHUNK="" PROVIDER_OUTCOMES="$lane:$last" record_provider_health
    verdict="probe-failed $last"
  fi
  echo "$verdict" > "$out"
  { printf '%s %s\n' "$(date +%s)" "$verdict" > "$vfile.$$" && mv -f "$vfile.$$" "$vfile"; } 2>/dev/null || true
  rm -rf -- "$d" 2>/dev/null || true
  _ar_unlock "$lock"
}

# _ar_lane_cooldown — drop the (lane, model) pairs on cooldown from $PROVIDERS; canary the ones whose window passed.
_ar_lane_cooldown() {
  [[ "${ZUVO_PROVIDER_BENCH:-1}" == "1" && -s "$PROVIDER_HEALTH_FILE" && -n "$PROVIDERS" ]] || return 0
  local rows lane st until reason ts off drop="" notes="" dir r probing=1 pids=()
  rows="$(_ar_cooldown_rows)"
  [[ -n "$rows" ]] || return 0
  off=" $(lanes_canon "$(printf '%s' "${ZUVO_ADV_COOLDOWN_OFF:-}" | tr ',' ' ')") "
  [[ "$DRY_RUN" != true && "$DOCTOR" != true && "$LIST_PROVIDERS" != true ]] || probing=0
  dir="$(_ar_run_tmpdir)" || return 0
  while IFS=$'\t' read -r lane st until reason ts; do
    [[ -n "$lane" && "$off" != *" $lane "* ]] || continue
    if [[ "$st" == probe ]]; then
      (( probing )) || continue
      echo "  $lane: cooldown over ($reason) — re-probing" >&2
      _ar_cooldown_probe "$lane" "$dir/$(_ar_cooldown_slug "$lane")" &
      pids+=($!)
    else
      printf 'cool %s %s\n' "$until" "$reason" > "$dir/$(_ar_cooldown_slug "$lane")"
    fi
  done <<< "$rows"
  for r in ${pids[@]+"${pids[@]}"}; do wait "$r" 2>/dev/null || true; done
  while IFS=$'\t' read -r lane st until reason ts; do
    r="$dir/$(_ar_cooldown_slug "$lane")"
    if [[ ! -s "$r" ]]; then
      # A re-probe that died before its verdict: fail open (the lane runs), but say so.
      [[ "$st" == probe && "$probing" == 1 && "$off" != *" $lane "* ]] \
        && echo "  WARN: $lane: the re-probe left no verdict — running the lane unprobed" >&2
      continue
    fi
    read -r st until reason < "$r" || continue
    case "$st" in
      keep) continue ;;
      probe-failed)
        r="$(_ar_cooldown_rows | awk -F'\t' -v l="$lane" '$1==l { print $3 "\t" $4; exit }')"
        if [[ -n "$r" ]]; then until="${r%%$'\t'*}"; reason="${r#*$'\t'}, re-probe failed"
        else until=$(( $(date +%s) + $(ar_env_int ZUVO_ADV_COOLDOWN_BASE 1800 1) )); reason="re-probe failed"; fi ;;
    esac
    drop="${drop:+$drop }$lane"
    notes="${notes}  $lane: cooldown until $(_ar_epoch_text "${until:-0}") (${reason})
"
  done <<< "$rows"
  rm -rf -- "$dir" 2>/dev/null || true
  [[ -n "$drop" ]] || return 0
  local healthy
  healthy="$(lanes_filter drop "$PROVIDERS" "$drop")"
  if [[ -z "$healthy" ]]; then
    echo "  WARN: every provider is benched — ignoring the health ledger and retrying all." >&2
    return 0
  fi
  PROVIDERS="$healthy"
  printf '%s' "$notes" >&2
  echo "  Benched (cooldown; ZUVO_ADV_NO_COOLDOWN=1 for the old bench): $drop" >&2
}

# ar_bench_failing_lanes — ALL_DETECTED_PROVIDERS, then bench the lanes the health ledger shows failing.
ar_bench_failing_lanes() {
# Pelna lista wykrytych dostawcow, zanim bench i limit fan-outu ja zwezą. --doctor musi
# widziec KOMPLET: to diagnostyka, a probkowanie w diagnostyce daje najgorszy mozliwy wynik —
# raport, ktory wyglada na pelny i nim nie jest. Zmierzone 2026-09-11: doktor zbadal 5 z 9
# i wypisal "usable providers: 5 / 5", pomijajac m.in. kimi — czyli dokladnie tego recenzenta,
# ktorego brak wywolal cala diagnoze.
ALL_DETECTED_PROVIDERS="$PROVIDERS"

# ─── Bench providers with a persistent failure record ───────────────────────
# Applied BEFORE the fan-out cap so a benched provider's slot is drawn by a healthy one.
# Three rules, each of which exists because the obvious version of this is a trap:
#
#  1. COOLDOWN, not a ban. A provider is benched for ZUVO_PROVIDER_BENCH_COOLDOWN (default 6h)
#     after its Nth consecutive failure, then gets one probe. A permanent ban would mean a
#     restored subscription or a transient outage silently costs a reviewer forever, and
#     nothing in the system would ever tell you.
#  2. The counter resets ONLY on a real ok. A probe that fails again re-arms the cooldown, so
#     a genuinely dead lane is asked roughly four times a day instead of on every run.
#  3. NEVER bench everything — same fail-open rule as the auth cache. If every candidate is
#     benched the ledger is more likely wrong than the whole fleet being down; a slow review
#     beats a review that silently stopped running.
# The PINNED provider is benched too. Pinning a corpse is worse than not pinning at all.
# Under the test harness the ledger must NOT be shared (one case's mock failures would bench the next): no
# ledger (empty path: no bench, nothing recorded); a test that examines benching passes ZUVO_PROVIDER_HEALTH_FILE.
if [[ -n "${ZUVO_PROVIDER_HEALTH_FILE:-}" ]]; then
  PROVIDER_HEALTH_FILE="$ZUVO_PROVIDER_HEALTH_FILE"
elif [[ "${ZUVO_ADVERSARIAL_TEST_HARNESS:-0}" == "1" ]]; then
  PROVIDER_HEALTH_FILE=""
else
  # ZUVO_HOME like the run log and the failure evidence: a test that sets it no longer writes the
  # real ~/.zuvo ledger (default unchanged).
  PROVIDER_HEALTH_FILE="${ZUVO_HOME:-$HOME/.zuvo}/provider-health.tsv"
fi
# Its directory first: when it does not exist yet every ledger write fails SILENTLY — never benched.
if [[ -n "$PROVIDER_HEALTH_FILE" && ! -f "$PROVIDER_HEALTH_FILE" ]]; then
  case "$PROVIDER_HEALTH_FILE" in */?*) mkdir -p -- "${PROVIDER_HEALTH_FILE%/*}" 2>/dev/null || true ;; esac
  : > "$PROVIDER_HEALTH_FILE" 2>/dev/null || true
fi
# The lane cooldown (below) is the default; ZUVO_ADV_NO_COOLDOWN=1 keeps the bench as it was before it.
if [[ "${ZUVO_ADV_NO_COOLDOWN:-0}" != 1 ]]; then
  _ar_lane_cooldown
  return 0
fi
_bench_thr="$(ar_env_int ZUVO_PROVIDER_BENCH_THRESHOLD 3)"
_bench_cd="$(ar_env_int ZUVO_PROVIDER_BENCH_COOLDOWN 21600)"
# SOFT cooldown — the same ledger, a shorter bench, for failures that are not the lane's fault.
#
# Measured 2026-09-22: codex-5.3 and codex-5.4 both flipped from `ok` to `empty` in the SAME
# second (09:36:46) and returned in 6s. Two different models, one instant, a fast local error —
# a CLI/account hiccup that lasted ~15 minutes. The flat 6h cooldown then held BOTH OpenAI lanes
# out of every review for six hours; a probe an hour later answered in 11s. Six benched pairs
# out of fourteen were in that state when this was written, two of them healthy.
#
# A timeout is different in kind and keeps the full cooldown: a lane that cannot finish inside
# PROVIDER_TIMEOUT is structurally wrong for this pipeline, not unlucky (qwen3.8-flash, 4 runs
# at exactly 500s). So is an auth failure, and an exhausted plan (`quota`: kimi's 5-hour window
# at best, its weekly one at worst — a soft 45-min retry would just spend a call on a known
# refusal). And a lane that has failed many times running is not
# having a bad minute — past _bench_hard_at consecutive failures the full cooldown returns
# (kimi: 32 consecutive empties).
_bench_cd_soft="$(ar_env_int ZUVO_PROVIDER_BENCH_COOLDOWN_SOFT 2700)"
_bench_hard_at="$(ar_env_int ZUVO_PROVIDER_BENCH_HARD_AFTER 8)"
if [[ "${ZUVO_PROVIDER_BENCH:-1}" == "1" && -s "$PROVIDER_HEALTH_FILE" && -n "$PROVIDERS" ]]; then
  _now=$(date +%s)
  # Keyed on the (lane, model) PAIR (ledger_model): a failure belongs to the MODEL, and a new model is a new reviewer.
  _pairs=""
  for _bp in $PROVIDERS; do
    _pairs="${_pairs}${_bp}	$(ledger_model "$_bp")
"
  done
  # Column 5 (last outcome) is OPTIONAL: rows written before it existed have four fields and
  # get the soft cooldown, which is the safe direction — a healthy lane returns sooner and a
  # broken one re-benches itself on its next failure at the cost of one cheap call.
  _benched=$(printf '%s' "$_pairs" | LC_ALL=C awk -F'\t' -v thr="$_bench_thr" -v cd="$_bench_cd" \
      -v cds="$_bench_cd_soft" -v hard="$_bench_hard_at" \
      -v now="$_now" -v hf="$PROVIDER_HEALTH_FILE" -v aliases="$LANE_ALIASES" "$LANE_AWK"'
    BEGIN{ hl_init(); hl_load(hf)
           for(k in HL_ROW){ n=split(HL_ROW[k], f, "\t")
             if(f[3]+0 < thr) continue
             last = (n>=5 ? f[5] : "")
             wait = (last=="timeout" || last=="auth" || last=="quota" || f[3]+0 >= hard) ? cd : cds
             # A failure dated after now (written before the clock was set back) does not bench the
             # lane: its "age" is negative, which passed `< wait` for however far the clock had moved.
             if(f[4]+0 <= now && (now - f[4]) < wait) bad[k]=1 } }
    NF>=2 && ((lane_canon_awk($1) SUBSEP $2) in bad) { print $1 }')
  if [[ -n "$_benched" ]]; then
    _healthy="$(lanes_filter drop "$PROVIDERS" "$_benched")"
    _dropped="$(lanes_filter keep "$PROVIDERS" "$_benched")"
    if [[ -n "$_healthy" && -n "$_dropped" ]]; then
      PROVIDERS="$_healthy"
      echo "  Benched (>=${_bench_thr} consecutive failures; retried after $((_bench_cd_soft/60))min, or $((_bench_cd/3600))h for a timeout/auth failure or >=${_bench_hard_at} in a row): $_dropped" >&2
    elif [[ -z "$_healthy" ]]; then
      echo "  WARN: every provider is benched — ignoring the health ledger and retrying all." >&2
    fi
  fi
fi
return 0
}

# ar_skip_stopped_lanes — leave out, BEFORE the fan-out draw, every lane with a stop already on record that would end
# in "not run — not held against the lane": muse's spent window, BytePlus out of quota with no Token Plan stand-in,
# OpenRouter over today's spend cap. Local state only, no request. WHY: the draw used to pick them and not backfill —
# rdesigner #4111 (2026-10-17) drew 5 of 8, 4 of the 5 were known stops, one lane ran, exit 3 (single provider) and
# the caretaker's repair ended without a push while byteplus-alt, qwen and claude were working and undrawn.
# A stop first found DURING the run (the day's first 429) still ends that lane as not run; the next run skips it.
# When every lane is stopped the list is left alone, so each one still says why. Skipped for an explicit --provider.
# Matched by route, so every spelling of a BytePlus or OpenRouter lane meets its transport's stop; the per-lane
# lookups below (model, fallback) keep the lane's own name. openai-api, anthropic-api and muse route to themselves.
_ar_lane_stop() {   # <lane> — prints why the lane cannot run now; status 1 when nothing on record stops it
  local lane="$1" until fb spent
  # Without the route table no lane's stop can be checked: count it as stopped rather than run it unchecked.
  if ! declare -F lane_route >/dev/null; then
    echo "  WARN: $lane: lane_route is missing (adversarial-providers.sh not loaded) — treating the lane as stopped" >&2
    echo "lane_route missing, stop not checkable"
    return 0
  fi
  case "$(lane_route "$lane")" in
    openai-api)
      openai_lane_stop ;;
    anthropic-api)
      anthropic_lane_stop ;;
    muse)
      until="$(_muse_quota_until)" || return 1
      echo "muse quota until $(_ar_epoch_text "$until")" ;;
    byteplus)
      until="$(byteplus_quota_until)" || return 1
      # Stopped only when neither fallback step can run: the Token Plan (step 2), nor OpenRouter (step 3).
      fb="$(byteplus_fallback_model "$lane" "$(lane_model "$lane")")"
      [[ -n "$fb" && "${ZUVO_ADV_QWEN:-0}" == 1 ]] && ! alibaba_quota_until >/dev/null && return 1
      if [[ -n "$(byteplus_or_fallback "$(lane_model "$lane")")" && "${ZUVO_ADV_OPENROUTER:-0}" == 1 ]]; then
        # openrouter_budget_spent succeeds (printing "<used> <cap>") only when today's cap is reached; else step 3 runs.
        spent="$(openrouter_budget_spent)" || return 1
        echo "BytePlus quota until $(_ar_epoch_text "$until"), Token Plan not usable, OpenRouter daily budget \$${spent% *}/\$${spent#* }"
        return 0
      fi
      if [[ -n "$fb" && "${ZUVO_ADV_QWEN:-0}" != 1 ]]; then
        echo "BytePlus quota until $(_ar_epoch_text "$until"), no fallback step can run (stand-in $fb needs ZUVO_ADV_QWEN=1)"
      else
        echo "BytePlus quota until $(_ar_epoch_text "$until"), no fallback step can run"
      fi ;;
    openrouter)
      # A base URL on a prepaid plan host is not OpenRouter's money.
      [[ -n "$(_plan_endpoint "$lane" "${ZUVO_OPENROUTER_BASE_URL:-}" 2>/dev/null)" ]] && return 1
      # A `:free` model is never stopped by the spend cap, only by its own quota stop.
      if openrouter_is_free "$(lane_model "$lane")"; then
        until="$(openrouter_free_quota_until)" || return 1
        echo "OpenRouter free-model quota until $(_ar_epoch_text "$until")"
        return 0
      fi
      spent="$(openrouter_budget_spent)" || return 1
      echo "OpenRouter daily budget \$${spent% *}/\$${spent#* }" ;;
    *) return 1 ;;
  esac
}
ar_skip_stopped_lanes() {
  [[ -z "$PROVIDER" && -n "$PROVIDERS" ]] || return 0
  local p why kept="" stopped=""
  for p in $PROVIDERS; do
    if why="$(_ar_lane_stop "$p")"; then stopped+="${stopped:+, }$p ($why)"; else kept+="${kept:+ }$p"; fi
  done
  [[ -n "$stopped" ]] || return 0
  if [[ -z "$kept" ]]; then
    echo "  NOTE: every lane has a known stop ($stopped) — running them anyway, each says why" >&2
    return 0
  fi
  PROVIDERS="$kept"
  echo "  Known stops, left out before the fan-out draw: $stopped" >&2
  return 0
}

# _ar_rows <rows> <match col> <set> <in|out> <print col> — the <print col> of each "<index><TAB><name>" row
# whose <match col> is (in) or is not (out) one of <set> (words separated by blanks or commas).
_ar_rows() {
  printf '%s\n' "$1" | awk -F'\t' -v mc="$2" -v s="$3" -v want="$4" -v pc="$5" '
    BEGIN { n = split(s, a, /[ ,]+/); for (i = 1; i <= n; i++) if (a[i] != "") S[a[i]] = 1 }
    NF >= 2 && ((($mc) in S) == (want == "in")) { print $pc }'
}

# ar_cap_fanout — cap the fan-out: pinned lanes first, the remaining slots sampled at random.
ar_cap_fanout() {
# ─── Fan-out cap ────────────────────────────────────────────────────────────
# WHY: every available provider used to run, and five are installed here, so a single review
# fanned out to 5 CLIs. Measured over 30 days (~/.zuvo/adversarial.log): 9,613 adversarial
# invocations = 43,228 provider calls = 890M chars shipped to external providers and 387 hours
# of summed wall-clock, for 891 skill runs in the last week alone (~2.5 adversarial passes per
# skill run, ~12.6 provider calls). Capping at 5 bounds that per run. The cap SAMPLES the
# survivors at random rather than keeping the top N: bounding cost per run is its job, and
# permanently retiring the tail of the ranking is not. Truncation did the latter for free and
# nobody noticed until a billing graph showed one paid lane on every review — see the sampling
# block below for the numbers.
#
# Applied LAST, after host auto-exclusion / --exclude / --exclude-last / the auth-fail cache,
# so the sample is drawn from the providers still standing rather than from a set chosen
# before the host reviewer was removed. Skipped only for an explicit --provider (already one).
# It DOES apply to the test harness's injected list — that list stands in for what
# detect_providers() would return, so exempting it would leave the cap untestable; every
# existing suite injects <= 3 mocks and is unaffected.
_AR_CAP_VAR=ZUVO_REVIEW_MAX_PROVIDERS; _AR_CAP_DEFAULT=5
# --mode blind-audit sizes its PANEL instead (default 3; the global cap is ignored): pins + random fill.
if [[ "$REVIEW_MODE" == blind-audit ]]; then _AR_CAP_VAR=ZUVO_BLIND_AUDIT_PANEL; _AR_CAP_DEFAULT=3; fi
if [[ -z "$PROVIDER" && -n "$PROVIDERS" ]]; then
  # Through ar_env_int, minimum 1: `08` is 8, and a value that is not a number gets a WARN, never no cap.
  _AR_MAX_PROVIDERS="$(ar_env_int "$_AR_CAP_VAR" "$_AR_CAP_DEFAULT" 1)"
  _ar_avail=$(echo "$PROVIDERS" | wc -w | tr -d ' ')
  if [[ "$_ar_avail" -gt "$_AR_MAX_PROVIDERS" ]]; then
    # SAMPLED at random, not truncated to the top N. Truncation made the cap pick the SAME
    # providers on every single run: with 8 available and a cap of 5, ranks 6-8 (claude, kimi,
    # openrouter-alt) never executed once, so three configured reviewers were dead weight and
    # the paid openrouter lane at rank 5 billed on 100% of reviews ($12.10 of GLM 5.3 on
    # 2026-09-05 alone). A cap is meant to bound COST PER RUN, not to permanently retire the
    # tail of the ranking — over many runs every provider should get its turn, which is also
    # what keeps cross-model coverage from collapsing onto one fixed set of blind spots.
    # Sample first, then re-emit in ranking order so logs and --single stay readable.
    # Sample by INDEX, never by name. Filtering the list against a set of kept NAMES keeps
    # every duplicate of a kept name, so a list like "a a a b b" with cap 3 came back with all
    # five and the cap silently stopped existing. Production names are unique and the test
    # harness's are not, which is precisely the sort of gap that ships.
    _ar_idx=$(echo "$PROVIDERS" | tr ' ' '\n' | sed '/^$/d' | nl -ba -w1 -s'	')
    #
    # PINNED providers bypass the draw and always take a slot when they are present.
    # gemini is pinned because it is among the largest measured MARGINAL contributors in the set.
    # Pinned 2026-09-05 on Gemini 3.8 Flash (32 defects no other provider found, against 17 for
    # the model it replaced). Since 2026-11-15 it runs Gemini 4 Hydrogen (Medium): +20 over the
    # others' 215 at 89% precision, where 3.8 Flash re-measured the same day gave +8 at 55%
    # (20 diffs, Opus-judged, shared defect vocabulary — see model-registry.sh).
    # Leaving the biggest unique contributor to a coin flip loses coverage that nothing
    # else in the set can recover. Pinning is deliberately NOT "rank 1 always wins": it is
    # a per-provider decision backed by a marginal-coverage number, and the rest of the
    # slots stay random so the tail keeps getting its turn.
    # cursor-agent is pinned beside it (2026-09-25): the second-largest unique contributor in the
    # current set (17 defects no other lane finds), 100% ok over 367 calls in 24 h, 51 s median,
    # slowest lane in 7 of 367 runs — so pinning it costs no wall clock. It replaced a same-day pin
    # of qwen3.8-flash, which timed out at 500 s on 3 of 4 real 24-30k-char diffs: a pinned lane
    # that hangs sets the wall clock of EVERY run. Bench numbers on smaller inputs did not show it.
    # Override with ZUVO_REVIEW_PIN_PROVIDERS="a b" (old lane names accepted) or "" to pin nothing.
    # Commas too, as _ar_rows reads them: "agy,cursor-agent" is one word to lanes_canon and would lose the gemini pin.
    _ar_pin="$(lanes_canon "$(printf '%s' "${ZUVO_REVIEW_PIN_PROVIDERS-gemini cursor-agent}" | tr ',' ' ')")"
    if [[ "${ZUVO_REVIEW_PROVIDER_PICK:-random}" == "ranked" ]]; then
      _ar_keep_idx=$(printf '%s\n' "$_ar_idx" | head -n "$_AR_MAX_PROVIDERS" | cut -f1)
    else
      # Pinned first (capped, in ranking order), then fill the remaining slots at random
      # from everything else. sort -R exists on BSD sort; --random-source does NOT, so the
      # reproducible path for tests is ZUVO_REVIEW_PROVIDER_PICK=ranked, never a seed.
      _ar_pin_idx=$(_ar_rows "$_ar_idx" 2 "$_ar_pin" in 1 | head -n "$_AR_MAX_PROVIDERS")
      _ar_pin_n=$(printf '%s' "$_ar_pin_idx" | grep -c . || true)
      _ar_fill=$(( _AR_MAX_PROVIDERS - _ar_pin_n ))
      if [[ "$_ar_fill" -gt 0 ]]; then
        _ar_rest_idx=$(_ar_rows "$_ar_idx" 2 "$_ar_pin" out 1 | sort -R | head -n "$_ar_fill")
      else
        _ar_rest_idx=""
      fi
      _ar_keep_idx=$(printf '%s\n%s\n' "$_ar_pin_idx" "$_ar_rest_idx" | sed '/^$/d' | sort -n)
    fi
    # Re-emit in ranking order: --single takes the head of this list, so a randomly ordered
    # sample would quietly turn --single into --rotate.
    _ar_sel=$(printf '%s\n' "$_ar_keep_idx" | tr '\n' ',' | sed 's/,$//')
    PROVIDERS=$(_ar_rows "$_ar_idx" 1 "$_ar_sel" in 2 | tr '\n' ' ' | sed 's/ *$//')
    _ar_dropped=$(_ar_rows "$_ar_idx" 1 "$_ar_sel" out 2 | tr '\n' ' ' | sed 's/ *$//')
    _ar_pinned_names=$(_ar_rows "$_ar_idx" 2 "${_ar_pin:-}" in 2 | tr '\n' ' ' | sed 's/ *$//')
    if [[ -n "$_ar_pinned_names" ]]; then
      echo "  Fan-out cap: $_AR_MAX_PROVIDERS of $_ar_avail ($PROVIDERS) — pinned: $_ar_pinned_names, rest sampled at random; not running this time: $_ar_dropped" >&2
    else
      echo "  Fan-out cap: $_AR_MAX_PROVIDERS of $_ar_avail sampled at random ($PROVIDERS); not running this time: $_ar_dropped" >&2
    fi
    echo "  (size with $_AR_CAP_VAR=N; ZUVO_REVIEW_PROVIDER_PICK=ranked for the old top-N behaviour)" >&2
  fi
fi
return 0
}

# ar_require_providers — ATTEMPTED_COUNT; no candidate left exits 1 with install hints.
ar_require_providers() {
# D2: ATTEMPTED_COUNT = post-exclusion candidate count. Used by JSON status logic
# and observability log. Set early so we have it regardless of which exit path runs.
ATTEMPTED_COUNT=$(echo "$PROVIDERS" | wc -w | tr -d ' ')

if [[ -z "$PROVIDERS" ]]; then
  echo "ERROR: No cross-provider review tool found." >&2
  # Which exclusion took which lanes (the host's are appended after --exclude's — see HOST_EXCLUDED).
  # A word-removal loop, not a `%` suffix trim: EXCLUDE_PROVIDER and HOST_EXCLUDED are both
  # space-separated lane lists, and a plain suffix trim only removes an EXACT trailing substring —
  # word order or overlap can leave a host-excluded lane misreported as user-excluded.
  _user_excl="$(lanes_filter drop "$EXCLUDE_PROVIDER" "$HOST_EXCLUDED")"
  [[ -z "$HOST_EXCLUDED" ]] || echo "Host platform auto-excluded: $HOST_EXCLUDED (self-review prevention)." >&2
  [[ -z "$_user_excl" ]] || echo "Excluded by --exclude: $_user_excl." >&2
  [[ -z "${EXCLUDE_LAST_APPLIED:-}" ]] || echo "Excluded by --exclude-last: $EXCLUDE_LAST_APPLIED (cross-call rotation)." >&2
  [[ -z "${BA_DROPPED:-}" ]] || echo "Excluded by the blind audit's own rules: $BA_DROPPED (reasons above)." >&2
  [[ -z "$DETECTED_PROVIDERS" ]] || echo "Every candidate ($DETECTED_PROVIDERS) was excluded — install a DIFFERENT vendor's CLI, or drop the exclusion:" >&2
  echo "" >&2
  cat >&2 <<'EOF'
Install one of these (in order of recommendation):

  1. Codex CLI (fastest, needs ChatGPT sub):
     npm install -g @openai/codex
     codex    # first run: login with ChatGPT

  2. Antigravity CLI `agy` — the gemini lane (Google's sanctioned Gemini channel, paid;
     the free gemini CLI is dead for individuals — IneligibleTierError):
     curl -fsSL https://antigravity.google/cli/install.sh | bash
     agy      # first run: login with Google account

  3. Claude CLI (needs Anthropic account):
     Already installed if you use Claude Code.

  4. Kimi CLI (Moonshot, OAuth subscription):
     See https://kimi.moonshot.ai for the CLI install, then `kimi` to log in.

  5. Codestral API (Mistral coding model):
     export CODESTRAL_API_KEY=<key from console.mistral.ai>
EOF
  exit 1
fi
return 0
}

# ar_resolve_dispatch_mode — MULTI_MODE and REQUESTED_MODE; --multi/--rotate with <2 lanes exits 3; --rotate shuffles.
ar_resolve_dispatch_mode() {
# ─── Determine mode ────────────────────────────────────────────

# Capture caller's original intent before mode normalization (rotate→single).
# Used by D3 single-provider refusal: --multi/--rotate signal explicit diversity
# request; falling back silently to single-provider violates that intent.
REQUESTED_MODE="$MULTI_MODE"
[[ "$REVIEW_MODE" != blind-audit || ! "$MULTI_MODE" =~ ^(single|rotate)$ ]] \
  || echo "  NOTE: --$MULTI_MODE is ignored in --mode blind-audit — the panel always runs in parallel" >&2

# If --provider is set, always single. Otherwise: default is multi.
# REQUESTED_MODE intentionally stays empty for the implicit-default case so D3
# refusal only fires when the user EXPLICITLY asked for diversity (--multi or
# --rotate). Implicit-default with 1 provider keeps the historical best-effort
# behavior (run the single provider, no surprise).
if [[ -n "$PROVIDER" ]]; then
  MULTI_MODE="single"
  REQUESTED_MODE="single"   # explicit --provider opts into single-provider risk
elif [[ -z "$MULTI_MODE" ]]; then
  MULTI_MODE="multi"
  # REQUESTED_MODE stays empty — see comment above.
fi
# --mode blind-audit always runs its panel in parallel; no D3 refusal (a panel of one is `degraded`, exit 3).
if [[ "$REVIEW_MODE" == blind-audit ]]; then MULTI_MODE="multi"; REQUESTED_MODE=""; fi

# D3: hard refusal when post-exclusion provider count < 2 AND caller EXPLICITLY
# requested multi-provider diversity (--multi or --rotate). Implicit-default does
# NOT refuse — REQUESTED_MODE stays empty in that path so a 1-provider host keeps
# the historical best-effort behavior. Exit code 3 = single_provider_only domain
# error (distinct from 1=no-provider, 2=provider-failed, 124=timeout).
if [[ "$ATTEMPTED_COUNT" -lt 2 && "$REQUESTED_MODE" =~ ^(multi|rotate)$ ]]; then
  cat >&2 <<EOF
ERROR: single_provider_only — --${REQUESTED_MODE} requires 2+ providers but only $ATTEMPTED_COUNT available after exclusions${EXCLUDE_PROVIDER:+ (host/--exclude: $EXCLUDE_PROVIDER)}.
Options:
  1. Install a second provider (codex, agy for gemini, cursor-agent, kimi, or claude CLI)
  2. Use --single to accept single-provider review explicitly
  3. Use --provider <name> to bypass multi-provider intent
EOF
  if [[ "$OUTPUT_FORMAT" == "json" ]]; then
    jq -n \
      --arg status "single_provider_only" \
      --arg mode "$REVIEW_MODE" \
      --arg requested "$REQUESTED_MODE" \
      --arg providers "$PROVIDERS" \
      --argjson attempted "$ATTEMPTED_COUNT" \
      --arg excluded "$EXCLUDE_PROVIDER" \
      --arg date "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
      '{status: $status, mode: $mode, requested: $requested, providers_available: $providers, attempted_count: $attempted, excluded: $excluded, findings: [], date: $date}'
  fi
  exit 3
fi

# Rotate mode: shuffle the provider list, then behave like single (--exclude: ar_apply_excludes).
if [[ "$MULTI_MODE" == "rotate" ]]; then
  PROVIDERS=$(echo "$PROVIDERS" | tr ' ' '\n' | sort -R | tr '\n' ' ' | sed 's/ *$//')
  MULTI_MODE="single"
fi
return 0
}
