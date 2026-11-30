#!/usr/bin/env bash
# test-eval-fixture-lint.sh — the eval corpus must not carry answer keys, and the
# lint that enforces it must catch the leak shapes it exists for.
#
# Asserts:
#   (a) REAL CORPUS — scripts/lint-eval-fixtures.py exits 0 on evals/*.evals.json.
#   (b) REJECTS — one fixture per leak shape exits 1 and names the corpus file:
#       PLANTED marker, SAFE: label, upper-case EXPECT: label, "must not be
#       flagged" hint, a gate ID in a comment, a WCAG criterion in an HTML
#       comment, a verdict adjective, and a prompt that points at labels.
#   (c) ACCEPTS — code that merely contains the tokens is not a hit: an identifier
#       named D7, a URL with //, a CSS colour, a plan document saying "Expected:
#       exit 0", an ordinary descriptive comment.
#   (d) EXEMPTION — a corpus named in EXEMPT is skipped on a default run but still
#       linted when named explicitly, so the exemption cannot hide it from a
#       direct call.
# A lint that always printed "clean" would fail (b).
# bash 3.2-compatible (macOS default).
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
LINT="$ROOT/scripts/lint-eval-fixtures.py"
fail=0
pass() { printf 'PASS: %s\n' "$1"; }
bad()  { printf 'FAIL: %s\n' "$1"; fail=1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# corpus <name> <fixture-path> <fixture-content-json-string> [prompt]
corpus() {
  python3 - "$TMP/$1.evals.json" "$1" "$2" "$3" "${4:-Run the audit on the file.}" <<'PY'
import json, sys
out, stem, path, content, prompt = sys.argv[1:6]
json.dump({"skill_name": stem, "evals": [{
    "id": 1, "prompt": prompt, "expected_output": "e", "files": [path],
    "assertions": ["The audit records a finding at its file:line."],
    "fixtures": [{"path": path, "content": content}]}]}, open(out, "w"))
PY
}

expect_reject() { # <stem> <label>
  local out
  out="$(python3 "$LINT" "$TMP/$1.evals.json" 2>&1)"; local rc=$?
  if [ "$rc" -eq 1 ] && printf '%s' "$out" | python3 -c "import sys; sys.exit(0 if '$1.evals.json' in sys.stdin.read() else 1)"; then
    pass "rejects: $2"
  else
    bad "should reject ($2); rc=$rc out=$out"
  fi
}
expect_accept() { # <stem> <label>
  local out
  out="$(python3 "$LINT" "$TMP/$1.evals.json" 2>&1)"; local rc=$?
  if [ "$rc" -eq 0 ]; then pass "accepts: $2"; else bad "should accept ($2); rc=$rc out=$out"; fi
}

# (a) the shipped corpus is clean
if out="$(python3 "$LINT" 2>&1)"; then pass "real corpus has no answer keys"; else bad "real corpus: $out"; fi

# (b) leak shapes
corpus planted  src/a.ts   $'// PLANTED (injection): query is built by concatenation\nexport const a = 1;\n'
expect_reject planted "PLANTED marker"
corpus safe     src/a.ts   $'// SAFE: bound parameter\nexport const a = 1;\n'
expect_reject safe "SAFE: label"
corpus expect   Dockerfile $'# EXPECT: K2-root-user\nFROM node:20\n'
expect_reject expect "upper-case EXPECT: label"
corpus noflag   src/a.ts   $'// Must NOT be flagged as a hardcoded secret.\nexport const a = 1;\n'
expect_reject noflag "must-not-be-flagged hint"
corpus gateid   src/a.ts   $'// D7 (N+1): one query per id\nexport const a = 1;\n'
expect_reject gateid "gate ID in a comment"
corpus wcag     index.html $'<img src="a.png" alt="x">\n<!-- alt text present (WCAG 1.1.1). -->\n'
expect_reject wcag "WCAG criterion in an HTML comment"
corpus verdict  src/a.ts   $'// EFFICIENT: single pass\nexport const a = 1;\n'
expect_reject verdict "verdict adjective"
corpus trailing src/a.ts   $'export const a = 1; // PLANTED bug\n'
expect_reject trailing "trailing comment on a code line"
corpus prompt   src/a.ts   $'export const a = 1;\n' 'Audit the files; each one is labelled with a comment naming its defect.'
expect_reject prompt "prompt that points the auditor at labels"

# (c) legitimate code and prose
corpus legit    src/a.ts   $'// src/a.ts\nimport x from "http://example.com/D7";\nconst D7 = 1;\nconst colour = "#fff"; // brand colour\nexport const a = D7;\n'
expect_accept legit "identifier D7, URL, CSS colour and a plain comment"
corpus plan     docs/plan.md $'- Expected: exit 0, output contains `PASS`\n'
expect_accept plan "'Expected:' in a plan document"

# (d) exemption applies to a default run only
EX_DIR="$TMP/exempt"; mkdir -p "$EX_DIR"
python3 - "$EX_DIR/write-tests.evals.json" <<'PY'
import json, sys
json.dump({"skill_name": "write-tests", "evals": [{"id": 1, "prompt": "p", "expected_output": "e", "files": [],
  "assertions": ["The audit records a finding at its file:line."],
  "fixtures": [{"path": "src/a.ts", "content": "// BUG: off by one\nexport const a = 1;\n"}]}]}, open(sys.argv[1], "w"))
PY
if python3 "$LINT" --evals-dir "$EX_DIR" >/dev/null 2>&1; then pass "exempt corpus skipped on a default run"; else bad "exempt corpus should be skipped on a default run"; fi
if python3 "$LINT" "$EX_DIR/write-tests.evals.json" >/dev/null 2>&1; then bad "exempt corpus named explicitly must still be linted"; else pass "exempt corpus linted when named explicitly"; fi

if [ "$fail" -eq 0 ]; then echo "ALL PASSED"; else echo "SOME FAILED"; fi
exit "$fail"
