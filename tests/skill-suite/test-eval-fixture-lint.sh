#!/usr/bin/env bash
# test-eval-fixture-lint.sh — the eval corpus must not carry answer keys, and the
# lint that enforces it must catch the leak shapes it exists for.
#
# Asserts:
#   (a) REAL CORPUS — scripts/lint-eval-fixtures.py exits 0 on evals/*.evals.json.
#   (b) REJECTS — one fixture per leak shape exits 1 and names the corpus file:
#       PLANTED marker (also glued to its comment opener), SAFE: label, upper-case
#       EXPECT: label, "must not be flagged" hint, a gate ID or rule ID in a comment,
#       a WCAG criterion in an HTML comment or on a continuation line of a block
#       comment, a verdict adjective, a named vulnerability class, a trailing
#       comment on a code line, and a prompt that points at labels (either word
#       order). Each must exit exactly 1 and print the diagnostic for its corpus.
#       A corpus with null fields must not crash the lint, and an empty evals dir
#       must fail rather than report "clean".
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

# expect_reject <stem> <label> <diagnostic-regex>: exit exactly 1, and the output names the
# corpus file, eval 1 and the expected reason (a parse error or crash cannot satisfy it).
expect_reject() {
  local out rc
  out="$(python3 "$LINT" "$TMP/$1.evals.json" 2>&1)"; rc=$?
  if [ "$rc" -eq 1 ] && printf '%s' "$out" | python3 -c "
import re, sys
o = sys.stdin.read()
sys.exit(0 if re.search(r'$1\.evals\.json eval 1 .*$3', o) and 'Traceback' not in o else 1)"; then
    pass "rejects: $2"
  else
    bad "should reject ($2) with /$3/; rc=$rc out=$out"
  fi
}
expect_accept() { # <stem> <label>
  local out rc
  out="$(python3 "$LINT" "$TMP/$1.evals.json" 2>&1)"; rc=$?
  if [ "$rc" -eq 0 ]; then pass "accepts: $2"; else bad "should accept ($2); rc=$rc out=$out"; fi
}

# (a) the shipped corpus is clean
if out="$(python3 "$LINT" 2>&1)"; then pass "real corpus has no answer keys"; else bad "real corpus: $out"; fi

# (b) leak shapes
corpus planted  src/a.ts   $'// PLANTED (injection): query is built by concatenation\nexport const a = 1;\n'
expect_reject planted "PLANTED marker" "PLANTED marker"
corpus glued    Dockerfile $'FROM node:20\n#PLANTED root user\n'
expect_reject glued "comment glued to its opener" "PLANTED marker"
corpus safe     src/a.ts   $'// SAFE: bound parameter\nexport const a = 1;\n'
expect_reject safe "SAFE: label" "SAFE: label"
corpus expect   Dockerfile $'# EXPECT: K2-root-user\nFROM node:20\n'
expect_reject expect "upper-case EXPECT: label" "EXPECT: label"
corpus ruleid   src/a.ts   $'// K2-root-user\nexport const a = 1;\n'
expect_reject ruleid "full rule ID in a comment" "gate/dimension ID"
corpus noflag   src/a.ts   $'// Must NOT be flagged here.\nexport const a = 1;\n'
expect_reject noflag "must-not-be-flagged hint" "must-not-be-flagged"
corpus gateid   src/a.ts   $'// D7: one query per id\nexport const a = 1;\n'
expect_reject gateid "gate ID in a comment" "gate/dimension ID"
corpus gateglue src/a.ts   $'//D7 one query per id\nexport const a = 1;\n'
expect_reject gateglue "gate ID glued to the comment opener" "gate/dimension ID"
corpus vulnclass src/a.ts  $'// SQL injection\nexport const a = 1;\n'
expect_reject vulnclass "vulnerability class named" "vulnerability class named"
corpus wcag     index.html $'<img src="a.png" alt="x">\n<!-- alt text present (WCAG 1.1.1). -->\n'
expect_reject wcag "WCAG criterion in an HTML comment" "WCAG criterion"
corpus block    src/a.ts   $'/*\n  start of note\n  PLANTED here\n*/\nexport const a = 1;\n'
expect_reject block "answer key on a continuation line of a block comment" "PLANTED marker"
corpus verdict  src/a.ts   $'// EFFICIENT: single pass\nexport const a = 1;\n'
expect_reject verdict "verdict adjective" "verdict adjective"
corpus trailing src/a.ts   $'export const a = 1; // PLANTED bug\n'
expect_reject trailing "trailing comment on a code line" "PLANTED marker"
corpus prompt   src/a.ts   $'export const a = 1;\n' 'Audit the files; each one is labelled with a comment naming its defect.'
expect_reject prompt "prompt that points the auditor at labels" "prompt: points the auditor at labels"
corpus prompt2  src/a.ts   $'export const a = 1;\n' 'Read the comments marked in each file, then report.'
expect_reject prompt2 "prompt that names the comments first" "prompt: points the auditor at labels"

corpus pydoc    src/a.py   $'\"\"\"PLANTED: concatenated query\"\"\"\nA = 1\n'
expect_reject pydoc "one-line Python docstring" "PLANTED marker"
corpus pydoc2   src/a.py   $'\'\'\'\nPLANTED: concatenated query\n\'\'\'\nA = 1\n'
expect_reject pydoc2 "multi-line single-quote Python docstring" "PLANTED marker"
corpus hexcmt   conf.yaml  $'primary: #ffffff  # PLANTED: low contrast\n'
expect_reject hexcmt "comment after a hex colour on the same line" "PLANTED marker"
corpus pathleak src/god-file.ts $'export const a = 1;\n'
expect_reject pathleak "fixture file name states the verdict" "file name states the verdict"
corpus prompt3  src/a.ts   $'export const a = 1;\n' 'The comments in src/a.ts reveal the defect.'
expect_reject prompt3 "prompt naming comments around a dotted file name" "prompt: points the auditor at labels"

# null fields must not crash the lint (it reports, or skips, and never raises)
python3 - "$TMP/nulls.evals.json" <<'PY'
import json, sys
json.dump({"skill_name": "n", "evals": [{"id": 1, "prompt": None, "expected_output": "e", "files": [],
  "assertions": [], "fixtures": [{"path": None, "content": None}]}]}, open(sys.argv[1], "w"))
PY
out="$(python3 "$LINT" "$TMP/nulls.evals.json" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && ! printf '%s' "$out" | python3 -c "import sys; sys.exit(0 if 'Traceback' in sys.stdin.read() else 1)"; then pass "null fields do not crash the lint"; else bad "null fields crash the lint: rc=$rc out=$out"; fi

# an empty evals dir is an error, never "clean"
mkdir -p "$TMP/empty"
if python3 "$LINT" --evals-dir "$TMP/empty" >/dev/null 2>&1; then bad "empty evals dir must fail"; else pass "empty evals dir fails"; fi

# (c) legitimate code and prose
corpus colour   conf.yaml  $'primary: #fff  # brand colour\n'
expect_accept colour "CSS colour literal followed by an ordinary comment"
corpus legit    src/a.ts   $'// src/a.ts\nimport x from "http://example.com/D7";\nconst D7 = 1;\nconst colour = "#fff"; // brand colour\nexport const a = D7;\n'
expect_accept legit "identifier D7, URL, CSS colour and a plain comment"
corpus plan     docs/plan.md $'- Expected: exit 0, output contains `PASS`\n'
expect_accept plan "'Expected:' in a plan document"

# (d) exemption applies to a default run only. The directory also holds a clean corpus, so
# "skipped" cannot be satisfied by an unimplemented --evals-dir.
EX_DIR="$TMP/exempt"; mkdir -p "$EX_DIR"
python3 - "$EX_DIR" <<'PY'
import json, sys, os
d = sys.argv[1]
def corpus(name, content):
    json.dump({"skill_name": name, "evals": [{"id": 1, "prompt": "p", "expected_output": "e", "files": [],
      "assertions": ["The audit records a finding at its file:line."],
      "fixtures": [{"path": "src/a.ts", "content": content}]}]}, open(os.path.join(d, name + ".evals.json"), "w"))
corpus("write-tests", "// PLANTED bug\nexport const a = 1;\n")
corpus("other", "export const a = 1;\n")
PY
# EXEMPT is empty in the shipped lint (no corpus is owned by an open PR), so the test patches in one entry.
lint_with_exempt() {
  python3 -c 'import importlib.util, sys
spec = importlib.util.spec_from_file_location("lint_eval_fixtures", sys.argv[1])
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
mod.EXEMPT = {"write-tests.evals.json": "test exemption"}
sys.exit(mod.main(sys.argv[2:]))' "$LINT" "$@"
}
out="$(lint_with_exempt --evals-dir "$EX_DIR" 2>&1)"; rc=$?
if [ "$rc" -eq 0 ] && printf '%s' "$out" | python3 -c "import sys; sys.exit(0 if '1 corpus file(s) clean, 1 exempt skipped' in sys.stdin.read() else 1)"; then
  pass "exempt corpus skipped on a default run, the other one scanned"
else bad "default run over exempt dir: rc=$rc out=$out"; fi
out="$(lint_with_exempt "$EX_DIR/write-tests.evals.json" 2>&1)"; rc=$?
if [ "$rc" -eq 1 ] && printf '%s' "$out" | python3 -c "import sys; sys.exit(0 if 'write-tests.evals.json eval 1 fixture src/a.ts:1: PLANTED marker' in sys.stdin.read() else 1)"; then
  pass "exempt corpus linted when named explicitly"
else bad "explicit lint of exempt corpus: rc=$rc out=$out"; fi

if [ "$fail" -eq 0 ]; then echo "ALL PASSED"; else echo "SOME FAILED"; fi
exit "$fail"
