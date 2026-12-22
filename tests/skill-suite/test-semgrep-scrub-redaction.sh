#!/usr/bin/env bash
# The semgrep scrub in the security-audit pipeline must drop EVERY field where semgrep copies matched source.
# Catches: a scrub that removes only extra.lines and keeps extra.metavars.*.abstract_content and
# extra.fixed_lines, which carry the same secret into semgrep.json, the report and the transcript.
#
# (1) ~/.zuvo/semgrep-scrub on a fixture with a FAKE secret planted in lines, fixed_lines, fix, abstract_content,
#     propagated_value, dataflow_trace and in fields it has never heard of (allowlist, not denylist): the secret is gone, the rule id and positions stay.
# (2) The scrub fails closed: input that is not a semgrep object writes nothing.
# (3) skills/security-audit/SKILL.md pipes `semgrep --json` through the helper and never writes raw output.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRUB="$ROOT/scripts/zuvo-home/semgrep-scrub"
SKILL="$ROOT/skills/security-audit/SKILL.md"
fail=0
pass() { printf 'PASS: %s\n' "$1"; }
bad()  { printf 'FAIL: %s\n' "$1"; fail=1; }

command -v python3 >/dev/null 2>&1 || { echo "SKIP: python3 not installed"; exit 0; }
[ -x "$SCRUB" ] || { bad "scripts/zuvo-home/semgrep-scrub is missing or not executable"; exit 1; }

FAKE='sk_live_FAKESEMGREP0123456789ab'
FAKE2='fakeabstractpassw0rd-77'
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/semgrep.json" <<EOF
{"version": "1.0.0", "paths": {"scanned": ["src/app.js"], "skipped": [{"path": "x", "details": "$FAKE2"}]}, "errors": [{"type": ["PartialParsing", [{"path": "$FAKE2"}]], "level": "warn", "code": 3, "path": "src/cfg.tpl", "nested": ["x", "$FAKE2"], "message": "Syntax error near $FAKE2", "spans": [{"file": "src/cfg.tpl", "context": "key=$FAKE2"}]}], "results": [{
  "check_id": "generic.secrets.hardcoded-credential", "path": "src/app.js", "unknown_result_key": "$FAKE",
  "start": {"line": 3, "col": 1, "offset": 40}, "end": {"line": 3, "col": 40, "offset": 79},
  "extra": {
    "message": "Hardcoded credential $FAKE and $FAKE2 in \$KEY", "severity": "ERROR", "metadata": {"cwe": ["CWE-798"], "fix": "rotate the key and use a vault"},
    "lines": "const STRIPE = \"$FAKE\";",
    "fixed_lines": ["const STRIPE = \"$FAKE\"; // moved"],
    "fix": "const STRIPE = process.env.X || \"$FAKE\";",
    "future_match_text": "$FAKE", "sca_info": {"reachable": "$FAKE2"},
    "rendered_fix": "const STRIPE = \"$FAKE\";",
    "fix_regex": {"regex": "$FAKE", "replacement": "x"},
    "metavars": {"\$KEY": {"start": {"line": 3, "col": 7, "offset": 46}, "end": {"line": 3, "col": 13, "offset": 52},
                           "abstract_content": "$FAKE", "unique_id": {"type": "AST", "md5sum": "$FAKE2"},
                           "propagated_value": {"svalue_abstract_content": "$FAKE2",
                                                "svalue_start": {"line": 1, "col": 1, "offset": 0}}}},
    "dataflow_trace": {"taint_source": ["CliLoc", [{"path": "src/app.js"}, "$FAKE"]]}
  }}]}
EOF

OUT="$TMP/out.json"
if "$SCRUB" < "$TMP/semgrep.json" > "$OUT" && [ -s "$OUT" ]; then pass "scrub exits 0 on a semgrep result"; else bad "scrub failed or wrote nothing on a valid result"; exit 1; fi

for secret in "$FAKE" "$FAKE2"; do
  # report the length of the planted value, never the value
  if grep -qF -- "$secret" "$OUT"; then bad "a planted secret survived the scrub (value length ${#secret})"; else pass "planted secret (length ${#secret}) is gone"; fi
done
for field in future_match_text sca_info unknown_result_key skipped lines fixed_lines fix_regex rendered_fix unique_id md5sum nested abstract_content svalue_abstract_content propagated_value dataflow_trace spans; do
  if grep -q "\"$field\"" "$OUT"; then bad "field '$field' is still in the output"; else pass "field '$field' dropped"; fi
done
if python3 - "$OUT" <<'PY'
import json, sys
r = json.load(open(sys.argv[1]))["results"][0]
assert r["check_id"] == "generic.secrets.hardcoded-credential" and r["path"] == "src/app.js"
assert r["start"]["line"] == 3 and r["extra"]["severity"] == "ERROR"
assert r["extra"]["metavars"]["$KEY"]["start"]["offset"] == 46
assert r["extra"]["metadata"]["fix"] == "rotate the key and use a vault"   # rule metadata is not match text
assert r["extra"]["message"].startswith("Hardcoded credential [redacted] and [redacted] in")  # a bound value is cut out of the message
assert "fix" not in r["extra"]
assert set(r["extra"]) == {"message", "severity", "metadata", "metavars"}, sorted(r["extra"])   # allowlist: unknown fields are dropped
assert json.load(open(sys.argv[1]))["paths"] == {"scanned": ["src/app.js"]}
e = json.load(open(sys.argv[1]))["errors"][0]
assert e == {"level": "warn", "code": 3, "path": "src/cfg.tpl"}, e   # scalars kept; the nested "type" list and message dropped
PY
then pass "rule id, path, positions and metavar offsets are kept"; else bad "the scrub dropped more than the match text"; fi

# fail closed: not JSON, and JSON that is not a semgrep object
for input in 'not json {"lines": "x"}' '[1, 2]' '{"errors": [{"message": "quotes source"}]}' '{"results": [{"extra": "a string"}]}' '{"results": null}' '{"results": [], "errors": {"message": "quotes source"}}' '{"results": [1]}'; do
  rc=0; printf '%s' "$input" | "$SCRUB" > "$TMP/closed.json" 2> "$TMP/closed.err" || rc=$?
  if [ "$rc" -eq 1 ] && [ ! -s "$TMP/closed.json" ] && [ "$(cut -c1-14 "$TMP/closed.err")" = "semgrep-scrub:" ]; then pass "fails closed on '${input:0:30}' (exit 1, no output, deliberate message)"; else bad "did not fail closed on '${input:0:30}' (exit $rc)"; fi
done

# a clean scan is not an error, and a usage error is exit 2
rc=0; printf '%s' '{"results": [], "errors": []}' | "$SCRUB" > "$TMP/empty.json" 2>/dev/null || rc=$?
if [ "$rc" -eq 0 ] && [ -s "$TMP/empty.json" ]; then pass "an empty scan (no results) is valid output, exit 0"; else bad "an empty scan was treated as invalid (exit $rc)"; fi
rc=0; "$SCRUB" --bogus < /dev/null > /dev/null 2>&1 || rc=$?
if [ "$rc" -eq 2 ]; then pass "an unknown argument is a usage error (exit 2)"; else bad "unknown argument exited $rc, expected 2"; fi

# the skill uses the helper and no semgrep --json line bypasses it
if awk '/semgrep .*--json/ && /~\/\.zuvo\/semgrep-scrub/ && />[ ]*zuvo\/audits\/artifacts\/security\/semgrep\.json/ {f=1} END{exit !f}' "$SKILL"; then
  pass "security-audit pipes semgrep --json through ~/.zuvo/semgrep-scrub"
else
  bad "security-audit does not pipe semgrep --json through ~/.zuvo/semgrep-scrub"
fi
if awk '/semgrep .*--json/ && !/semgrep-scrub/ {f=1} END{exit !f}' "$SKILL"; then bad "security-audit has a semgrep --json line that bypasses the scrub"; else pass "no semgrep --json line bypasses the scrub"; fi

# a failing semgrep must fail the pipeline too (pipefail), not leave an empty-results semgrep.json
if awk '/set -o pipefail; semgrep .*--json/ {f=1} END{exit !f}' "$SKILL"; then pass "the semgrep pipeline runs under pipefail"; else bad "the semgrep pipeline is not under pipefail: a failed semgrep could leave a file that reads as no findings"; fi

exit "$fail"
