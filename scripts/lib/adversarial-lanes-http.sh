# shellcheck shell=bash
# adversarial-lanes-http.sh — the HTTP review lanes: codestral, the OpenAI-compatible openrouter body
# (also serving the byteplus lanes) and kimi-api. Keys travel in a umask'd curl config file, never in
# argv; a short body that is an error notice is never a review; a lane with no usable key is `no-key`
# (lane_no_key), never a failure of the lane.
# Sourced by scripts/adversarial-review.sh only; never executed.
#
# Cut from the driver (afd4ed0d, byte for byte then). Linted as part of the whole program:
# tests/hooks/test-adversarial-driver-modules.sh runs shellcheck on the driver with every module inlined.


# chat_payload <file> <model> [<temperature>] [<stream 1|0>] [<extra JSON object>] — the OpenAI-style chat request for
# REVIEW_PROMPT, written by jq into <file> (a file, never argv: a large prompt would hit ARG_MAX). One builder for the
# three HTTP lanes; <extra> is merged in last (a vendor field such as Z.ai's `thinking`).
chat_payload() {
  local extra='{}'
  [[ "${4:-0}" != 1 ]] || extra='{"stream":true,"stream_options":{"include_usage":true}}'
  [[ -z "${5:-}" ]] || extra="$(jq -cn --argjson a "$extra" --argjson b "$5" '$a + $b')" || return 1
  if [[ -n "${3:-}" ]]; then
    printf '%s' "$REVIEW_PROMPT" | jq -Rs --arg m "$2" --argjson t "$3" --argjson x "$extra" \
      '{model:$m, messages:[{role:"user", content:.}], temperature:$t} + $x' > "$1"
  else
    printf '%s' "$REVIEW_PROMPT" | jq -Rs --arg m "$2" --argjson x "$extra" \
      '{model:$m, messages:[{role:"user", content:.}]} + $x' > "$1"
  fi
}

# openrouter_pin_order <model> — the one table of OpenRouter host pins: the endpoints that may serve <model>, in order,
# as a comma list (provider, or provider/quantization[/region] as GET /api/v1/models/<id>/endpoints names them), or
# nothing for an unpinned model. Unpinned, OpenRouter weights calls by price: mimo-v2.6-flash went mostly to the
# cheapest host, which serves it 4-bit (mxfp4), so the lane's measured quality depended on whichever host answered.
# Owner's calls (2026-10-20): mimo on Makora, DeepInfra when Makora does not answer; ling-3.1-flash on Novita only
# (#108). deepseek-v4.1-flash and glm-5.3-flash are the BytePlus lanes' OpenRouter step (_byteplus_or_step), fp8
# endpoints first. minimax-m3.1-flash (openrouter-mini, 2026-10-24): Parasail fp8, GMICloud fp8 when Parasail does not
# answer — the five slowest bench batches per host, wall s median/max, over the 300 s ceiling: parasail/fp8 64/85, 0/5;
# gmicloud/fp8 223/502, 2/5; novita/fp16 330/464, 3/5; minimax 383/509, 3/5 (docs/adversarial-providers.md).
# openrouter_provider_routing sends any pin with `allow_fallbacks: false`.
openrouter_pin_order() {
  case "$1" in
    xiaomi/mimo-v2.6-flash)            echo "makora,deepinfra" ;;
    inclusionai/ling-3.1-flash)        echo "novita" ;;
    minimax/minimax-m3.1-flash)        echo "parasail/fp8,gmicloud/fp8" ;;
    deepseek/deepseek-v4.1-flash-1017) echo "inference-net/fp8,parasail/fp8,atlas-cloud/fp8" ;;
    z-ai/glm-5.3-flash)                echo "baseten/fp8,baseten/fp8/us,wafer/nvfp4" ;;
  esac
}

# chat_tokens <response> — "<prompt> in / <completion> out" from a chat response's usage ("?" when absent).
chat_tokens() {
  printf '%s in / %s out' "$(printf '%s' "$1" | jq -r '.usage.prompt_tokens // "?"' 2>/dev/null)" \
    "$(printf '%s' "$1" | jq -r '.usage.completion_tokens // "?"' 2>/dev/null)"
}

# OR_MIN_ATTEMPT_SECONDS — the least time left of PROVIDER_TIMEOUT worth another OpenRouter/BytePlus request;
# OR_ATTEMPTS — how many requests a transient failure (HTTP 429/5xx, a dropped connection) may take in all.
OR_MIN_ATTEMPT_SECONDS=15
OR_ATTEMPTS=3

# curl_auth_config <file> <lane> <key> [<header>...] — the request's headers as a curl config file (-K):
# never argv, where `-H "Bearer …"` is readable through ps by every process on the host. Owner-only FROM
# CREATION (umask 077 before the redirect): a chmod after the write leaves a window. A key with a quote, a
# backslash or a line break would end the config's quoted string and add a directive of its own: refused as
# no-key (lane_no_key: the configuration's fault, not the lane's), status 1. CURL_AUTH_PREFIX replaces the
# "Authorization: Bearer " prefix for a vendor that takes its key in another header (Anthropic: "x-api-key: ").
curl_auth_config() {
  local file="$1" lane="$2" key="$3" h
  shift 3
  case "$key" in
    *['"\\'$'\n\r']*)
      lane_no_key "$lane" "its key contains a quote, backslash or line break — refusing to build a curl config"
      return 1 ;;
  esac
  ( umask 077
    { printf 'header = "%s%s"\nheader = "Content-Type: application/json"\n' "${CURL_AUTH_PREFIX:-Authorization: Bearer }" "$key"
      for h in "$@"; do printf 'header = "%s"\n' "$h"; done
    } > "$file" )
}

# lane_key_load <file> — the key in <file>, read ONLY when the file is not group/world readable (mode 600 or 400): a
# key that lands in a shared checkout must not be picked up silently. Sets LANE_KEY, or leaves it empty and sets
# LANE_KEY_WHY to the reason; status 1 then. Globals, not stdout: the caller keeps the key out of a subshell's pipe.
lane_key_load() {
  local kf="$1" mode
  LANE_KEY="" LANE_KEY_WHY=""
  if [[ ! -f "$kf" ]]; then
    LANE_KEY_WHY="no key in the environment and no key file $kf"
    return 1
  fi
  # GNU FIRST, and the order is the whole point. On Linux `stat -f` means "filesystem status": it SUCCEEDS on a
  # regular file and prints a multi-line ext2/ext3 report, so the `||` never reached the GNU form and $mode held that
  # blob instead of an octal number. The comparison then failed for a correctly-private key and the lane refused to
  # read it — on every Linux host (farm, CI runners), silently, while the Mac was fine because there `stat -f` is the
  # format flag. BSD has no `-c`, so probing GNU first works on both.
  # Mode is normalised to its last three digits: GNU prints 600, some stats print 0600.
  mode=$(stat -c '%a' "$kf" 2>/dev/null || stat -f '%OLp' "$kf" 2>/dev/null)
  mode="${mode##*[!0-9]}"
  [[ "${#mode}" -gt 3 ]] && mode="${mode: -3}"
  if [[ "$mode" != "600" && "$mode" != "400" ]]; then
    LANE_KEY_WHY="$kf is mode ${mode:-?} — refusing to read a non-private key file"
    return 1
  fi
  LANE_KEY=$(<"$kf")
  [[ -n "$LANE_KEY" ]] || { LANE_KEY_WHY="$kf is empty"; return 1; }
}

# lane_no_key <lane> <where the key would come from> — the lane has no usable API key: said, recorded as the
# outcome `no-key` (a marker the outcome recorder reads, as runner_ready's no-runner), status 1. Not a failure
# of the lane, which never ran: the provider-health ledger must not bench it, and the run must not read as
# "every provider was reached".
lane_no_key() {
  echo "  WARN: $1 has no usable API key ($2) — not run, and not held against the lane" >&2
  # The marker is named after the lane, and a name with a slash never becomes a path (the "nokey_" prefix keeps
  # any other name — codex-5.3's dot included — a plain file in the run's dir).
  if [[ -n "$1" && "$1" != */* && -n "${JSON_TMPDIR:-}" && -d "$JSON_TMPDIR" ]]; then
    : > "$JSON_TMPDIR/nokey_$1" 2>/dev/null || true
  fi
  return 1
}

# lane_not_run <lane> <reason> — a lane deliberately left out for a reason that is not the lane's fault (a
# prepaid plan out of quota, with no fallback): said, and recorded through lane_no_key's marker, so the outcome
# is `no-key` — "not run, not held against the lane" — and the health ledger never benches it. Status 1.
lane_not_run() {
  echo "  WARN: $1 not run — $2 — not held against the lane" >&2
  if [[ -n "$1" && "$1" != */* && -n "${JSON_TMPDIR:-}" && -d "$JSON_TMPDIR" ]]; then
    : > "$JSON_TMPDIR/nokey_$1" 2>/dev/null || true
  fi
  return 1
}

# A spent BytePlus plan (any of its quota windows) answers HTTP 429 AccountQuotaExceeded naming the reset. Asking
# again cannot help before it, so the reset is kept in a HOME-level file that every lane, chunk and run reads.

# byteplus_quota_file — where the reset is kept; status 1 (none) under the test harness unless a test names one,
# so no case writes the machine's ~/.zuvo.
byteplus_quota_file() {
  if [[ -n "${ZUVO_BYTEPLUS_QUOTA_FILE:-}" ]]; then printf '%s\n' "$ZUVO_BYTEPLUS_QUOTA_FILE"
  elif [[ "${ZUVO_ADVERSARIAL_TEST_HARNESS:-0}" == "1" ]]; then return 1
  else printf '%s\n' "${ZUVO_HOME:-$HOME/.zuvo}/byteplus-quota-until"; fi
}

# byteplus_quota_until — the recorded reset epoch, status 0 while it is still ahead; status 1 when there is none,
# it has passed or the file holds anything but a number.
byteplus_quota_until() {
  local f until=""
  f="$(byteplus_quota_file)" || return 1
  [[ -f "$f" ]] || return 1
  { read -r until _ < "$f"; } 2>/dev/null || [[ -n "$until" ]] || return 1
  [[ "$until" =~ ^[0-9]{1,12}$ ]] || return 1
  (( until > $(date +%s) )) || return 1
  printf '%s\n' "$until"
}

# _ar_epoch_text <epoch> — "2026-10-22 15:59Z", for a WARN. GNU date first: BSD has no -d, and GNU's -r reads a file.
_ar_epoch_text() {
  date -u -d "@$1" '+%Y-%m-%d %H:%MZ' 2>/dev/null || date -u -r "$1" '+%Y-%m-%d %H:%MZ' 2>/dev/null || printf '%s\n' "$1"
}

# _byteplus_quota_error <body> — status 0 when the body is the plan's quota refusal.
_byteplus_quota_error() {
  printf '%s' "$1" | jq -e '(.error.code // "") | tostring | test("QuotaExceeded")' >/dev/null 2>&1
}

# _zai_plan_refusal <body> — status 0 when a 429 is the Z.ai plan refusing (spent window, no package, expired,
# model outside the plan, Fair Usage, wrong key type): a retry within the lane's budget cannot change those.
# 1302/1305 (rate limit, overload) stay retryable. Codes: https://docs.z.ai/api-reference/api-code
_zai_plan_refusal() {
  printf '%s' "$1" | jq -e '(.error.code // "") | tostring
    | test("^(1113|1308|1309|1310|1311|1313|1314|1315|1316|1317|1318|1319|1320|1321)$")' >/dev/null 2>&1
}

# _plan_endpoint <lane> <base-url> — the plan (byteplus | zai) a request spends; nothing off those API hosts. A plan
# host on any other path (BytePlus /api/v3, Z.ai /api/paas/v4: metered) WARNs, status 1. Host and path are parsed
# and compared whole, never as substrings (api.xyz.ai is not Z.ai; `/api/v3?from=/api/coding` was once allowed).
# A plan LANE fails closed: anything but https to its own vendor's API host is refused, so its key goes nowhere else.
# The plan a lane needs comes from its route, so every spelling of a plan lane (byteplus-alt, deepseek) is held to it.
# An unknown lane routes to its own name and needs no plan; it never holds a plan key, which dispatch hands out by
# route only (an unknown route gets no client at all).
_plan_endpoint() {
  local lane="$1" url="$2" rest host path="" plan="" want need=""
  # Without the route table a plan lane cannot be told from any other, so no request is allowed at all.
  declare -F lane_route >/dev/null || {
    echo "  WARN: $lane: lane_route is missing (adversarial-providers.sh not loaded) — refusing the plan endpoint" >&2
    return 1
  }
  case "$(lane_route "$lane")" in byteplus) need=byteplus ;; zai) need=zai ;; esac
  case "$url" in *[[:space:][:cntrl:]]*)
    echo "  WARN: $lane base URL holds whitespace or a control character — refusing" >&2; return 1 ;;
  esac
  local port=""
  rest="${url#*://}"; host="${rest%%[/?#]*}"; host="${host##*@}"
  [[ "$host" == *:* ]] && port="${host#*:}"; host="${host%%:*}"
  host="$(printf '%s' "$host" | tr 'A-Z' 'a-z')"; host="${host%.}"
  [[ -z "$port" || "$port" == 443 ]] || host=""   # another port on the host is another service
  case "$host" in
    *[%\\]*) ;;
    ark.*.bytepluses.com|ark.*.volces.com) plan=byteplus want="/api/coding/v3" ;;
    api.z.ai|open.bigmodel.cn)             plan=zai want="/api/coding/paas/v4" ;;
  esac
  if [[ -n "$need" && ( "$plan" != "$need" || "$url" != https://* ) ]]; then
    echo "  WARN: $lane base URL '$url' is not https:// on the $need plan's host — refusing to send the plan key there" >&2
    return 1
  fi
  [[ -n "$plan" ]] || return 0
  rest="${rest%%[?#]*}"
  [[ "$rest" == */* ]] && path="/${rest#*/}"
  path="${path%/}"
  case "$plan:$path" in
    byteplus:/api/coding/v3|byteplus:/api/coding|zai:/api/coding/paas/v4)
      printf '%s\n' "$plan"; return 0 ;;
  esac
  echo "  WARN: $lane base URL '$url' is not the Coding Plan path ($want) — refusing, it would bill the account balance instead of the plan" >&2
  return 1
}

# _byteplus_reset_epoch <message> — the reset the message names ("reset at YYYY-MM-DD HH:MM:SS +ZZZZ"), as an
# epoch; now + 1 h when it names none, cannot be parsed, is past or is over 40 days ahead.
_byteplus_reset_epoch() {
  local now e="" ts re='reset at ([0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}) ([+-][0-9]{4})'
  now=$(date +%s)
  if [[ "$1" =~ $re ]]; then
    ts="${BASH_REMATCH[1]} ${BASH_REMATCH[2]}"
    e=$(date -d "$ts" +%s 2>/dev/null || date -j -f '%Y-%m-%d %H:%M:%S %z' "$ts" +%s 2>/dev/null) || e=""
  fi
  if [[ ! "$e" =~ ^[0-9]+$ ]] || (( e <= now || e > now + 40 * 86400 )); then e=$(( now + 3600 )); fi
  printf '%s\n' "$e"
}

# byteplus_quota_record <lane> <body> — the quota stop: the reset into the HOME file and into the run's marker
# bpquota_<lane>, which run_byteplus reads. Runs hit the stop at once, so the file is compared and replaced under
# a mkdir lock (a lock left by a killed run is waited out for ~2 s, then ignored) through a temp file and mv, and a
# later reset already on file is kept: a shorter window's answer must not cut a monthly stop short.
byteplus_quota_record() {
  local lane="$1" msg until f tmp="" held n=0 locked
  msg=$(printf '%s' "$2" | jq -r '.error.message // empty' 2>/dev/null) || msg=""
  until=$(_byteplus_reset_epoch "$msg")
  echo "  WARN: $lane: BytePlus Coding Plan quota exhausted until $(_ar_epoch_text "$until") — not retried" >&2
  if [[ "$lane" != */* && -n "${JSON_TMPDIR:-}" && -d "$JSON_TMPDIR" ]]; then
    printf '%s\n' "$until" > "$JSON_TMPDIR/bpquota_$lane" 2>/dev/null || true
  fi
  f="$(byteplus_quota_file)" || return 0
  mkdir -p -- "${f%/*}" 2>/dev/null || true
  until mkdir -- "$f.lock" 2>/dev/null; do
    (( ++n > 20 )) && break
    sleep 0.1
  done
  # Held past ~2 s means its holder died (the section below takes microseconds): taken over, so the rmdir
  # below clears it instead of leaving every later write to wait it out.
  locked=1
  if ! { held="$(byteplus_quota_until)" && (( held >= until )); }; then
    tmp="$f.$$.$RANDOM"
    if ! { printf '%s\t%s\n' "$until" "$lane" > "$tmp" && mv -f -- "$tmp" "$f"; } 2>/dev/null; then
      rm -f -- "$tmp" 2>/dev/null || true
      echo "  WARN: $lane: the quota stop could not be written to $f — later runs will ask the plan again" >&2
    fi
  fi
  (( locked == 0 )) || rmdir -- "$f.lock" 2>/dev/null || true
  return 0
}

# A `:free` OpenRouter model is rationed, not billed: its 429 is the ration spent, so the reset is kept in a HOME file
# (as for BytePlus, Alibaba, Muse) and the lane is not run until then, nor held against it.
openrouter_is_free() { [[ "$1" == *:free ]]; }
# _openrouter_free_quota_file — status 1 (none) under the test harness unless a test names one.
_openrouter_free_quota_file() {
  if [[ -n "${ZUVO_OPENROUTER_FREE_QUOTA_FILE:-}" ]]; then printf '%s\n' "$ZUVO_OPENROUTER_FREE_QUOTA_FILE"; return 0; fi
  [[ "${ZUVO_ADVERSARIAL_TEST_HARNESS:-0}" == 1 ]] && return 1
  printf '%s\n' "${ZUVO_HOME:-$HOME/.zuvo}/openrouter-free-quota-until"
}
openrouter_free_quota_until() {   # prints the stop epoch while it is ahead; status 1 otherwise
  local f until=""
  f="$(_openrouter_free_quota_file)" || return 1
  [[ -f "$f" ]] || return 1
  { read -r until _ < "$f"; } 2>/dev/null || [[ -n "$until" ]] || return 1
  [[ "$until" =~ ^[1-9][0-9]{8,10}$ ]] && (( until > $(date +%s) )) || return 1
  printf '%s\n' "$until"
}
# _openrouter_free_reset_epoch <body> [<now>] — the reset the 429 names in error.metadata.headers X-RateLimit-Reset
# (epoch ms; seconds accepted). Without a usable one (missing, past, or over two days ahead): the next UTC midnight
# for the daily ration ("free-models-per-day"), else now + 5 min — an upstream throttle names no reset.
_openrouter_free_reset_epoch() {
  local now="${2:-$(date +%s)}" r e="" msg
  r=$(printf '%s' "$1" | jq -r '.error.metadata.headers["X-RateLimit-Reset"] // empty | tostring' 2>/dev/null) || r=""
  msg=$(printf '%s' "$1" | jq -r '.error.message // empty | tostring' 2>/dev/null) || msg=""
  [[ "$r" =~ ^[1-9][0-9]{9,12}$ ]] && e=$(( ${#r} > 10 ? r / 1000 : r ))
  if [[ -z "$e" ]] || (( e <= now || e > now + 2 * 86400 )); then
    if [[ "$msg" == *free-models-per-day* ]]; then e=$(( (now / 86400 + 1) * 86400 )); else e=$(( now + 300 )); fi
  fi
  printf '%s\n' "$e"
}
# openrouter_free_quota_record <lane> <body> — the reset into the HOME file, unless a later one is already there (a
# per-minute answer must not cut a daily stop short); compare and temp-file + mv under a mkdir lock, as
# alibaba_quota_record does. Prints the reset in force.
openrouter_free_quota_record() {
  local until f tmp held n=0
  until=$(_openrouter_free_reset_epoch "$2")
  f="$(_openrouter_free_quota_file)" || { printf '%s\n' "$until"; return 0; }
  mkdir -p -- "${f%/*}" 2>/dev/null || true
  # Held past ~2 s means its holder died (the section takes microseconds): taken over, and cleared below.
  until mkdir -- "$f.lock" 2>/dev/null; do
    (( ++n > 20 )) && break
    sleep 0.1
  done
  if held="$(openrouter_free_quota_until)" && (( held >= until )); then
    until="$held"
  else
    tmp="$f.$$.$RANDOM"
    if ! { printf '%s\t%s\n' "$until" "$1" > "$tmp" && mv -f -- "$tmp" "$f"; } 2>/dev/null; then
      rm -f -- "$tmp" 2>/dev/null || true
      echo "  WARN: $1: the quota stop could not be written to $f — later runs will ask OpenRouter again" >&2
    fi
  fi
  rmdir -- "$f.lock" 2>/dev/null || true
  printf '%s\n' "$until"
}

run_codestral() {
  # Codestral API — Mistral's coding model, OpenAI-compatible chat endpoint
  [[ -n "${CODESTRAL_API_KEY:-}" ]] || { lane_no_key codestral "CODESTRAL_API_KEY is not set"; return 1; }

  local model
  model="$(lane_model codestral)"
  lane_model_ok codestral "$model" || return 1

  # Build JSON payload via temp file (avoids ARG_MAX on large prompts)
  local payload_file="$JSON_TMPDIR/codestral_payload.json"
  chat_payload "$payload_file" "$model" || { echo "  WARN: codestral: the request could not be built (jq failed)" >&2; return 1; }

  local curl_cfg="$JSON_TMPDIR/codestral_curl.cfg"
  curl_auth_config "$curl_cfg" codestral "$CODESTRAL_API_KEY" || return 1

  local err_file="$JSON_TMPDIR/err_codestral.txt"
  local response
  local status=0
  response=$(curl -sf --max-time "$PROVIDER_TIMEOUT" \
    "https://codestral.mistral.ai/v1/chat/completions" \
    -K "$curl_cfg" \
    -d @"$payload_file" \
    2>"$err_file") || status=$?
  if [[ $status -ne 0 ]]; then
    lane_exit_warn codestral "$status" 28 "$err_file"
    [[ $status -eq 28 ]] && return 124
    return "$status"
  fi

  # Log token usage to stderr
  echo "  Codestral tokens: $(chat_tokens "$response")" >&2
  lane_usage_from_chat "$response"

  local text
  text=$(printf '%s' "$response" | jq -r '.choices[0].message.content // empty')
  [[ -z "$text" ]] && return 1
  printf '%s\n' "$text"
}

# openrouter_assemble_stream <body> [<lane>] — fold an OpenAI-compatible SSE body into the NON-streaming
# shape openrouter_review_text and the error guard already read:
#   {"choices":[{"message":{"content":"<all delta.content joined>"}}],"usage":{…last usage chunk…}}
# An `error` object in any event becomes {"error":…} (the caller's api_err path); reasoning_content is the
# model's scratchpad, not the review, and is dropped. A body that is not SSE at all (a non-2xx JSON error, a
# gateway page) passes through unchanged. A whole stream that carried no content yields content "", which the
# decoder reports as an empty answer. A stream that is NOT whole — an event that does not parse, no
# `data: [DONE]` and no finish_reason, or an assembly that fails — is {"error":{stream_integrity:true,…}}, never
# a review with a hole in it. Lines other than `data:` (SSE comments, `event:`, `id:`) carry nothing here.
openrouter_assemble_stream() {
  local body="$1" _lane="${2:-stream}"
  # Pure-bash test, never `printf | grep -q`: under pipefail grep's early exit kills printf with SIGPIPE and a
  # real stream reads as "not SSE". A BOM or blank lines before the first event must not hide it; they are
  # stripped from a 256-char head only, since a `%%[![:space:]]*` match over the whole body is quadratic.
  local _head="${body:0:256}" _skip
  _skip=${#_head}
  _head="${_head#$'\xef\xbb\xbf'}"
  _head="${_head#"${_head%%[![:space:]]*}"}"
  _skip=$(( _skip - ${#_head} ))
  if [[ "$_head" != data:* && "$body" != *$'\n'data:* ]]; then
    printf '%s' "$body"; return 0
  fi
  body="${body:_skip}"
  local _out
  if ! _out=$(printf '%s\n' "$body" | jq -Rn --arg lane "$_lane" '
    [inputs | select(startswith("data:")) | sub("^data: ?"; "")] as $raw
    | ($raw | map(select(test("^\\s*\\[DONE\\]\\s*$")))) as $done
    # Every event is wrapped, never tagged in place: a sentinel key inside the payload could collide
    # with a real one. Valid JSON that is not an object (null, 0, "x") is no event either.
    | ($raw | map(select(test("^\\s*\\[DONE\\]\\s*$") | not)
                 | (try {ev: fromjson} catch {bad: true})
                 | if .bad or (.ev | type) != "object" then {bad: true} else . end)) as $all
    | ($all | map(select(.bad)) | length) as $bad
    | ($all | map(select(.bad | not) | .ev)) as $ev
    | ($ev | map(select(.error != null)) | first) as $err
    | ($ev | any((.choices // [])[0].finish_reason | type == "string" and length > 0)) as $fin
    # stream_integrity marks a stream that broke in transit (retryable), unlike an error the
    # provider sent on purpose (quota, bad model), which asking again does not fix.
    | if $err != null then {error: $err.error}
      elif $bad > 0 then {error: {stream_integrity: true, message: "\($lane): \($bad) of \($all | length) stream event(s) did not parse — the review would be incomplete"}}
      elif ($done | length) == 0 and ($fin | not) then
        {error: {stream_integrity: true, message: "\($lane): the stream ended without [DONE] or a finish_reason — cut off mid-answer"}}
      else {choices: [{message: {content: ($ev
               | map((.choices // [])[0].delta.content // empty
                     | if type == "array" then (map(select(type == "object" and .type == "text") | .text) | join(""))
                       elif type == "string" then . else empty end)
               | join(""))}}],
            usage: ($ev | map(select(.usage != null) | .usage) | last)}
           + ($ev | map(.provider // empty) | if length > 0 then {provider: last} else {} end)
      end' 2>/dev/null) || [[ -z "$_out" ]]; then
    # A literal, not jq: this branch is reached exactly when jq could not run.
    echo "  WARN: $_lane: the stream body could not be assembled" >&2
    _out='{"error":{"stream_integrity":true,"message":"the stream body could not be assembled"}}'
  fi
  printf '%s' "$_out"
}

openrouter_review_text() {
  local response="$1" model="$2" _lane="$3"
  local reasoning_tokens
  # Reasoning tokens are the cost driver on this lane and are invisible in completion_tokens
  # on some models: glm-5.3 spends ~30k of them per review, which is 90% of its bill.
  reasoning_tokens=$(printf '%s' "$response" | jq -r '.usage.completion_tokens_details.reasoning_tokens // 0' 2>/dev/null)
  echo "  OpenRouter [$model] tokens: $(chat_tokens "$response") (${reasoning_tokens} reasoning)" >&2
  lane_usage_from_chat "$response"

  local text
  # content is a string for every model measured here, but the OpenAI-compatible schema also
  # allows an array of typed blocks and a router upgrade can flip a model to it. `jq -r` on an
  # array yields a serialized blob whose LENGTH then drives the <1000 heuristic below, so a parse
  # failure would read as either a skip or a review depending on size. Handle both shapes.
  text=$(printf '%s' "$response" | jq -r '
    .choices[0].message.content
    | if type == "array" then (map(select(.type == "text") | .text) | join(""))
      elif type == "string" then .
      else "" end' 2>/dev/null)
  # Same length-gated error-as-output guard as the other lanes: a short body that IS an error
  # must never be consumed as a clean review, while a long real review may legitimately quote
  # "rate limit" inside a finding.
  local verdict
  if verdict="$(lane_error_text openrouter "$text")"; then
    if [[ "$verdict" == short ]]; then
      echo "  WARN: $_lane returned empty/error content: $(printf '%s' "$response" | _ar_quote_line first - "$LANE_ERR_RESPONSE_QUOTE_CHARS")" >&2
    else
      echo "  WARN: $_lane returned error-prefixed content: $(printf '%s' "$text" | _ar_quote_line first - "$LANE_ERR_QUOTE_CHARS")" >&2
    fi
    return 1
  fi
  printf '%s\n' "$text"
}

# openrouter_budget_ok <lane> <key> — 0 while the OpenRouter key's spend TODAY (UTC, the vendor's usage_daily) is under
# ZUVO_OPENROUTER_DAILY_USD (default 5; "off" lifts it). Over it, or when the spend cannot be read, the lane is not run
# (no-key: not held against it). Why a cap at all: on 2026-10-15 one lane (deepseek on OpenRouter) ran on ~1,700
# reviews and the key spent $91 that day — benchmark prices had put it at a tenth of a cent a review, while real diffs
# made the model think for ~60k output tokens a call. A per-call price is a guess; the day's spend is a fact.
# One GET to /api/v1/key, shared by every lane, chunk and run for ZUVO_OPENROUTER_USAGE_TTL seconds (default 120)
# through $ZUVO_HOME/openrouter-usage. Fails CLOSED: this is a money check. A soft cap: lanes already in flight when
# the day crosses it finish, so the overshoot is bounded by one round of calls, not a reservation. The test harness skips it unless the
# cap is set explicitly — its fake curls answer every URL with a review.
# _openrouter_daily_cap [warn] — the daily cap in USD on stdout; status 1 when there is none ("off", or the test
# harness without an explicit cap). Not a number → 5 (with a WARN when asked). One copy for the check and the draw.
_openrouter_daily_cap() {
  local cap="${ZUVO_OPENROUTER_DAILY_USD-5}"
  [[ "$cap" == off ]] && return 1
  [[ "${ZUVO_ADVERSARIAL_TEST_HARNESS:-0}" == 1 && -z "${ZUVO_OPENROUTER_DAILY_USD+x}" ]] && return 1
  if [[ ! "$cap" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
    [[ "${1:-}" == warn ]] && echo "  WARN: ZUVO_OPENROUTER_DAILY_USD='$cap' is not a number — using 5" >&2
    cap=5
  fi
  printf '%s\n' "$cap"
}
_openrouter_usage_file() { printf '%s\n' "${ZUVO_OPENROUTER_USAGE_FILE:-${ZUVO_HOME:-$HOME/.zuvo}/openrouter-usage}"; }

openrouter_budget_ok() {
  local lane="$1" key="$2" cap f ttl now at="" used="" cfg body
  cap="$(_openrouter_daily_cap warn)" || return 0
  f="$(_openrouter_usage_file)"
  ttl="${ZUVO_OPENROUTER_USAGE_TTL:-120}"
  [[ "$ttl" =~ ^[0-9]{1,6}$ ]] || ttl=120
  now=$(date +%s)
  { read -r at used _ < "$f"; } 2>/dev/null || true
  # Stale: unreadable, older than the TTL, from the future (clock skew), or from another UTC day — usage_daily
  # restarts at UTC midnight, so yesterday's spend must not stop today's first reviews (nor today's be missed).
  if ! [[ "$at" =~ ^[0-9]{1,12}$ && "$used" =~ ^[0-9]+(\.[0-9]+)?$ ]] || (( now - at > ttl || at > now )) \
     || (( at / 86400 != now / 86400 )); then
    cfg="$JSON_TMPDIR/openrouter_budget_${lane//[^a-zA-Z0-9-]/_}.cfg"
    curl_auth_config "$cfg" "$lane" "$key" || return 1
    body=$(curl -sS --max-time 10 -K "$cfg" "${ZUVO_OPENROUTER_BASE_URL:-https://openrouter.ai/api/v1}/key" 2>/dev/null) || body=""
    used=$(printf '%s' "$body" | jq -r '.data.usage_daily | numbers' 2>/dev/null) || used=""
    if [[ ! "$used" =~ ^[0-9]+(\.[0-9]+)?([eE]-?[0-9]+)?$ ]]; then
      lane_no_key "$lane" "today's OpenRouter spend could not be read from /key — refusing to spend blind"
      return 1
    fi
    used=$(awk -v u="$used" 'BEGIN{printf "%.4f", u}')
    mkdir -p "$(dirname "$f")" 2>/dev/null
    printf '%s %s\n' "$now" "$used" > "$f.$$" 2>/dev/null && mv -f "$f.$$" "$f" 2>/dev/null || rm -f "$f.$$" 2>/dev/null
  fi
  if awk -v u="$used" -v c="$cap" 'BEGIN{exit !(u >= c)}'; then
    lane_no_key "$lane" "OpenRouter daily budget reached: \$$used spent today, cap \$$cap (ZUVO_OPENROUTER_DAILY_USD)"
    return 1
  fi
  return 0
}

# openrouter_budget_spent — status 0 (printing "<spent> <cap>") when the cached reading of today's OpenRouter spend
# already meets the cap: read from openrouter_budget_ok's cache only, no request. The TTL is deliberately ignored —
# usage_daily only grows within a UTC day, so a same-day reading at or over the cap stays true until midnight. For
# the fan-out (ar_skip_stopped_lanes): a lane that cannot spend is not drawn. Status 1 when unknown or under.
openrouter_budget_spent() {
  local cap f at="" used="" now
  cap="$(_openrouter_daily_cap)" || return 1
  f="$(_openrouter_usage_file)"
  { read -r at used _ < "$f"; } 2>/dev/null || true   # a last line without a newline still fills the fields
  [[ "$at" =~ ^[0-9]{1,12}$ && "$used" =~ ^[0-9]+(\.[0-9]+)?$ ]] || return 1
  now=$(date +%s)
  (( at <= now && at / 86400 == now / 86400 )) || return 1
  awk -v u="$used" -v c="$cap" 'BEGIN{exit !(u >= c)}' || return 1
  printf '%s %s\n' "$used" "$cap"
}

# OpenRouter provider routing: a pinned model (openrouter_pin_order) gets its hosts; any other is sorted by throughput
# — a review is one long answer, so tokens/s decides whether it ends inside the budget (first-token latency does
# not). Docs: docs/adversarial-providers.md "OpenRouter provider routing".

# openrouter_quants_default <model> — "fp8,fp16,bf16,fp32" for a model with fp8-or-better endpoints, else nothing: a
# filter on a model served only at fp4 or an undeclared quantization leaves it no endpoint at all (HTTP 404).
openrouter_quants_default() {
  case "$1" in
    z-ai/glm-5.3-flashx|thinkingmachines/inkling-small)
      echo "fp8,fp16,bf16,fp32" ;;
  esac
}

# openrouter_reasoning_default <model> — the reasoning effort an OpenRouter lane asks this model for; empty = none
# sent, so the model keeps its own default. No model has a row: minimax-m3.1-flash at xhigh (v1.6.110) cost 22% more
# a call than at its own `max` ($0.0155 vs $0.0127, 22k vs 18k reasoning tokens) and its precision fell 23% -> 18%
# (1,143 vs 2,883 calls, 2026-10-27), so the owner put it back on the model's default.
openrouter_reasoning_default() {
  case "$1" in
    *) ;;
  esac
}

# openrouter_reasoning <lane> <model> — the effort to send: ZUVO_OR_REASONING_<LANE> when set (empty = none sent),
# else the model's default above. A value OpenRouter does not name is refused (return 1), never sent.
openrouter_reasoning() {
  local lane="$1" model="$2" suffix v effort
  suffix="$(lane_env_suffix "$lane")"   # the variable keeps the lane's old name: OPENROUTER_ALT for mimo
  v="ZUVO_OR_REASONING_$suffix"
  if [[ -n "${!v+x}" ]]; then effort="${!v}"; else effort="$(openrouter_reasoning_default "$model")"; fi
  case "$effort" in ""|max|xhigh|high|medium|low|minimal|none) printf '%s' "$effort" ;;
    *) echo "  WARN: $lane: ZUVO_OR_REASONING_$suffix='$effort' is not max/xhigh/high/medium/low/minimal/none — not sent" >&2
       return 1 ;;
  esac
}

# openrouter_provider_routing <lane> <model> — the `provider` object as compact JSON, or nothing. Pinned (the order
# in ZUVO_OR_PROVIDER_ORDER, else the model's row in openrouter_pin_order): that order, no fallbacks, and when every
# entry names its quantization only those. Unpinned: ZUVO_OR_SORT_<LANE> and ZUVO_OR_QUANTS_<LANE> (set but empty =
# not sent). Status 1 with a WARN on a malformed setting.
openrouter_provider_routing() {
  local lane="$1" model="$2" suffix order sort quants v
  order="${ZUVO_OR_PROVIDER_ORDER:-$(openrouter_pin_order "$model")}"
  if [[ -n "$order" ]]; then
    # Endpoint tags: provider[/quantization[/region]], as /endpoints lists them (baseten/fp8/us).
    if [[ ! "$order" =~ ^[a-z0-9._-]+(/[a-z0-9._-]+){0,2}(,[a-z0-9._-]+(/[a-z0-9._-]+){0,2})*$ ]]; then
      echo "  WARN: $lane: provider order '$order' is not a comma list of endpoint tags — not sent" >&2
      return 1
    fi
    jq -cn --arg o "$order" '($o | split(",")) as $t
      | {order: $t, allow_fallbacks: false}
      + (if all($t[]; split("/") | length > 1) then {quantizations: ($t | map(split("/")[1]) | unique)} else {} end)'
    return
  fi
  suffix="$(lane_env_suffix "$lane")"
  v="ZUVO_OR_SORT_$suffix";   if [[ -n "${!v+x}" ]]; then sort="${!v}"; else sort=throughput; fi
  v="ZUVO_OR_QUANTS_$suffix"; if [[ -n "${!v+x}" ]]; then quants="${!v}"; else quants="$(openrouter_quants_default "$model")"; fi
  case "$sort" in ""|price|throughput|latency) ;;
    *) echo "  WARN: $lane: ZUVO_OR_SORT_$suffix='$sort' is not price/throughput/latency — not sent" >&2; return 1 ;;
  esac
  if [[ -n "$quants" && ! "$quants" =~ ^[a-z0-9]+(,[a-z0-9]+)*$ ]]; then
    echo "  WARN: $lane: ZUVO_OR_QUANTS_$suffix='$quants' is not a comma list — not sent" >&2
    return 1
  fi
  [[ -n "$sort$quants" ]] || return 0
  jq -cn --arg s "$sort" --arg q "$quants" \
    '(if $s == "" then {} else {sort: $s} end) + (if $q == "" then {} else {quantizations: ($q | split(","))} end)'
}

# ─── In-flight cap: how many calls one OpenRouter model may have open at once ────────────────────────────────────
# WHY: a small host rate-limits overlapping calls. inception/mercury-3 has one endpoint (Inception), and the benchmark
# got HTTP 429 on 10 of 20 batches at 8 parallel workers (2026-10-20). One review already sends ZUVO_ADV_CHUNK_PARALLEL
# (3) chunks at once and several reviews run side by side, so without a cap the lane's 429s would be the fleet's own
# overlap, retried into a storm. The cap is a set of slot directories under ZUVO_HOME — so it holds per user's ZUVO_HOME
# on one machine, not across machines (mkdir is atomic on every OS this runs on; no flock on macOS): a call takes one
# before its first request and gives it back when its attempts end. A slot whose holder died (killed by a timeout) is
# broken the way _ar_lock breaks a stale lock. The pool, its cap and its override are all keyed by the MODEL: every lane
# that runs the model shares one pool, so they must share one number too.

# _or_inflight_var <model> — the override's name: ZUVO_OR_MAX_INFLIGHT_ + the model id upper-cased, every character
# outside [A-Z0-9] as `_` (inception/mercury-3 → ZUVO_OR_MAX_INFLIGHT_INCEPTION_MERCURY_3).
_or_inflight_var() {
  printf 'ZUVO_OR_MAX_INFLIGHT_%s\n' "$(printf '%s' "$1" | LC_ALL=C tr 'a-z' 'A-Z' | LC_ALL=C tr -c 'A-Z0-9' '_')"
}

# openrouter_inflight_cap <model> — the cap for the model's calls, 0 = none. Its override (_or_inflight_var) wins: set
# but empty, or 0 = no cap; a value that is not a number gets a WARN and the model's default.
openrouter_inflight_cap() {
  local v cap def=0
  case "$1" in
    inception/mercury-3) def=3 ;;
  esac
  v="$(_or_inflight_var "$1")"
  [[ -n "${!v+x}" ]] || { echo "$def"; return 0; }
  cap="${!v}"
  if [[ -z "$cap" ]]; then echo 0; return 0; fi
  if [[ ! "$cap" =~ ^[0-9]{1,4}$ ]]; then
    echo "  WARN: $v='${cap//[[:cntrl:]]/?}' is not a number — using $def" >&2
    echo "$def"; return 0
  fi
  echo $(( 10#$cap ))
}

# _or_inflight_dir <model> — the model's slot directory, <root>/<model with every character outside [a-zA-Z0-9.-] as
# `_`> (ZUVO_OR_INFLIGHT_DIR overrides the root). Two ids that differ only in such characters share one pool, each
# counting the slots up to its own cap — no OpenRouter model id pair does today.
_or_inflight_dir() {
  printf '%s/%s\n' "${ZUVO_OR_INFLIGHT_DIR:-${ZUVO_HOME:-$HOME/.zuvo}/or-inflight}" \
    "$(printf '%s' "$1" | LC_ALL=C tr -c 'a-zA-Z0-9.-' '_')"
}

# _or_slot_take <slot> <pid> — status 0 when the slot is now ours: created (mkdir is the claim) and its pid written.
# Status 1 when another call holds it — including one that broke this slot as stale and took it while we stood
# between our mkdir and our pid write: the pid is written with noclobber, so we never write over its pid. Status 2
# when the slot cannot be kept at all (a file in its place, or a pid that cannot be written on a full disk): the
# caller runs uncapped rather than queue for a slot no call can take.
_or_slot_take() {
  if ! mkdir -- "$1" 2>/dev/null; then
    [[ -e "$1" && ! -d "$1" ]] && return 2
    return 1
  fi
  if ! ( set -C; printf '%s\n' "$2" > "$1/pid" ) 2>/dev/null; then
    [[ -e "$1/pid" ]] && return 1
    rmdir -- "$1" 2>/dev/null || true
    return 2
  fi
}

# _or_self_pid — sets OR_SELF_PID to this (sub)shell's own pid, the slot owner (a variable, not output: inside a
# command substitution BASHPID would be the substitution's pid). bash 3.2 (macOS /bin/bash) has no BASHPID, and its $$ is
# the driver's for every lane subshell: a lane killed by its timeout would leave a slot whose pid stays alive until
# the driver exits. The child exec'd from a command substitution reports its parent, which is this shell.
_or_self_pid() {
  if [[ -n "${BASHPID:-}" ]]; then OR_SELF_PID="$BASHPID"; return 0; fi
  # shellcheck disable=SC2016  # $PPID belongs to the child sh
  OR_SELF_PID="$(exec sh -c 'echo "$PPID"')"
}

# or_inflight_acquire <lane> <model> <deadline-epoch> — takes a slot when the model has a cap, waiting (1 s polls)
# while every slot is busy; OR_INFLIGHT_SLOT names it (empty: no cap, or slots that cannot be kept — then the call
# runs uncapped, said once). Status 1 when no slot freed before too little of the budget was left for a request: the
# lane is not run and not held against it (lane_not_run, the driver's not-run outcome) — a queue of this ZUVO_HOME's
# own calls is no fault of the host. The wait comes out of the call's own budget: a longer one would outlive the
# run deadline derived from PROVIDER_TIMEOUT.
or_inflight_acquire() {
  local lane="$1" model="$2" deadline="$3" cap dir i slot rc me waited=0 gone bad
  OR_INFLIGHT_SLOT=""
  cap="$(openrouter_inflight_cap "$model")"
  (( cap > 0 )) || return 0
  dir="$(_or_inflight_dir "$model")"
  if ! mkdir -p -- "$dir" 2>/dev/null || [[ ! -w "$dir" ]]; then
    echo "  NOTE: $lane: in-flight slots cannot be kept in $dir — this call runs without the cap of $cap" >&2
    return 0
  fi
  local OR_SELF_PID; _or_self_pid; me="$OR_SELF_PID"
  while : ; do
    bad=0
    for (( i = 1; i <= cap; i++ )); do
      slot="$dir/slot.$i"
      rc=0; _or_slot_take "$slot" "$me" || rc=$?
      if (( rc == 1 )) && _ar_lock_stale "$slot" && mkdir -- "$slot.break" 2>/dev/null; then
        # Its holder is gone: broken (one breaker at a time, re-checked under the marker, as _ar_lock does) and taken
        # at once, before another call's next poll can. The stale copy gets a name no earlier break left behind.
        gone="$slot.stale.$me.$(date +%s).$RANDOM"
        if _ar_lock_stale "$slot" && mv -- "$slot" "$gone" 2>/dev/null; then
          rm -f -- "$gone/pid"; rmdir -- "$gone" 2>/dev/null || true
        fi
        rmdir -- "$slot.break" 2>/dev/null || true
        rc=0; _or_slot_take "$slot" "$me" || rc=$?
      fi
      if (( rc == 0 )); then
        OR_INFLIGHT_SLOT="$slot"
        if (( waited > 0 && $(date +%s) + OR_MIN_ATTEMPT_SECONDS >= deadline )); then
          # Freed during the last poll, too late for one request: still this ZUVO_HOME's queue, not the host.
          or_inflight_release
          lane_not_run "$lane" "an in-flight slot for $model freed after ${waited}s, too late for a request ($(_or_inflight_var "$model"))"
          return 1
        fi
        (( waited == 0 )) || echo "  NOTE: $lane [$model] waited ${waited}s for one of $cap in-flight slots" >&2
        return 0
      fi
      if (( rc == 2 )); then
        # This slot cannot be kept; the others may. Only when none can does the call run uncapped.
        bad=$(( bad + 1 ))
        if (( bad == cap )); then
          echo "  NOTE: $lane: no in-flight slot can be kept in $dir — this call runs without the cap of $cap" >&2
          return 0
        fi
        continue
      fi
      # A breaker killed mid-break leaves its marker: one older than a minute is cleared, as _ar_lock clears it.
      [[ -d "$slot.break" && -n "$(find "$slot.break" -maxdepth 0 -mmin +1 2>/dev/null)" ]] \
        && { rmdir -- "$slot.break" 2>/dev/null || true; }
    done
    if (( $(date +%s) + OR_MIN_ATTEMPT_SECONDS + 1 >= deadline )); then
      lane_not_run "$lane" "all $cap in-flight slots for $model under this ZUVO_HOME stayed busy for ${waited}s ($(_or_inflight_var "$model"))"
      return 1
    fi
    sleep 1
    waited=$(( waited + 1 ))
  done
}

# or_inflight_release — gives back OR_INFLIGHT_SLOT, only while its pid is ours: a slot broken as stale and taken by
# another call — even one that has made the directory and not yet written its pid — is that call's.
or_inflight_release() {
  [[ -n "${OR_INFLIGHT_SLOT:-}" ]] || return 0
  local holder
  holder="$(cat "$OR_INFLIGHT_SLOT/pid" 2>/dev/null)" || holder=""
  local OR_SELF_PID; _or_self_pid
  if [[ -n "$holder" && "$holder" == "$OR_SELF_PID" ]]; then
    rm -f -- "$OR_INFLIGHT_SLOT/pid" 2>/dev/null; rmdir -- "$OR_INFLIGHT_SLOT" 2>/dev/null || true
  fi
  OR_INFLIGHT_SLOT=""
}

# _openrouter_attempts — run_openrouter's request loop, in ITS scope (bash scoping is dynamic: the loop reads and sets
# run_openrouter's locals — response, http_code, status, api_err, _until …). Status 0 = a 2xx answer in $response;
# anything else is the lane's exit status. A function of its own so the in-flight slot is given back on every path.
_openrouter_attempts() {
  while : ; do
    _or_try=$(( _or_try + 1 ))
    _or_left=$(( _or_deadline - $(date +%s) ))
    if [[ $_or_left -lt $OR_MIN_ATTEMPT_SECONDS ]]; then
      echo "  WARN: $_lane out of time budget after $((_or_try - 1)) attempt(s)" >&2
      return 124
    fi
    status=0
    # No -f: it would discard HTTP>=400 bodies, which is exactly where the {"error":...}
    # diagnostics live (401 bad key, 402 out of credit, 429 throttled).
    # -S: with -s alone curl writes nothing on failure, and a stream reset reads like a model that said nothing.
    response=$(curl -sS --max-time "$_or_left" -w '\n%{http_code}' \
      "${ZUVO_OPENROUTER_BASE_URL:-https://openrouter.ai/api/v1}/chat/completions" \
      -K "$curl_cfg" -d @"$payload_file" 2>"$err_file") || status=$?
    http_code="${response##*$'\n'}"; response="${response%$'\n'*}"
    # Only a 2xx body is a stream to fold; a 429/5xx keeps its raw bytes for the retry and the failure quote.
    if [[ $status -eq 0 && $_or_stream -eq 1 && "$http_code" =~ ^2[0-9][0-9]$ ]]; then
      response=$(openrouter_assemble_stream "$response" "$_lane")
    fi
    api_err=""
    # .message is the OpenAI shape; some gateways send only a code, or a bare string
    [[ $status -eq 0 ]] && api_err=$(printf '%s' "$response" | jq -r '.error | if . == null then empty
      elif type == "object" then (.message // .code // tostring) else tostring end' 2>/dev/null)

    # A spent BytePlus plan is a 429 too, but asking again cannot help until its reset: recorded, never retried.
    # Keyed on the endpoint, not the lane label, which a stand-in on another endpoint keeps.
    if [[ "$_plan" == byteplus && "$http_code" == 429 ]] && _byteplus_quota_error "$response"; then
      byteplus_quota_record "$_lane" "$response"
      return 1
    fi
    # A free model's 429 is its ration spent (per minute, per day, or upstream): recorded, never retried.
    if (( _free )) && [[ "$http_code" == 429 ]]; then
      _until="$(openrouter_free_quota_record "$_lane" "$response")"
      lane_not_run "$_lane" "OpenRouter free-model quota spent until $(_ar_epoch_text "$_until") (HTTP 429: $(printf '%s' "$api_err" | _ar_quote_line first - "$LANE_ERR_RESPONSE_QUOTE_CHARS"))"
      return 1
    fi
    # No stop file for Z.ai: no fallback reads one, and a chunk's one refused request costs nothing.
    if [[ "$_plan" == zai && "$http_code" == 429 ]] && _zai_plan_refusal "$response"; then
      echo "  WARN: $_lane: Z.ai GLM Coding Plan refused (code $(printf '%s' "$response" | jq -r '.error.code' 2>/dev/null)): $(printf '%s' "$api_err" | _ar_quote_line first - "$LANE_ERR_RESPONSE_QUOTE_CHARS") — not retried" >&2
      return 1
    fi

    # Transient: throttling, provider-side 5xx, and the curl codes for a connection that died
    # mid-flight (52 empty reply, 56 recv error, 35 TLS, 16 HTTP/2 stream reset, 18 partial body, 92 HTTP/2
    # stream not closed cleanly). Everything else is a real answer or a real refusal — 401/402/404 do not
    # improve by asking again and must fail fast.
    local _transient=0
    case "$http_code" in 429|5??) _transient=1 ;; esac
    case "$status" in 52|56|35|16|18|92) _transient=1 ;; esac
    # A 2xx stream that arrived broken (cut off, a torn event, an assembly failure) is a dropped connection
    # curl did not notice: asked again within the budget.
    if [[ $_or_stream -eq 1 && -n "$api_err" ]] \
       && printf '%s' "$response" | jq -e '.error.stream_integrity == true' >/dev/null 2>&1; then
      _transient=1
    fi
    if [[ $_transient -eq 1 && $_or_try -lt $OR_ATTEMPTS ]]; then
      echo "  NOTE: $_lane [$model] transient (HTTP ${http_code:-?}, curl $status) — retry $_or_try/$(( OR_ATTEMPTS - 1 ))" >&2
      sleep $(( _or_try * 3 ))
      continue
    fi

    if [[ $status -ne 0 ]]; then
      lane_exit_warn "$_lane" "$status" 28 "$err_file"
      [[ $status -eq 28 ]] && return 124
      return "$status"
    fi
    if [[ -n "$api_err" ]]; then
      echo "  WARN: $_lane returned error: $(printf '%s' "$api_err" | _ar_quote_line first - "$LANE_ERR_RESPONSE_QUOTE_CHARS")" >&2
      return 1
    fi
    # Any non-2xx that reached here is a failure even without an OpenAI-style .error.message: a
    # gateway 502/503 HTML page after the retries, or a 4xx with an empty or foreign body, used
    # to fall through to `break` and be read as a successful provider answer.
    if [[ ! "$http_code" =~ ^2[0-9][0-9]$ ]]; then
      # Upstream bytes are untrusted. Take a bounded slice first (no pipe over a large body),
      # then keep printable ASCII only: a denylist of control bytes let C1 controls (0x80-0x9F,
      # also UTF-8-encoded as C2 80-9F), bidi overrides and U+2028/2029 through, which can still
      # drive a terminal or forge a log line. Every other byte becomes '?', so a diagnostic loses
      # accents but cannot carry an escape sequence.
      local _or_body="${response:0:$LANE_ERR_RESPONSE_QUOTE_CHARS}"
      printf '  WARN: %s HTTP %s: %s\n' "$_lane" "${http_code:-?}" "$(printf '%s' "$_or_body" | LC_ALL=C tr -c '[:print:]' '?')" >&2
      return 1
    fi
    break
  done
  return 0
}

run_openrouter() {
  # OpenRouter — OpenAI-compatible chat completions over HTTP. The ONLY paid lane in this
  # script that is not a vendor CLI, so it is the only way to reach models no CLI fronts.
  # Added 2026-09-01 on measurement: 20 real review diffs through every candidate, every
  # finding judged REAL / FALSE_POSITIVE by an independent Opus judge against the diff.
  # Model defaults and the rejected-candidate list live in model-registry.sh.
  #
  # Key resolution, in order: env, then the on-disk file. The file is the normal case here
  # (an interactive `op read` cannot run inside a headless review), and it is read ONLY if
  # it is not group/world readable — a benchmark key that lands in a shared checkout must
  # not be picked up silently.
  # Lane label + key file are overridable so a second OpenAI-compatible vendor can reuse this
  # whole hardened body (retry policy, umask'd curl config, model-id validation) instead of
  # growing a near-copy that will drift. Defaults are exactly the previous behaviour.
  local _lane="${ZUVO_OR_LANE_LABEL:-openrouter}"
  # The plan-host guard, streaming and routing all ask lane_route: without it no request is sent.
  declare -F lane_route >/dev/null || {
    echo "  WARN: $_lane: lane_route is missing (adversarial-providers.sh not loaded) — refusing to send a request" >&2
    return 1
  }
  rm -f -- "${JSON_TMPDIR:-/nonexistent}/or-served-$_lane" 2>/dev/null || true
  local key="${OPENROUTER_API_KEY:-}" why=""
  if [[ -z "$key" ]]; then
    lane_key_load "${ZUVO_OR_KEY_FILE:-$HOME/.zuvo/openrouter.key}" || true   # LANE_KEY_WHY says why
    key="$LANE_KEY" why="$LANE_KEY_WHY"
  fi
  # No key is a SKIP, not a failure: this lane is opt-in. lane_no_key says why in ONE line (the driver relays a
  # failed lane's last WARN) and records `no-key`, which the health ledger does not hold against the lane.
  [[ -n "$key" ]] || { lane_no_key "$_lane" "${why:-no key}"; return 1; }
  case "$key" in
    *['"\\'$'\n\r']*)
      lane_no_key "$_lane" "its key contains a quote, backslash or line break — refusing to build a curl config"
      return 1 ;;
  esac

  # Billing guard: one wrong character in a plan's base URL would meter every chunk in silence. Refuse instead.
  # _plan = the plan this request spends (byteplus | zai), empty off any plan. ZUVO_OR_GUARD_LANE: the lane whose
  # key this is — a plan caller sets its own name, the BytePlus fallback's OpenRouter step sets `openrouter`.
  local _plan
  _plan="$(_plan_endpoint "${ZUVO_OR_GUARD_LANE:-$_lane}" "${ZUVO_OPENROUTER_BASE_URL:-}")" || return 1

  # Model id is attacker-adjacent only via env, but checked anyway: ids are vendor/name[:tag]. Rejected
  # when malformed, never repaired (lane_model_ok). The router sets ZUVO_OPENROUTER_MODEL for the other
  # OpenRouter and BytePlus lanes; lane_model openrouter reads it first.
  local model
  model="$(lane_model openrouter)"
  lane_model_ok "$_lane" "$model" || return 1

  # Every metered OpenRouter call answers to the day's budget. A plan call (BytePlus, Z.ai) is prepaid and a
  # `:free` model costs nothing: neither does — the free one answers to its quota stop instead.
  local _free=0 _until
  [[ -z "$_plan" ]] && openrouter_is_free "$model" && _free=1
  if (( _free )); then
    if _until="$(openrouter_free_quota_until)"; then
      lane_not_run "$_lane" "OpenRouter free-model quota spent until $(_ar_epoch_text "$_until")"
      return 1
    fi
  elif [[ -z "$_plan" ]]; then
    openrouter_budget_ok "$_lane" "$key" || return 1
  fi

  # Temp names carry the LANE and the MODEL. `openrouter` and `openrouter-alt` are two
  # providers in the SAME parallel dispatch, so one fixed name means each overwrites the other's
  # payload and curl config mid-flight — the request goes out with the wrong model while the
  # artifact still labels it correctly. Silent mislabeling is the exact failure this change set
  # exists to remove. The lane's slug, a '.' (which neither slug holds), the model's: no two lanes share a name.
  local slug
  slug="$(printf '%s' "$_lane" | LC_ALL=C tr -c 'a-zA-Z0-9-' '_').$(printf '%s' "$model" | LC_ALL=C tr -c 'a-zA-Z0-9' '_')"
  local payload_file="$JSON_TMPDIR/openrouter_${slug}_payload.json"
  # STREAMING (byteplus and zai lanes only): a plan drops a request silent for a minute while a model reasons
  # for several. Lane-tied so an exported ZUVO_OR_STREAM=1 leaves OpenRouter on its measured non-stream path.
  local _or_stream=0 _lane_route
  _lane_route="$(lane_route "$_lane")"
  [[ "${ZUVO_OR_STREAM:-0}" == "1" && ( "$_lane_route" == byteplus || "$_lane_route" == zai ) ]] && _or_stream=1
  # Z.ai: reasoning_effort LOW by default (ZUVO_ZAI_REASONING=low|medium|high, or off = thinking disabled). Measured
  # 2026-10-18 on the plan, glm-5.3-flash, one 3k-char diff: default reasoning 158 s (8,000 reasoning chunks to 480
  # of content) — on real review prompts every 300 s lane budget ran out, four timeouts in a row benched the lane
  # for 6 h; thinking off 11 s with no reasoning at all; effort low 11 s with ~190 reasoning chunks kept. A token
  # budget (thinking.budget_tokens) is ignored by the API (106 s).
  local _or_extra=""
  if [[ "$_lane_route" == zai ]]; then
    # ZUVO_ZAI_THINKING (v1.6.91, on/off) still counts when the new name is unset: off → off, on → high.
    local _zr="${ZUVO_ZAI_REASONING:-}"
    if [[ -z "$_zr" && -n "${ZUVO_ZAI_THINKING:-}" ]]; then
      case "$(printf '%s' "$ZUVO_ZAI_THINKING" | tr 'A-Z' 'a-z')" in enabled|on|1|true) _zr=high ;; *) _zr=off ;; esac
    fi
    _zr="$(printf '%s' "${_zr:-low}" | tr 'A-Z' 'a-z')"
    case "$_zr" in
      low|medium|high) _or_extra="{\"reasoning_effort\":\"$_zr\"}" ;;
      off|disabled|0|false|no) _or_extra='{"thinking":{"type":"disabled"}}' ;;
      *) echo "  WARN: ZUVO_ZAI_REASONING='$_zr' is not low/medium/high/off — using low" >&2
         _or_extra='{"reasoning_effort":"low"}' ;;
    esac
  fi
  # Provider routing is OpenRouter's own field: only for an OpenRouter lane (or the BytePlus lanes' OpenRouter step,
  # whose guard lane is `openrouter`), never for a plan — the BytePlus and Z.ai lanes share this body, not that API.
  if [[ -z "$_plan" && "$(lane_route "${ZUVO_OR_GUARD_LANE:-$_lane}")" == openrouter ]]; then
    local _route
    _route="$(openrouter_provider_routing "$_lane" "$model")" || return 1
    [[ -z "$_route" ]] || _or_extra="$(jq -cn --argjson a "${_or_extra:-null}" --argjson r "$_route" '($a // {}) + {provider: $r}')" || return 1
  fi
  # Reasoning effort (openrouter_reasoning): an OpenRouter lane only — the BytePlus fallback keeps the plan model's
  # default — and recorded for the log's effort column.
  if [[ -z "$_plan" && "$_lane_route" == openrouter ]]; then
    local _effort
    _effort="$(openrouter_reasoning "$_lane" "$model")" || return 1
    record_lane_effort "$_lane" "$_effort"
    [[ -z "$_effort" ]] || _or_extra="$(jq -cn --argjson a "${_or_extra:-null}" --arg e "$_effort" '($a // {}) + {reasoning: {effort: $e}}')" || return 1
  fi
  chat_payload "$payload_file" "$model" 0.2 "$_or_stream" "$_or_extra" || { echo "  WARN: $_lane: the request could not be built (jq failed)" >&2; return 1; }

  local curl_cfg="$JSON_TMPDIR/openrouter_${slug}_curl.cfg"
  curl_auth_config "$curl_cfg" "$_lane" "$key" "X-Title: zuvo-adversarial-review" || return 1

  local err_file="$JSON_TMPDIR/err_openrouter_${slug}.txt"
  local response status=0
  # RETRY on transient failures only. A single 429 used to kill this lane for the whole run,
  # and on a host where the CLI reviewers fail at the ACCOUNT level (codex tier, gemini
  # IneligibleTier) the OpenRouter lanes are the only reviewers there are — so one throttled
  # request collapses a cross-model review to a single model. It reports honestly as
  # status=partial, which is exactly why nobody notices. The benchmark harness retried and
  # measured gpt-oss-120b at 20/20; production did not and the same model looked flaky.
  #
  # Retries live INSIDE the existing per-provider budget, never on top of it: each attempt gets
  # what is left of PROVIDER_TIMEOUT, and the loop stops when too little remains to be worth a
  # request. Extending the budget here would silently break the whole-run deadline, which is
  # derived from PROVIDER_TIMEOUT, and the outer `timeout` wrappers that sit above it.
  local _or_deadline=$(( $(date +%s) + PROVIDER_TIMEOUT ))
  local _or_try=0 _or_left http_code api_err
  # The in-flight cap (openrouter_inflight_cap): a slot is taken inside this call's budget and held through its
  # retries, so a throttled host's backoff does not let another call in; given back however the attempts end.
  local OR_INFLIGHT_SLOT=""
  or_inflight_acquire "$_lane" "$model" "$_or_deadline" || return 1
  local _or_rc=0
  _openrouter_attempts || _or_rc=$?
  or_inflight_release
  (( _or_rc == 0 )) || return "$_or_rc"

  # The endpoint OpenRouter routed to (`provider` in the answer), for the log and, on a fallback, the run log's model.
  local _served
  _served="$(printf '%s' "$response" | jq -j '.provider // empty | tostring' 2>/dev/null | LC_ALL=C tr -c 'A-Za-z0-9._-' '-')" || _served=""
  _served="${_served:0:40}"
  if [[ -n "$_served" ]]; then
    echo "  NOTE: $_lane [$model] answered by provider $_served" >&2
    printf '%s' "$_served" > "$JSON_TMPDIR/or-served-$_lane" 2>/dev/null || true
  fi
  # Host, billed cost and generation id into the row (columns 23-25) — OpenRouter only, never a plan endpoint, whose
  # answer is no OpenRouter bill. Recorded before the text is judged: an empty answer was billed all the same.
  if [[ -z "$_plan" ]]; then
    local _or_meta _or_cost _or_gen _or_rest
    # jq keeps only a JSON number as the cost and only a plain token as the id, so neither can carry the `|` the
    # split below cuts on — a string cost of "999|gen-x" would otherwise forge both fields.
    _or_meta="$(printf '%s' "$response" | jq -r '[(.usage.cost | if type == "number" then tostring else "" end),
      (.id | if type == "string" and test("^[A-Za-z0-9._-]{1,80}$") then . else "" end)] | join("|")' 2>/dev/null)" || _or_meta=""
    # `|`, not whitespace: IFS whitespace collapses, so a missing cost would hand the id to the cost field.
    IFS='|' read -r _or_cost _or_gen _or_rest <<< "$_or_meta"
    lane_or_call_add "$_served" "${_or_cost:-}" "${_or_gen:-}"
  fi
  openrouter_review_text "$response" "$model" "$_lane"
}

run_kimi_api() {
  # Moonshot Kimi — OpenAI-compatible chat completions via curl, 2-5s, no CLI overhead.
  # Distinct vendor (Moonshot) + distinct model family (K2) = real cross-model diversity.
  [[ -n "${MOONSHOT_API_KEY:-}" ]] || { lane_no_key kimi-api "MOONSHOT_API_KEY is not set"; return 1; }

  # The id goes into the request as it is or the lane refuses (lane_model_ok); jq builds the JSON.
  local model
  model="$(lane_model kimi-api)"
  lane_model_ok kimi-api "$model" || return 1

  # Build JSON payload via temp file (avoids ARG_MAX on large prompts)
  local payload_file="$JSON_TMPDIR/kimi_api_payload.json"
  chat_payload "$payload_file" "$model" 0.2 || { echo "  WARN: kimi-api: the request could not be built (jq failed)" >&2; return 1; }

  # R-14: pass the Authorization header via a curl config file, not argv — `-H "Bearer …"`
  # is visible to every process on the host via `ps` for the request's lifetime.
  local curl_cfg="$JSON_TMPDIR/kimi_api_curl.cfg"
  curl_auth_config "$curl_cfg" kimi-api "$MOONSHOT_API_KEY" || return 1

  local err_file="$JSON_TMPDIR/err_kimi-api.txt"
  local response
  local status=0
  # No -f (R-6): -f discards HTTP>=400 bodies, which made the {"error":...} guard below
  # dead code exactly when it matters (401/429 diagnostics).
  response=$(curl -s --max-time "$PROVIDER_TIMEOUT" \
    "${ZUVO_KIMI_BASE_URL:-https://api.moonshot.ai/v1}/chat/completions" \
    -K "$curl_cfg" \
    -d @"$payload_file" \
    2>"$err_file") || status=$?
  if [[ $status -ne 0 ]]; then
    lane_exit_warn kimi-api "$status" 28 "$err_file"
    [[ $status -eq 28 ]] && return 124
    return "$status"
  fi

  # Error-as-output guard (agy lesson 2026-07-17: an exit-0 body carrying an error
  # message was consumed as a CLEAN review). API errors come as {"error":{...}}.
  local api_err
  api_err=$(printf '%s' "$response" | jq -r '.error.message // empty' 2>/dev/null)
  if [[ -n "$api_err" ]]; then
    echo "  WARN: kimi-api returned error: $(printf '%s' "$api_err" | _ar_quote_line first - "$LANE_ERR_RESPONSE_QUOTE_CHARS")" >&2
    return 1
  fi

  # Log token usage to stderr
  echo "  Kimi API tokens: $(chat_tokens "$response")" >&2
  lane_usage_from_chat "$response"

  local text
  text=$(printf '%s' "$response" | jq -r '.choices[0].message.content // empty' 2>/dev/null)
  # R-16: same error-as-output guard as the CLI lane — an HTTP-200 body whose CONTENT is
  # an error/quota message must not pass as a clean review; empty text gets a WARN.
  # Length-gated like run_kimi: short body = full scan; long body = real review that may
  # quote "rate limit" in findings, only an error: prefix rejects it.
  local verdict
  if verdict="$(lane_error_text kimi "$text")"; then
    if [[ "$verdict" == short ]]; then
      echo "  WARN: kimi-api returned empty/error content: $(printf '%s' "$response" | _ar_quote_line first - "$LANE_ERR_RESPONSE_QUOTE_CHARS")" >&2
    else
      echo "  WARN: kimi-api returned error-prefixed content: $(printf '%s' "$text" | _ar_quote_line first - "$LANE_ERR_QUOTE_CHARS")" >&2
    fi
    return 1
  fi
  printf '%s\n' "$text"
}

# ─── credit lanes: the vendor APIs paid from the owner's prepaid credits (openai-api, anthropic-api) ───────────────
# Both lanes spend a prepaid allowance through plain HTTP with keys of their own, so they share the machinery here:
# several keys spent one after another, a key whose credits are gone passed over until the next UTC day, a daily cap
# per host, and every call priced from its own usage block into the run log (columns 19-25) — exact, not estimated.
# Only the request and the answer differ (run_openai_api, run_anthropic_api).
#
# _credit_vendor <vendor> — the vendor's settings into CV_*: the lane, its name in messages, the env key and key file,
# the stop file and the daily cap. Status 1 for an unknown vendor.
_credit_vendor() {
  case "$1" in
    openai)
      CV_LANE=openai-api CV_NAME=OpenAI CV_KEY_ENV=ZUVO_OPENAI_API_KEY CV_CAP_ENV=ZUVO_OPENAI_DAILY_USD
      CV_KEY_FILE="${ZUVO_OPENAI_KEY_FILE:-$HOME/.zuvo/openai.key}"
      CV_STOP_FILE="${ZUVO_OPENAI_CREDITS_FILE:-}" CV_STOP_NAME=openai-credits-until ;;
    anthropic)
      CV_LANE=anthropic-api CV_NAME=Anthropic CV_KEY_ENV=ZUVO_ANTHROPIC_API_KEY CV_CAP_ENV=ZUVO_ANTHROPIC_DAILY_USD
      CV_KEY_FILE="${ZUVO_ANTHROPIC_KEY_FILE:-$HOME/.zuvo/anthropic.key}"
      CV_STOP_FILE="${ZUVO_ANTHROPIC_CREDITS_FILE:-}" CV_STOP_NAME=anthropic-credits-until ;;
    *) return 1 ;;
  esac
}

# _credit_daily_cap <vendor> — today's cap in USD (UTC day) on stdout; status 1 when there is none ("off", or the test
# harness without an explicit cap). Default 100 (owner, 2026-11-10): the credits are an allowance — $500 and $250 on
# two of the OpenAI accounts — and one runaway day must not spend it.
_credit_daily_cap() {
  _credit_vendor "$1" || return 1
  local cap="${!CV_CAP_ENV-100}"
  [[ "$cap" == off ]] && return 1
  [[ "${ZUVO_ADVERSARIAL_TEST_HARNESS:-0}" == 1 && -z "${!CV_CAP_ENV+x}" ]] && return 1
  [[ "$cap" =~ ^[0-9]+(\.[0-9]+)?$ ]] || cap=100
  printf '%s\n' "$cap"
}

# credit_spent_today <vendor> — USD this host's lane spent today (UTC): the run log's cost column (24) of today's rows
# of the lane, plus the calls this run has made and not yet logged. Local state only, no request.
credit_spent_today() {
  _credit_vendor "$1" || return 1
  local today run_calls="${JSON_TMPDIR:-/nonexistent}/orcall_${CV_LANE}.txt"
  today="$(date -u +%Y-%m-%d)"
  { [[ -r "${LOG_FILE:-}" ]] && awk -F'\t' -v d="$today" -v l="$CV_LANE" '$14 == l && index($1, d) == 1 && $24 ~ /^[0-9.]+$/ { print $24 }' "$LOG_FILE"
    [[ -r "$run_calls" ]] && awk -F'\t' '$2 ~ /^[0-9.]+$/ { print $2 }' "$run_calls"
  } 2>/dev/null | awk '{ s += $1 } END { printf "%.4f\n", s }'
}

# credit_stop_file <vendor> — where spent balances are kept; status 1 (none) under the test harness unless a test
# names one, so no case writes the machine's ~/.zuvo.
credit_stop_file() {
  _credit_vendor "$1" || return 1
  if [[ -n "$CV_STOP_FILE" ]]; then printf '%s\n' "$CV_STOP_FILE"
  elif [[ "${ZUVO_ADVERSARIAL_TEST_HARNESS:-0}" == "1" ]]; then return 1
  else printf '%s\n' "${ZUVO_HOME:-$HOME/.zuvo}/$CV_STOP_NAME"; fi
}

# _credit_load_keys <vendor> — the lane's keys into CREDIT_KEYS (an array): the env key alone, else every non-blank,
# non-# line of the key file (mode 600/400, lane_key_load), in random order. Each account comes with its own credits;
# a random first key spreads the spend over all accounts instead of draining the first line's (owner, 2026-12-01).
# A spent or refused key still passes to the next one. ZUVO_CREDIT_KEY_ORDER=file keeps the file's order (the
# default under the test harness, so the cases stay deterministic; =random there turns shuffling on).
# CREDIT_KEYS_WHY says why there is none.
_credit_load_keys() {
  local k
  CREDIT_KEYS=() CREDIT_KEYS_WHY=""
  _credit_vendor "$1" || { CREDIT_KEYS_WHY="unknown vendor '$1'"; return 1; }
  if [[ -n "${!CV_KEY_ENV:-}" ]]; then CREDIT_KEYS=("${!CV_KEY_ENV}"); return 0; fi
  lane_key_load "$CV_KEY_FILE" || true   # LANE_KEY_WHY says why
  while IFS= read -r k || [[ -n "$k" ]]; do
    k="${k//[[:space:]]/}"
    [[ -n "$k" && "$k" != \#* ]] && CREDIT_KEYS+=("$k")
  done <<< "$LANE_KEY"
  LANE_KEY=""
  (( ${#CREDIT_KEYS[@]} > 0 )) || { CREDIT_KEYS_WHY="${LANE_KEY_WHY:-no key in the key file}"; return 1; }
  local order="${ZUVO_CREDIT_KEY_ORDER:-}"
  [[ -n "$order" ]] || { [[ "${ZUVO_ADVERSARIAL_TEST_HARNESS:-0}" == 1 ]] && order='file' || order='random'; }
  # Only an exact "file" keeps the file order: a typo must not silently pin every review on key 1.
  [[ "$order" == file ]] || _credit_shuffle_keys
  return 0
}

# _credit_shuffle_keys — CREDIT_KEYS in a random order (Fisher-Yates over $RANDOM; bash 3.2 has no shuf builtin).
_credit_shuffle_keys() {
  local i j t
  for (( i = ${#CREDIT_KEYS[@]} - 1; i > 0; i-- )); do
    j=$(( RANDOM % (i + 1) ))
    t="${CREDIT_KEYS[$i]}"
    CREDIT_KEYS[$i]="${CREDIT_KEYS[$j]}"
    CREDIT_KEYS[$j]="$t"
  done
}

# _credit_fp <key> — a 16-hex fingerprint of a key (sha256, the key on stdin): which key a stop is for, never the key.
_credit_fp() {
  printf '%s' "$1" | { shasum -a 256 2>/dev/null || sha256sum; } | cut -c1-16
}

# credit_key_spent_until <vendor> <fp> — the epoch until which that key's credits are known spent, while it is ahead;
# status 1 otherwise. The file holds "<epoch> <fp>" lines.
credit_key_spent_until() {
  local f e fp now
  f="$(credit_stop_file "$1")" || return 1
  [[ -r "$f" ]] || return 1
  now=$(date +%s)
  while read -r e fp _; do
    # No leading zero: (( )) would read 08 as bad octal.
    [[ "$fp" == "$2" && "$e" =~ ^[1-9][0-9]{8,11}$ ]] && (( e > now )) && { printf '%s\n' "$e"; return 0; }
  done < "$f"
  return 1
}

# credit_until <vendor> — the epoch until which EVERY key's credits are known spent (the earliest of their stops);
# status 1 while any key may still spend, or there is no key.
credit_until() {
  local i fp e first=""
  _credit_load_keys "$1" || return 1
  for (( i = 0; i < ${#CREDIT_KEYS[@]}; i++ )); do
    fp="$(_credit_fp "${CREDIT_KEYS[$i]}")"
    e="$(credit_key_spent_until "$1" "$fp")" || return 1
    [[ -z "$first" || "$e" -lt "$first" ]] && first="$e"
  done
  printf '%s\n' "$first"
}

# credit_record <vendor> <fp> — that key's balance is spent: not used again until the next UTC day. The renewal date
# of the credits is not in the response, so the lane looks again once a day (one refused request costs nothing).
# Other keys' unexpired stops are kept; expired ones are dropped. No lock: two runs recording different keys at once
# can lose one stop, which costs one more refused (free) request with that key and is recorded again then.
credit_record() {
  local f now e fp
  f="$(credit_stop_file "$1")" || return 0
  now=$(date +%s)
  mkdir -p "$(dirname "$f")" 2>/dev/null
  { if [[ -r "$f" ]]; then
      while read -r e fp _; do
        [[ "$fp" != "$2" && "$fp" =~ ^[0-9a-f]{16}$ && "$e" =~ ^[1-9][0-9]{8,11}$ ]] && (( e > now )) && printf '%s %s\n' "$e" "$fp"
      done < "$f"
    fi
    printf '%s %s\n' "$(( (now / 86400 + 1) * 86400 ))" "$2"
  } > "$f.$$" 2>/dev/null && mv -f "$f.$$" "$f" 2>/dev/null || rm -f "$f.$$" 2>/dev/null
}

# credit_lane_stop <vendor> — why the lane cannot run now (credits spent, today's cap reached); status 1 when nothing
# stops it.
credit_lane_stop() {
  local until cap spent
  _credit_vendor "$1" || return 1
  if until="$(credit_until "$1")"; then
    echo "$CV_NAME credits spent, next look $(_ar_epoch_text "$until")"
    return 0
  fi
  cap="$(_credit_daily_cap "$1")" || return 1
  spent="$(credit_spent_today "$1")"
  awk -v u="$spent" -v c="$cap" 'BEGIN { exit !(u >= c) }' || return 1
  echo "$CV_NAME daily cap \$$spent/\$$cap ($CV_CAP_ENV)"
}
openai_lane_stop() { credit_lane_stop openai; }
anthropic_lane_stop() { credit_lane_stop anthropic; }

# credit_request <vendor> <url> <payload file> <spent-test> [<header>...] — POST the payload with the lane's keys in
# order, each until its credits are spent (a key already known spent today is passed over unasked). <spent-test> is a
# function given (http code, body) that says "this key's balance is gone": recorded, next key. A key refused outright
# (revoked, account closed: 401/403) must not stop the accounts behind it — next key, not recorded (a fixed key is
# used again on the next run). Rate limits and 5xx are retried. The keys travel in a -K file, never argv; <header>s
# are added to it. The auth header is CREDIT_AUTH_PREFIX (default "Authorization: Bearer ").
# Sets CR_RESPONSE, CR_HTTP, CR_STATUS (curl's), CR_ERR (the API's error message). Status 0 when an answer (or a final
# error) is in hand; 1 when the lane cannot run (no key, every key spent; already reported); 124 out of time.
credit_request() {
  local vendor="$1" url="$2" payload_file="$3" spent_test="$4"
  shift 4
  _credit_vendor "$vendor" || return 1
  local _lane="$CV_LANE"
  _credit_load_keys "$vendor" || { lane_no_key "$_lane" "$CREDIT_KEYS_WHY"; return 1; }
  local curl_cfg="$JSON_TMPDIR/${_lane//-/_}_curl.cfg" err_file="$JSON_TMPDIR/err_${_lane}.txt"
  local response http_code status api_err try=0 left deadline ki=-1 fp="" transient
  deadline=$(( $(date +%s) + PROVIDER_TIMEOUT ))
  while : ; do
    if [[ -z "$fp" ]]; then
      while :; do
        ki=$(( ki + 1 ))
        if (( ki >= ${#CREDIT_KEYS[@]} )); then
          lane_not_run "$_lane" "$CV_NAME credits spent on all ${#CREDIT_KEYS[@]} key(s)"
          return 1
        fi
        fp="$(_credit_fp "${CREDIT_KEYS[$ki]}")"
        credit_key_spent_until "$vendor" "$fp" >/dev/null || break
      done
      CURL_AUTH_PREFIX="${CREDIT_AUTH_PREFIX:-}" curl_auth_config "$curl_cfg" "$_lane" "${CREDIT_KEYS[$ki]}" "$@" || return 1
      try=0
    fi
    try=$(( try + 1 ))
    left=$(( deadline - $(date +%s) ))
    if (( left < OR_MIN_ATTEMPT_SECONDS )); then
      echo "  WARN: $_lane out of time budget after $((try - 1)) attempt(s)" >&2
      return 124
    fi
    status=0
    # No -f: the {"error":…} body of a 401/429 is the diagnostic. The URL is the caller's fixed vendor URL.
    response=$(curl -sS --max-time "$left" -w '\n%{http_code}' "$url" \
      -K "$curl_cfg" -d @"$payload_file" 2>"$err_file") || status=$?
    http_code="${response##*$'\n'}"; response="${response%$'\n'*}"
    api_err=""
    [[ $status -eq 0 ]] && api_err=$(printf '%s' "$response" | jq -r '.error | if . == null then empty
      elif type == "object" then (.message // .code // .type // tostring) else tostring end' 2>/dev/null)
    if [[ $status -eq 0 ]] && "$spent_test" "$http_code" "$response"; then
      credit_record "$vendor" "$fp"
      echo "  NOTE: $_lane key $((ki + 1))/${#CREDIT_KEYS[@]}: credit balance spent (HTTP $http_code: $(printf '%s' "$api_err" | _ar_quote_line first - "$LANE_ERR_RESPONSE_QUOTE_CHARS")) — next key" >&2
      fp=""
      continue
    fi
    if [[ "$http_code" == 401 || "$http_code" == 403 ]] && (( ki + 1 < ${#CREDIT_KEYS[@]} )); then
      echo "  NOTE: $_lane key $((ki + 1))/${#CREDIT_KEYS[@]} refused (HTTP $http_code: $(printf '%s' "$api_err" | _ar_quote_line first - "$LANE_ERR_RESPONSE_QUOTE_CHARS")) — next key" >&2
      fp=""
      continue
    fi
    transient=0
    case "$http_code" in 429|5??) transient=1 ;; esac
    case "$status" in 52|56|35|16|18|92) transient=1 ;; esac
    if (( transient && try < OR_ATTEMPTS )); then
      echo "  NOTE: $_lane [$(lane_model "$_lane")] transient (HTTP ${http_code:-?}, curl $status) — retry $try/$(( OR_ATTEMPTS - 1 ))" >&2
      sleep $(( try * 3 ))
      continue
    fi
    break
  done
  CR_RESPONSE="$response" CR_HTTP="$http_code" CR_STATUS="$status" CR_ERR="$api_err"
  return 0
}

# credit_answer_check <lane> — the common failures of a finished credit_request, reported; status 0 when CR_RESPONSE
# is a 2xx answer worth reading, else the lane's exit status (124 for curl's timeout).
credit_answer_check() {
  local _lane="$1"
  if [[ $CR_STATUS -ne 0 ]]; then
    lane_exit_warn "$_lane" "$CR_STATUS" 28 "$JSON_TMPDIR/err_${_lane}.txt"
    [[ $CR_STATUS -eq 28 ]] && return 124
    return "$CR_STATUS"
  fi
  if [[ -n "$CR_ERR" ]]; then
    echo "  WARN: $_lane returned error: $(printf '%s' "$CR_ERR" | _ar_quote_line first - "$LANE_ERR_RESPONSE_QUOTE_CHARS")" >&2
    return 1
  fi
  if [[ ! "$CR_HTTP" =~ ^2[0-9][0-9]$ ]]; then
    printf '  WARN: %s HTTP %s: %s\n' "$_lane" "${CR_HTTP:-?}" \
      "$(printf '%s' "${CR_RESPONSE:0:$LANE_ERR_RESPONSE_QUOTE_CHARS}" | LC_ALL=C tr -c '[:print:]' '?')" >&2
    return 1
  fi
  return 0
}

# credit_review_text <lane> <text> — the review text to stdout, or a WARN and status 1 when it is empty or an error.
credit_review_text() {
  local verdict
  if verdict="$(lane_error_text openrouter "$2")"; then
    if [[ "$verdict" == short ]]; then
      echo "  WARN: $1 returned empty/error content: $(printf '%s' "$CR_RESPONSE" | _ar_quote_line first - "$LANE_ERR_RESPONSE_QUOTE_CHARS")" >&2
    else
      echo "  WARN: $1 returned error-prefixed content: $(printf '%s' "$2" | _ar_quote_line first - "$LANE_ERR_QUOTE_CHARS")" >&2
    fi
    return 1
  fi
  printf '%s\n' "$2"
}

# _credit_price_override <VAR> — "<in> <cached> <out>" from an "in,cached,out" override; status 1 when unset or bad.
# JSON numbers (jq --argjson takes them): no leading zero, so "05" is refused here rather than unpriced later.
_credit_price_override() {
  local p="${!1:-}"
  [[ -n "$p" && "$p" =~ ^(0|[1-9][0-9]*)(\.[0-9]+)?,(0|[1-9][0-9]*)(\.[0-9]+)?,(0|[1-9][0-9]*)(\.[0-9]+)?$ ]] || return 1
  printf '%s\n' "${p//,/ }"
}

# ─── openai-api: the OpenAI API on the owner's ChatGPT subscriber credits ─────────────────────────────────────────
# ChatGPT Pro comes with monthly OpenAI API credits. They pay for Chat Completions / Responses calls made with an API
# key of the linked org, never for Codex through an API key (claiming them turns that off for the org), and they
# expire each billing cycle — so this lane is plain HTTP, never `codex exec`.
# Docs: developers.openai.com/api/docs/guides/chatgpt-api-credits.

# openai_price <model> — "<input> <cached input> <output>" in USD per 1M tokens, the OpenAI list price (standard
# tier, 2026-11-09). ZUVO_OPENAI_PRICE="in,cached,out" replaces the table for ANY model (a price change, or a model
# the table does not know). Status 1 for a model with no price: the lane then refuses to run — a call that cannot be
# priced is not exact accounting. A dated snapshot (gpt-6.1-sol-2026-10-01) bills as its family.
openai_price() {
  if [[ -n "${ZUVO_OPENAI_PRICE:-}" ]]; then _credit_price_override ZUVO_OPENAI_PRICE; return; fi
  case "$1" in
    gpt-6.2-sol|gpt-6.2-sol-20[0-9][0-9]-*)     echo "2 0.10 10" ;;   # list price, same as 6.1
    gpt-6.1-sol|gpt-6.1-sol-20[0-9][0-9]-*)     echo "2 0.10 10" ;;
    gpt-6.1-terra|gpt-6.1-terra-20[0-9][0-9]-*) echo "1 0.05 5" ;;
    gpt-6-sol|gpt-6-sol-20[0-9][0-9]-*)         echo "2 0.20 10" ;;
    gpt-6-luna|gpt-6-luna-20[0-9][0-9]-*)       echo "0.10 0.01 0.50" ;;
    gpt-5.5|gpt-5.5-20[0-9][0-9]-*)             echo "5 0.50 30" ;;
    *) return 1 ;;
  esac
}

# openai_call_cost <response> <in> <cached> <out> — the call's cost in USD (8 decimals) from its usage block:
# (prompt − cached)·in + cached·cached_price + completion·out, per 1M. Reasoning tokens are part of completion_tokens
# and bill as output. Nothing (status 1) when the usage block is missing.
openai_call_cost() {
  local usd
  usd="$(printf '%s' "$1" | jq -re --argjson i "$2" --argjson c "$3" --argjson o "$4" '
    .usage | select(type == "object" and (.prompt_tokens | type) == "number" and (.completion_tokens | type) == "number")
    | ((.prompt_tokens_details.cached_tokens // 0) | if type == "number" then . else 0 end) as $cached
    | ((.prompt_tokens - $cached) * $i + $cached * $c + .completion_tokens * $o) / 1000000' 2>/dev/null)" || return 1
  # Fixed-point, never jq's 1e-05: the cost column is summed by awk and matched as a plain decimal.
  awk -v u="$usd" 'BEGIN { printf "%.8f\n", u }'
}

# _openai_credits_spent <http> <body> — the 429 is the credit balance spent (not a rate limit): asking again cannot help.
_openai_credits_spent() {
  [[ "$1" == 429 ]] || return 1
  printf '%s' "$2" | jq -e '.error | (.code // "") as $c | (.type // "") as $t
    | ([$c, $t] | any(. == "insufficient_quota" or . == "credit_balance_exhausted"))' >/dev/null 2>&1
}

run_openai_api() {
  local _lane=openai-api why
  if why="$(openai_lane_stop)"; then lane_not_run "$_lane" "$why"; return 1; fi
  _credit_load_keys openai || { lane_no_key "$_lane" "$CREDIT_KEYS_WHY"; return 1; }

  local model price p_in p_cache p_out
  model="$(lane_model "$_lane")"
  lane_model_ok "$_lane" "$model" || return 1
  if ! price="$(openai_price "$model")"; then
    lane_no_key "$_lane" "no price for model '$model' — set ZUVO_OPENAI_PRICE=\"in,cached,out\" (USD per 1M tokens) so every call is accounted"
    return 1
  fi
  read -r p_in p_cache p_out <<< "$price"

  # No temperature: OpenAI's reasoning models accept only the default. Effort is always sent, so the log names it.
  # low|medium|high only: gpt-6-luna answered `minimal` with HTTP 400 unsupported_value (probe, 2026-11-09).
  local effort="${ZUVO_OPENAI_REASONING:-medium}"
  case "$effort" in low|medium|high) ;; *) effort=medium ;; esac
  record_lane_effort "$_lane" "$effort"
  local payload_file="$JSON_TMPDIR/openai_api_payload.json"
  chat_payload "$payload_file" "$model" "" 0 "{\"reasoning_effort\":\"$effort\"}" \
    || { echo "  WARN: $_lane: the request could not be built (jq failed)" >&2; return 1; }

  local rc=0
  # The base URL is fixed: the key goes to OpenAI only.
  credit_request openai "https://api.openai.com/v1/chat/completions" "$payload_file" _openai_credits_spent || return $?
  credit_answer_check "$_lane" || return $?

  # Accounting before the text check: a 2xx answer is billed whether or not it is a usable review.
  local cost gen
  lane_usage_from_chat "$CR_RESPONSE"
  cost="$(openai_call_cost "$CR_RESPONSE" "$p_in" "$p_cache" "$p_out")" \
    || echo "  WARN: $_lane: the answer has no usage block — this call's cost is not recorded" >&2
  gen="$(printf '%s' "$CR_RESPONSE" | jq -r '.id // empty' 2>/dev/null)"
  lane_or_call_add openai "${cost:-}" "$gen"
  echo "  OpenAI API tokens: $(chat_tokens "$CR_RESPONSE"), \$${cost:-?}" >&2

  credit_review_text "$_lane" "$(printf '%s' "$CR_RESPONSE" | jq -r '.choices[0].message.content // empty' 2>/dev/null)" || rc=$?
  return $rc
}

# ─── anthropic-api: the Claude API on the owner's prepaid Anthropic credits ───────────────────────────────────────
# A separate allowance from the Claude subscriptions the `claude` lane runs on: plain HTTP to the Messages API with
# keys of its own, so a review spends the credits instead of a subscription's weekly limit. The model is the one
# run_claude would pick (claude_reviewer_model: the OPPOSITE of the author — Opus author, Sonnet reviewer), because
# the same model reviewing its own diff is self-review; ZUVO_ANTHROPIC_MODEL names another.

# anthropic_price <model> — "<input> <cache read> <output>" in USD per 1M tokens, the Anthropic list price
# (2026-11-03). Cache writes bill at 1.25× input (anthropic_call_cost). ZUVO_ANTHROPIC_PRICE="in,cached,out" replaces
# the table for ANY model. A dated snapshot (claude-…-YYYYMMDD) bills as its family. Status 1 for a model with no price.
anthropic_price() {
  if [[ -n "${ZUVO_ANTHROPIC_PRICE:-}" ]]; then _credit_price_override ZUVO_ANTHROPIC_PRICE; return; fi
  case "${1%-20[0-9][0-9][01][0-9][0-3][0-9]}" in
    claude-opus-5-5)                     echo "4 0.20 20" ;;
    claude-opus-5|claude-opus-4-[678])   echo "5 0.50 25" ;;
    claude-sonnet-5-5)                   echo "2 0.10 10" ;;
    claude-sonnet-5)                     echo "2 0.20 10" ;;
    claude-sonnet-4-6)                   echo "3 0.30 15" ;;
    claude-haiku-5-5)                    echo "0.10 0.01 0.50" ;;
    claude-fable-5-2)                    echo "8 0.20 40" ;;
    *) return 1 ;;
  esac
}

# anthropic_call_cost <response> <in> <cache read> <out> — the call's cost in USD (8 decimals) from its usage block:
# input·in + cache_read·cache + cache_creation·1.25·in + output·out, per 1M. Thinking is part of output_tokens.
# Nothing (status 1) when the usage block is missing.
anthropic_call_cost() {
  local usd
  usd="$(printf '%s' "$1" | jq -re --argjson i "$2" --argjson c "$3" --argjson o "$4" '
    .usage | select(type == "object" and (.input_tokens | type) == "number" and (.output_tokens | type) == "number")
    | ((.cache_read_input_tokens // 0) | if type == "number" then . else 0 end) as $read
    | ((.cache_creation_input_tokens // 0) | if type == "number" then . else 0 end) as $write
    | (.input_tokens * $i + $read * $c + $write * $i * 1.25 + .output_tokens * $o) / 1000000' 2>/dev/null)" || return 1
  awk -v u="$usd" 'BEGIN { printf "%.8f\n", u }'
}

# anthropic_usage <response> — the log's token columns: prompt (all input, cached included), cached, output, thinking.
anthropic_usage() {
  local t
  t="$(printf '%s' "$1" | jq -r '.usage // empty | select(type == "object")
        | [((.input_tokens // 0) + (.cache_read_input_tokens // 0) + (.cache_creation_input_tokens // 0)),
           .cache_read_input_tokens, .output_tokens, .output_tokens_details.thinking_tokens]
        | map(if type == "number" then floor | tostring else "-" end) | join(" ")' 2>/dev/null)" || return 0
  lane_usage_line "$t"
}

# _anthropic_credits_spent <http> <body> — the balance is gone (billing_error, or the 400 "credit balance is too
# low"): asking again cannot help, next key.
_anthropic_credits_spent() {
  case "$1" in 400|402|403) ;; *) return 1 ;; esac
  printf '%s' "$2" | jq -e '.error | (.type // "") as $t | (.message // "" | ascii_downcase) as $m
    | $t == "billing_error" or ($m | test("credit balance is too low"))' >/dev/null 2>&1
}

run_anthropic_api() {
  local _lane=anthropic-api why
  if why="$(anthropic_lane_stop)"; then lane_not_run "$_lane" "$why"; return 1; fi
  _credit_load_keys anthropic || { lane_no_key "$_lane" "$CREDIT_KEYS_WHY"; return 1; }

  local model p_in p_cache p_out
  model="$(lane_model "$_lane")"
  lane_model_ok "$_lane" "$model" || return 1
  anthropic_price "$model" >/dev/null || {
    lane_no_key "$_lane" "no price for model '$model' — set ZUVO_ANTHROPIC_PRICE=\"in,cached,out\" (USD per 1M tokens) so every call is accounted"
    return 1; }

  # Thinking is left to the model (adaptive); effort sets its depth. No temperature: API version 2026-10-21 refuses it.
  # fallbacks "default": a refused request (a security review can look like the `cyber` category) is re-run on the
  # fallback model inside the same call, priced at that model's rate below.
  local effort="${ZUVO_ANTHROPIC_EFFORT:-medium}"
  case "$effort" in low|medium|high|xhigh|max) ;; *) effort=medium ;; esac
  record_lane_effort "$_lane" "$effort"
  local payload_file="$JSON_TMPDIR/anthropic_api_payload.json"
  printf '%s' "$REVIEW_PROMPT" | jq -Rs --arg m "$model" --arg e "$effort" \
    '{model:$m, max_tokens:16000, output_config:{effort:$e}, fallbacks:"default", messages:[{role:"user", content:.}]}' \
    > "$payload_file" || { echo "  WARN: $_lane: the request could not be built (jq failed)" >&2; return 1; }

  local rc=0
  # The URL is fixed: the key goes to Anthropic only. An API key travels as x-api-key, never as a Bearer token.
  CREDIT_AUTH_PREFIX="x-api-key: " credit_request anthropic "https://api.anthropic.com/v1/messages" "$payload_file" \
    _anthropic_credits_spent "anthropic-version: 2026-10-21" "anthropic-beta: server-side-fallback-2026-07-01" || return $?
  credit_answer_check "$_lane" || return $?

  # Accounting before the text check: a 2xx answer is billed whether or not it is a usable review. Priced at the model
  # that answered (a fallback bills at its own rate).
  local served cost gen price
  served="$(printf '%s' "$CR_RESPONSE" | jq -r '.model // empty' 2>/dev/null)"
  anthropic_usage "$CR_RESPONSE"
  if ! price="$(anthropic_price "${served:-$model}")"; then
    echo "  WARN: $_lane: no price for the model that answered ('$served') — this call is recorded at $model's rate" >&2
    price="$(anthropic_price "$model")"
  fi
  if [[ -n "$price" ]]; then
    read -r p_in p_cache p_out <<< "$price"
    cost="$(anthropic_call_cost "$CR_RESPONSE" "$p_in" "$p_cache" "$p_out")" \
      || echo "  WARN: $_lane: the answer has no usage block — this call's cost is not recorded" >&2
  fi
  gen="$(printf '%s' "$CR_RESPONSE" | jq -r '.id // empty' 2>/dev/null)"
  lane_or_call_add anthropic "${cost:-}" "$gen"
  echo "  Anthropic API tokens: $(printf '%s' "$CR_RESPONSE" | jq -r '"\(.usage.input_tokens // "?") in / \(.usage.output_tokens // "?") out"' 2>/dev/null), \$${cost:-?}${served:+ ($served)}" >&2

  if [[ "$(printf '%s' "$CR_RESPONSE" | jq -r '.stop_reason // empty' 2>/dev/null)" == refusal ]]; then
    echo "  WARN: $_lane: the model declined the review (refusal: $(printf '%s' "$CR_RESPONSE" | jq -r '.stop_details.category // "?"' 2>/dev/null))" >&2
    return 1
  fi
  # A review cut by the token limit still carries the findings written so far: kept, but the WARN says it is partial.
  [[ "$(printf '%s' "$CR_RESPONSE" | jq -r '.stop_reason // empty' 2>/dev/null)" == max_tokens ]] \
    && echo "  WARN: $_lane: the review hit max_tokens — the text below is incomplete" >&2
  credit_review_text "$_lane" "$(printf '%s' "$CR_RESPONSE" | jq -r '[.content[]? | select(.type == "text") | .text] | join("")' 2>/dev/null)" || rc=$?
  return $rc
}
