#!/usr/bin/env bash
# The semgrep scrub in the security-audit pipeline must drop EVERY field where semgrep copies matched source.
# Catches: a scrub that removes only extra.lines and keeps extra.metavars.*.abstract_content and
# extra.fixed_lines, which carry the same secret into semgrep.json, the report and the transcript.
#
# (1) ~/.zuvo/semgrep-scrub on a fixture with a FAKE secret planted in lines, fixed_lines, fix, abstract_content,
#     propagated_value and dataflow_trace: the secret is gone, the rule id and positions stay.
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
{"version": "1.0.0", "errors": [{"type": "PartialParsing", "level": "warn", "code": 3, "path": "src/cfg.tpl", "message": "Syntax error near $FAKE2", "spans": [{"file": "src/cfg.tpl", "context": "key=$FAKE2"}]}], "results": [{
  "check_id": "generic.secrets.hardcoded-credential", "path": "src/app.js",
  "start": {"line": 3, "col": 1, "offset": 40}, "end": {"line": 3, "col": 40, "offset": 79},
  "extra": {
    "message": "Hardcoded credential $FAKE in \$KEY", "severity": "ERROR", "metadata": {"cwe": ["CWE-798"], "fix": "rotate the key and use a vault"},
    "lines": "const STRIPE = \"$FAKE\";",
    "fixed_lines": ["const STRIPE = \"$FAKE\"; // moved"],
    "fix": "const STRIPE = process.env.X || \"$FAKE\";",
    "fix_regex": {"regex": "$FAKE", "replacement": "x"},
    "metavars": {"\$KEY": {"start": {"line": 3, "col": 7, "offset": 46}, "end": {"line": 3, "col": 13, "offset": 52},
                           "abstract_content": "$FAKE",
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
for field in lines fixed_lines fix_regex abstract_content svalue_abstract_content propagated_value dataflow_trace spans; do
  if grep -q "\"$field\"" "$OUT"; then bad "field '$field' is still in the output"; else pass "field '$field' dropped"; fi
done
if python3 - "$OUT" <<'PY'
import json, sys
r = json.load(open(sys.argv[1]))["results"][0]
assert r["check_id"] == "generic.secrets.hardcoded-credential" and r["path"] == "src/app.js"
assert r["start"]["line"] == 3 and r["extra"]["severity"] == "ERROR"
assert r["extra"]["metavars"]["$KEY"]["start"]["offset"] == 46
assert r["extra"]["metadata"]["fix"] == "rotate the key and use a vault"   # rule metadata is not match text
assert r["extra"]["message"].startswith("Hardcoded credential [redacted] in")  # a bound value is cut out of the message
assert "fix" not in r["extra"]
PY
then pass "rule id, path, positions and metavar offsets are kept"; else bad "the scrub dropped more than the match text"; fi

# fail closed: not JSON, and JSON that is not a semgrep object
for input in 'not json {"lines": "x"}' '[1, 2]' '{"errors": [{"message": "quotes source"}]}' '{"results": [{"extra": "a string"}]}' '{"results": null}'; do
  rc=0; printf '%s' "$input" | "$SCRUB" > "$TMP/closed.json" 2>/dev/null || rc=$?
  if [ "$rc" -eq 1 ] && [ ! -s "$TMP/closed.json" ]; then pass "fails closed on unparseable input (exit 1, no output)"; else bad "did not fail closed (exit $rc)"; fi
done

# the skill uses the helper and no semgrep --json line bypasses it
if awk '/semgrep .*--json/ && /~\/\.zuvo\/semgrep-scrub/ && />[ ]*zuvo\/audits\/artifacts\/security\/semgrep\.json/ {f=1} END{exit !f}' "$SKILL"; then
  pass "security-audit pipes semgrep --json through ~/.zuvo/semgrep-scrub"
else
  bad "security-audit does not pipe semgrep --json through ~/.zuvo/semgrep-scrub"
fi
if awk '/semgrep .*--json/ && !/semgrep-scrub/ {f=1} END{exit !f}' "$SKILL"; then bad "security-audit has a semgrep --json line that bypasses the scrub"; else pass "no semgrep --json line bypasses the scrub"; fi

exit "$fail"
