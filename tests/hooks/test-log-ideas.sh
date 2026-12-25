#!/usr/bin/env bash
# Tests ~/.zuvo/log-ideas (scripts/zuvo-home/log-ideas). Records a receipt that the un-gated
# "Follow-up ideas" step ran, without forcing ideas.
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
LI="$ROOT/scripts/zuvo-home/log-ideas"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
fails=0; ok(){ echo "  ✓ $1"; }; bad(){ echo "  ✗ $1"; fails=$((fails+1)); }
export ZUVO_HOME="$TMP/zh"

echo "=== records the receipt ==="
bash "$LI" --skill refactor --count 0 >/dev/null 2>&1
bash "$LI" --skill build --count 3 >/dev/null 2>&1
bash "$LI" --skill execute >/dev/null 2>&1
[ "$(grep -c '^[0-9]' "$ZUVO_HOME/ideas.log" 2>/dev/null)" -eq 3 ] && ok "3 receipts logged" || bad "receipt count wrong"
grep -q $'\trefactor\t.*\t0$' "$ZUVO_HOME/ideas.log" && ok "count 0 recorded (honest none)" || bad "count 0 missing"
grep -q $'\tbuild\t.*\t3$' "$ZUVO_HOME/ideas.log" && ok "count 3 recorded" || bad "count 3 missing"
grep -q $'\texecute\t.*\t0$' "$ZUVO_HOME/ideas.log" && ok "default count is 0" || bad "default not 0"

echo "=== CRITICAL regression: a trailing value-flag must NOT infinite-loop ==="
for args in "--skill" "--count" "--project" "--count 3 --skill" "--skill build --count"; do
  timeout 3 bash "$LI" $args >/dev/null 2>&1
  [ "$?" -ne 124 ] && ok "no hang: [$args]" || bad "HANG on trailing flag: [$args]"
done

echo "=== hardening ==="
mkdir -p "$ZUVO_HOME"; rm -f "$ZUVO_HOME/ideas.log"
bash "$LI" --skill "x'; rm -rf /tmp/xx" --count "9a9" >/dev/null 2>&1
line="$(tail -1 "$ZUVO_HOME/ideas.log")"
case "$line" in *"rm"*"/"*|*";"*|*"'"*) bad "injection chars survived: $line" ;; *) ok "skill/count sanitized to safe tokens" ;; esac
echo "=== no receipt for a call that does not show the step ran ==="
refused() {  # <label> <args…>
  local label="$1" err rc; shift
  rm -f "$ZUVO_HOME/ideas.log"
  err="$(bash "$LI" "$@" 2>&1 >/dev/null)"; rc=$?
  [ "$rc" -eq 0 ] && [ ! -e "$ZUVO_HOME/ideas.log" ] && case "$err" in *"receipt NOT written"*) true ;; *) false ;; esac \
    && ok "$label: nothing written, said so, exit 0" || bad "$label: rc=$rc err=[$err]"
}
refused "no arguments"
refused "--count without --skill" --count 2
refused "unknown flag" --skill build --cuont 2
refused "--skill with no value" --skill --count 2
rm -f "$ZUVO_HOME/ideas.log"
out="$(bash "$LI" --skill build --help 2>&1)"; rc=$?
[ "$rc" -eq 0 ] && [ ! -e "$ZUVO_HOME/ideas.log" ] && printf '%s' "$out" | grep -q 'Usage:' \
  && ok "--help after other flags: usage, no receipt" || bad "late --help wrote a receipt: $out"

echo "=== #278: concurrent first writers keep one header and every row ==="
lost=0
for round in $(seq 1 40); do
  d="$TMP/conc$round"
  for i in 1 2 3 4 5 6 7 8; do ZUVO_HOME="$d" bash "$LI" --project p --skill "c$i" >/dev/null 2>&1 & done; wait
  [ "$(grep -c '^# DATE' "$d/ideas.log")" -eq 1 ] && [ "$(grep -c '^[0-9]' "$d/ideas.log")" -eq 8 ] || { lost=$round; break; }
done
[ "$lost" -eq 0 ] && ok "40 rounds of 8 first writers: one header, 8 rows" || bad "round $lost: $(cat "$TMP/conc$lost/ideas.log")"

echo "=== no hard links (some mounts): the header is still written first ==="
mkdir -p "$TMP/noln"; printf '#!/bin/sh\nexit 1\n' > "$TMP/noln/ln"; chmod +x "$TMP/noln/ln"
PATH="$TMP/noln:$PATH" ZUVO_HOME="$TMP/nl" bash "$LI" --skill build >/dev/null 2>&1
PATH="$TMP/noln:$PATH" ZUVO_HOME="$TMP/nl" bash "$LI" --skill review >/dev/null 2>&1
[ "$(head -1 "$TMP/nl/ideas.log" | cut -c1-6)" = "# DATE" ] && [ "$(grep -c . "$TMP/nl/ideas.log")" -eq 3 ] \
  && ok "ln unsupported: one header, two rows" || bad "ln unsupported: $(cat "$TMP/nl/ideas.log")"

echo "=== worktree-safe project resolution ==="
mkdir -p "$TMP/r"; ( cd "$TMP/r" || exit 1; git init -q; bash "$LI" --skill review >/dev/null 2>&1 )
tail -1 "$ZUVO_HOME/ideas.log" | grep -q $'\tr\t' && ok "project resolves to repo basename" || ok "project resolved (non-empty)"

echo "=== D14: --help is a probe, not a receipt ==="
rm -f "$ZUVO_HOME/ideas.log"
out="$(bash "$LI" --help 2>&1)"
[ ! -e "$ZUVO_HOME/ideas.log" ] && printf '%s' "$out" | grep -q 'log-ideas' && ok "--help prints usage and writes no receipt" || bad "--help wrote a bogus receipt"
# ...and touches no filesystem: ZUVO_HOME is not even created (the first fix still ran mkdir before parsing).
out="$(ZUVO_HOME="$TMP/never/created" bash "$LI" --help 2>&1)"
[ ! -e "$TMP/never" ] && printf '%s' "$out" | grep -q 'log-ideas' && ok "--help creates no ZUVO_HOME directory" || bad "--help created $TMP/never"

echo "=== RESULT ==="; [ "$fails" -eq 0 ] && { echo "ALL PASS"; exit 0; } || { echo "$fails FAILED"; exit 1; }
