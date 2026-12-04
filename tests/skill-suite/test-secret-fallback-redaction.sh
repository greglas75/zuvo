#!/usr/bin/env bash
# The secret-scan fallback must never print a secret. Catches: a skill that falls back to a bare
# `rg -n "password\s*=\s*'..."` (prints the whole matching line, so the first run copies every key into the
# transcript, the report and the run log), and a redacting helper that regresses to echoing the value.
#
# (1) ~/.zuvo/secret-scan on a tree with PLANTED fake secrets: every hit is reported, no raw value appears.
# (2) The skills and the shared include that tell an agent how to fall back never show a raw secret grep.
#
# The planted values are fake. A failure names the file and the shape, never the value.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCAN="$ROOT/scripts/zuvo-home/secret-scan"
fail=0
pass() { printf 'PASS: %s\n' "$1"; }
bad()  { printf 'FAIL: %s\n' "$1"; fail=1; }

command -v python3 >/dev/null 2>&1 || { echo "SKIP: python3 not installed"; exit 0; }
[ -x "$SCAN" ] || { bad "scripts/zuvo-home/secret-scan is missing or not executable"; exit 1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/tree/src" "$TMP/tree/tests"

# Planted fakes. LONG ones show 4 characters; the SHORT one must show no characters at all.
V_STRIPE='sk_live_FAKE0123456789abcdefXYZ'
V_PASS='fakehunter2passw0rd'
V_SHORT='abc12345'
V_ENV='fakeenvsecretvalue99'
V_JWT='eyJFAKEHEADER0123.eyJFAKEPAYLOAD012.FAKESIGNATURE0123'
V_AKIA='AKIAFAKE0123456789AB'
V_TEST='fakeintestfilevalue77'
V_JSON='fakejsonsecretvalue55'
V_CLIENT='abc#deployment-note'
V_FNAME='sk_live_FAKEFILENAME0123456789'
V_DOLLAR='Pa$$w0rd-fake-prod-9'
V_YAML='fakeyamlsecret4455'
V_TYPED='faketypedvalue7788'
V_HIST='sk_live_FAKEHISTORY0123456789ab'
V_BT='faketemplatevalue4321'
V_REAL='nullsafe-Real-Secret-99'
V_OUT='fakeoutsidetreevalue11'
V_11='qzxwvut1234'      # 11 chars: length only
V_12='qzxwvuts1234'     # 12 chars: 4 characters + length

cat > "$TMP/tree/src/app.js" <<EOF
const STRIPE = "$V_STRIPE";
const password = "$V_PASS";
const cfg = { api_key: "$V_SHORT" };
const jwt = "$V_JWT";
const aws = "$V_AKIA";
const pub = process.env.NEXT_PUBLIC_API_SECRET;
-----BEGIN RSA PRIVATE KEY-----
EOF
printf 'DB_PASSWORD=%s\nAPP_NAME=demo\n' "$V_ENV" > "$TMP/tree/.env"
printf '{"password": "%s", "name": "demo"}\n' "$V_JSON" > "$TMP/tree/src/config.json"
printf 'VITE_API_KEY=%s\n' "$V_CLIENT" > "$TMP/tree/src/client.env.txt"
printf 'const password = "%s";\n' "$V_PASS" > "$TMP/tree/src/$V_FNAME.js"
python3 -c "print('a' * 300000)" > "$TMP/tree/src/generated.js"
printf 'const password = "%s";\napi_key: str = "%s"\n' "$V_DOLLAR" "$V_TYPED" > "$TMP/tree/src/settings.py"
printf 'db:\n  password: %s\n' "$V_YAML" > "$TMP/tree/src/app.yml"
printf 'const password = "%s";\nconst api_key = "%s";\n' "$V_11" "$V_12" > "$TMP/tree/src/edge.js"
printf 'const password = `%s`;\n' "$V_BT" > "$TMP/tree/src/bt.js"
printf 'const password = "%s";\n' "$V_REAL" > "$TMP/tree/src/ph.js"
printf -- '-----BEGIN PGP PRIVATE KEY BLOCK-----\n' > "$TMP/tree/src/key.asc"
printf 'a\fb\npassword = "%s"\n' "$V_PASS" > "$TMP/tree/src/ff.txt"
printf 'const password = "%s";\n' "$V_OUT" > "$TMP/outside.txt"
ln -s "$TMP/outside.txt" "$TMP/tree/src/link.txt"
printf 'const x = 1;\n' > "$TMP/tree/src/$(printf 'evil\nfake.js')"
python3 -c "
print('\n'.join(['a' * 1990] * 50))
print('\n'.join(['secret' * 330] * 50))" > "$TMP/tree/src/generated2.js"
printf 'import view from "./task-management-dashboard-view";\n' > "$TMP/tree/src/router.js"
printf 'const password = "%s";\n' "$V_TEST" > "$TMP/tree/tests/app.test.js"

check_scan() {   # $1 label, $2 target dir
  local label="$1" dir="$2" out rc=0
  out="$("$SCAN" "$dir" </dev/null 2>&1)" || rc=$?
  [ "$rc" -eq 0 ] || { bad "$label: secret-scan exited $rc"; return; }
  # no vacuous pass: every planted secret was FOUND (by rule and name) ...
  local want
  for want in 'vendor-token name=-' 'assigned-secret name=password' 'assigned-secret name=api_key' \
              'assigned-secret name=DB_PASSWORD' 'private-key' 'config.json:1: assigned-secret name=password' \
              'client-env-secret name=VITE_API_KEY' 'settings.py:1: assigned-secret name=password' \
              'settings.py:2: assigned-secret name=api_key' 'app.yml:2: assigned-secret name=password' 'client-env-secret name=NEXT_PUBLIC_API_SECRET'; do
    case "$out" in *"$want"*) ;; *) bad "$label: expected a hit for '$want'" ;; esac
  done
  # ... and none was PRINTED: not the value, not more than 4 characters of a long one
  # Stripe key, JWT and AWS id are three separate vendor-token hits (dropping a rule must not stay green)
  [ "$(printf '%s\n' "$out" | grep -c 'vendor-token')" -ge 3 ] || bad "$label: expected 3 vendor-token hits (stripe, jwt, aws)"
  local v leak=0
  for v in "$V_STRIPE" "$V_PASS" "$V_SHORT" "$V_ENV" "$V_JWT" "$V_AKIA" "$V_JSON" "$V_FNAME" "$V_CLIENT" \
           "$V_DOLLAR" "$V_YAML" "$V_TYPED"; do
    case "$out" in *"$v"*) bad "$label: raw secret (${#v} chars, starts ${v:0:4}) in the output"; leak=1 ;; esac
    if [ "${#v}" -ge 12 ]; then
      case "$out" in *"${v:0:5}"*) bad "$label: more than 4 characters of a ${#v}-char secret in the output"; leak=1 ;; esac
    fi
  done
  # a kebab-case import path is not a vendor token (no left boundary on sk-... once flagged it and rewrote the path)
  case "$out" in *'router.js'*) bad "$label: 'task-management-dashboard-view' was reported as a secret"; leak=1 ;; esac
  case "$out" in *'app.test.js'*) bad "$label: a hit in tests/app.test.js was reported (tests are skipped by default)"; leak=1 ;; esac
  case "$out" in *"$V_TEST"*) bad "$label: a test-path secret was scanned and printed (tests are skipped by default)"; leak=1 ;; esac
  # backtick values, PGP headers, form feeds in a file, dummy-word labels, symlinks out of the tree, control characters
  case "$out" in *'bt.js:1: assigned-secret name=password'*) ;; *) bad "$label: a backtick-quoted secret was missed" ;; esac
  case "$out" in *'key.asc:1: private-key'*) ;; *) bad "$label: a PGP private key header was missed" ;; esac
  case "$out" in *'ff.txt:2: assigned-secret'*) ;; *) bad "$label: a form feed in the file shifted the reported line" ;; esac
  case "$out" in *'ph.js:1: assigned-secret'*) ;; *) bad "$label: ph.js hit missing" ;; esac
  if printf '%s\n' "$out" | grep 'ph.js' | grep -q placeholder; then bad "$label: a real-looking value starting with 'null' was labelled placeholder"; fi
  case "$out" in *'link.txt'*|*"$V_OUT"*) bad "$label: a symlink to a file outside the tree was followed"; leak=1 ;; esac
  if printf '%s\n' "$out" | grep -q '^fake.js'; then bad "$label: a newline in a file name forged a hit line"; leak=1; fi
  case "$out" in *"$V_BT"*|*"$V_REAL"*) bad "$label: a backtick or placeholder-lookalike value was printed"; leak=1 ;; esac
  # the 11/12 character boundary: 11 shows its length only, 12 shows 4 characters + length
  case "$out" in *'edge.js:1: assigned-secret name=password value=[len=11]'*) ;; *) bad "$label: an 11-char value must show its length only"; leak=1 ;; esac
  case "$out" in *'edge.js:2: assigned-secret name=api_key value=qzxw...[len=12]'*) ;; *) bad "$label: a 12-char value must show 4 characters + length"; leak=1 ;; esac
  case "$out" in *"$V_11"*|*"$V_12"*|*"${V_11:0:5}"*) bad "$label: an edge-length value leaked"; leak=1 ;; esac
  # the short value shows its length only
  case "$out" in *'name=api_key value=[len=8]'*) ;; *) bad "$label: a short value must show its length only"; leak=1 ;; esac
  case "$out" in *'sk_l...[len='*) ;; *) bad "$label: a long value must show first 4 chars + length"; leak=1 ;; esac
  if [ "$leak" -eq 0 ]; then pass "$label: every planted secret found, none printed"; fi
}

# a 300 KB single line must not hang the scan (name rules backtrack quadratically on it)
python3 - "$SCAN" "$TMP/tree" <<'PYT' || bad "scan of a 300 KB line did not finish in 10 s"
import subprocess, sys
subprocess.run([sys.argv[1], sys.argv[2]], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, timeout=10, check=True)
PYT
check_scan "secret-scan on a plain directory" "$TMP/tree"

# the documented rg name-only fallback is EXECUTED: it must print names and no value
if command -v rg >/dev/null 2>&1; then
  doc_cmd="$(grep '^rg -n -o .*-r .\$1. ' "$ROOT/skills/security-audit/SKILL.md" | head -1)"
  [ -n "$doc_cmd" ] || bad "the documented rg name-only command was not found in skills/security-audit/SKILL.md"
  rg_out="$(cd "$TMP/tree" && eval "$doc_cmd" </dev/null 2>&1)" || bad "the documented rg name-only command failed"
  case "$rg_out" in *':password'*) ;; *) bad "the documented rg command printed no variable name" ;; esac
  rg_leak=0
  # (V_STRIPE is left out: the fixture also names a FILE after it, and rg prints paths by design)
  for v in "$V_PASS" "$V_ENV" "$V_SHORT" "$V_JSON" "$V_DOLLAR" "$V_TYPED" "$V_11" "$V_12"; do
    case "$rg_out" in *"${v:0:6}"*) bad "the documented rg command printed part of a value (starts ${v:0:2}..)"; rg_leak=1 ;; esac
  done
  if [ "$rg_leak" -eq 0 ]; then pass "the documented rg name-only fallback prints names, never a value"; fi
else
  echo "SKIP: rg not installed (documented rg fallback not executed)"
fi

if command -v git >/dev/null 2>&1; then
  # the .env is gitignored and untracked here: the scanner must still read it
  ( cd "$TMP/tree" && git init -q . && printf '.env\n' > .gitignore && git add -A ) >/dev/null 2>&1 \
    || bad "git work-tree setup failed"
  check_scan "secret-scan inside a git work tree" "$TMP/tree"
fi

# --include-tests scans the test path (and still redacts)
out="$("$SCAN" --include-tests "$TMP/tree" </dev/null 2>&1)" || bad "--include-tests exited non-zero"
case "$out" in *"$V_TEST"*) bad "--include-tests printed a raw value" ;; *"app.test.js:1: assigned-secret"*) pass "--include-tests scans test paths and still redacts" ;; *) bad "--include-tests did not report the test-path hit" ;; esac

# a scope that lives under a tests/ directory is still scanned (the markers apply inside the scope only)
mkdir -p "$TMP/tests/e2e/proj" && printf 'const password = "%s";\n' "$V_PASS" > "$TMP/tests/e2e/proj/app.js"
out="$("$SCAN" "$TMP/tests/e2e/proj" </dev/null 2>&1)"
case "$out" in *'app.js:1: assigned-secret'*) pass "a scope under tests/e2e is scanned, not silently skipped" ;; *) bad "a scope under tests/e2e was skipped (0 hits on a scan that read nothing)" ;; esac

# a key committed and deleted is found by --history, redacted
if command -v git >/dev/null 2>&1; then
  H="$TMP/hist"; mkdir -p "$H"
  ( cd "$H" && git init -q . && printf 'const k = "%s";\n' "$V_HIST" > old.js && git add . \
    && git -c user.email=t@t -c user.name=t commit -qm one && git rm -q old.js && git -c user.email=t@t -c user.name=t commit -qm two ) >/dev/null 2>&1 \
    || bad "history fixture setup failed"
  out="$("$SCAN" --history "$H" </dev/null 2>&1)"
  case "$out" in *"$V_HIST"*|*"${V_HIST:0:5}"*) bad "--history printed more than 4 characters of the key" ;; *':old.js:1: vendor-token'*) pass "--history finds a deleted key and redacts it" ;; *) bad "--history did not find the deleted key" ;; esac
fi

# ── (2) skill text: no raw secret grep in the documented fallbacks ───────────────────────────────
python3 - "$ROOT" <<'PY' || fail=1
import re, sys
root = sys.argv[1]
files = ["skills/security-audit/SKILL.md", "skills/pentest/SKILL.md", "skills/code-audit/SKILL.md",
         "shared/includes/codesift-setup.md"]
SECRET_PAT = re.compile(r"password|secret\[_-\]\?key|api\[_-\]\?key|secret_key|api_key|sk_live|AKIA|ghp_|NEXT_PUBLIC_\.\*|NEXT_PUBLIC\|", re.I)
GREP = re.compile(r"(^|[\s`(])(rg|grep|egrep|fgrep|git grep)\s")
SAFE = re.compile(r"\s-[a-zA-Z]*[lc][a-zA-Z]*\s|\s-[a-zA-Z]*o[a-zA-Z]*\s.*-r\s+'\$1'|~/\.zuvo/secret-scan\s|--redact")
bad = 0
def clauses(line):
    # judge each grep invocation on its own: from its command word to the next one (a pipe into a second,
    # unsafe grep must not hide behind the first one's -l)
    starts = [m.start() for m in GREP.finditer(line)]
    return [line[a:b] for a, b in zip(starts, starts[1:] + [len(line)])]
for rel in files:
    text = open(f"{root}/{rel}", encoding="utf-8").read()
    if "secret-scan" not in text:
        print(f"FAIL: {rel} never points the secret fallback at ~/.zuvo/secret-scan"); bad = 1
    for n, line in enumerate(text.splitlines(), 1):
        if any(SECRET_PAT.search(c) and not SAFE.search(" " + c + " ") for c in clauses(line)):
            print(f"FAIL: {rel}:{n} runs a secret-pattern grep that prints the matching line (needs -l, -r '$1' or secret-scan)")
            bad = 1
if not bad:
    print("PASS: no skill or include documents a secret grep that prints the matched line")
sys.exit(bad)
PY

[ "$fail" -eq 0 ] || exit 1
exit 0
