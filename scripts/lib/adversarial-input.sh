# shellcheck shell=bash
# adversarial-input.sh — the review input: the --files list and its guard, collection (stdin, diff,
# files), the per-mode size cap, the reviewable-material check (exit 5), auto-chunking into child runs,
# truncation as the last resort, and the tree tamper-check around the providers.
# Sourced by scripts/adversarial-review.sh only; never executed.
#
# Phases: ar_guard_file_list, ar_collect_input, ar_set_input_cap, ar_append_cited_files, ar_set_chunk_boundary,
# ar_check_material, ar_omit_oversized_content, ar_chunk_input, ar_truncate_input. Functions: build_file_list,
# collect_input, collect_files_input, _ar_dir_of, _ar_phys_path, _no_material, _ar_write_skip_record, _ck_count_units, _ck_count_hunks, _ck_split_hunks,
# _ck_split_oversized_sections, _ck_omit_oversized, _ck_part_omissions, _ck_merge_part_note, _ck_build_chunk_note,
# _tamper_capture (called from Main), _tamper_verify.
#
# Phase bodies sit at column 0, as the top-level code they were cut from: indenting them would change the
# multi-line prompt strings and heredocs several carry. Each runs once, from the driver's Main.
# Linted as part of the whole program: tests/hooks/test-adversarial-driver-modules.sh runs shellcheck on
# the driver with every module inlined (the repo's shellcheck gate skips files without a shebang).

# ─── Input collection ───────────────────────────────────────────

# The material and size rules, named once (CQ12). Below MIN_DOC_WORDS / MIN_REPORT_WORDS / MIN_PLAN_TASKS a spec
# or article, an audit or test-audit report, a plan is not reviewable material (exit 5). CHUNK_NOTE_HEADROOM_CHARS:
# room under MAX_CHARS for each chunk's context note. OMITTED_FILES_SHOWN: dropped files a truncated input names.
# SUBHUNK_HEADER_BYTES: room a hunk part keeps for its synthetic `@@` header — one value for the split
# (_ck_split_hunks), its prediction (_ck_count_hunks) and the omission rule (_ck_omit_oversized).
MIN_DOC_WORDS=200
MIN_REPORT_WORDS=500
MIN_PLAN_TASKS=3
CHUNK_NOTE_HEADROOM_CHARS=500
OMITTED_FILES_SHOWN=20
SUBHUNK_HEADER_BYTES=200
# MAX_INPUT_BYTES — the most review input the driver reads (ZUVO_ADV_MAX_INPUT_BYTES): it is held whole in
# memory and sent to several lanes, so past this it is refused (exit 2) — review it in parts with --files.
MAX_INPUT_BYTES_DEFAULT=8388608
# FILE_HEADER_RE — a file boundary in the review input (a diff's file header, or --files' header); one copy for all.
FILE_HEADER_RE='^(diff --git |=== FILE: )'

build_file_list() {
  # Parse once so input collection and missing-file validation use the same paths.
  # Looking for generated headers in INPUT also scans user-controlled file contents.
  local file_list="" raw_files="$FILES" candidate="" best="" token=""
  local i j best_end n
  local -a words=()
  if [[ "$raw_files" == *$'\n'* ]]; then
    # Newline-separated — safe, preserves spaces in paths.
    file_list="$raw_files"
  else
    # The split is literal: shell glob expansion could select unrelated files.
    [[ "$raw_files" =~ [^[:space:]] ]] || return 0
    read -r -a words <<< "$raw_files"
    n=${#words[@]}
    i=0
    while (( i < n )); do
      # Prefer the longest existing path from this token. A shorter real file
      # may share its first words; -e also preserves unreadable paths so the
      # guard can give their real reason instead of splitting them apart.
      candidate=""; best=""; best_end=-1
      for (( j=i; j<n; j++ )); do
        token="${words[$j]}"
        candidate="${candidate:+$candidate }$token"
        # A longer string cannot name a filesystem path on supported hosts.
        (( ${#candidate} <= 4096 )) || break
        # -e alone: anything readable also exists, so a `-r && ! -d` alternative could never add a
        # match. A directory is accepted here and reported as "directory" (and skipped) downstream.
        if [[ -e "$candidate" ]]; then
          best="$candidate"; best_end=$j
        fi
      done
      if (( best_end >= i )); then
        file_list="${file_list}${best}"$'\n'
        i=$((best_end + 1))
        continue
      fi

      # Missing paths cannot be unambiguously reconstructed from spaces.
      # Keep each token distinct; callers with missing paths containing spaces
      # can use --file or a newline-separated list.
      file_list="${file_list}${words[$i]}"$'\n'
      i=$((i + 1))
    done
  fi
  printf '%s' "$file_list"
}

# ar_guard_file_list — --files: parse the list once (FILE_LIST); nothing reviewable exits 2, a partial list WARNs.
ar_guard_file_list() {
FILE_LIST=""
[[ "$INPUT_MODE" != files ]] || FILE_LIST=$(build_file_list)

# Reject a --files request when none of its paths is reviewable. Count the
# requested paths, not the generated headers/stubs in INPUT: file contents may
# contain lines identical to those markers.
if [[ "$INPUT_MODE" == "files" ]]; then
  _files_listed=0
  _files_missing=0
  _files_other=0
  _missing_paths=""
  _unusable_reasons=""
  while IFS= read -r _file || [[ -n "$_file" ]]; do
    [[ -n "$_file" ]] || continue
    _files_listed=$((_files_listed + 1))
    _reason=""
    if [[ -d "$_file" ]]; then
      _reason="directory"
      _files_other=$((_files_other + 1))
    elif [[ ! -r "$_file" ]]; then
      if [[ -e "$_file" ]]; then
        _reason="unreadable"
        _files_other=$((_files_other + 1))
      else
        _reason="missing"
      fi
    fi
    if [[ -n "$_reason" ]]; then
      _files_missing=$((_files_missing + 1))
      _missing_paths="${_missing_paths}${_file}"$'\n'
      _unusable_reasons="${_unusable_reasons}${_file}: ${_reason}"$'\n'
    fi
  done <<< "$FILE_LIST"
  if (( _files_listed > 0 && _files_missing == _files_listed )); then
    if (( _files_other == 0 )); then
      echo "ERROR: none of the ${_files_listed} --files path(s) exist — nothing to review. Check that the list expanded (zsh does not word-split \$VAR) and that the paths resolve from $(pwd)." >&2
    else
      echo "ERROR: none of the ${_files_listed} --files path(s) are reviewable:" >&2
    fi
    printf '%s' "$_unusable_reasons" | sed '/^$/d; s/^/  /' >&2
    exit 2
  elif (( _files_missing > 0 )); then
    if (( _files_other == 0 )); then
      echo "WARN: ${_files_missing} of ${_files_listed} --files path(s) do not exist and are NOT reviewed:" >&2
    else
      echo "WARN: ${_files_missing} of ${_files_listed} --files path(s) are not reviewable and are NOT reviewed:" >&2
    fi
    if (( _files_other == 0 )); then
      printf '%s' "$_missing_paths" | sed '/^$/d; s/^/  /' >&2
    else
      printf '%s' "$_unusable_reasons" | sed '/^$/d; s/^/  /' >&2
    fi
  fi
fi
return 0
}

# collect_input — stdin or the diff, on stdout; status 3 when only part of the input could be read (said on stderr).
collect_input() {
  case "$INPUT_MODE" in
    stdin)
      # A terminal is not input. Otherwise wait up to ZUVO_STDIN_WAIT seconds for the FIRST byte, so a caller
      # that pipes nothing cannot block the run forever — then read to the end, bounded by ZUVO_STDIN_TIMEOUT
      # and refused, not cut, when it runs out: a slow producer is never half a change reviewed as all of it.
      [[ -t 0 ]] && return 0
      local _first="" _cap _rc=0 _wait _rs=0 _to
      _wait="$(ar_env_int ZUVO_STDIN_WAIT 10 1)"
      IFS= read -r -d '' -n 1 -t "$_wait" _first || _rs=$?
      if [[ -z "$_first" && "$_rs" -ne 0 ]]; then
        # Over 128 is the wait running out, not an empty pipe: said, so a slow producer is not silently "no input".
        [[ "$_rs" -le 128 ]] || echo "  NOTE: no input arrived on stdin within ${_wait}s (ZUVO_STDIN_WAIT) — treated as none; raise it for a slow producer" >&2
        return 0
      fi
      printf '%s' "$_first"
      _cap="$(ar_env_int ZUVO_STDIN_TIMEOUT 300 1)"
      # timeout, else gtimeout (a Mac without gnubin); with neither the read is unbounded, and said so.
      _to="$(command -v timeout 2>/dev/null || command -v gtimeout 2>/dev/null)" || _to=""
      # head, not cat: at most INPUT_MAX_BYTES more (one over with the first byte — which ar_collect_input
      # refuses), so an endless or enormous producer cannot fill the memory before the size is checked.
      if [[ -n "$_to" ]]; then
        "$_to" "$_cap" head -c "$INPUT_MAX_BYTES" || _rc=$?
      else
        echo "  WARN: neither timeout nor gtimeout on PATH — ZUVO_STDIN_TIMEOUT cannot bound this read" >&2
        head -c "$INPUT_MAX_BYTES" || _rc=$?
      fi
      if [[ "$_rc" -ne 0 ]]; then
        if [[ "$_rc" -eq 124 ]]; then
          echo "ERROR: stdin did not end within ${_cap}s (ZUVO_STDIN_TIMEOUT) — refusing to review part of an input." >&2
        else
          echo "ERROR: reading stdin failed (exit $_rc) — refusing to review part of an input." >&2
        fi
        return 3
      fi
      ;;
    diff)
      # The range form first, from the merge base (`REF...HEAD`): `REF..HEAD` compares the two trees, so a REF
      # that moved on after the branch left it (`--diff origin/develop`) put its own new commits into the review,
      # reversed — 275 files in 22 chunks for an 11-file change (retros, 2026-10-09/10). For a REF that is an
      # ancestor of HEAD both forms are the same diff. With no merge base (the empty tree, an unrelated
      # history) `...` fails having printed nothing, and the two-tree form is then the meaning asked for.
      # The working-tree form only when the range forms failed WITHOUT printing
      # anything, so a different diff is never appended to a partial one. A git diff that fails after printing
      # part of the change (a corrupt object, a failing textconv) is status 3 — refused, never reviewed whole.
      local _df=0
      _ar_diff_form "$DIFF_REF"...HEAD 2 || _df=$?
      if [[ "$_df" -eq 1 ]] && ! git merge-base "$DIFF_REF" HEAD >/dev/null 2>&1; then
        # A shallow clone has a merge base it cannot see; two trees there are the moved-ref diff again.
        if [[ "$(git rev-parse --is-shallow-repository 2>/dev/null)" == true ]]; then
          echo "ERROR: --diff $DIFF_REF: no merge base in this shallow clone — fetch the history (git fetch --unshallow, or --deepen=N) and re-run" >&2
          return 3
        fi
        _df=0; _ar_diff_form "$DIFF_REF"..HEAD 2 || _df=$?
      fi
      if [[ "$_df" -eq 1 ]]; then
        _df=0; _ar_diff_form "$DIFF_REF" 1 || _df=$?
        [[ "$_df" -eq 1 ]] && _df=0   # nothing to review: the empty input is refused downstream, by name
      fi
      [[ "$_df" -eq 0 ]] || return 3
      ;;
  esac
}

# _ar_diff_form <git diff argument> <2: quiet | 1: show git's stderr> — one form of the diff, at most
# INPUT_MAX_BYTES + 1 bytes of it, on stdout. Status 0 when git succeeded or printed past the ceiling (SIGPIPE
# from head: refused by size); 1 when git failed and printed nothing (try the other form); 2 when it failed
# part-way (said). The bytes go through a file so git's own status is readable; its own traps remove that
# file — the change under review — as the run's are not armed yet. A trapped signal's 128+N is refused.
_ar_diff_form() (
  local tmp="" n rc=0
  trap 'rm -f -- "$tmp"; exit 129' HUP
  trap 'rm -f -- "$tmp"; exit 130' INT
  trap 'rm -f -- "$tmp"; exit 143' TERM
  trap 'rm -f -- "$tmp"; exit 131' QUIT
  tmp="$(mktemp 2>/dev/null)" || { echo "ERROR: --diff: no temp file for the diff — refusing to review it" >&2; exit 2; }
  if [[ "$2" -eq 2 ]]; then git diff "$1" 2>/dev/null | head -c $(( INPUT_MAX_BYTES + 1 )) > "$tmp" || rc=$?
  else git diff "$1" | head -c $(( INPUT_MAX_BYTES + 1 )) > "$tmp" || rc=$?; fi
  n="$(wc -c < "$tmp" | tr -d ' ')"
  if [[ "$rc" -ne 0 && "${n:-0}" -le "$INPUT_MAX_BYTES" ]]; then
    rm -f -- "$tmp"
    [[ "${n:-0}" -gt 0 ]] || exit 1
    echo "ERROR: git diff $1 failed (exit $rc) after printing part of the diff — refusing to review part of a change." >&2
    exit 2
  fi
  cat -- "$tmp"; rm -f -- "$tmp"
  exit 0
)

# collect_files_input — --files mode. Runs in THIS shell, not in `$(…)`, because it has two outputs: INPUT,
# and COLLECTED_BLOBS — the git blob id of each file's bytes AS THEY WENT INTO INPUT, one per line, which is
# what write_artifact records as reviewed. Not FILE_LIST (what was ASKED for: a path can pass the guard above
# and still fail to read here), and not the file hashed again when the review ends: the checkout stays live
# for the minutes a review takes, and an edit made meanwhile would be recorded as reviewed bytes no provider
# saw. The id is taken only when an artifact was asked for (one git process per file).
COLLECTED_BLOBS=""
collect_files_input() {
  local f abs_path body oid
  INPUT=""; COLLECTED_BLOBS=""
  while IFS= read -r f || [[ -n "$f" ]]; do
    [[ -z "$f" ]] && continue
    # The earlier guard reports unusable paths; no stub is review material.
    [[ ! -d "$f" && -r "$f" ]] || continue
    # Resolve to absolute path from CWD (not from temp/cache dirs)
    if [[ -f "$f" ]]; then
      abs_path=$(cd "$(dirname "$f")" 2>/dev/null && pwd)/$(basename "$f")
    else
      abs_path="$f"
    fi
    # Read BEFORE the header goes out. A file that passed the guard can still fail now (removed or made
    # unreadable since, an I/O error); its header used to go out anyway, followed by a "(file not found)"
    # stub that reached the providers as review material. The trailing `x` carries the file's own
    # trailing newlines through the command substitution.
    if ! body="$(head -c $(( INPUT_MAX_BYTES + 1 )) -- "$abs_path" 2>/dev/null && printf x)"; then
      echo "WARN: $f could not be read when the review input was collected — NOT reviewed" >&2
      continue
    fi
    # Show basename in header to prevent providers from reading stale cached paths
    body="${body%x}"
    INPUT+="=== FILE: $(basename "$abs_path") ==="$'\n'"$body"$'\n'
    # Over the ceiling already: the rest would only be read to be refused. Flagged here, not left to the
    # length check in ar_collect_input: the trailing newlines stripped below could bring it back under.
    if [[ "$(LC_ALL=C; printf '%s' "${#INPUT}")" -gt "$INPUT_MAX_BYTES" ]]; then INPUT_OVER=1; break; fi
    # A counted mode always writes a proof (ar_check_pass_cap gives an artifact-less pass a default one, decided
    # only after this collection), so its blobs are taken whether or not --artifact was passed.
    if [[ -n "$ARTIFACT_PATH" ]] || _ar_pass_counted_mode; then
      # These exact bytes, under the path's own attributes (--path: the clean filters `git add` applies, so
      # the id matches what the pre-commit gate sees staged). A file whose bytes a shell variable cannot hold
      # (a NUL) gets an id that matches no blob of it — the gate then refuses it, which is the safe side.
      if oid="$(printf '%s' "$body" | git hash-object --stdin --path="$abs_path" 2>/dev/null)" && [[ -n "$oid" ]]; then
        COLLECTED_BLOBS+="$oid"$'\n'
      else
        echo "WARN: $f — its blob id could not be taken; the artifact will not record it as reviewed" >&2
      fi
    fi
  done <<< "$FILE_LIST"
  # Byte for byte what `INPUT=$(collect_input)` gave — by one command substitution, which drops every trailing
  # newline in one pass (a loop is quadratic in them). Over the ceiling, it is refused.
  [[ "$INPUT_OVER" -eq 1 ]] || INPUT="$(printf '%s' "$INPUT")"
}

# ar_collect_input — INPUT from stdin, the diff, the files or the blind-audit prompt; an empty one exits 2.
ar_collect_input() {
INPUT_MAX_BYTES="$(ar_env_int ZUVO_ADV_MAX_INPUT_BYTES "$MAX_INPUT_BYTES_DEFAULT" 1)"
INPUT_OVER=0   # 1 once the input is known to be over INPUT_MAX_BYTES, decided before anything strips it
# Doctor mode needs no review input (it sends its own probe prompt) — skipping
# collect_input also avoids the 10s stdin wait on a bare `adversarial-review --doctor`.
  if [[ "$DOCTOR" == "true" || "$LIST_PROVIDERS" == "true" ]]; then
    INPUT="(no review input needed)"
elif [[ "$REVIEW_MODE" == blind-audit ]]; then
  INPUT="$BA_PROMPT"   # built above from --production/--test; stdin is never read in this mode
elif [[ "$INPUT_MODE" == files ]]; then
  collect_files_input
else
  # Status 3: only part of the input was read (collect_input said why); nothing partial is reviewed. The
  # trailing `x` keeps trailing newlines through `$( )`, so the ceiling is measured on the bytes that ARRIVED.
  _ci_rc=0; INPUT=$(collect_input; _ci_s=$?; printf x; exit "$_ci_s") || _ci_rc=$?
  [[ "$_ci_rc" -ne 3 ]] || exit 2
  INPUT="${INPUT%x}"
  [[ "$(LC_ALL=C; printf '%s' "${#INPUT}")" -le "$INPUT_MAX_BYTES" ]] || INPUT_OVER=1
  # Then byte for byte what `INPUT=$(collect_input)` gave, in one pass (see the end of collect_files_input).
  [[ "$INPUT_OVER" -eq 1 ]] || INPUT="$(printf '%s' "$INPUT")"
fi

# Over the ceiling: refused, never reviewed in part (bytes, whatever the locale counts as a character).
if [[ "$INPUT_OVER" -eq 1 || "$(LC_ALL=C; printf '%s' "${#INPUT}")" -gt "$INPUT_MAX_BYTES" ]]; then
  echo "ERROR: the review input is over ZUVO_ADV_MAX_INPUT_BYTES=${INPUT_MAX_BYTES} bytes — refusing to hold and send it whole; review it in parts (--files on a subset, or a narrower --diff)." >&2
  exit 2
fi
# Whitespace-only counts as no input: a piped diff that matched nothing is often a bare newline.
if [[ -z "$INPUT" || ! "$INPUT" =~ [^[:space:]] ]]; then
  echo "ERROR: No input provided. Pipe a diff or use --diff/--files." >&2
  exit 2
fi
return 0
}

# ar_set_input_cap — MAX_CHARS — the per-mode input cap and its ZUVO_ADV_MAX_CHARS override.
ar_set_input_cap() {
# Chunk/truncate boundary for oversized input (SIGPIPE-safe, line boundary).
#
# THE OLD REASON WAS "to avoid token limits" AND IT IS NO LONGER TRUE. 30,000 chars is ~8k
# tokens; every lane in the current set holds far more (gpt-oss-120b 131k, qwen and deepseek
# 1M, glm-5.3-flash 1.3M, Gemini 1M+). Anyone reading that comment now concludes the cap is
# obsolete. What actually keeps it is different, and measured over 66,622 successful provider
# calls in ~/.zuvo/adversarial.log:
#
#   input size     runs    findings/run   CRITICAL/run   findings per 10k chars
#   0-5k          12,738       1.34           0.27            10.65
#   5-15k         14,676       4.50           0.99             4.60
#   15-25k        18,828       4.59           0.65             2.24
#   25-30k        17,112       4.56           0.62             1.66
#   >30k           3,268       4.40           0.77             1.30
#
# A reviewer returns roughly a FIXED-SIZE answer — ~4.5 findings — however much you give it.
# Doubling the input does not double the findings, it dilutes them. So splitting is not a way
# around a context limit; it is a way to buy more ANSWERS: five chunks yield ~22 findings where
# one big call yields ~4.5. (Observational, not causal: large ranges may carry less novel logic
# per kilobyte, and this column counts findings, not judged-real ones.)
#
# Two hard constraints back it up. The panel is bounded by its SMALLEST-context member, not its
# largest. And the lane ceiling (PROVIDER_TIMEOUT, 300s) is already below qwen's 336s average at
# ~30k input: a bigger payload only cuts off more lanes, which is how the openrouter lane collected
# four timeouts and got benched.
#
# ZUVO_ADV_MAX_CHARS overrides it, which is what makes "is 30,000 the right number?" an
# experiment rather than an opinion.
MAX_CHARS=30000
chunked_doc_mode && MAX_CHARS=50000
MAX_CHARS="$(ar_env_int ZUVO_ADV_MAX_CHARS "$MAX_CHARS" 2000)"   # under 2000 a chunk is all note
# --mode blind-audit sends both files WHOLE (its byte gates decided above): no cap, chunking or truncation.
if [[ "$REVIEW_MODE" == blind-audit ]]; then MAX_CHARS=$AR_NUM_CAP; fi
return 0
}

# ─── A short report, reviewed with the files it cites (--with-cited-files) ──────────────────────────────────
#
# A narrowed re-audit (shared/includes/test-quality-gate.md step 4) is a few lines long: under the report minimum it
# exits 5 and no provider sees it, so the pass was recorded as skipped. The report's own claims ("Q7 fails at
# src/a.test.ts:42") are about files, and a reviewer who has those files has material to check them against.
# So the files the report names are appended, as REFERENCE material under their own header, and the minimum is then
# measured on report + context (ar_check_material, less the words of the driver's own headers). Only what a reviewer
# may safely be sent is added:
#   * a path from the repository root (or a path:line / path:a-b form of one); a path that resolves OUTSIDE the root
#     is ignored, and a symlink — the file or any directory above it — whose target leaves the root is refused;
#   * not a directory, not empty or binary, not under .git/, not the report itself (--files; a report piped on stdin has no path to compare), not a key/credential file name;
#   * at most CITED_FILES_MAX files, and only what fits the mode's own input cap (MAX_CHARS, less the chunk-note
#     headroom): a file is added whole or not at all, never cut mid-way.
# The cited files are context, not the thing under review: they are never recorded as reviewed_blob=. The artifact
# lists them as context_file=. Not for a code diff (exit 2): there the diff IS the material.
CITED_FILES_MAX=20
CITED_FILES=""            # repo-relative paths appended, one per line (the artifact's context_file= lines)
CITED_SCAFFOLD_WORDS=0    # words of the headers this phase added: ar_check_material does not count them
# Matched against the lowercased repo-relative path. A name list, so it errs wide: a file whose name says secret/credential/
# password/token, key and certificate stores, dot-env and rc files, cloud/ssh/kube config directories, terraform state
# and variables. A file git ignores (a local, untracked config) and one whose content holds a private key or an AWS
# key id are skipped as well: the name list cannot know every secret's name.
CITED_SECRET_RE='(^|/)(\.env|\.npmrc$|\.netrc$|\.pgpass$|\.pypirc$|\.htpasswd$|\.git-credentials$|\.vault-token$|auth\.json$|kubeconfig$|id_(rsa|dsa|ecdsa|ed25519))|\.env$|secret|credential|passw(or)?d|token|service.?account|\.(pem|key|p8|p12|pfx|keystore|jks|kdbx|gpg|asc|tfvars|tfstate(\.backup)?)$|(^|/)\.(aws|ssh|gnupg|kube|docker)/'

# _ar_dir_of <path> — its directory: `.` for a bare name, `/` for a top-level one.
_ar_dir_of() { case "$1" in */*) printf '%s' "${1%/*}"; [[ -n "${1%/*}" ]] || printf '/' ;; *) printf '.' ;; esac; }

# _ar_phys_path <path> — <path> with every symlink resolved (the file's own and those of its directories), absolute;
# status 1 when it cannot be resolved (a loop, a dangling link). Builtins plus readlink, so it runs on a stock Mac.
_ar_phys_path() {
  local p="$1" n=0 t d
  while [[ -L "$p" ]]; do
    n=$((n + 1)); [[ "$n" -le 40 ]] || return 1
    t="$(readlink -- "$p")" || return 1
    case "$t" in /*) p="$t" ;; *) p="$(_ar_dir_of "$p")/$t" ;; esac
  done
  d="$(CDPATH='' cd -P -- "$(_ar_dir_of "$p")" 2>/dev/null && pwd -P)" || return 1
  printf '%s/%s' "${d%/}" "${p##*/}"
}

# ar_append_cited_files — see above. Runs after ar_set_input_cap (it needs MAX_CHARS) and before the minimum is checked.
ar_append_cited_files() {
[[ "$WITH_CITED_FILES" == true ]] || return 0
[[ "$DOCTOR" != true && "$LIST_PROVIDERS" != true && -z "${ZUVO_ADV_CHUNK:-}" ]] || return 0
if [[ ! "$REVIEW_MODE" =~ ^(audit|tests)$ || "$INPUT_MODE" == diff ]]; then
  echo "ERROR: --with-cited-files reviews a REPORT with the files it cites: use it with --mode audit or --mode tests and --files/stdin (got --mode $REVIEW_MODE, input from $INPUT_MODE)." >&2
  exit 2
fi
local root tokens tok cand phys rel lower seen="" report_phys="" f sz len used budget section hdr body
local added=0 outside=0 escaped=0 over=0 skipped=0 prefix
prefix=$'\n\n'"=== CONTEXT FILES CITED BY THE REPORT — reference material for checking its claims; the report above is what is under review ==="$'\n'
# The git top level only: ar_repo_root falls back to the current directory outside a repository, which would make
# `$HOME` the "repository" whose files may be sent to the providers.
root="$(git rev-parse --show-toplevel 2>/dev/null)" && root="$(CDPATH='' cd -P -- "$root" 2>/dev/null && pwd -P)" || root=""
if [[ -z "$root" ]]; then echo "  NOTE: --with-cited-files: not inside a git repository — nothing was appended" >&2; return 0; fi
if [[ "$INPUT_MODE" == files ]]; then
  while IFS= read -r f; do
    [[ -n "$f" && -f "$f" ]] || continue
    phys="$(_ar_phys_path "$f")" && report_phys="$report_phys$phys"$'\n'
  done <<< "$FILE_LIST"
fi
budget=$(( MAX_CHARS - CHUNK_NOTE_HEADROOM_CHARS - ${#INPUT} - ${#prefix} ))
tokens="$(printf '%s\n' "$INPUT" | LC_ALL=C grep -oE '[A-Za-z0-9_@./+-]+\.[A-Za-z0-9]{1,10}(:[0-9]+(-[0-9]+)?)?' \
  | sed 's/:[0-9][0-9-]*$//; s|^\./||' | awk '!seen[$0]++ && ++n <= 2000')" || tokens=""
used=0
while IFS= read -r tok; do
  [[ -n "$tok" ]] || continue
  case "$tok" in
    # An absolute path may spell the root through a symlink (/tmp → /private/tmp): compare it resolved.
    /*) [[ -f "$tok" ]] || continue; cand="$(_ar_phys_path "$tok")" || { skipped=$((skipped + 1)); continue; } ;;
    *) cand="$root/$tok" ;;
  esac
  [[ -f "$cand" ]] || continue                       # no such file, or a directory
  # Outside by its own spelling: an absolute path elsewhere, or any `..` (not normalised: a `..` that stays inside
  # is dropped too — cite the plain path).
  case "$cand" in "$root"/*) ;; *) outside=$((outside + 1)); continue ;; esac
  case "$cand" in */../*|*/..) outside=$((outside + 1)); continue ;; esac
  if ! phys="$(_ar_phys_path "$cand")"; then skipped=$((skipped + 1)); continue; fi
  case "$phys" in
    "$root"/*) ;;
    *) escaped=$((escaped + 1)); echo "  WARN: --with-cited-files: $tok is a symlink (or sits under one) that leaves the repository — refused" >&2; continue ;;
  esac
  rel="${phys#"$root"/}"
  lower="$(printf '%s' "$rel" | LC_ALL=C tr 'A-Z' 'a-z')"
  case "$rel" in .git|.git/*|*/.git|*/.git/*) skipped=$((skipped + 1)); continue ;; esac
  if [[ "$lower" =~ $CITED_SECRET_RE ]]; then skipped=$((skipped + 1)); continue; fi
  if git -C "$root" check-ignore -q -- "$rel" 2>/dev/null; then skipped=$((skipped + 1)); continue; fi
  if LC_ALL=C grep -qE -- '-----BEGIN [A-Z ]*PRIVATE KEY-----|AKIA[0-9A-Z]{16}' "$phys" 2>/dev/null; then skipped=$((skipped + 1)); continue; fi
  case $'\n'"$report_phys$seen" in *$'\n'"$phys"$'\n'*) continue ;; esac   # the report itself, or already added
  seen="$seen$phys"$'\n'
  [[ "$added" -lt "$CITED_FILES_MAX" ]] || { over=$((over + 1)); continue; }
  grep -qI . "$phys" 2>/dev/null || { skipped=$((skipped + 1)); continue; }          # empty or binary
  sz="$(wc -c < "$phys" | tr -d ' ')" || { skipped=$((skipped + 1)); continue; }
  hdr="=== CONTEXT FILE: $rel ==="
  len=$(( ${#hdr} + sz + 2 ))
  if [[ $(( used + len )) -gt "$budget" ]]; then over=$((over + 1)); continue; fi
  body="$(head -c "$sz" -- "$phys" 2>/dev/null && printf x)" || { skipped=$((skipped + 1)); continue; }
  section="$hdr"$'\n'"${body%x}"$'\n'
  [[ "$added" -gt 0 ]] || { INPUT+="$prefix"; CITED_SCAFFOLD_WORDS=$(( CITED_SCAFFOLD_WORDS + $(printf '%s' "$prefix" | wc -w | tr -d ' ') )); }
  INPUT+="$section"
  CITED_SCAFFOLD_WORDS=$(( CITED_SCAFFOLD_WORDS + $(printf '%s' "$hdr" | wc -w | tr -d ' ') ))
  used=$(( used + len ))
  CITED_FILES="${CITED_FILES:+$CITED_FILES$'\n'}$rel"
  added=$((added + 1))
done <<< "$tokens"
echo "  NOTE: --with-cited-files: appended $added cited file(s)$([[ "$added" -eq 0 ]] || printf ' (%s chars)' "$used")${CITED_FILES:+: $(printf '%s' "$CITED_FILES" | tr '\n' ' ')}" >&2
if [[ $((outside + escaped + over + skipped)) -gt 0 ]]; then
  echo "  NOTE: --with-cited-files: not appended — $outside outside the repository, $escaped escaping symlink(s), $over over the file/size cap, $skipped unreadable, binary, empty or secret-named" >&2
fi
return 0
}

# ar_set_chunk_boundary — where oversized input is split: file headers for diffs, h2+ headings for documents.
ar_set_chunk_boundary() {
# ─── Auto-chunk oversized input at FILE boundaries (2026-08-01) ───────────────
# 32% of all runs on record hit MAX_CHARS (2,214 of 6,920 in ~/.zuvo/adversarial.log;
# 45% in June) and until the truncation WARN landed the overflow was cut SILENTLY —
# one 543KB range dropped the file holding five CRITICALs from three providers.
# Chunking was caller folklore rediscovered per run; now the script owns it: split
# the input at file boundaries, re-invoke ITSELF once per chunk (ZUVO_ADV_CHUNK is
# the recursion guard — a child never chunks again), merge outputs and exit codes.
# A diff section bigger than the chunk budget is split again at its `@@` hunks, and a
# single hunk bigger than the budget at its lines, into sub-hunks with recomputed headers
# (2026-10-20: a NEW file over the cap is one hunk, and was cut on every retry).
# Truncation remains only for: input with no boundary, hunk or line to cut at, a section
# that cannot be split (a --files section) or a single ADDED line bigger than the cap (the
# child's truncate path, loud WARN), or an explicit --no-chunk / ZUVO_ADV_NO_CHUNK=1. A deleted
# file, a removed or a context line over it is shortened first (ar_omit_oversized_content).
#
# 2026-08-03 — document modes were chunk-EXEMPT until now, on the reasoning that a
# spec/plan is "one artifact, no file boundaries to cut at". That reasoning was
# wrong, and it was expensive: a plan has `### Task 7:` per task and a spec has
# `## `, which are boundaries every bit as real as `diff --git`. Measured over
# ~/.zuvo/adversarial.log (47,912 rows): 264 of 1,601 plan/spec/audit/migrate runs
# hit the 50K cap and were SILENTLY CUT — ~16% of every plan review ever run judged
# roughly 60% of the plan it was asked to review, and the reviewer had no way to
# know which 40% it never saw. Chunking these needs no new machinery; it only ever
# needed the right boundary regex.
#
# Boundary by input shape, not by mode name:
#   docs  -> `^##+ ` (h2+). Deliberately NOT `^#+ `: a plan is full of fenced bash
#            whose `# comment` lines would otherwise split it into confetti. The
#            h1 title is also skipped — there is exactly one and it is not a
#            section boundary.
#   diffs -> the file headers, unchanged.
_ck_boundary_re="$FILE_HEADER_RE"
_ck_fence=0
if chunked_doc_mode; then
  _ck_boundary_re='^##+ '
  _ck_fence=1   # ignore headings inside ``` / ~~~ blocks (see the awk below)
fi
_chunk_headers=0
_chunk_hunks=0
return 0
}

# The material/minimum check runs HERE, before the chunk splitter below, so the PARENT validates
# the payload it was actually given, not the parts ar_chunk_input would cut it into: a
# payload with nothing to judge was first cut into parts, and each part was then measured instead
# of the whole. Found by the second adversarial pass on this branch.

# ─── Nothing to judge? Say so — do NOT exit 0 ─────────────────────────────────
#
# Every branch below used to `exit 0`, and a caller cannot tell that apart from a completed clean
# review: it records coverage, ticks "adversarial review ran", and writes an artifact whose proof
# no provider ever produced. Three live instances were found in one pass (2026-09-18):
#   * a pass-2/3 payload from skills/review/SKILL.md:774,779 — `echo "PRIOR FINDINGS: …"` plus a
#     `git diff` that came back EMPTY. Non-whitespace, so the guard above lets it through; the
#     providers get a sentence of metadata and answer "0 findings", and `REVIEW BY:` lands in the
#     proof the push gate reads;
#   * the tail chunk of a split plan (skills/plan/SKILL.md:454-461) — below the 3-task minimum
#     purely because it is the LAST PART of a long document;
#   * the short re-audit report from shared/includes/test-quality-gate.md:45, while test-audit
#     ticks "adversarial review ran".
# So: exit 5, a code that means "not reviewed", and never silently succeed.
#
# A CHUNK CHILD IS EXEMPT. The parent validated the whole payload before splitting it, so a part
# is not a short document — applying the per-mode minimum to parts is precisely how the tail of a
# long plan went unreviewed while the Review Trail recorded it as covered.

# $2, when given, is the machine-checkable record of WHY nothing was reviewed — `<code> key=value …`, e.g.
# `below-min-words words=120 min=500`. It goes to stderr as `REVIEW SKIPPED: <$2>` and, when an artifact was asked
# for, into it (_ar_write_skip_record): a caller recording `adversarial: below-min-words` can then cite the file the
# DRIVER wrote instead of attesting to it itself. A chunk child writes none (its parent owns the artifact).
_no_material() {   # $1 = reason, $2 = skip record (optional)
  echo "Adversarial review: NO REVIEWABLE MATERIAL — $1." >&2
  echo "  Nothing was sent to any provider. This is NOT a completed review: do not record coverage," >&2
  echo "  do not tick an adversarial gate, and do not treat an absent finding as a clean result." >&2
  [[ -z "${_NM_HINT:-}" ]] || echo "  HINT: $_NM_HINT" >&2
  if [[ -n "${2:-}" ]]; then
    echo "REVIEW SKIPPED: $2" >&2
    [[ -n "${ZUVO_ADV_CHUNK:-}" ]] || _ar_write_skip_record "$1" "$2"
  fi
  exit 5
}

# _ar_write_skip_record <reason> <record> — the artifact of a run that reviewed nothing: write_artifact's own
# format with `status=no_material`, `REVIEW SKIPPED: <record>` and NO `REVIEW BY:` / `reviewed_blob=` line (nothing
# was reviewed, so no gate may read it as a proof of review). Best effort: an unwritable path warns, exit 5 stands.
_ar_write_skip_record() {
  [[ -n "$ARTIFACT_PATH" && "$DRY_RUN" != true && "$CHUNK_PLAN" != true ]] || return 0   # a plan or dry run writes no artifact
  # An artifact that already holds a pass (`REVIEW BY:` lines: the proof of an earlier review under the same path) must
  # not keep it. The push gate counts `REVIEW BY:` anywhere in the file, so a skip record appended to it would leave
  # the OLD reviewers standing as proof for the NEW content this run refused to review. The old file is moved aside
  # (kept as evidence, but no longer at the path the gate reads) and the skip record starts a fresh artifact. A skip
  # record never appends: it is the whole artifact of a run that reviewed nothing, so --append-artifact is ignored.
  # The old proof is never deleted: when it cannot be moved it is copied aside and truncated in place, and when even
  # that fails the warning says the stale proof may STILL STAND: the skip record write that follows replaces the file in
  # place when the file itself is writable, and when it is not, the old lines remain and must not be cited for this run.
  APPEND_ARTIFACT=false
  if [[ -s "$ARTIFACT_PATH" ]] && LC_ALL=C grep -q 'REVIEW BY:' "$ARTIFACT_PATH" 2>/dev/null; then
    local _ar_old
    _ar_old="${ARTIFACT_PATH}.superseded-$(date -u +%Y%m%dT%H%M%SZ).$$.${RANDOM}"
    if mv -n -- "$ARTIFACT_PATH" "$_ar_old" 2>/dev/null && [[ ! -e "$ARTIFACT_PATH" ]]; then
      echo "  NOTE: the earlier proof at $ARTIFACT_PATH was moved to $_ar_old (a skipped run must not leave its REVIEW BY: lines valid for new content)" >&2
    elif cp -p -- "$ARTIFACT_PATH" "$_ar_old" 2>/dev/null && : > "$ARTIFACT_PATH" 2>/dev/null; then
      echo "  NOTE: the earlier proof at $ARTIFACT_PATH was copied to $_ar_old and the path truncated (a skipped run must not leave its REVIEW BY: lines valid for new content)" >&2
    else
      echo "  WARN: could not move the earlier proof at $ARTIFACT_PATH aside (a copy may exist at $_ar_old); if the skip record below cannot overwrite it, its REVIEW BY: lines STILL STAND at that path and must not be cited for this run" >&2
    fi
  fi
  REVIEW_SKIPPED="$2"; FINAL_STATUS=no_material
  PROVIDERS_USED=""; PROVIDER_COUNT=0; ATTEMPTED_COUNT=0; PROVIDER_OUTCOMES=none; COLLECTED_BLOBS=""
  TOTAL_FINDINGS=0; CRITICAL_COUNT=0; WARNING_COUNT=0; INFO_COUNT=0; COUNT_STATUS=unavailable
  write_artifact "$ARTIFACT_PATH" "Adversarial review: NO REVIEWABLE MATERIAL — $1." \
    || echo "  WARN: the skip record could not be written to $ARTIFACT_PATH" >&2
  return 0
}

# ar_check_material — nothing to judge exits 5 before anything is sent (a chunk child skips only the length minimums).
ar_check_material() {
# `--doctor` and `--list-providers` never review anything by design — they set INPUT to a
# placeholder far above. Running the material check on them made both exit 5, i.e. the change
# broke the two commands used to diagnose the reviewer. Caught by the test below, not by reading.
# Is this process a CHILD CHUNK the parent dispatched? Only a `k/n` with n>=2 counts: a genuine
# split has at least two parts, so the trivial forgery `ZUVO_ADV_CHUNK=1/1` buys nothing.
#
# The exemption is deliberately NARROW — it covers ONLY the per-mode length minimums, never the
# code-material check below. The first cut exempted both, which made this env var a bypass any
# caller could type for the correctness gate itself: `ZUVO_ADV_CHUNK=1/1 adversarial-review
# --mode code` on an empty payload would have sailed through the very check this commit adds.
# An escape an agent can type is not an escape, it is the hole (see the repo's own
# no-agent-typable-bypass rule). Length minimums are a COST heuristic — forging one wastes
# provider budget on a short document and cannot manufacture false coverage — so they stay
# exempt for parts of a split document, which is what the exemption was for.
_is_chunk_child=false
# The part count through ar_decimal, the one normaliser for a number reaching [[ -ge ]] (`08` is 8, not octal).
if [[ "${ZUVO_ADV_CHUNK:-}" =~ ^[0-9]+/([0-9]+)$ ]] && [[ "$(ar_decimal "${BASH_REMATCH[1]}" 0 999999999)" -ge 2 ]]; then
  _is_chunk_child=true
fi

if [[ "$DOCTOR" != "true" && "$LIST_PROVIDERS" != "true" && "$REVIEW_MODE" != blind-audit ]]; then
  if [[ "$REVIEW_MODE" =~ ^(spec|article)$ ]]; then
    word_count=$(printf '%s' "$INPUT" | wc -w | tr -d ' ')
    [[ "$_is_chunk_child" == "false" && "$word_count" -lt $MIN_DOC_WORDS ]] && _no_material "$REVIEW_MODE too short (${word_count} words, minimum $MIN_DOC_WORDS)" "below-min-words words=$word_count min=$MIN_DOC_WORDS"
  elif [[ "$REVIEW_MODE" == "plan" ]]; then
    task_count=$(printf '%s' "$INPUT" | grep -c '^### Task' || true)
    [[ "$_is_chunk_child" == "false" && "$task_count" -lt $MIN_PLAN_TASKS ]] && _no_material "plan too short (${task_count} tasks, minimum $MIN_PLAN_TASKS)" "below-min-tasks tasks=$task_count min=$MIN_PLAN_TASKS"
  elif [[ "$REVIEW_MODE" =~ ^(audit|tests)$ ]]; then
    # Report + the files it cites (--with-cited-files), less the words of the headers the driver put around them.
    word_count=$(( $(printf '%s' "$INPUT" | wc -w | tr -d ' ') - CITED_SCAFFOLD_WORDS ))
    if [[ "$_is_chunk_child" == "false" && "$word_count" -lt $MIN_REPORT_WORDS ]]; then
      [[ "$WITH_CITED_FILES" == true ]] || _NM_HINT="a report that cites files can be reviewed together with them: --with-cited-files"
      _no_material "report too short (${word_count} words, minimum $MIN_REPORT_WORDS)" "below-min-words words=$word_count min=$MIN_REPORT_WORDS"
    fi
  else
    # Code-ish modes. Material = a diff header, a hunk header, or a `=== FILE:` section from
    # --files — the three shapes every caller in this repo actually produces. Applies to chunk
    # children too: a chunk of a diff still contains hunks, so nothing legitimate is rejected.
    #
    # `<<<` and NOT `printf … | grep -q`. Under `set -o pipefail` that pipeline returns 141 on a
    # large input, because grep -q exits at the first match and printf dies of SIGPIPE — so `!`
    # fired and a REAL diff was declared empty. Reproduced on a 200k-line diff: the guard against
    # reviewing nothing would have blocked exactly the biggest reviews. Found by the adversarial
    # pass on this very commit.
    #
    # `[+-]` is NOT a marker here. It matched a markdown bullet (`- item`), so ordinary prose
    # counted as code and the guard passed payloads with no code at all — the false negative that
    # mirrors the false positive above.
    if ! grep -qE '^(diff --git |@@ |=== FILE: )' <<< "$INPUT"; then
      _no_material "no diff hunks and no '=== FILE:' sections — pipe a diff or use --files (payload was ${#INPUT} chars)" "no-material reason=no-diff-hunks"
    fi
  fi
fi
return 0
}

# ─── Content no part can hold (2026-10-24, RD-5751) ───────────────────────────
#
# The hunk split cuts at LINE boundaries, so one line longer than the chunk budget still cannot be split: the
# part holding it was truncated and the run exited 4 — on every retry, for as long as the change existed. The
# case that hit it deleted a generated baseline that was ONE JSON line of 185,649 chars; the truncate path then
# sent 486 chars of that part, i.e. nothing of the file at all. What happens now depends on which side of the
# change the content is on:
#
#   * a DELETED file holding a line no part can hold is rendered as its diff header plus one
#     `=== OMITTED (zuvo-omit #N): deleted file … ===` line, the way `git diff -D` shows a deletion — the
#     content of a file being removed is not code anyone ships. Only then: a deleted file of ordinary lines,
#     however big, is split at its lines like any other and reviewed whole — that is how a review catches
#     deleted tests.
#   * a REMOVED (`-`) or CONTEXT (` `) line no part can hold, in any other file, keeps its first
#     OMIT_LINE_HEAD_BYTES bytes and an explicit `[line truncated (zuvo-omit #N): …]` tail — still one line, so
#     the hunk's line counts stay right. Neither side is code the change adds.
#   * an ADDED (`+`) line no part can hold in a test FIXTURE (OMIT_DATA_FILE_RE: a data file under a fixture
#     directory) is cut the same way: no reviewer can judge a megabyte of values, a truncated part would block
#     the change on every retry, and it is recorded in the proof. The directory matters as much as the
#     extension: on the extension alone, naming a shipped payload `x.json` would be enough to get it through.
#   * an ADDED line over the cap in any other file is left as it is: its part is truncated and the run exits 4.
#     Shortening it and exiting 0 would let a minified or generated payload into the tree with a green review
#     of 200 bytes of it — the one outcome this driver exists to prevent. It is named on stderr and in the proof.
#
# "No part can hold" is _ck_split_hunks' own rule: the line, its file header and trailer and 200 bytes for a
# sub-hunk header are over the chunk budget. Nothing is omitted from an input under MAX_CHARS, which is sent whole.
# Every omission is recorded: a NOTE on stderr, an `input_omitted=` line in the proof (each chunk's proof names
# the omissions in its own part, found by the `(zuvo-omit #N)` key its stand-in line carries), and
# `input_omitted` in a --json result (in each of `results[]` when chunked); an added line over the cap, an
# `input_unsplittable=` line. The coverage gate is not involved: a deleted file is covered by an artifact whose
# `files:` header lists it (pipeline-gate-lib.sh), never by the bytes the reviewer saw.
OMIT_LINE_HEAD_BYTES=200
OMIT_DATA_FILE_RE='(^|/)(__fixtures__|fixtures|testdata|test-data)/(.*/)?[^/]*\\.(json|jsonl|ndjson|csv|tsv)$'   # against the lowercased path
INPUT_OMITTED=""        # one note per line: content left out of the input, the run proceeding
INPUT_UNSPLITTABLE=""   # one note per line: an added line over the cap (its part is truncated, exit 4)
_OMIT_NOTES=""          # kind<US>note<US>the stand-in key (zuvo-omit #N)<US>diff section number

# _ck_omit_oversized <budget> <cap> <notes> — stdin, a diff, to stdout with the content above replaced; one line
# per omission written to <notes>. A removed or context line, or an added line of a fixture, is over when it,
# its section's file header and trailer and 200 bytes are over <budget> (no hunk part can hold it); any other
# added line is named when it and its file header and trailer are over <cap> (the part holding it is truncated).
# A comparison among print/printf arguments stands in parentheses: macOS awk rejects a bare one, and the whole pass with it.
_ck_omit_oversized() {
  LC_ALL=C awk -v budget="$1" -v cap="$2" -v notes="$3" -v head="$OMIT_LINE_HEAD_BYTES" -v hdr="$SUBHUNK_HEADER_BYTES" -v datafile="$OMIT_DATA_FILE_RE" -v us=$'\037' '
    function emitnote(kind, text, key) { printf "%s%s%s%s%s%s%d\n", kind, us, text, us, key, us, section > notes }
    # cuthead(s, n) — the first n bytes of s, never ending inside a UTF-8 sequence.
    function cuthead(s, n,   c) {
      if (length(s) <= n) return s
      while (n > 0) { c = substr(s, n + 1, 1); if (c < "\200" || c > "\277") break; n-- }
      return substr(s, 1, n)
    }
    # over(i) — line i of the section cannot be held by any hunk part (the split rule above); fx = the
    # section file header and trailer bytes, set by flush (a global: an awk local is not visible to a function it calls).
    function over(i) { return length(S[i]) + fx + hdr > budget }
    function nextkey() { return sprintf("(zuvo-omit #%d)", ++nk) }
    function flush(   i, del, big, eb, nl, nb, c, len, key, hd, o, ab, oo, nn, data, what) {
      if (n == 0) return
      if (!indiff || h0 == 0) { for (i = 1; i <= n; i++) print S[i]; n = 0; return }
      fx = 0; del = 0; big = 0; data = (tolower(path) ~ datafile)
      for (i = 1; i <= n; i++) {
        if (i < h0 || (ts && i >= ts)) fx += length(S[i]) + 1
        if (i < h0 && S[i] ~ /^deleted file mode /) del = 1
      }
      if (del) for (i = h0; i <= (ts ? ts - 1 : n); i++) if (substr(S[i], 1, 1) == "-" && over(i)) big = 1
      if (big) {
        nl = 0; nb = 0
        for (i = h0; i <= (ts ? ts - 1 : n); i++) if (substr(S[i], 1, 1) == "-") { nl++; nb += length(S[i]) - 1 }
        key = nextkey()
        for (i = 1; i < h0; i++) print S[i]
        printf "=== OMITTED %s: deleted file %s: %d line%s, %d bytes — content omitted: a line over the chunk cap (%d bytes). The deletion itself is under review: judge whether removing it is intended and whether anything still refers to it ===\n", key, path, nl, (nl == 1 ? "" : "s"), nb, budget
        # Empty lines closing the body are separators (or the trailing newlines of the input): they stay.
        for (eb = (ts ? ts - 1 : n); eb >= h0 && S[eb] == ""; eb--) ;
        for (i = eb + 1; i <= (ts ? ts - 1 : n); i++) print S[i]
        if (ts) for (i = ts; i <= n; i++) print S[i]
        emitnote("omitted", sprintf("deleted file %s: %d line%s, %d bytes — content omitted: a line over the chunk cap", path, nl, (nl == 1 ? "" : "s"), nb), key)
        n = 0; return
      }
      for (i = 1; i <= n; i++) {
        if (i < h0 || (ts && i >= ts)) { print S[i]; continue }
        if (S[i] ~ /^@@ /) {
          if (match(S[i], /^@@ -[0-9]+(,[0-9]+)? \+[0-9]+/)) {
            split(substr(S[i], 5, RLENGTH - 4), ab, " ")
            split(ab[1], o, ","); oo = o[1] + 0; nn = substr(ab[2], 2) + 0
          } else { oo = 0; nn = 0 }
          print S[i]; continue
        }
        c = substr(S[i], 1, 1); len = length(S[i]) - 1
        if ((c == "-" || c == " " || (c == "+" && data)) && over(i)) {
          key = nextkey(); hd = cuthead(substr(S[i], 2), head)
          what = (c == "-" ? "removed content, not added by this change" : c == " " ? "unchanged context content, not added by this change" : "added fixture content, not reviewed")
          printf "%s%s … [line truncated %s: %d of %d bytes omitted, over the chunk cap; %s]\n", c, hd, key, len - length(hd), len, what
          emitnote("omitted", sprintf("%s: %s line %d of %d bytes cut to its first %d — content omitted: over the chunk cap", path, (c == "-" ? "removed" : c == " " ? "context" : "added fixture"), (c == "+" ? nn : oo), len, length(hd)), key)
        } else {
          if (c == "+" && length(S[i]) + 1 + fx > cap)
            emitnote("unsplittable", sprintf("%s: added line %d of %d bytes is over the chunk cap and cannot be split — NOT omitted: the part holding it is truncated and the run exits 4", path, nn, len), "")
          print S[i]
        }
        if (c == "-" || c == " ") oo++
        if (c == "+" || c == " ") nn++
      }
      n = 0
    }
    # Git quotes paths as C strings and can put a separator tab after an unquoted path.
    # Keep Git escapes for control bytes so the path stays printable in omission notes.
    function setpath(p,   i, c, oct, decoded, escaped_control) {
      sub(/\t$/, "", p)
      path = ""
      if (p ~ /^".*"$/) {
        for (i = 2; i < length(p); i++) {
          c = substr(p, i, 1)
          if (c == "\\") {
            c = substr(p, ++i, 1)
            if (i >= length(p)) return
            if (c ~ /^[abfnrtv]$/) { escaped_control = 1; continue }
            if (c != "\\" && c != "\"") {
              oct = substr(p, i, 3)
              if (oct !~ /^[0-3][0-7][0-7]$/) return
              c = sprintf("%c", 64 * substr(oct, 1, 1) + 8 * substr(oct, 2, 1) + substr(oct, 3, 1))
              i += 2
            }
          }
          decoded = decoded c
        }
        p = (escaped_control || decoded ~ /[[:cntrl:]]/) ? substr(p, 2, length(p) - 2) : decoded
      }
      sub(/^[ab]\//, "", p)
      if (p !~ /[[:cntrl:]]/) path = p
    }
    /^(diff --git |=== FILE: )/ {
      flush(); indiff = ($0 ~ /^diff --git /); section += indiff; h0 = 0; ts = 0; st = 0; path = ""
    }
    { S[++n] = $0 }
    indiff && st < 2 && /^=== CONTEXT: / { st = 2; ts = n }
    indiff && st == 0 && /^@@ / { st = 1; h0 = n }
    indiff && st == 0 && /^--- "?a\// { setpath(substr($0, 5)) }
    indiff && st == 0 && /^\+\+\+ "?b\// { setpath(substr($0, 5)) }
    END { flush() }'
}

# _ck_omit_failed <why> — the pass did not run: the input goes on as it was. Said on stderr AND kept as an
# unsplittable note, so the proof and the --json result of a run that then cuts a part name the cause.
_ck_omit_failed() {
  local note="the pass that omits content over the chunk cap failed ($1) — nothing was omitted, the input goes on unchanged: a part still over the cap is truncated and the run exits 4"
  INPUT_UNSPLITTABLE="${INPUT_UNSPLITTABLE:+$INPUT_UNSPLITTABLE$'\n'}$note"
  echo "  WARN: $note" >&2
}

# ar_omit_oversized_content — the rules above, applied to a diff input before it is chunked or truncated. A chunk
# child omits nothing itself (its parent did, and its part fits): it takes the notes for its own part from
# ZUVO_ADV_INPUT_OMITTED. An added line over the cap is named in the parent's proof (input_unsplittable=), and the
# part holding it is cut, so that part's own proof carries input_truncated=true and the run exits 4.
ar_omit_oversized_content() {
VERIFIED_REMOVALS=""    # all omissions matched the original patch and independently compared blobs
[[ "$REVIEW_MODE" =~ $AR_DOC_MODES || "$REVIEW_MODE" == blind-audit ]] && return 0
local budget=$((MAX_CHARS - CHUNK_NOTE_HEADROOM_CHARS)) nf out kept rc=0 kind rest note us=$'\037' line child=false
if [[ "${ZUVO_ADV_CHUNK:-}" =~ ^[0-9]+/([0-9]+)$ ]] && [[ "$(ar_decimal "${BASH_REMATCH[1]}" 0 999999999)" -ge 2 ]]; then
  child=true
  INPUT_OMITTED="${ZUVO_ADV_INPUT_OMITTED:-}"
fi
# Only an input that will be chunked or cut: under MAX_CHARS it is sent whole, every byte of it.
[[ ${#INPUT} -gt $MAX_CHARS ]] || return 0
nf=$(mktemp "${TMPDIR:-/tmp}/zuvo-adv-omit.XXXXXX")
out=$(mktemp "${TMPDIR:-/tmp}/zuvo-adv-omit-in.XXXXXX")
if [[ -z "$nf" || -z "$out" ]]; then
  [[ -z "$nf" ]] || rm -f "$nf"
  [[ -z "$out" ]] || rm -f "$out"
  _ck_omit_failed "no temp file"
  return 0
fi
# A pass that fails partway (awk killed, disk full) changes nothing: its output may be a prefix of the input, and
# replacing INPUT with it would send less than the change with no truncation recorded. The cut path decides then.
printf '%s\n' "$INPUT" | _ck_omit_oversized "$budget" "$MAX_CHARS" "$nf" > "$out" || rc=$?
if [[ "$rc" -ne 0 ]]; then
  rm -f "$out" "$nf"
  _ck_omit_failed "awk exit $rc"
  return 0
fi
_OMIT_NOTES="$(cat "$nf")"
if grep -q "^omitted$us" "$nf"; then
  # The sentinel keeps the input's own trailing newlines (as ar_collect_input does); the one printf added goes.
  if ! kept="$(cat "$out" && printf x)"; then
    rm -f "$out" "$nf"; _OMIT_NOTES=""
    _ck_omit_failed "its output could not be read"
    return 0
  fi
fi
rm -f "$out" "$nf"
while IFS= read -r line; do
  [[ -n "$line" ]] || continue
  kind="${line%%"$us"*}"; rest="${line#*"$us"}"; note="${rest%%"$us"*}"
  if [[ "$kind" == omitted ]]; then
    INPUT_OMITTED="${INPUT_OMITTED:+$INPUT_OMITTED$'\n'}$note"
  else
    INPUT_UNSPLITTABLE="${INPUT_UNSPLITTABLE:+$INPUT_UNSPLITTABLE$'\n'}$note"
  fi
  # A child's notes reach stderr through its parent, which printed them already.
  [[ "$child" == true ]] || echo "NOTE: input ${kind}: $note" >&2
done <<< "$_OMIT_NOTES"
if [[ -n "${INPUT_OMITTED:-}" && "$child" == false && -n "${REMOVED_LINE_RECORD:-}" &&
      -n "${ARTIFACT_PATH:-}" && -z "${CITED_FILES:-}" && -z "$INPUT_UNSPLITTABLE" && "$INPUT_MODE" != files ]]; then
  # Reconstruct the post-images from the original hunks before replacing the removed lines.
  local records section_blobs
  if section_blobs="$(_review_patch_blobs --sections 2>/dev/null)" &&
      records="$(printf '%s\n' "$INPUT" | python3 "$AR_SCRIPT_DIR/lib/compare-removed-json.py" \
      patch "$REMOVED_LINE_RECORD" "$_OMIT_NOTES" "$section_blobs")"; then
    VERIFIED_REMOVALS="$records"
    COLLECTED_BLOBS="$(cut -f2 <<< "$section_blobs")"
  else
    echo "NOTE: removed-line evidence could not be verified — no blob coverage" >&2
  fi
fi
if [[ -n "${kept:-}" ]]; then
  INPUT="${kept%x}"; INPUT="${INPUT%$'\n'}"
fi
return 0
}

# _ck_part_omissions <chunk> — the omission notes whose stand-in line, found by its key `(zuvo-omit #N)`, is in
# <chunk>, one per line. The key is numbered per run, so two identical omitted lines in different parts are each
# credited to their own part; it is matched only in a stand-in line's own shape, anchored to its fixed tail, in
# the byte locale (the kept head may hold bytes that are not UTF-8).
_ck_part_omissions() {
  local line kind rest note key num us=$'\037' out=""
  [[ -n "$_OMIT_NOTES" ]] || return 0
  while IFS= read -r line; do
    kind="${line%%"$us"*}"; rest="${line#*"$us"}"; note="${rest%%"$us"*}"
    rest="${rest#*"$us"}"; key="${rest%%"$us"*}"
    [[ "$kind" == omitted && "$key" =~ ^\(zuvo-omit\ \#([0-9]+)\)$ ]] || continue
    num="${BASH_REMATCH[1]}"
    if LC_ALL=C grep -qE -- "^(=== OMITTED \(zuvo-omit #${num}\): deleted file |[-+ ].* … \[line truncated \(zuvo-omit #${num}\): [0-9]+ of [0-9]+ bytes omitted, over the chunk cap; ((removed|unchanged context) content, not added by this change|added fixture content, not reviewed)\]$)" "$1"; then
      out="${out:+$out$'\n'}$note"
    fi
  done <<< "$_OMIT_NOTES"
  printf '%s' "$out"
}

# ar_chunk_input — input over the cap with 2+ boundaries (or 2+ diff hunks): review it chunk by chunk in child
# runs, then exit with the merged result.
ar_chunk_input() {
if _ck_should_chunk; then
  _ck_dir=$(mktemp -d "${TMPDIR:-/tmp}/zuvo-adv-chunks.XXXXXX")
  # Each chunk's review is a child run, started in the background (several at once), so an INT or TERM
  # reaches these traps at once and stops EVERY running child (their traps stop their lanes) before the chunk
  # dir is removed. `jobs -p` rather than the saved pids: a signal can land between `… &` and `pids[i]=$!`
  # (bash runs a trap between two commands), and the child just started is a job all the same.
  _ck_stop() {
    local p ps
    ps="$(jobs -p 2>/dev/null)"
    [[ -n "$ps" ]] || return 0
    for p in $ps; do kill -TERM "$p" 2>/dev/null || true; done
    for p in $ps; do wait "$p" 2>/dev/null || true; done
  }
  # _ck_merge_artifacts — the parts' own artifacts (art-<i>) into --artifact, in part order: the first
  # replaces the file unless the caller asked to append, every later one goes in as an APPENDED PASS — the
  # layout the sequential children produced, so gates counting `REVIEW BY:` lines read it unchanged. Under
  # the artifact's lock (another run may append to the same file); a merge that cannot land is kept beside it.
  _ck_merge_artifacts() {
    local j part first=1 lk=0 merged="$_ck_dir/art-merged"
    : > "$merged" || return 1
    # The parts merged among themselves first, so a merge that cannot land still has one file to keep
    # beside the artifact — the chunk dir, where the parts live, is removed when this run exits.
    for (( j = 1; j <= _ck_i; j++ )); do
      part="$_ck_dir/art-${j}"
      [[ -s "$part" ]] || continue
      if [[ "$first" -eq 1 ]]; then cat "$part" >> "$merged"; first=0
      else { printf '\n=== APPENDED PASS %s ===\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"; cat "$part"; } >> "$merged"; fi
    done
    [[ "$first" -eq 0 ]] || return 0   # no part wrote an artifact: each said why on its own stderr
    _ar_lock "$ARTIFACT_PATH.lock" "$(ar_env_int ZUVO_ARTIFACT_LOCK_WAIT 30 1)" || lk=$?
    if [[ "$lk" -ne 0 ]]; then
      _ar_keep_pass "$ARTIFACT_PATH" "$merged" "could not be locked"
      return 1
    fi
    if [[ "$_ck_ok" -eq "$_ck_n" && ( -z "${INPUT_OMITTED:-}" || -n "$VERIFIED_REMOVALS" ) && -s "$_ck_dir/full-scope" ]]; then
      # Only the complete set covers a file split across parts. Put the group
      # evidence in the first header while keeping each part's own input ID.
      if ! { { head -n 4 "$merged" && cat "$_ck_dir/full-scope" && tail -n +5 "$merged"; } > "$merged.all" &&
             mv -f "$merged.all" "$merged"; }; then
        _ar_unlock "$ARTIFACT_PATH.lock"; return 1
      fi
    fi
    if [[ "$APPEND_ARTIFACT" == true && -s "$ARTIFACT_PATH" ]]; then
      if ! { { cat "$ARTIFACT_PATH" && printf '\n=== APPENDED PASS %s ===\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
               && cat "$merged"; } > "$merged.all" && mv -f "$merged.all" "$merged"; }; then
        _ar_keep_pass "$ARTIFACT_PATH" "$merged" "could not be read and appended to"
        _ar_unlock "$ARTIFACT_PATH.lock"; return 1
      fi
    fi
    # Staged beside the artifact first: the chunk dir may be on another filesystem, where mv is not atomic.
    if ! { cp -f "$merged" "$ARTIFACT_PATH.merge.$$" 2>/dev/null && mv -f "$ARTIFACT_PATH.merge.$$" "$ARTIFACT_PATH" 2>/dev/null; }; then
      rm -f "$ARTIFACT_PATH.merge.$$" 2>/dev/null
      _ar_keep_pass "$ARTIFACT_PATH" "$merged" "could not be replaced"
      _ar_unlock "$ARTIFACT_PATH.lock"; return 1
    fi
    _ar_unlock "$ARTIFACT_PATH.lock"
  }
  trap 'rm -rf "$_ck_dir"' EXIT
  trap '_ck_stop; exit 130' INT
  trap '_ck_stop; exit 143' TERM

  _ck_pack_input

  _ck_bnd_label="file boundaries"
  [[ "$_ck_nsplit" -eq 0 ]] || _ck_bnd_label="file boundaries, ${_ck_nsplit} oversized file(s) also at hunk boundaries"
  [[ "$_ck_fence" -eq 1 ]] && _ck_bnd_label="section headings (h2+, outside code fences)"
  echo "CHUNKED INPUT: ${#INPUT} chars > ${MAX_CHARS} cap -> ${_ck_n} chunks at ${_ck_bnd_label} (no truncation)" >&2

  if [[ "$DRY_RUN" == "true" ]]; then
    echo "=== DRY RUN — chunk plan ===" >&2
    for _ck in "$_ck_dir"/chunk-*; do
      # Count with the SAME boundary the split used — hardcoding the diff regex
      # here reported "files: 0" for every document chunk, which reads as "this
      # chunk is empty" in the one output a caller uses to sanity-check the plan.
      _ck_units=$(_ck_count_units "$_ck")
      echo "  $(basename "$_ck"): $(wc -c < "$_ck" | tr -d ' ') chars, $([[ "$_ck_fence" -eq 1 ]] && echo sections || echo files): ${_ck_units}" >&2
    done
    exit 0
  fi

  if [[ -n "$ARTIFACT_PATH" ]]; then
    if [[ -z "$VERIFIED_REMOVALS" && -z "${CITED_FILES:-}" && "$INPUT_MODE" != files && "$INPUT" == *"diff --git "* ]]; then
      COLLECTED_BLOBS="$(_review_patch_blobs 2>/dev/null)" || COLLECTED_BLOBS=""
    fi
    {
      printf 'review_group_oid=%s\n' "$(printf '%s\n' "$INPUT" | git hash-object --stdin 2>/dev/null || echo unavailable)"
      printf '%s\n' "$COLLECTED_BLOBS" | sed '/^$/d; s/^/reviewed_blob=/'
      [[ -z "$VERIFIED_REMOVALS" ]] || printf '%s\n' "$VERIFIED_REMOVALS" | sed 's/^/removed_line_record=/'
    } > "$_ck_dir/full-scope"
  fi

  # Rebuild the child invocation from parsed state (never forward raw "$@" — the
  # input flags must not leak; each child reads its chunk on stdin).
  _ck_base_args=()
  case "$MULTI_MODE" in
    multi)  _ck_base_args+=(--multi) ;;
    single) _ck_base_args+=(--single) ;;
    rotate) _ck_base_args+=(--rotate) ;;
  esac
  [[ -n "$PROVIDER" ]]         && _ck_base_args+=(--provider "$PROVIDER")
  # One flag PER excluded provider — EXCLUDE_PROVIDER is a set. Passing it as a single
  # arg would hand the child a provider literally named "codex gemini", matching nothing.
  # `set -f` is NOT cosmetic here: an unquoted split does pathname expansion as well as
  # word-splitting, and --exclude takes arbitrary CLI text. With files named `codexAAA`/
  # `codexZZZ` in CWD, `--exclude 'codex*'` expanded to those filenames and `codex-5.3`
  # survived the filter — the named provider was NOT excluded, silently defeating the
  # host self-review guard this mechanism exists to enforce (verified 2026-08-11).
  # Arrays would be the other fix, but macOS ships bash 3.2 where `"${arr[@]}"` on an
  # empty array aborts under this script's `set -u`.
  set -f; for _xp in $EXCLUDE_PROVIDER; do _ck_base_args+=(--exclude "$_xp"); done; set +f
  [[ -n "$EXCLUDE_LAST" ]]     && _ck_base_args+=(--exclude-last "$EXCLUDE_LAST")
  [[ -n "$REVIEW_MODE" ]]      && _ck_base_args+=(--mode "$REVIEW_MODE")
  [[ "$OUTPUT_FORMAT" == "json" ]] && _ck_base_args+=(--json)
  if [[ -n "$KNOWN_FINDINGS" ]]; then
    while IFS= read -r _kf; do
      [[ -n "$_kf" ]] && _ck_base_args+=(--known-finding "$_kf")
    done <<< "$KNOWN_FINDINGS"
  fi

  # ZUVO_RUN_DEADLINE, when set, bounds the WHOLE chunked run: each part gets what is left of it, and a part
  # left less than LANE_MIN_RETRY_SECONDS is not started (never judged: exit 4). Unset, each part has its own.
  _ck_deadline=""
  if [[ -n "${ZUVO_RUN_DEADLINE:-}" ]]; then
    _ck_deadline="$(ar_decimal "$ZUVO_RUN_DEADLINE" "" "$AR_NUM_CAP")"
    [[ "${_ck_deadline:-0}" -gt 0 ]] || _ck_deadline=""
  fi
  _ck_t0=$SECONDS
  _ck_rc=0; _ck_ok=0; _ck_fail=0; _ck_cut=0; _ck_nomat=0; _ck_late=0; _ck_i=0
  # Parts start as soon as ANY slot frees and are collected in part order. Each writes its OWN artifact: a
  # shared --artifact races, and part 1 (which replaces the file) finishing last would erase the others.
  _ck_par="$(ar_env_int ZUVO_ADV_CHUNK_PARALLEL 3 1)"
  _ck_pids=(); _ck_next=1
  # One review, one strike: the parts run side by side, so one account hiccup failed all three in the same
  # second and the ledger read three consecutive failures — a 6 h bench for claude (2026-10-17, RD-1340,
  # twice; the same parts passed in 60-165 s an hour later). The parts share this group, and the ledger
  # counts at most one failure per lane per group. Minted here for every chunked review, never taken from
  # the caller: a static group would hide every later failure of a dead lane.
  _ck_strike="chunks-$$-$(date +%s)-$RANDOM"
  _ck_interrupted() {
    echo "CHUNKED: interrupted at chunk ${1}/${_ck_n}" >&2
    _ck_stop
    exit "$2"
  }
  _ck_check_interrupt() {
    local at signal
    if [[ -f "$_ck_dir/interrupted" ]] && read -r at signal < "$_ck_dir/interrupted"; then
      _ck_interrupted "$at" "$signal"
    fi
  }
  # _ck_collect — wait for the oldest uncollected part, print it, count its exit code.
  _ck_collect() {
    local j=$_ck_next p="${_ck_pids[$_ck_next]:-}" crc=0
    _ck_next=$((_ck_next + 1))
    [[ -n "$p" ]] || return 0   # not started (deadline): already counted
    # A younger part can be interrupted after the final dispatch. Waiting
    # directly on the oldest PID would leave its provider running to timeout.
    while [[ "$j" -lt "$_ck_i" && ! -f "$_ck_dir/rc-${j}" ]] && kill -0 "$p" 2>/dev/null; do
      _ck_check_interrupt
      sleep 0.1
    done
    _ck_check_interrupt
    # Bash can forget a completed job during dispatch. Reap it if possible, then read its own status.
    wait "$p" 2>/dev/null || crc=$?
    _ck_pids[$j]=""
    if [[ -f "$_ck_dir/rc-${j}" ]]; then
      IFS= read -r crc < "$_ck_dir/rc-${j}" || crc=2
    elif [[ "$crc" -ne 130 && "$crc" -ne 143 ]]; then
      echo "  [chunk ${j}/${_ck_n}] no exit status recorded (wait exit ${crc})" >&2
      crc=2
    fi
    sed "s|^|  [chunk ${j}/${_ck_n}] |" "$_ck_dir/err-${j}" >&2 || true
    if [[ "$crc" -eq 130 || "$crc" -eq 143 ]]; then
      _ck_interrupted "$j" "$crc"
    fi
    # rc 5 (no material) is neither ok nor a failure: it means that part was never judged. It is
    # counted on its own so the CHUNKED line cannot imply coverage, and it does NOT become the
    # aggregate — one empty tail part must not mask the real verdict of the parts that WERE
    # reviewed, and must not report them as unreviewed either.
    if [[ "$crc" -eq 5 ]]; then
      _ck_nomat=$((_ck_nomat + 1))
    elif [[ "$crc" -eq 0 ]]; then
      _ck_ok=$((_ck_ok + 1))
    elif [[ "$crc" -eq 4 ]]; then
      # Reviewed with part of its input cut: not a failure. Its 4 is the aggregate unless a part FAILED.
      _ck_cut=$((_ck_cut + 1))
    else
      _ck_fail=$((_ck_fail + 1))
      [[ "$crc" -gt "$_ck_rc" ]] && _ck_rc=$crc
    fi
    if [[ "$OUTPUT_FORMAT" != "json" ]]; then
      printf '=== ADVERSARIAL CHUNK %d/%d ===\n' "$j" "$_ck_n"
      [[ ! -f "$_ck_dir/out-${j}" ]] || cat "$_ck_dir/out-${j}"
      printf '\n'
    fi
  }
  # _ck_running — how many started parts are still running (`jobs -r` drops a part the moment it ends;
  # `kill -0` would not, as an unreaped child still has its pid). bash 3.2 has no `wait -n`.
  _ck_running() {
    local run p j c=0
    run=" $(jobs -rp 2>/dev/null | tr '\n' ' ')"
    for (( j = 1; j <= _ck_i; j++ )); do
      p="${_ck_pids[$j]:-}"
      [[ -n "$p" && "$run" == *" $p "* ]] && c=$((c + 1))
    done
    echo "$c"
  }
  for _ck in "$_ck_dir"/chunk-*; do
    _ck_i=$((_ck_i + 1))
    while [[ "$(_ck_running)" -ge "$_ck_par" ]]; do sleep 1; done
    # Output is collected in order, but cancellation cannot wait behind a busy older
    # part. A wrapper publishes its interruption before it gives its slot back.
    _ck_check_interrupt
    _ck_pids[$_ck_i]=""
    _ck_env=()
    if [[ -n "$_ck_deadline" ]]; then
      _ck_left=$(( _ck_deadline - (SECONDS - _ck_t0) ))
      if [[ "$_ck_left" -lt "$LANE_MIN_RETRY_SECONDS" ]]; then
        _ck_late=$((_ck_late + 1))
        printf '{"chunk": %d, "status": "not_started", "reviewed": false}\n' "$_ck_i" > "$_ck_dir/out-${_ck_i}"
        echo "  [chunk ${_ck_i}/${_ck_n}] not started — ${_ck_left}s left of ZUVO_RUN_DEADLINE=${_ck_deadline}" >&2
        continue
      fi
      _ck_env=("ZUVO_RUN_DEADLINE=$_ck_left")
    fi
    _ck_args=("${_ck_base_args[@]}")
    _ck_note=$(_ck_build_chunk_note "$_ck_fence" "$_ck_i" "$_ck_n" "$_ck_dir/cnote-${_ck##*/chunk-}")
    _ck_args+=(--context "${CONTEXT_HINT:+$CONTEXT_HINT }${_ck_note}")
    [[ -z "$ARTIFACT_PATH" ]] || _ck_args+=(--artifact "$_ck_dir/art-${_ck_i}")
    # The omissions in THIS part (ar_omit_oversized_content), for its proof — always set, so a caller's own
    # ZUVO_ADV_INPUT_OMITTED never reaches a part.
    _ck_env+=("ZUVO_ADV_INPUT_OMITTED=$(_ck_part_omissions "$_ck")")
    (
      # The parent stops this wrapper. Forward TERM to the review so it can stop its lanes.
      trap '_ck_stop; exit 143' TERM
      env ${_ck_env[@]+"${_ck_env[@]}"} ZUVO_ADV_STRIKE_GROUP="$_ck_strike" ZUVO_ADV_CHUNK="${_ck_i}/${_ck_n}" "$0" "${_ck_args[@]}" \
        < "$_ck" > "$_ck_dir/out-${_ck_i}" 2> "$_ck_dir/err-${_ck_i}" &
      _ck_part_rc=0
      wait "$!" || _ck_part_rc=$?
      if [[ "$_ck_part_rc" -eq 130 || "$_ck_part_rc" -eq 143 ]]; then
        printf '%s %s\n' "$_ck_i" "$_ck_part_rc" > "$_ck_dir/interrupt-${_ck_i}" &&
          mv -- "$_ck_dir/interrupt-${_ck_i}" "$_ck_dir/interrupted"
      fi
      printf '%s\n' "$_ck_part_rc" > "$_ck_dir/rc-${_ck_i}.tmp" &&
        mv -- "$_ck_dir/rc-${_ck_i}.tmp" "$_ck_dir/rc-${_ck_i}"
    ) &
    _ck_pids[$_ck_i]=$!
  done
  while [[ "$_ck_next" -le "$_ck_i" ]]; do _ck_collect; done
  # A default proof (AR_AUTO_PROOF, no --artifact) that cannot be written warns: the parts' reviews still stand.
  if [[ -n "$ARTIFACT_PATH" ]] && ! _ck_merge_artifacts; then
    [[ "${AR_AUTO_PROOF:-}" == 1 ]] || exit 2
    echo "  WARN: this pass's proof could not be merged into $ARTIFACT_PATH (unwritable, or a part left no artifact) — the parts' reviews stand, but no proof of them exists there" >&2
  fi
  # The aggregate: a part that FAILED (1, 2, 3, 124, 125 — no review of it at all) outranks a part reviewed
  # with its input cut (4): "completed over truncated input" must not hide a failed part.
  [[ "$_ck_fail" -gt 0 || "$_ck_cut" -eq 0 ]] || _ck_rc=4

  if [[ "$OUTPUT_FORMAT" == "json" ]]; then
    # One wrapper object; callers detect .chunked to iterate .results[].
    if command -v jq >/dev/null 2>&1; then
      # A no-material chunk writes no out-file, so `results` would silently be SHORTER than
      # `chunks` and a machine consumer comparing lengths could only infer that something was
      # missing — never which part. Emit an explicit placeholder for those indices instead.
      for _ck_j in $(seq 1 "$_ck_n"); do
        [[ -s "$_ck_dir/out-${_ck_j}" ]] || printf '{"chunk": %d, "status": "no_material", "reviewed": false}\n' "$_ck_j" > "$_ck_dir/out-${_ck_j}"
      done
      jq -s --argjson n "$_ck_n" '{chunked: true, chunks: $n, results: .}' \
        "$_ck_dir"/out-* 2>/dev/null || cat "$_ck_dir"/out-*
    else
      cat "$_ck_dir"/out-*
    fi
  fi
  # All parts empty => the whole run judged nothing, so the run itself is exit 5.
  # (A part reviewed with its input cut WAS reviewed: with one of those, this is partial coverage below.)
  if [[ "$_ck_nomat" -gt 0 && "$_ck_ok" -eq 0 && "$_ck_fail" -eq 0 && "$_ck_cut" -eq 0 ]]; then
    echo "CHUNKED: ${_ck_n} chunks — NONE carried reviewable material. Nothing was reviewed." >&2
    exit 5
  fi
  # MIXED: some parts reviewed, at least one never judged. The first cut exited 0 here so that one
  # empty tail could not mask the verdict of the parts that WERE reviewed — but a caller reads 0 as
  # "the whole range was reviewed", which is the same false coverage this commit exists to remove,
  # just at the aggregate level. Exit 4 already means exactly this ("review completed, part of the
  # input reached no provider") and every caller's table tells it not to report the review complete.
  if [[ $(( _ck_nomat + _ck_late )) -gt 0 && "$_ck_rc" -eq 0 ]]; then
    echo "CHUNKED: ${_ck_n} chunks — ${_ck_ok} reviewed, $(( _ck_nomat + _ck_late )) never judged ($_ck_nomat with no material, $_ck_late not started). Partial coverage: exit 4." >&2
    exit 4
  fi
  # Each count only when it is not zero (`${n:+…}` tests non-EMPTY, and "0" is not empty).
  _ck_sum="${_ck_ok} ok, ${_ck_fail} failed"
  [[ "$_ck_cut" -eq 0 ]] || _ck_sum="$_ck_sum, $_ck_cut reviewed with input cut"
  [[ "$_ck_nomat" -eq 0 ]] || _ck_sum="$_ck_sum, $_ck_nomat with no material (NOT reviewed)"
  [[ "$_ck_late" -eq 0 ]] || _ck_sum="$_ck_sum, $_ck_late not started (ZUVO_RUN_DEADLINE spent; NOT reviewed)"
  echo "CHUNKED: ${_ck_n} chunks — ${_ck_sum}. Aggregate exit: ${_ck_rc}." >&2
  exit "$_ck_rc"
fi
return 0
}

# ar_truncate_input — input still over the cap: cut it back to a whole-file boundary and name what was left out.
ar_truncate_input() {
ORIG_CHARS=${#INPUT}
INPUT_TRUNCATED=false
if [[ ${#INPUT} -gt $MAX_CHARS ]]; then
  INPUT_TRUNCATED=true
  FULL_INPUT="$INPUT"
  # Pure-bash substring: CHARACTER-indexed, consistent with the ${#INPUT}/${FULL_INPUT:offset}
  # arithmetic below (head -c cuts BYTES — a multibyte char at the boundary skewed the omitted-
  # content offset and could split a UTF-8 sequence).
  INPUT="${INPUT:0:$MAX_CHARS}"
  # Trim to last complete line
  INPUT="${INPUT%$'\n'*}"
  # …then back to the last complete FILE boundary. A cut mid-file hands the reviewer a partial
  # implementation that reads as broken code — it reports the missing half as the defect, and the
  # real findings never get budget. Only applied when at least one whole file survives the trim:
  # for a single file larger than the cap there is no boundary to fall back to, and half of one
  # file still beats none. `|| true` for the same pipefail reason as the manifest below.
  _last_hdr=$(printf '%s\n' "$INPUT" | grep -n -E "$FILE_HEADER_RE" | tail -1 | cut -d: -f1) || _last_hdr=""
  _hdr_count=$(printf '%s\n' "$INPUT" | { grep -c -E "$FILE_HEADER_RE" || true; })
  if [[ -n "$_last_hdr" && "${_hdr_count:-0}" -gt 1 ]]; then
    INPUT=$(printf '%s\n' "$INPUT" | sed -n "1,$((_last_hdr - 1))p")
    echo "  Input trimmed back to a whole-file boundary (dropped the partial trailing file)." >&2
  fi
  # Manifest of files whose content fell past the cutoff, so the reviewer never reports
  # omitted sections as "missing" and the caller can re-run --files on just the omitted set.
  # `|| true` is LOAD-BEARING: with `set -euo pipefail` (the driver's first line of code) a grep that matches nothing
  # exits 1, pipefail propagates it, and the command substitution kills the script HERE —
  # before a single provider is dispatched, with no output. That is the exact shape of a
  # remainder with no file header: one file's diff cut mid-content, i.e. every single-file /
  # single-test input just over MAX_CHARS silently produced NO review at all. The manifest is
  # a diagnostic; failing to build it must never abort the review.
  # awk, not `head`, for the same reason: head exits after its lines, so a long list's next sed write takes
  # SIGPIPE (141) and `set -e` ends the run. awk reads to the end and prints the first OMITTED_FILES_SHOWN.
  OMITTED_FILES=$(printf '%s' "${FULL_INPUT:${#INPUT}}" | { grep -E "$FILE_HEADER_RE" || true; } | sed -E 's#^diff --git a/(.*) b/.*#\1#; s/^=== FILE: (.*) ===$/\1/' | awk -v n="$OMITTED_FILES_SHOWN" 'NR <= n' | tr '\n' ' ')
  unset FULL_INPUT
  INPUT="${INPUT}

... [TRUNCATED — input was ${ORIG_CHARS} chars; only this first portion was sent.${OMITTED_FILES:+ Files NOT included: ${OMITTED_FILES}.} Do NOT report content beyond this point as missing or absent — review only what is present above.]"
  echo "  WARN: input truncated ${ORIG_CHARS} -> ${MAX_CHARS} chars${OMITTED_FILES:+ (omitted: ${OMITTED_FILES})}" >&2
fi
return 0
}

# ─── Tree tamper-check around the providers ───────────────────────────────────
#
# The reviewer lanes run with FULL WRITE ACCESS to the tree being reviewed: the codex lane pins
# `sandbox_mode = "danger-full-access"` + `approval_policy = "never"` (see the isolated CODEX_HOME
# below), and the claude lane passes `--dangerously-skip-permissions`. That is deliberate and
# measured — a sandboxed/prompting lane blocks forever headless and produced "none returned usable
# review output" (field report 2026-07-12) — so the permission is NOT the thing to remove.
#
# KNOWN LIMIT, stated so nobody reads more into it than it delivers: this is a SNAPSHOT
# COMPARISON, so a provider that edits a file and restores it before the run ends leaves no trace.
# Catching that would need filesystem watching for the whole run. The check answers "did the tree
# change under the reviewers", not "did a reviewer ever touch it".
#
# What was missing is the ability to NOTICE. A review is supposed to read code and return text; if
# a provider edits the tree instead, nothing downstream can tell, because the run's only artifacts
# are the findings. The check below is cheap, read-only, and exists so that "the reviewer changed
# my code" is a reported fact rather than a suspicion. It never blocks the review: detection is the
# whole value, and failing a review over a tamper-check bug would be a worse trade.
_TAMPER_BEFORE=""
_TAMPER_HEAD=""
_TAMPER_CAPTURED=0
# Porcelain v2 includes the index OID, but a second edit to a dirty or untracked
# file leaves the entire record unchanged. Hash those bytes too. Keep paths
# unambiguous in the line comparison, including paths with embedded newlines.
_tamper_snapshot() (
  cd "$(git rev-parse --show-toplevel)" || return 1
  git status --porcelain=v2 -z --no-renames --untracked-files=all | python3 -c '
import hashlib, os, stat, sys
for row in sys.stdin.buffer.read().split(b"\0"):
    if not row:
        continue
    path = row.split(b" ", {b"1": 8, b"u": 10}.get(row[:1], 1))[-1]
    digest = hashlib.sha256(row + b"\0")
    try:
        mode = os.lstat(path).st_mode
        if stat.S_ISREG(mode):
            with open(path, "rb") as stream:
                for block in iter(lambda: stream.read(131072), b""):
                    digest.update(block)
        elif stat.S_ISLNK(mode):
            digest.update(os.readlink(path))
    except OSError:
        digest.update(b"unavailable")
    print(digest.hexdigest(), path.hex())
' 2>/dev/null || git status --porcelain --untracked-files=all
)

# A cropped patch retains Git's "index old..new" line. Rebuild the post-image
# from the old blob and the submitted hunks before crediting its full OID.
# Discard all path and mode headers. Git applies only to a private regular file,
# with no inherited checkout, index, config or hooks.
# --sections retains the 1-based position of each successfully reconstructed section.
_review_patch_blobs() {
  printf '%s\n' "$INPUT" | python3 -c '
import os, re, subprocess, sys, tempfile
from pathlib import Path

def post_image(section, directory):
    header, sep, hunks = section.partition(b"\n@@ ")
    ids = re.search(rb"(?m)^index ([0-9a-f]{4,64})\.\.([0-9a-f]{4,64})(?: [0-7]+)?$", header)
    if not sep or not ids or not re.search(rb"(?m)^--- .+\n\+\+\+ (?!/dev/null$).+", header):
        return
    old, new = ids.groups()
    target = Path(directory, "subject")
    with target.open("wb") as base:
        if old.strip(b"0"):
            subprocess.run(["git", "cat-file", "blob", old], stdout=base, check=True)
    patch = b"--- a/subject\n+++ b/subject\n@@ " + hunks
    env = {"PATH": os.environ["PATH"], "HOME": directory, "GIT_CONFIG_NOSYSTEM": "1",
           "GIT_CEILING_DIRECTORIES": os.path.dirname(directory)}
    subprocess.run(["git", "apply", "--no-index", "--include=subject", "--whitespace=nowarn",
                    "--unidiff-zero", "-"], input=patch, cwd=directory, env=env, check=True)
    if target.is_symlink() or not target.is_file():
        return
    with target.open("rb") as result:
        oid = subprocess.check_output(["git", "hash-object", "--stdin"], stdin=result).strip()
    if oid.startswith(new):
        return oid.decode("ascii")

sections = re.split(rb"(?m)^diff --git ", sys.stdin.buffer.read())[1:]
for number, section in enumerate(sections, 1):
    try:
        with tempfile.TemporaryDirectory() as directory:
            oid = post_image(section, directory)
            if oid:
                print("{}\t{}".format(number, oid) if sys.argv[1:] else oid)
    except (OSError, subprocess.CalledProcessError):
        # Missing base (e.g. a shallow clone), malformed or incomplete patch.
        continue
' "$@"
}

_tamper_capture() {
  git rev-parse --git-dir >/dev/null 2>&1 || return 0
  _TAMPER_CAPTURED=1
  _TAMPER_HEAD=$(git rev-parse --verify -q HEAD 2>/dev/null || true)
  _TAMPER_BEFORE=$(_tamper_snapshot 2>/dev/null || true)
  if [[ -z "${VERIFIED_REMOVALS:-}" && -n "${ARTIFACT_PATH:-}" && -z "${ZUVO_ADV_CHUNK:-}" && -z "${CITED_FILES:-}" && "${INPUT_MODE:-}" != files && "${INPUT:-}" == *"diff --git "* ]]; then
    COLLECTED_BLOBS="$(_review_patch_blobs 2>/dev/null)" || COLLECTED_BLOBS=""
  fi
}
# Prints nothing when the tree is untouched. Safe to call more than once.
_TAMPER_DONE=0
_tamper_verify() {
  [[ "$_TAMPER_DONE" -eq 1 ]] && return 0
  _TAMPER_DONE=1
  [[ "$_TAMPER_CAPTURED" -eq 1 ]] || return 0      # nothing was captured => nothing to compare
  git rev-parse --git-dir >/dev/null 2>&1 || return 0
  # An UNBORN HEAD (a repo with no commits — build-review-patch supports that case) leaves
  # _TAMPER_HEAD empty. Returning here on that alone disabled the WORKING-TREE comparison too,
  # even though `git status --porcelain` works perfectly without any commits: the half that
  # actually catches a reviewer editing files was switched off by the half that cannot run.
  local now_head now_status
  now_head=$(git rev-parse --verify -q HEAD 2>/dev/null || true)
  now_status=$(_tamper_snapshot 2>/dev/null || true)
  # Any move counts, including the first commit of an UNBORN branch (empty -> a sha): since HEAD is read
  # with --verify, an unborn HEAD is empty rather than the literal word "HEAD", and requiring a
  # non-empty baseline would have let "edit, then commit" during the review go unseen there.
  if [[ "$now_head" != "$_TAMPER_HEAD" ]]; then
    local _th_from="(unborn)" _th_to="(unborn)"
    [[ -n "$_TAMPER_HEAD" ]] && _th_from="${_TAMPER_HEAD:0:7}"
    [[ -n "$now_head" ]] && _th_to="${now_head:0:7}"
    TAMPER_NOTE="HEAD moved during the review: $_th_from -> $_th_to"
  elif [[ "$now_status" != "$_TAMPER_BEFORE" ]]; then
    # The PATHS whose status line is in one snapshot and not the other, each once (' M' -> 'MM' is one path).
    local n
    n=$(LC_ALL=C awk 'FILENAME == ARGV[1] { if ($0 != "") before[$0] = 1; next }
                      $0 != ""            { now[$0] = 1 }
                      END { for (l in before) if (!(l in now)) p[substr(l, index(l, " ")+1)] = 1
                            for (l in now) if (!(l in before)) p[substr(l, index(l, " ")+1)] = 1
                            for (k in p) c++; print c + 0 }' \
          <(printf '%s\n' "$_TAMPER_BEFORE") <(printf '%s\n' "$now_status") 2>/dev/null) || n="?"
    TAMPER_NOTE="working tree changed during the review (${n} path(s) differ from the pre-review snapshot)"
  else
    return 0
  fi
  echo "WARNING: $TAMPER_NOTE" >&2
  echo "  A review must not modify the tree it reviews. The reviewer lanes run with full write" >&2
  echo "  access, so this is possible; inspect \`git status\` before trusting this run's findings." >&2
  return 0
}
