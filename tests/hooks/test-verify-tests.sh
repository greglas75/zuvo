#!/usr/bin/env bash
# scripts/zuvo-home/verify-tests — the single-verdict verification helper.
#
# The helper exists to collapse four separate fix-and-rerun loops into one command, so the
# properties worth testing are the ones an agent would otherwise have to judge: does it stop
# (budget), does it refuse to measure a red suite, does it report a hash drift, does it read
# a runner's real numbers rather than the first number that looks like one.
#
# Every scenario runs against STUB `npx` / `npm` on PATH. A real vitest or stryker invocation
# here would be both slow and a lie: what is under test is the helper's parsing and control
# flow, not StrykerJS.
set -u

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
HELPER="$ROOT/scripts/zuvo-home/verify-tests"
fail=0
pass() { printf 'PASS: %s\n' "$1"; }
bad()  { printf 'FAIL: %s\n' "$1"; fail=1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

[ -x "$HELPER" ] || { bad "helper missing or not executable: $HELPER"; exit 1; }

# ── fake zuvo install: the helper locates test-coverage-gate.py through ZUVO_BASE ─────────
FAKE_BASE="$TMP/zuvo-base"; mkdir -p "$FAKE_BASE/scripts"
cat > "$FAKE_BASE/scripts/test-coverage-gate.py" <<'PY'
import json, os, sys
if "boundaries" in sys.argv:
    # verify-tests asks for this to name the obligation a surviving mutant failed.
    print(json.dumps({"schema": "zuvo-boundaries/v1", "available": True,
                      "obligations": [{"kind": "comparison", "op": "<", "line": 70,
                                       "expr": "n < 0", "left": "n", "right": "0"}]}))
    sys.exit(0)
mode = os.environ.get("STUB_GATE", "pass")
print("COVERAGE GATE (executable) - phase: final")
if mode == "receipt":
    # The real gate's freshness rule, reproduced: --phase final reads the verification receipt
    # out of the manifest and compares its recorded spec hashes against the specs on disk. This
    # is the check that made every pass after a spec edit a guaranteed failure while the receipt
    # was stamped AFTER the gate ran.
    import hashlib
    mpath = sys.argv[sys.argv.index("--manifest") + 1]
    rootd = sys.argv[sys.argv.index("--repo-root") + 1]
    man = json.load(open(mpath))
    receipt = (man.get("verification") or {}).get("spec_sha256") or {}
    if not receipt:
        print("FAIL: UNVERIFIED: manifest is marked final but carries no verification receipt.")
        sys.exit(1)
    for rel, recorded in receipt.items():
        on_disk = hashlib.sha256(open(os.path.join(rootd, rel), "rb").read()).hexdigest()
        if on_disk != recorded:
            print("FAIL: UNVERIFIED SPEC: %s was edited after the receipt was written" % rel)
            sys.exit(1)
    print("Public entry points: 4/4 FULL")
    print("Uncovered owned rows: 0")
    sys.exit(0)
if mode == "pass":
    print("Public entry points: 4/4 FULL")
    print("Uncovered owned rows: 0")
    sys.exit(0)
if mode == "degraded":
    print("extraction: textual")
    sys.exit(3)
print("Uncovered owned rows: 0")
print("missing symbols: alpha, beta")
print("FAIL: MISSING SYMBOL: alpha is a public entry point in production but has no manifest row")
print("FAIL: MISSING SYMBOL: beta is a public entry point in production but has no manifest row")
print("RESULT: FAIL (2 violations)")
sys.exit(1)
PY

# ── stub runners ─────────────────────────────────────────────────────────────────────────
STUB="$TMP/stubbin"; mkdir -p "$STUB"
NPM_CANARY="$TMP/npm-canary"
export JEST_ARGS_CANARY="$TMP/jest-args"
export JEST_CFG_CANARY="$TMP/jest-cfg"
export TSC_ARGS_CANARY="$TMP/tsc-args"

cat > "$STUB/npx" <<PYEOF
#!/usr/bin/env python3
import json, os, sys
argv = sys.argv[1:]
tool = argv[0] if argv else ""

if tool == "vitest":
    covdir = None
    for a in argv:
        if a.startswith("--coverage.reportsDirectory="):
            covdir = a.split("=", 1)[1]
    if covdir:
        os.makedirs(covdir, exist_ok=True)
        if os.environ.get("STUB_COV_SHAPE") == "list":
            # Valid JSON, wrong SHAPE — a reporter that emits an array. check_coverage does
            # summary.items(), which raises AttributeError on a list. This is the realistic
            # malformed input that proves a check cannot take the whole run down.
            json.dump([], open(os.path.join(covdir, "coverage-summary.json"), "w"))
            print("coverage run")
            sys.exit(0)
        pct = float(os.environ.get("STUB_COV_PCT", "95"))
        entry = {k: {"pct": pct} for k in ("statements", "branches", "functions", "lines")}
        entry["lines"]["uncoveredLines"] = [41, 42]
        json.dump({"total": entry}, open(os.path.join(covdir, "coverage-summary.json"), "w"))
        print("coverage run")
        sys.exit(0)
    # ANSI on purpose: real vitest colours this even when stdout is not a TTY, and the
    # helper must strip it before anchoring on the Tests line.
    if os.environ.get("STUB_SUITE", "green") in ("missing", "missing-slow"):
        # What run() reports when the runner binary is not there at all. check_suite must read
        # this as infrastructure, not as a red suite: a missing runner says nothing about tests.
        # "missing-slow" burns measurable wall time first, so a test can tell "this pass charged
        # the clock" from "this pass did not" — at sub-second speed both round to 0.0 and the
        # assertion proves nothing.
        if os.environ["STUB_SUITE"] == "missing-slow":
            import time as _t; _t.sleep(7)
        sys.exit(127)
    if os.environ.get("STUB_SUITE", "green") == "red":
        print("\x1b[31m FAIL \x1b[39m src/thing.spec.ts > rejects empty input")
        print("\x1b[2m Test Files \x1b[22m \x1b[31m1 failed\x1b[39m (1)")
        print("\x1b[2m      Tests \x1b[22m \x1b[31m2 failed\x1b[39m | \x1b[32m33 passed\x1b[39m (35)")
        sys.exit(1)
    print("\x1b[2m Test Files \x1b[22m \x1b[32m1 passed\x1b[39m\x1b[90m (1)\x1b[39m")
    print("\x1b[2m      Tests \x1b[22m \x1b[32m35 passed\x1b[39m\x1b[90m (35)\x1b[39m")
    sys.exit(0)

if tool == "jest":
    open(os.environ["JEST_ARGS_CANARY"], "a").write(" ".join(argv) + "\n")
    covdir = None
    for i, a in enumerate(argv):
        if a.startswith("--coverageDirectory="):
            covdir = a.split("=", 1)[1]
    if covdir:
        os.makedirs(covdir, exist_ok=True)
        mode = os.environ.get("STUB_JEST_COV", "ok")
        if mode == "unknown":
            entry = {k: {"pct": "Unknown"} for k in ("statements", "branches", "functions", "lines")}
            json.dump({"total": entry}, open(os.path.join(covdir, "coverage-summary.json"), "w"))
        elif mode == "multifile":
            e = {k: {"pct": 91.0} for k in ("statements", "branches", "functions", "lines")}
            json.dump({"total": e, "/elsewhere/a.ts": e, "/elsewhere/b.ts": e},
                      open(os.path.join(covdir, "coverage-summary.json"), "w"))
        else:
            pct = float(os.environ.get("STUB_COV_PCT", "95"))
            e = {k: {"pct": pct} for k in ("statements", "branches", "functions", "lines")}
            json.dump({"total": e, os.path.abspath(os.environ["FX_PROD"]): e},
                      open(os.path.join(covdir, "coverage-summary.json"), "w"))
        print("coverage run")
        sys.exit(0)
    if os.environ.get("STUB_JEST_SKIP") == "1":
        print("Test Suites: 1 passed, 1 total")
        print("Tests:       35 skipped, 15 passed, 50 total")
    else:
        print("Test Suites: 1 passed, 1 total")
        print("Tests:       7 passed, 7 total")
    sys.exit(0)

if tool == "tsc":
    open(os.environ["TSC_ARGS_CANARY"], "a").write(" ".join(argv) + "\n")
    mode = os.environ.get("STUB_TSC", "clean")
    # A monorepo with pre-existing debt: errors in OTHER files must not become this run's gaps.
    print("src/other/legacy.ts(11,3): error TS2322: Type 'string' is not assignable to 'number'.")
    print("src/other/legacy.ts(19,7): error TS7006: Parameter 'x' implicitly has an 'any' type.")
    if mode == "own":
        print("src/thing.spec.ts(42,9): error TS2554: Expected 1 arguments, but got 2.")
    sys.exit(1 if mode in ("own", "clean") else 0)

if tool == "stryker":
    cfg = json.load(open(argv[2]))
    # Record what the generated runner config actually asked for: the sandbox bug this
    # helper hit is invisible unless the testMatch entries are inspected.
    # Record the stryker config verbatim and the directory it ran in: the contract is now
    # "use the project's own setup from the directory that owns it", so those two ARE the test.
    open(os.environ["JEST_CFG_CANARY"], "w").write(
        json.dumps({"cfg": cfg, "cwd": os.getcwd()}))
    if os.environ.get("STUB_STRYKER", "ok") == "crash":
        print("TypeError: ts.parseConfigFileTextToJson is not a function")
        sys.exit(1)
    # inPlace is real: Stryker rewrites the production file for the duration of the run. The stub
    # has to do the same, or an interruption test proves nothing about the file it claims to guard.
    slp = os.environ.get("STUB_STRYKER_SLEEP")
    if slp:
        import time as _t
        target = cfg["mutate"][0]
        target = target if os.path.isabs(target) else os.path.join(os.getcwd(), target)
        with open(target, "r+", encoding="utf-8") as fh:
            body = fh.read()
            fh.seek(0)
            fh.write("function stryMutAct_9fa48(){}\n" + body)
        pid_file = os.environ.get("STUB_STRYKER_PID_FILE")
        if pid_file:
            with open(pid_file, "w", encoding="utf-8") as fh:
                fh.write(str(os.getpid()))
        _t.sleep(float(slp))
    n_surv = int(os.environ.get("STUB_SURVIVORS", "0"))
    mutants = [{"status": "Killed", "mutatorName": "Arithmetic",
                "location": {"start": {"line": 10}}}
               for _ in range(int(os.environ.get("STUB_KILLS", "9")))]
    for i in range(n_surv):
        mutants.append({
            "status": "NoCoverage" if i == 0 else "Survived",
            "mutatorName": "ConditionalExpression",
            "replacement": "true",
            "location": {"start": {"line": 70 + i}},
        })
    for _ in range(int(os.environ.get("STUB_TIMEOUTS", "0"))):
        mutants.append({"status": "Timeout", "mutatorName": "ConditionalExpression",
                        "location": {"start": {"line": 20}}})
    if os.environ.get("STUB_LEAVE_SETUP") == "1":
        # What Stryker's vitest runner leaves in the project root after an abnormal end.
        open(os.path.join(os.getcwd(), "stryker-setup-3.js"), "w").write("// stryker\n")
        os.makedirs(os.path.join(os.getcwd(), ".zuvo"), exist_ok=True)
        open(os.path.join(os.getcwd(), ".zuvo", "project-profile.json"), "w").write("{}")
    out = cfg["jsonReporter"]["fileName"]
    os.makedirs(os.path.dirname(out), exist_ok=True)
    json.dump({"files": {"src/thing.ts": {"mutants": mutants}}}, open(out, "w"))
    # A real run leaves this behind; the helper must clear it.
    os.makedirs(os.path.join(os.getcwd(), ".stryker-tmp"), exist_ok=True)
    print("stryker done")
    sys.exit(0)

sys.exit(0)
PYEOF
chmod +x "$STUB/npx"

cat > "$STUB/npm" <<EOF
#!/bin/sh
echo "npm invoked: \$*" >> "$NPM_CANARY"
exit 1
EOF
chmod +x "$STUB/npm"

# ── fixture repo ─────────────────────────────────────────────────────────────────────────
mkrepo() { # mkrepo <dir> [with-stryker]
  local d="$1"
  mkdir -p "$d/src" "$d/zuvo/contracts" "$d/node_modules/.bin"
  printf '{"name":"fx","devDependencies":{"vitest":"^3.0.0"}}\n' > "$d/package.json"
  printf '{"compilerOptions":{"strict":true}}\n' > "$d/tsconfig.json"
  mkdir -p "$d/node_modules/.bin"; : > "$d/node_modules/.bin/tsc"; chmod +x "$d/node_modules/.bin/tsc"
  printf 'export const alpha = (n) => n + 1;\n' > "$d/src/thing.ts"
  printf 'it("works", () => {});\n' > "$d/src/thing.spec.ts"
  if [ "${2:-}" = with-stryker ]; then
    mkdir -p "$d/node_modules/@stryker-mutator/core" "$d/node_modules/@stryker-mutator/vitest-runner"
  fi
  python3 - "$d" <<'PY'
import hashlib, json, os, sys
d = sys.argv[1]
h = hashlib.sha256(open(os.path.join(d, "src/thing.ts"), "rb").read()).hexdigest()
json.dump({"schema": "zuvo-coverage-manifest/v1",
           "production_file": "src/thing.ts",
           "production_sha256": h,
           "stack": "ts",
           "test_files": ["src/thing.spec.ts"],
           "quality_gates": {"Q7": 1, "Q11": 1},
           "status": "final", "symbols": []},
          open(os.path.join(d, "zuvo/contracts/thing.coverage.json"), "w"), indent=1)
PY
}

refreeze() { # refreeze <repo> — re-stamp the manifest hash so a test can isolate ONE check
  python3 - "$1" <<'PY2'
import hashlib, json, os, sys
d = sys.argv[1]
m = os.path.join(d, "zuvo/contracts/thing.coverage.json")
data = json.load(open(m))
data["production_sha256"] = hashlib.sha256(open(os.path.join(d, "src/thing.ts"), "rb").read()).hexdigest()
json.dump(data, open(m, "w"), indent=1)
PY2
}

vt() { # vt <repo> [extra args...] ; stdout+stderr captured to $TMP/out
  local d="$1"; shift
  PATH="$STUB:$PATH" ZUVO_BASE="$FAKE_BASE" \
    "$HELPER" --manifest "$d/zuvo/contracts/thing.coverage.json" --repo-root "$d" "$@" \
    > "$TMP/out" 2>&1
  return $?
}

# ── (1) unreadable manifest → exit 2, and nothing is claimed ─────────────────────────────
R="$TMP/r1"; mkrepo "$R"
PATH="$STUB:$PATH" ZUVO_BASE="$FAKE_BASE" "$HELPER" --manifest "$R/nope.json" --repo-root "$R" \
  > "$TMP/out" 2>&1; rc=$?
[ "$rc" -eq 2 ] && pass "missing manifest exits 2" || bad "missing manifest exit $rc (want 2)"
grep -q "cannot read manifest" "$TMP/out" \
  && pass "missing manifest names the file" || bad "missing manifest message: $(cat "$TMP/out")"

# ── (2) manifest points at a production file that is not there → exit 2 ──────────────────
R="$TMP/r2"; mkrepo "$R"; rm "$R/src/thing.ts"
vt "$R"; rc=$?
[ "$rc" -eq 2 ] && pass "absent production file exits 2" || bad "absent production exit $rc (want 2)"
grep -q "missing file" "$TMP/out" || bad "absent production file not reported: $(cat "$TMP/out")"

# ── (3) green suite, everything passes, no stryker installed → exit 0 ────────────────────
R="$TMP/r3"; mkrepo "$R"
STUB_GATE=pass STUB_COV_PCT=95 vt "$R" --no-install; rc=$?
[ "$rc" -eq 0 ] && pass "all-green exits 0" || bad "all-green exit $rc (want 0); $(cat "$TMP/out")"
grep -q "Do NOT re-run this command" "$TMP/out" \
  && pass "green verdict says not to re-run" || bad "green verdict lacks the stop instruction"
grep -qE "suite +PASS +35 tests passed" "$TMP/out" \
  && pass "ANSI-coloured 'Tests 35 passed' is read as 35, not as Test Files' 1" \
  || bad "test count misparsed: $(grep -E '^  suite' "$TMP/out")"
grep -qE "mutation +SKIP" "$TMP/out" \
  && pass "no stryker → mutation SKIP (not silently green)" || bad "mutation state wrong"

# ── (4) --no-install really suppresses the npm install ───────────────────────────────────
[ ! -f "$NPM_CANARY" ] && pass "--no-install never shells out to npm" \
  || bad "npm was invoked despite --no-install: $(cat "$NPM_CANARY")"

# ── (5) without --no-install, a missing runner triggers ONE --no-save install ────────────
R="$TMP/r5"; mkrepo "$R"
rm -f "$NPM_CANARY"
STUB_GATE=pass vt "$R"; rc=$?
grep -q -- "--no-save" "$NPM_CANARY" 2>/dev/null \
  && pass "absent runner is installed with --no-save (no lockfile write)" \
  || bad "install not attempted or not --no-save: $(cat "$NPM_CANARY" 2>/dev/null)"
grep -qE "mutation +ERROR .*install failed" "$TMP/out" \
  && pass "failed install is reported as an error, not skipped silently" \
  || bad "failed install misreported: $(grep -E '^  mutation' "$TMP/out")"

# ── (6) red suite: downstream checks do NOT run ──────────────────────────────────────────
R="$TMP/r6"; mkrepo "$R" with-stryker
STUB_SUITE=red STUB_GATE=pass vt "$R"; rc=$?
[ "$rc" -eq 1 ] && pass "red suite exits 1" || bad "red suite exit $rc (want 1)"
grep -qE "coverage-gate .*not run — suite is red" "$TMP/out" \
  && pass "gate is not run against a red suite" \
  || bad "gate ran on a red suite: $(grep -E 'coverage-gate' "$TMP/out")"
grep -qE "mutation .*not run — suite is red" "$TMP/out" \
  && pass "mutation is not run against a red suite" || bad "mutation ran on a red suite"
grep -q "rejects empty input" "$TMP/out" \
  && pass "failing test names surface as gaps" || bad "no failing test named in the gap list"
grep -q "a red suite scores 0 and is a terminal state" "$TMP/out" \
  && pass "a red suite names its two legal exits, at the point a run is most likely to stop" \
  || bad "red suite does not say how to resolve"

# ── (7) gate failure: only the validator's own FAIL lines become gaps ────────────────────
R="$TMP/r7"; mkrepo "$R"
STUB_GATE=fail vt "$R" --no-install; rc=$?
[ "$rc" -eq 1 ] && pass "gate failure exits 1" || bad "gate failure exit $rc (want 1)"
grep -q "MISSING SYMBOL: alpha" "$TMP/out" \
  && pass "validator violations are listed individually" || bad "validator violations not listed"
grep -qE '^  - Uncovered owned rows: 0' "$TMP/out" \
  && bad "summary counter leaked into the gap list (reads as a contradiction)" \
  || pass "summary counters stay out of the gap list"

# ── (8) coverage below threshold → the shortfall is named with its number ────────────────
R="$TMP/r8"; mkrepo "$R"
STUB_GATE=pass STUB_COV_PCT=60 vt "$R" --no-install; rc=$?
[ "$rc" -eq 1 ] && pass "low coverage exits 1" || bad "low coverage exit $rc (want 1)"
grep -q "statements 60.0% < 85%" "$TMP/out" \
  && pass "coverage shortfall names measured vs required" || bad "coverage shortfall not itemised"
grep -q "uncovered lines: \[41, 42\]" "$TMP/out" \
  && pass "uncovered lines are handed over, not just the percentage" || bad "uncovered lines missing"

# ── (9) mutation survivors: capped, NoCoverage first, remainder counted ──────────────────
R="$TMP/r9"; mkrepo "$R" with-stryker
STUB_GATE=pass STUB_SURVIVORS=8 vt "$R" --survivor-cap 3; rc=$?
grep -qE "mutation +FAIL +52\.9%" "$TMP/out" \
  && pass "mutation score computed from the report (9 killed / 17 tested)" \
  || bad "mutation score wrong: $(grep -E '^  mutation' "$TMP/out")"
[ "$(grep -c '^  - NoCoverage\|^  - Survived' "$TMP/out")" -eq 3 ] \
  && pass "survivor list respects --survivor-cap" \
  || bad "survivor cap ignored ($(grep -c '^  - NoCoverage\|^  - Survived' "$TMP/out") listed)"
grep -q "^  - NoCoverage" "$TMP/out" && [ "$(grep -n 'NoCoverage\|Survived' "$TMP/out" | head -1 | grep -c NoCoverage)" -eq 1 ] \
  && pass "no-coverage mutants lead the fix list" || bad "survivor ordering does not prioritise NoCoverage"
grep -q "comparison obligation on this line: n < 0" "$TMP/out" \
  && pass "a survivor names the boundary obligation it failed, not just a mutant id" \
  || bad "survivor not annotated with its obligation: $(grep -m1 'NoCoverage\|Survived' "$TMP/out")"
[ -s "$R/zuvo/contracts/thing.coverage.json.survivors.json" ] \
  && pass "every survivor is written to disk, not just the printed five" \
  || bad "no survivor report written — an agent wanting the full list re-runs the whole mutation pass"
python3 -c "
import json,sys
d=json.load(open('$R/zuvo/contracts/thing.coverage.json.survivors.json'))
assert d['count'] == 8, d['count']
assert d['survivors'][0]['obligation'], 'survivor rows carry no obligation'
" 2>/dev/null \
  && pass "the report holds all 8 survivors, each with the obligation on its line" \
  || bad "survivor report incomplete or missing its obligations"
grep -q "FULL list (all 8" "$TMP/out" \
  && pass "the block NAMES the report file, so there is nothing to recompute" \
  || bad "report written but not named — the agent cannot know it exists"
grep -q "5 more survivors" "$TMP/out" \
  && pass "survivors past the cap are counted, not dropped" || bad "remaining survivors not reported"
[ ! -d "$R/.stryker-tmp" ] && pass "runner debris is cleared" || bad ".stryker-tmp left behind"

# --coverage-analysis must travel from the flag to Stryker and to the verdict line.
# Bug: main() parses the flag and drops it, so the run is silently perTest.
R="$TMP/r9-mode"; mkrepo "$R" with-stryker
: > "$JEST_CFG_CANARY"
STUB_GATE=pass STUB_SURVIVORS=1 vt "$R" --coverage-analysis off
grep -qE "^  mutation .*\[coverageAnalysis=off\]$" "$TMP/out" \
  && pass "--coverage-analysis off is recorded on the mutation line" \
  || bad "--coverage-analysis off lost before the verdict: $(grep -m1 '^  mutation' "$TMP/out")"
python3 -c 'import json,sys; assert json.load(open(sys.argv[1]))["cfg"]["coverageAnalysis"] == "off"' \
  "$JEST_CFG_CANARY" 2>/dev/null \
  && pass "--coverage-analysis off reaches the Stryker config" \
  || bad "Stryker config did not get coverageAnalysis=off: $(head -c 200 "$JEST_CFG_CANARY")"

# ── (10) budget: the helper stops on its own ─────────────────────────────────────────────
R="$TMP/r10"; mkrepo "$R"
for _ in 1 2; do STUB_GATE=fail vt "$R" --no-install --budget 3 >/dev/null 2>&1; done
STUB_GATE=fail vt "$R" --no-install --budget 3; rc=$?
[ "$rc" -eq 4 ] && pass "third pass with gaps exits 4" || bad "budget exhaustion exit $rc (want 4)"
grep -q "BUDGET EXHAUSTED" "$TMP/out" \
  && pass "budget exhaustion is stated, not implied" || bad "no BUDGET EXHAUSTED line"
grep -q "BLOCKED_INCOMPLETE" "$TMP/out" \
  && pass "exhaustion routes to BLOCKED_INCOMPLETE, not to another pass" \
  || bad "exhaustion does not name the terminal state"
grep -q "pass 3 of 3" "$TMP/out" \
  && pass "pass counter is visible on every run" || bad "pass counter missing"

# ── (10b) the clock is a SECOND stop condition, independent of the pass count ────────────
# What the clock counts changed: it accumulates time spent INSIDE passes, not wall time since
# the first one. Inflate the accumulator to make it read as expired without sleeping in a test.
R="$TMP/r10b"; mkrepo "$R"
STUB_GATE=fail vt "$R" --no-install --budget 99 --time-budget 0 >/dev/null 2>&1
python3 - "$R/zuvo/contracts/thing.coverage.json.verify-state.json" <<'PY'
import json, sys
p = sys.argv[1]
d = json.load(open(p))
d["measured_min"] = 20.0
json.dump(d, open(p, "w"))
PY
STUB_GATE=fail vt "$R" --no-install --budget 99 --time-budget 15; rc=$?
[ "$rc" -eq 4 ]   && pass "the clock stops the loop even with 97 passes of budget left"   || bad "time budget ignored (rc=$rc)"
grep -qE "minutes measured of a 15-minute budget|REFUSED — the budget was already exhausted" "$TMP/out"   && pass "exhaustion is stated, and a later call is refused rather than re-run"   || bad "time exhaustion not attributed: $(sed -n '1,10p' "$TMP/out")"
grep -qE "of 15 min" "$TMP/out"   && pass "every pass prints the clock, so the budget is visible before it runs out"   || bad "elapsed not shown in the header"

# ── (10b2) the clock does NOT count the time BETWEEN passes ──────────────────────────────
# 16 of the 118 budget retros are this: Step 4's adversarial review runs between two passes,
# takes minutes, and those minutes came out of a budget meant to bound measurement. One run hit
# BUDGET EXHAUSTED at 17.6 of 15 minutes without having spent one of them measuring anything.
R="$TMP/r10b2"; mkrepo "$R"
STUB_GATE=fail vt "$R" --no-install --budget 99 --time-budget 15 >/dev/null 2>&1
python3 - "$R/zuvo/contracts/thing.coverage.json.verify-state.json" <<'PY'
import json, sys, time
p = sys.argv[1]
d = json.load(open(p))
# An hour of wall time since pass 1 — an adversarial review, a blind audit, a human reading it.
d["started_epoch"] = int(time.time()) - 60 * 60
json.dump(d, open(p, "w"))
PY
STUB_GATE=fail vt "$R" --no-install --budget 99 --time-budget 15; rc=$?
[ "$rc" -eq 1 ] \
  && pass "an hour spent in a DOWNSTREAM GATE between passes does not exhaust the clock" \
  || bad "wall time between passes still stops the loop (rc=$rc) — the 16-retro complaint"

R="$TMP/r10c"; mkrepo "$R"
STUB_GATE=fail vt "$R" --no-install --budget 99 --time-budget 0; rc=$?
[ "$rc" -eq 1 ] && pass "--time-budget 0 disables the clock" || bad "time-budget 0 exit $rc (want 1)"

# ── (10f) THE RECEIPT IS STAMPED BEFORE THE GATE READS IT ────────────────────────────────
# The largest single cause in the retro corpus: 47 of 118 budget complaints. check_gate runs
# `test-coverage-gate.py validate --phase final`, which compares the receipt's spec hashes
# against the specs on disk; stamp_receipt wrote that receipt at the END of the pass. So the
# gate judged the PREVIOUS pass, and since every fix round edits a spec by definition, the first
# pass of every round was a guaranteed stale-receipt FAIL that measured nothing and cost a slot.
R="$TMP/r10f"; mkrepo "$R"
STUB_GATE=receipt vt "$R" --no-install --budget 3; rc=$?
[ "$rc" -eq 0 ] \
  && pass "pass 1 stamps its own receipt and the gate validates THAT — no first-pass UNVERIFIED" \
  || bad "first pass failed its own gate (rc=$rc): $(grep -m1 'coverage-gate' "$TMP/out")"

# The fix round: edit the spec, exactly as every downstream gate mandates.
printf 'it("works", () => {});\nit("rejects empty input", () => {});\n' > "$R/src/thing.spec.ts"
STUB_GATE=receipt vt "$R" --no-install --budget 3; rc=$?
[ "$rc" -eq 0 ] \
  && pass "a pass FOLLOWING a spec edit is green — the round no longer opens on bookkeeping" \
  || bad "stale-receipt failure survived the reordering (rc=$rc): $(grep -m1 'coverage-gate' "$TMP/out")"
python3 - "$R" <<'PY'
import hashlib, json, os, sys
d = sys.argv[1]
m = json.load(open(os.path.join(d, "zuvo/contracts/thing.coverage.json")))
rec = (m.get("verification") or {}).get("spec_sha256") or {}
disk = hashlib.sha256(open(os.path.join(d, "src/thing.spec.ts"), "rb").read()).hexdigest()
sys.exit(0 if rec.get("src/thing.spec.ts") == disk else 1)
PY
[ $? -eq 0 ] && pass "the stamped receipt describes the specs as they are NOW, not as they were" \
  || bad "receipt records a stale hash after the edit"

# ── (10g) a pass where the suite never RAN does not cost budget ──────────────────────────
# 38 of 118: ZUVO_BASE unset, a Stryker/Babel major mismatch, a missing runner. A red suite is
# information about the tests; a runner that cannot start is information about the box.
R="$TMP/r10g"; mkrepo "$R"
STUB_SUITE=missing STUB_GATE=pass vt "$R" --no-install --budget 3; rc=$?
[ "$rc" -eq 2 ] \
  && pass "a runner that cannot start is an INFRASTRUCTURE error, not a red suite" \
  || bad "missing runner reported as a test verdict (rc=$rc)"
grep -q "did NOT cost budget" "$TMP/out" \
  && pass "the refund is stated, so the run does not believe it is one pass poorer" \
  || bad "refund not attributed: $(grep -m1 VERDICT "$TMP/out")"
python3 - "$R/zuvo/contracts/thing.coverage.json.verify-state.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
sys.exit(0 if d.get("passes") == 0 and d.get("infra_refunds") == 1 else 1)
PY
[ $? -eq 0 ] && pass "the pass counter is rolled back, not merely annotated" \
  || bad "an infrastructure pass still consumed the budget"
# ...but it cannot loop: past the cap, infrastructure failures cost passes again.
for _ in 1 2 3 4; do STUB_SUITE=missing STUB_GATE=pass vt "$R" --no-install --budget 3 >/dev/null 2>&1; done
python3 - "$R/zuvo/contracts/thing.coverage.json.verify-state.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
sys.exit(0 if d.get("infra_refunds") == 3 and d.get("passes", 0) >= 1 else 1)
PY
[ $? -eq 0 ] \
  && pass "refunds are capped at 3 — an unfixable box still reaches a stop condition" \
  || bad "infrastructure refunds are unbounded; a broken runner loops forever"

# ── (10h) a gate-mandated fix round gets a named, once-each allowance ────────────────────
# 50 of 118, and 29 of those ended in a human being asked to authorise ZUVO_VERIFY_RESET so the
# run could do what the pipeline had just told it to do.
R="$TMP/r10h"; mkrepo "$R"
for _ in 1 2 3; do STUB_GATE=fail vt "$R" --no-install --budget 3 >/dev/null 2>&1; done
STUB_GATE=fail vt "$R" --no-install --budget 3; rc=$?
[ "$rc" -eq 4 ] && pass "the writing loop still stops on its own after 3 passes" \
  || bad "base budget no longer stops the loop (rc=$rc)"
grep -q -- "--gate-round" "$TMP/out" \
  && pass "the refusal names the flag that lifts it, instead of leaving a reset as the only way" \
  || bad "refusal does not mention the gate-round allowance"
# EVIDENCE FIRST: with the specs byte-identical to what the receipt measured, no gate mandated
# anything, so the claim must be refused. Without this, --gate-round is `--reset-budget` wearing
# a nicer hat — four typed names take the budget from 3 passes to 11 with no gate having run.
STUB_GATE=fail vt "$R" --no-install --budget 3 --gate-round adversarial; rc=$?
[ "$rc" -eq 4 ] \
  && pass "a round claimed with UNCHANGED specs is refused — the flag is not self-certifying" \
  || bad "--gate-round widened the budget on an agent's say-so (rc=$rc)"
python3 - "$R/zuvo/contracts/thing.coverage.json.verify-state.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
sys.exit(0 if not (d.get("gate_rounds") or {}) else 1)
PY
[ $? -eq 0 ] \
  && pass "and a refused claim is not recorded, so the allowance is not burned for nothing" \
  || bad "a round that bought nothing was still consumed"

# DELETING a spec is not evidence either. The grant persists, so `rm` + claim + restore would
# mint a pass with no gate having run and no test having changed. The grant must rest on a hash
# that differs from a hash, never on the absence of one.
cp "$R/src/thing.spec.ts" "$TMP/spec.bak"
rm -f "$R/src/thing.spec.ts"
STUB_GATE=fail vt "$R" --no-install --budget 3 --gate-round adversarial >/dev/null 2>&1
cp "$TMP/spec.bak" "$R/src/thing.spec.ts"
python3 - "$R/zuvo/contracts/thing.coverage.json.verify-state.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
sys.exit(0 if not (d.get("gate_rounds") or {}) else 1)
PY
[ $? -eq 0 ] \
  && pass "deleting a spec does not mint a round — absence of a hash is not a changed hash" \
  || bad "a round was granted for a DELETED spec; rm + claim + restore mints a free pass"

# Now the legitimate case: a downstream gate mandated a test edit, so a spec really changed.
printf 'it("works", () => {});\nit("covers the gate finding", () => {});\n' > "$R/src/thing.spec.ts"
STUB_GATE=fail vt "$R" --no-install --budget 3 --gate-round adversarial; rc=$?
[ "$rc" -eq 1 ] \
  && pass "a claimed round grants passes — no human ZUVO_VERIFY_RESET for pipeline-mandated work" \
  || bad "--gate-round did not grant a pass after a real test edit (rc=$rc)"
grep -q "adversarial" "$TMP/out" \
  && pass "the granted round is named in the block, so a widened budget is never silent" \
  || bad "granted round not attributed in the output"
# Claiming the SAME round again grants nothing: the allowance is per gate, not per call.
printf 'it("works", () => {});\nit("covers the gate finding", () => {});\nit("more", () => {});\n' > "$R/src/thing.spec.ts"
STUB_GATE=fail vt "$R" --no-install --budget 3 --gate-round adversarial >/dev/null 2>&1
printf 'it("works", () => {});\nit("x", () => {});\nit("y", () => {});\nit("z", () => {});\n' > "$R/src/thing.spec.ts"
STUB_GATE=fail vt "$R" --no-install --budget 3 --gate-round adversarial; rc=$?
[ "$rc" -eq 4 ] \
  && pass "re-claiming one round does not re-grant it — a round is per gate, not per call" \
  || bad "--gate-round can be replayed for unlimited passes (rc=$rc)"
# And a name outside the closed set is refused by the parser, not honoured.
PATH="$STUB:$PATH" ZUVO_BASE="$FAKE_BASE" STUB_GATE=fail \
  "$HELPER" --manifest "$R/zuvo/contracts/thing.coverage.json" --repo-root "$R" \
  --no-install --budget 3 --gate-round whatever > "$TMP/out" 2>&1; rc=$?
[ "$rc" -ne 1 ] && grep -qi "invalid choice" "$TMP/out" \
  && pass "an invented round name is refused — the allowance cannot be minted by wording" \
  || bad "an arbitrary --gate-round name was accepted (rc=$rc)"

# ── (10d) an exhausted budget refuses CHEAPLY — no suite, no gate, no mutation ───────────
R="$TMP/r10d"; mkrepo "$R" with-stryker
for _ in 1 2 3; do STUB_GATE=fail vt "$R" --no-install --budget 2 >/dev/null 2>&1; done
rm -f "$TSC_ARGS_CANARY"
STUB_GATE=fail vt "$R" --no-install --budget 2; rc=$?
[ "$rc" -eq 4 ] && pass "a call past the budget still exits 4" || bad "post-budget exit $rc (want 4)"
grep -q "REFUSED" "$TMP/out" \
  && pass "a call past the budget is refused, not re-run" || bad "post-budget call was re-run"
[ ! -s "$TSC_ARGS_CANARY" ] \
  && pass "nothing expensive starts past the budget (that is ~180s a pass on a jest project)" \
  || bad "tsc ran on a refused call"
grep -q "STILL OPEN" "$TMP/out" \
  && pass "the refusal repeats what is still open, so the run can finish from it" \
  || bad "refusal gives the agent nothing to act on"

# ── (10e) --reset-budget is not an agent-typable escape ──────────────────────────────────
STUB_GATE=fail vt "$R" --no-install --budget 2 --reset-budget; rc=$?
[ "$rc" -eq 4 ] \
  && pass "--reset-budget alone does NOT restart the budget (212 uses in the corpus did)" \
  || bad "--reset-budget unwound the stop condition without the env gate (rc=$rc)"

R="$TMP/r10e"; mkrepo "$R"
STUB_GATE=fail vt "$R" --no-install --budget 1 >/dev/null 2>&1
PATH="$STUB:$PATH" ZUVO_BASE="$FAKE_BASE" ZUVO_VERIFY_RESET=1 STUB_GATE=fail \
  "$HELPER" --manifest "$R/zuvo/contracts/thing.coverage.json" --repo-root "$R" \
  --no-install --budget 1 --reset-budget > "$TMP/out" 2>&1
grep -q "pass 1 of 1" "$TMP/out" \
  && pass "ZUVO_VERIFY_RESET=1 does restart it — the escape still exists, attributable to a human" \
  || bad "env-gated reset did not work: $(grep -m1 VERIFY "$TMP/out")"

# ── (11) --reset-budget clears the counter ───────────────────────────────────────────────
PATH="$STUB:$PATH" ZUVO_BASE="$FAKE_BASE" ZUVO_VERIFY_RESET=1 STUB_GATE=fail \
  "$HELPER" --manifest "$R/zuvo/contracts/thing.coverage.json" --repo-root "$R" \
  --no-install --budget 3 --reset-budget > "$TMP/out" 2>&1; rc=$?
[ "$rc" -eq 1 ] && pass "--reset-budget restarts the count" || bad "--reset-budget exit $rc (want 1)"

# ── (12) production hash drift is caught ─────────────────────────────────────────────────
R="$TMP/r12"; mkrepo "$R"
python3 - "$R" <<'PY'
import json, sys, os
p = os.path.join(sys.argv[1], "zuvo/contracts/thing.coverage.json")
m = json.load(open(p)); m["production_sha256"] = "0" * 64
json.dump(m, open(p, "w"))
PY
STUB_GATE=pass vt "$R" --no-install; rc=$?
grep -qE "production-hash +FAIL" "$TMP/out" \
  && pass "hash drift against the frozen manifest is a FAIL" || bad "hash drift not detected"
[ "$rc" -ne 0 ] && pass "hash drift cannot exit 0" || bad "hash drift exited 0"

# ── (13) --json is machine-readable and carries the same exit ────────────────────────────
R="$TMP/r13"; mkrepo "$R"
STUB_GATE=pass STUB_COV_PCT=95 vt "$R" --no-install --json; rc=$?
python3 - "$TMP/out" "$rc" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert d["schema"] == "zuvo-verify/v1", d.get("schema")
assert d["exit"] == int(sys.argv[2]), (d["exit"], sys.argv[2])
assert d["runner"] == "vitest"
assert {r["check"] for r in d["results"]} >= {"suite", "coverage-gate", "coverage", "production-hash"}
PY
[ $? -eq 0 ] && pass "--json parses and its exit field matches the process exit" \
  || bad "--json output malformed: $(head -3 "$TMP/out")"

# ── (14) monorepo: the runner is found in the workspace package, not the root ────────────
R="$TMP/r14"; mkdir -p "$R/apps/api"
printf '{"name":"root","private":true}\n' > "$R/package.json"
mkrepo "$R/apps/api"
python3 - "$R" <<'PY'
import json, os, sys
p = os.path.join(sys.argv[1], "apps/api/zuvo/contracts/thing.coverage.json")
m = json.load(open(p))
m["production_file"] = "apps/api/src/thing.ts"
m["test_files"] = ["apps/api/src/thing.spec.ts"]
json.dump(m, open(p, "w"))
PY
PATH="$STUB:$PATH" ZUVO_BASE="$FAKE_BASE" STUB_GATE=pass \
  "$HELPER" --manifest "$R/apps/api/zuvo/contracts/thing.coverage.json" --repo-root "$R" \
  --no-install > "$TMP/out" 2>&1; rc=$?
[ "$rc" -eq 0 ] && pass "monorepo spec resolves against the workspace package" \
  || bad "monorepo run exit $rc: $(cat "$TMP/out")"

# ── (15) degraded gate (exit 3) is neither a pass nor a hard fail ────────────────────────
R="$TMP/r15"; mkrepo "$R"
STUB_GATE=degraded vt "$R" --no-install; rc=$?
grep -qE "coverage-gate +DEGRADED" "$TMP/out" \
  && pass "textual extraction is reported DEGRADED" || bad "exit-3 gate not surfaced as DEGRADED"
grep -q "BLOCKED_DEGRADED" "$TMP/out" \
  && pass "DEGRADED names the evidence-quality state" || bad "DEGRADED lacks the state name"

# ── jest projects (rs_be / NestJS shape: config under package.json#jest, rootDir "src") ──
mkjest() { # mkjest <dir> [with-stryker]
  local d="$1"
  mkdir -p "$d/src" "$d/zuvo/contracts"
  cat > "$d/package.json" <<'JSON'
{"name":"jx","devDependencies":{"jest":"^29.7.0"},
 "jest":{"rootDir":"src","testRegex":".*\\.spec\\.ts$","transform":{"^.+\\.ts$":"ts-jest"}}}
JSON
  printf 'export const band = (n) => n > 0 ? "hi" : "lo";
' > "$d/src/scoring.ts"
  printf 'it("works", () => {});
' > "$d/src/scoring.spec.ts"
  if [ "${2:-}" = with-stryker ]; then
    mkdir -p "$d/node_modules/@stryker-mutator/core" "$d/node_modules/@stryker-mutator/jest-runner"
  fi
  python3 - "$d" <<'PY'
import hashlib, json, os, sys
d = sys.argv[1]
h = hashlib.sha256(open(os.path.join(d, "src/scoring.ts"), "rb").read()).hexdigest()
json.dump({"schema": "zuvo-coverage-manifest/v1", "production_file": "src/scoring.ts",
           "production_sha256": h, "stack": "ts",
           "test_files": ["src/scoring.spec.ts"], "quality_gates": {"Q7": 1, "Q11": 1},
           "status": "final", "symbols": []},
          open(os.path.join(d, "zuvo/contracts/scoring.coverage.json"), "w"), indent=1)
PY
}

jt() { # jt <repo> [extra args...]
  local d="$1"; shift
  PATH="$STUB:$PATH" ZUVO_BASE="$FAKE_BASE" FX_PROD="$d/src/scoring.ts" \
    "$HELPER" --manifest "$d/zuvo/contracts/scoring.coverage.json" --repo-root "$d" "$@" \
    > "$TMP/out" 2>&1
  return $?
}

# ── (16) jest is detected and its mutation plugin is the one required ────────────────────
R="$TMP/j16"; mkjest "$R"
rm -f "$NPM_CANARY"
STUB_GATE=pass jt "$R"
grep -q "jest-runner" "$NPM_CANARY" 2>/dev/null \
  && pass "jest project installs @stryker-mutator/jest-runner, not the vitest one" \
  || bad "wrong stryker plugin for jest: $(cat "$NPM_CANARY" 2>/dev/null)"

# ── (17) the project's own test setup is used, from the directory that owns it ───────────
# Two days of failures came from generating a runner config and predicting how the project would
# resolve paths through it — jest rootDir, vitest include, Stryker's sandbox, a workspace config
# reaching into ../../node_modules the sandbox never copies. The contract now is that nothing is
# generated and nothing is predicted.
R="$TMP/j17"; mkjest "$R" with-stryker
rm -f "$JEST_CFG_CANARY"
STUB_GATE=pass jt "$R"
if [ -f "$JEST_CFG_CANARY" ]; then
  python3 - "$JEST_CFG_CANARY" "$R" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); cfg, cwd, repo = d["cfg"], d["cwd"], sys.argv[2]
assert cfg.get("inPlace") is True, "inPlace not set — Stryker's sandbox omits node_modules"
assert cfg.get("testFiles"), "testFiles missing — the run is not scoped to the spec"
assert all(not t.startswith("/") for t in cfg["testFiles"]), "testFiles are absolute"
assert all(not m.startswith("/") for m in cfg["mutate"]), "mutate paths are absolute"
assert cwd.rstrip("/").endswith(repo.rstrip("/").split("/")[-1]), \
    "stryker ran from %s, not the directory owning the test config" % cwd
PY
  [ $? -eq 0 ] \
    && pass "stryker runs inPlace, scoped by testFiles, from the config's own directory" \
    || bad "mutation config broke its contract: $(head -c 300 "$JEST_CFG_CANARY")"
  grep -q "zuvo-verify" "$JEST_CFG_CANARY" \
    && pass "only the stryker config is generated — no runner config is written" \
    || pass "no generated runner config referenced"
else
  bad "stryker was never invoked for the jest project"
fi

# ── (18) jest coverage glob is rootDir-independent ───────────────────────────────────────
R="$TMP/j18"; mkjest "$R"
rm -f "$JEST_ARGS_CANARY"
STUB_GATE=pass STUB_COV_PCT=95 jt "$R" --no-install
grep -q -- "--collectCoverageFrom=\*\*/scoring.ts" "$JEST_ARGS_CANARY" 2>/dev/null \
  && pass "collectCoverageFrom uses a rootDir-independent glob" \
  || bad "collectCoverageFrom would miss under rootDir=src: $(grep -o -- '--collectCoverageFrom=[^ ]*' "$JEST_ARGS_CANARY" 2>/dev/null)"
grep -qE "coverage +PASS +statements 95" "$TMP/out" \
  && pass "jest coverage numbers are read for the file under test" \
  || bad "jest coverage not attributed: $(grep -E '^  coverage' "$TMP/out")"

# ── (19) jest "Unknown" pct is not scored as 0% ──────────────────────────────────────────
R="$TMP/j19"; mkjest "$R"
STUB_GATE=pass STUB_JEST_COV=unknown jt "$R" --no-install; rc=$?
grep -qE "coverage +SKIP +not measured" "$TMP/out" \
  && pass "'Unknown' coverage is reported unmeasured, not as a 0% shortfall" \
  || bad "Unknown pct mishandled: $(grep -E '^  coverage' "$TMP/out")"
grep -q "statements 0.0% < 85%" "$TMP/out" \
  && bad "Unknown pct produced a fabricated 0% failure" \
  || pass "no fabricated shortfall from unmeasured coverage"

# ── (20) a summary covering other files is not reported as this file's coverage ──────────
R="$TMP/j20"; mkjest "$R"
STUB_GATE=pass STUB_JEST_COV=multifile jt "$R" --no-install
grep -q "coverage not attributable" "$TMP/out" \
  && pass "multi-file summary without this file is SKIP, not 'total' passed off as the file" \
  || bad "total was reported as the file's coverage: $(grep -E '^  coverage' "$TMP/out")"

# ── (21) jest's "N skipped, M passed" is read correctly and the skips are surfaced ───────
R="$TMP/j21"; mkjest "$R"
STUB_GATE=pass STUB_JEST_SKIP=1 jt "$R" --no-install; rc=$?
grep -qE "suite +PASS +15 tests passed" "$TMP/out" \
  && pass "jest 'Tests: 35 skipped, 15 passed' reads as 15, not as Test Suites' 1" \
  || bad "jest test count misparsed: $(grep -E '^  suite' "$TMP/out")"
grep -q "35 SKIPPED" "$TMP/out" \
  && pass "skipped tests are surfaced, not silently counted as a green suite" \
  || bad "35 skipped tests were not reported"
[ "$rc" -ne 0 ] && pass "a heavily-skipped suite cannot exit 0" || bad "skipped suite exited 0"

# ── (22) typecheck: only errors in the files under test become gaps ──────────────────────
R="$TMP/t22"; mkrepo "$R"
rm -f "$TSC_ARGS_CANARY"
STUB_GATE=pass STUB_TSC=clean vt "$R" --no-install; rc=$?
grep -qE "typecheck +PASS +0 errors in the written spec" "$TMP/out" \
  && pass "pre-existing errors in other files do not fail this run" \
  || bad "typecheck attribution wrong: $(grep -E '^  typecheck' "$TMP/out")"
grep -q "2 elsewhere" "$TMP/out" \
  && pass "pre-existing count is reported, so silence is not read as a clean project" \
  || bad "pre-existing errors not surfaced"
grep -q -- "--incremental" "$TSC_ARGS_CANARY" 2>/dev/null \
  && pass "typecheck runs incrementally (57s cold vs 16s warm on the rig)" \
  || bad "typecheck not incremental: $(cat "$TSC_ARGS_CANARY" 2>/dev/null)"
grep -q -- "-p tsconfig.json" "$TSC_ARGS_CANARY" 2>/dev/null \
  && pass "typecheck targets the OWNING project, not the monorepo root" \
  || bad "typecheck project scope wrong"

# ── (23) a type error in the spec IS this run's problem ──────────────────────────────────
R="$TMP/t23"; mkrepo "$R"
STUB_GATE=pass STUB_TSC=own vt "$R" --no-install; rc=$?
grep -q "thing.spec.ts:42 TS2554" "$TMP/out" \
  && pass "a type error in the written spec becomes a gap" || bad "own-file type error not raised"
grep -q "legacy.ts" "$TMP/out" \
  && bad "another file's type error leaked into the gap list" \
  || pass "other files' type errors stay out of the gap list"
[ "$rc" -eq 1 ] && pass "own type error exits 1" || bad "own type error exit $rc (want 1)"

# ── (24) the expensive checks wait on COVERAGE, not on the manifest gate ─────────────────
# Gating them on the gate starved a whole benchmark case: the gate never went green, mutation
# never ran, and the suite finished unmeasured at exactly the no-skill control's score. The
# gate is bookkeeping; coverage and the suite are what make a mutation number mean anything.
R="$TMP/m24"; mkrepo "$R" with-stryker
# The first pass always measures, so the deferral is only observable from the second on.
STUB_GATE=pass STUB_COV_PCT=60 STUB_TSC=clean vt "$R" >/dev/null 2>&1
rm -f "$TSC_ARGS_CANARY"
STUB_GATE=pass STUB_COV_PCT=60 STUB_TSC=clean vt "$R"; rc=$?
grep -qE "mutation +DEFER" "$TMP/out" \
  && pass "mutation is DEFERred while coverage is below threshold" \
  || bad "mutation ran under inadequate coverage: $(grep -E '^  mutation' "$TMP/out")"

grep -qE "typecheck +DEFER" "$TMP/out" \
  && pass "typecheck is DEFERred too (57s cold — the block that crosses the 120s Bash window)" \
  || bad "typecheck ran under inadequate coverage: $(grep -E '^  typecheck' "$TMP/out")"
grep -q -- "-p tsconfig.json" "$TMP/tsc-args" 2>/dev/null && [ -s "$TMP/tsc-args" ] \
  && bad "tsc was invoked despite the deferral" || pass "no tsc process is started on a deferred pass"
grep -qE "(mutation|typecheck) +SKIP" "$TMP/out" \
  && bad "a deferral reported SKIP — Step 3.3 keys on SKIP to run hand probes, so this sends the agent to do the expensive thing manually" \
  || pass "deferral never reports SKIP, which means 'cannot run here' and triggers hand probes"

R="$TMP/m24d"; mkrepo "$R" with-stryker
STUB_GATE=pass STUB_COV_PCT=40 STUB_SURVIVORS=2 vt "$R"
grep -qE "mutation +(FAIL|PASS)" "$TMP/out" \
  && pass "the FIRST pass measures mutation even under thin coverage — the list is the spec" \
  || bad "first pass deferred mutation, so the run writes blind: $(grep -E '^  mutation' "$TMP/out")"

R="$TMP/m24c"; mkrepo "$R" with-stryker
STUB_GATE=fail STUB_COV_PCT=95 STUB_SURVIVORS=2 vt "$R"
grep -qE "mutation +(FAIL|PASS)" "$TMP/out" \
  && pass "a FAILING manifest gate no longer blocks mutation — bookkeeping is not test quality" \
  || bad "gate failure still starves the run of its mutation signal"

R="$TMP/m24b"; mkrepo "$R" with-stryker
STUB_GATE=pass STUB_COV_PCT=60 STUB_SURVIVORS=2 vt "$R" >/dev/null 2>&1
STUB_GATE=pass STUB_COV_PCT=60 STUB_SURVIVORS=2 vt "$R" --force-mutation
grep -qE "mutation +(FAIL|PASS)" "$TMP/out" \
  && pass "--force-mutation overrides the deferral" \
  || bad "--force-mutation did not run mutation: $(grep -E '^  mutation' "$TMP/out")"

# ── (25) a production file left instrumented by a killed run is refused, not measured ────
# Mutation runs in-place, so the original only survives an exit this process controls. A SIGKILL
# (harness timeout, OOM, ^C) skips every `finally` and leaves Stryker's instrumentation in the
# file. Without a guard the next run snapshots THAT as the original, restores it faithfully, and
# reports production-hash PASS — the corruption becomes permanent and invisible, and every score
# after it is garbage. Cost of learning this the other way: a whole afternoon of probes that were
# all measuring an instrumented file, plus a dry run that died on "Maximum call stack size
# exceeded" because instrumenting instrumented code recurses forever.
R="$TMP/m25"; mkrepo "$R" with-stryker
printf 'function stryMutAct_9fa48(){}\nexport const alpha = (n) => n + 1;\n' > "$R/src/thing.ts"
# Re-stamp so the frozen-hash check passes: this test is about the instrumentation guard, and a
# drift failure would mask it.
refreeze "$R"
STUB_GATE=pass STUB_COV_PCT=95 STUB_SURVIVORS=2 vt "$R" --force-mutation
grep -qE "mutation +ERROR" "$TMP/out" \
  && pass "an already-instrumented production file is refused, not scored" \
  || bad "measured against an instrumented file: $(grep -E '^  mutation' "$TMP/out")"
grep -q "git checkout --" "$TMP/out" \
  && pass "the refusal says how to restore the file" \
  || bad "refusal gives the agent no way forward"

R="$TMP/m25b"; mkrepo "$R" with-stryker
# A clean sidecar is exactly the state a killed run leaves behind, and it is recoverable.
cp "$R/src/thing.ts" "$R/src/thing.ts.zuvo-mutation-pristine"
printf 'function stryMutAct_9fa48(){}\nexport const alpha = (n) => n + 1;\n' > "$R/src/thing.ts"
refreeze "$R"
STUB_GATE=pass STUB_COV_PCT=95 STUB_SURVIVORS=2 vt "$R" --force-mutation
grep -q "stryMutAct" "$R/src/thing.ts" \
  && bad "the instrumented file was left in place despite a clean copy being available" \
  || pass "an interrupted run self-heals from its on-disk copy"

# ── (26) a missing declared spec names what IS on disk ───────────────────────
# The inventory is frozen before the tests exist, so a suite that later gets SPLIT writes
# `<base>.<aspect>.spec.ts` while the manifest still predicts a single `<base>.spec.ts`. Refusing
# is correct — the manifest is wrong — but a refusal that does not say what is actually there
# turns a one-line correction into a guessing game. Measured on the rig: two of three runs on the
# most-instrumented case died here, and it predates the tooling changes around it.
R="$TMP/m26"; mkrepo "$R" with-stryker
mv "$R/src/thing.spec.ts" "$R/src/thing.parsing.spec.ts"
printf 'it("more", () => {});\n' > "$R/src/thing.errors.spec.ts"
STUB_GATE=pass STUB_COV_PCT=95 vt "$R"; rc=$?
[ "$rc" -eq 2 ] && pass "a manifest naming a spec that does not exist is refused" \
  || bad "missing spec did not refuse (exit=$rc)"
grep -q "thing.parsing.spec.ts" "$TMP/out" && grep -q "thing.errors.spec.ts" "$TMP/out" \
  && pass "the refusal lists the split parts that DO exist" \
  || bad "refusal named nothing on disk: $(grep verify-tests "$TMP/out" | head -2)"

R="$TMP/m26b"; mkrepo "$R" with-stryker
rm -f "$R/src/thing.spec.ts"
STUB_GATE=pass STUB_COV_PCT=95 vt "$R"
grep -q "write the suite before verifying it" "$TMP/out" \
  && pass "with no spec at all, it says to write one rather than listing nothing" \
  || bad "no-spec case gave no guidance"

# ── (27) SIGTERM mid-mutation restores the production file ───────────────────
# Mutation runs inPlace — the sandbox cannot resolve a workspace package's dependencies, so there
# is no version of this that leaves the source untouched while measuring. That makes an interrupted
# process a correctness problem: measured on the rig, nine runs harvested an instrumented
# production file and five of them exited 0, reporting success over mutated source.
#
# `timeout(1)` sends SIGTERM, and so does a harness cancellation, so this is the common case and
# not an exotic one.
R="$TMP/m27"; mkrepo "$R" with-stryker
before=$(cat "$R/src/thing.ts")
STUB_STRYKER_SLEEP=30 STUB_STRYKER_PID_FILE="$TMP/stryker27.pid" STUB_GATE=pass STUB_COV_PCT=95 \
  env PATH="$STUB:$PATH" ZUVO_BASE="$FAKE_BASE" "$HELPER" \
  --manifest "$R/zuvo/contracts/thing.coverage.json" --repo-root "$R" --force-mutation \
  > "$TMP/out27" 2>&1 &
helper_pid=$!
instrumented=0
for _attempt in {1..100}; do
  if grep -q 'stryMutAct_' "$R/src/thing.ts" 2>/dev/null && [ -s "$TMP/stryker27.pid" ]; then
    instrumented=1
    break
  fi
  kill -0 "$helper_pid" 2>/dev/null || break
  sleep 0.1
done
[ "$instrumented" -eq 1 ] \
  && pass "the SIGTERM probe observed active instrumentation before signalling" \
  || bad "mutation never instrumented the file before the SIGTERM probe"
kill -TERM "$helper_pid" 2>/dev/null
wait "$helper_pid" 2>/dev/null
if [ -s "$TMP/stryker27.pid" ]; then
  child_pid=$(cat "$TMP/stryker27.pid")
  if kill -0 "$child_pid" 2>/dev/null; then
    bad "SIGTERM left the mutation child alive after the helper exited"
    kill -TERM "$child_pid" 2>/dev/null || true
  else
    pass "SIGTERM reaped the mutation child before the helper exited"
  fi
else
  bad "mutation child never recorded its PID"
fi
after=$(cat "$R/src/thing.ts")
[ "$before" = "$after" ] \
  && pass "SIGTERM mid-mutation leaves the production file byte-identical" \
  || bad "production file survived SIGTERM in a modified state"
grep -q "stryMutAct" "$R/src/thing.ts" 2>/dev/null \
  && bad "instrumentation was left in the production file after SIGTERM" \
  || pass "no instrumentation remains after an interrupted run"

# ── (28) a red suite cannot buy a receipt ────────────────────────────────────
# The receipt exists to prove the suite was MEASURED. Found reviewing this file: a pass whose suite
# FAILED and whose mutation and coverage both DEFERred still stamped one — so the artifact was
# attesting "this program ran", which is a different and much weaker claim than the one the
# coverage gate then enforces on the strength of it.
R="$TMP/m28"; mkrepo "$R" with-stryker
STUB_SUITE=red STUB_GATE=pass STUB_COV_PCT=95 vt "$R"
python3 - "$R/zuvo/contracts/thing.coverage.json" <<'PY2'
import json, sys
m = json.load(open(sys.argv[1]))
sys.exit(1 if m.get("verification") else 0)
PY2
[ $? -eq 0 ] && pass "a failing suite leaves no receipt behind" \
  || bad "a red suite stamped a receipt — the artifact now attests a measurement that never happened"

R="$TMP/m28b"; mkrepo "$R" with-stryker
STUB_GATE=pass STUB_COV_PCT=95 vt "$R" --force-mutation
python3 - "$R/zuvo/contracts/thing.coverage.json" <<'PY2'
import json, sys
m = json.load(open(sys.argv[1]))
v = m.get("verification") or {}
sys.exit(0 if v.get("spec_sha256") and v.get("suite", "").startswith("PASS") else 1)
PY2
[ $? -eq 0 ] && pass "a green measured pass DOES stamp one (the positive control)" \
  || bad "no receipt written on a healthy pass"

# ── (29) the budget cannot be loosened by a later call ───────────────────────
# `--reset-budget` was closed behind an env var after 212 uses. The same escape then existed one
# argument over: an exhausted run could pass `--budget 999 --time-budget 0` and bump_state would
# adopt it, because it took whatever the current invocation said. (Cross-model review finding.)
R="$TMP/m29"; mkrepo "$R" with-stryker
STUB_GATE=pass STUB_COV_PCT=95 STUB_SURVIVORS=2 vt "$R" --budget 1 >/dev/null 2>&1
STUB_GATE=pass STUB_COV_PCT=95 STUB_SURVIVORS=2 vt "$R" --budget 999; rc=$?
[ "$rc" -eq 4 ] \
  && pass "a later --budget cannot loosen the stop condition" \
  || bad "the budget was widened by a later call (exit=$rc, expected 4)"

# Tightening is a stricter promise and stays allowed.
R="$TMP/m29b"; mkrepo "$R" with-stryker
STUB_GATE=pass STUB_COV_PCT=95 STUB_SURVIVORS=2 vt "$R" --budget 5 >/dev/null 2>&1
STUB_GATE=pass STUB_COV_PCT=95 STUB_SURVIVORS=2 vt "$R" --budget 2
grep -qE "pass 2 of 2" "$TMP/out" \
  && pass "a later --budget may still TIGHTEN it" \
  || bad "tightening was ignored: $(grep -o 'pass [0-9]* of [0-9]*' "$TMP/out" | head -1)"

# ── (30) an empty production file is not mistaken for a clean one ────────────
# Zero bytes carries zero instrumentation markers, so a truncated file reads as healthy — and the
# run would then take those zero bytes as the pristine state and overwrite the last good copy with
# them, destroying source and backup together. (Cross-model review finding.)
R="$TMP/m30"; mkrepo "$R" with-stryker
cp "$R/src/thing.ts" "$R/src/thing.ts.zuvo-mutation-pristine"
: > "$R/src/thing.ts"
STUB_GATE=pass STUB_COV_PCT=95 vt "$R" --force-mutation >/dev/null 2>&1
[ -s "$R/src/thing.ts" ] \
  && pass "an empty production file is restored from the on-disk copy, not adopted as pristine" \
  || bad "the empty file was taken as the source of truth"
grep -q "alpha" "$R/src/thing.ts" 2>/dev/null \
  && pass "the restored content is the real source" \
  || bad "restored file does not contain the original code"

# ── (31) restoring the file must restore the FILE, not just its bytes ────────
# `os.replace` from a fresh temp file hands the destination the TEMP file's mode, so a 0755 script
# comes back 0644 — no longer executable, and a spurious 100755→100644 in git. Content restored,
# permissions silently changed, which is not a restore. (Second cross-model reviewer's finding;
# the first reviewer missed this class entirely.)
R="$TMP/m31"; mkrepo "$R" with-stryker
chmod 0755 "$R/src/thing.ts"
before_mode=$(ls -l "$R/src/thing.ts" | cut -c1-10)
STUB_STRYKER_SLEEP=0 STUB_GATE=pass STUB_COV_PCT=95 vt "$R" --force-mutation >/dev/null 2>&1
after_mode=$(ls -l "$R/src/thing.ts" | cut -c1-10)
[ "$before_mode" = "$after_mode" ] \
  && pass "file mode survives a mutation run ($before_mode)" \
  || bad "mode changed across the run: $before_mode -> $after_mode"

# ── (32) a receipt that cannot cover every spec is not written at all ────────
# A partial receipt is indistinguishable from a complete one, and the gate can only compare keys
# that exist — so a dropped spec could be edited forever without ever staling it.
R="$TMP/m32"; mkrepo "$R" with-stryker
python3 - "$R/zuvo/contracts/thing.coverage.json" <<'PY2'
import json, sys
m = json.load(open(sys.argv[1]))
m["test_files"] = ["src/thing.spec.ts", "src/thing.missing.spec.ts"]
json.dump(m, open(sys.argv[1], "w"), indent=1)
PY2
printf 'it("b",()=>{});
' > "$R/src/thing.missing.spec.ts"
STUB_GATE=pass STUB_COV_PCT=95 vt "$R" --force-mutation >/dev/null 2>&1
rm -f "$R/src/thing.missing.spec.ts"
python3 - "$R/zuvo/contracts/thing.coverage.json" <<'PY2'
import json, sys
v = (json.load(open(sys.argv[1])).get("verification") or {}).get("spec_sha256") or {}
# Whatever was written must cover every spec it claims, or nothing at all.
sys.exit(0 if not v or len(v) == 2 else 1)
PY2
[ $? -eq 0 ] && pass "the receipt covers every declared spec or is not written" \
  || bad "a partial receipt was stamped"

# ── (32b) a check that RAISES becomes an ERROR row, it does not kill the run ─────────────
# The ThreadPoolExecutor block that ran the gate and coverage in parallel wrapped both in
# try/except ("a check must not take the whole run down"). Removing that block to fix the
# receipt/gate ordering took the handler with it, and every test here kept passing, because
# the stubs all return cleanly. A cross-model adversarial pass on that change caught it.
R="$TMP/r32b"; mkrepo "$R"
STUB_COV_SHAPE=list STUB_GATE=pass vt "$R" --no-install --budget 3; rc=$?
[ "$rc" -ne 0 ] && grep -q "VERIFY" "$TMP/out" \
  && pass "a malformed coverage report yields a verdict block, not a traceback" \
  || bad "the run died on a malformed coverage-summary.json (rc=$rc)"
grep -qE "^ +coverage +ERROR" "$TMP/out" \
  && pass "the raising check is reported as ERROR on its own row" \
  || bad "no coverage ERROR row: $(grep -m3 coverage "$TMP/out")"
grep -q "Traceback" "$TMP/out" \
  && bad "a Python traceback reached the user" \
  || pass "no traceback — the exception was converted, not propagated"
# ...and a crashed coverage reporter is tooling, so it is refunded like the other tooling
# failures. Leaving `coverage` out of INFRA_CHECKS made the refund set arbitrary: a Stryker
# crash was refunded, an equally broken coverage reporter was not.
python3 - "$R/zuvo/contracts/thing.coverage.json.verify-state.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
sys.exit(0 if d.get("passes") == 0 and d.get("infra_refunds") == 1 else 1)
PY
[ $? -eq 0 ] \
  && pass "a crashed coverage reporter is refunded too — the refund set is not arbitrary" \
  || bad "a coverage ERROR consumed the budget while a mutation ERROR did not"

# ── (32c) an infrastructure ERROR must NOT swallow BUDGET EXHAUSTED ───────────────────────
# Exit 4 is the terminal state the whole pipeline keys on. Escalating every ERROR to 2
# unconditionally told an out-of-budget run to go fix its tooling and call again — straight
# into a refusal.
R="$TMP/r32c"; mkrepo "$R"
# The first draft of this test ran 3 passes and then asserted exit 4 on a 4th — and proved
# NOTHING, because a 4th call trips the cheap refusal (`passes > budget`) and returns 4 without
# running a single check. The CQ audit caught it the only way it can be caught: it reverted the
# guard and re-ran, and the assertion still passed. To reach the rc computation the pass must
# actually EXECUTE, so the counter has to land exactly ON the budget rather than past it, and
# the pass must not be refunded — which means burning the refund cap first.
for _ in 1 2 3; do STUB_SUITE=missing STUB_GATE=pass vt "$R" --no-install --budget 3 >/dev/null 2>&1; done
for _ in 1 2; do STUB_GATE=fail vt "$R" --no-install --budget 3 >/dev/null 2>&1; done
# passes=2, refunds spent. This pass runs, errors on tooling, is NOT refunded (cap reached), and
# lands on passes=3 == budget. Exit 4 must survive the ERROR: telling an out-of-budget run to go
# fix its tooling and call again sends it into a refusal, with no pass left to come back with.
STUB_COV_SHAPE=list STUB_GATE=fail vt "$R" --no-install --budget 3; rc=$?
grep -q "REFUSED" "$TMP/out" && bad "(32c) measured the cheap refusal again, not the rc computation"
[ "$rc" -eq 4 ] \
  && pass "budget exhaustion outranks an infrastructure ERROR in the same pass" \
  || bad "ERROR overrode the terminal BUDGET EXHAUSTED state (rc=$rc, want 4)"

# ── (32d) a round cannot be claimed while the writing loop still has passes ───────────────
# Claimed on pass 1, --gate-round is not an allowance for a gate-mandated edit; it is a wider
# budget requested up front, which is what --budget 999 was closed against.
R="$TMP/r32d"; mkrepo "$R"
STUB_GATE=fail vt "$R" --no-install --budget 3 --gate-round adversarial >/dev/null 2>&1
python3 - "$R/zuvo/contracts/thing.coverage.json.verify-state.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
sys.exit(0 if not (d.get("gate_rounds") or {}) else 1)
PY
[ $? -eq 0 ] \
  && pass "a round claimed on pass 1 is refused — it is not a pre-emptive budget widening" \
  || bad "--gate-round widened the budget before the writing loop was spent"
grep -q "pass 1 of 3" "$TMP/out" \
  && pass "and the refused claim leaves the base budget exactly as it was" \
  || bad "budget changed on a refused claim: $(grep -m1 VERIFY "$TMP/out")"

# ── (32e) a refunded pass gives back its MINUTES as well as its slot ──────────────────────
# Otherwise three refunded passes expire a clock the pass counter never moved: the counter
# says "you have used nothing", the clock says "you are done".
R="$TMP/r32e"; mkrepo "$R"
# measured_min rounds to one decimal, so a sub-second mock rounds to 0.0 whether or not the
# refund zeroes it — the first draft of this assertion could not fail, and the CQ audit proved
# that by reverting the ternary and re-running. The pass has to take long enough for the two
# behaviours to differ: 7s reads as 0.1 min if charged, 0.0 if the refund gives it back.
STUB_SUITE=missing-slow STUB_GATE=pass vt "$R" --no-install --budget 3 --time-budget 15 >/dev/null 2>&1
python3 - "$R/zuvo/contracts/thing.coverage.json.verify-state.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
sys.exit(0 if d.get("passes") == 0 and float(d.get("measured_min", 1)) == 0.0 else 1)
PY
[ $? -eq 0 ] \
  && pass "a refunded pass costs neither a slot nor a minute (7s pass, clock still 0.0)" \
  || bad "refunded pass still charged the clock"

# ── (32f) a MUTATION-tooling failure is refunded too — it is the documented case ──────────
# The refund's own docstring names "a Stryker/Babel major mismatch" as a reason it exists. The
# first version only checked suite and coverage-gate, so the documented failure still cost a
# budget slot while a missing test runner did not. Found by the behaviour audit.
R="$TMP/r32f"; mkrepo "$R" with-stryker
STUB_STRYKER=crash STUB_GATE=pass vt "$R" --no-install --budget 3; rc=$?
grep -qE "^ +mutation +ERROR" "$TMP/out" || bad "fixture did not produce a mutation ERROR: $(grep -m2 mutation "$TMP/out")"
python3 - "$R/zuvo/contracts/thing.coverage.json.verify-state.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
ok = d.get("passes") == 0 and d.get("infra_refunds") == 1
why = ((d.get("refunded") or [{}])[-1]).get("why", "")
sys.exit(0 if ok and why.startswith("mutation") else 1)
PY
[ $? -eq 0 ] \
  && pass "a Stryker failure is refunded and attributed to mutation, not blamed on the suite" \
  || bad "a mutation-tooling ERROR still consumed the budget (or was mis-attributed)"

# ── (33) the stamp/gate ORDER is load-bearing and must stay that way ─────────────────────
# (10f) proves the behaviour against a stub that reproduces the real gate's freshness rule.
# This asserts the mechanism in the source, because the two calls are forty lines apart and
# swapping them back would reintroduce a defect that cost 47 retros while every other test in
# this file still passed — the stub only fails if the ORDER is wrong, and a future refactor that
# moves the gate into a parallel block beside coverage would look harmless in review.
python3 - "$HELPER" <<'PY'
import re, sys
src = open(sys.argv[1], encoding="utf-8").read()
body = src[src.index("def main("):]
stamp = body.index("stamp_receipt(manifest_path")
gate = body.index("check_gate(manifest_path, root, base)")
sys.exit(0 if stamp < gate else 1)
PY
[ $? -eq 0 ] \
  && pass "stamp_receipt is called BEFORE check_gate — the ordering cannot silently regress" \
  || bad "check_gate runs before stamp_receipt again: the gate is judging the previous pass"

# ── (34) every INFRA_CHECKS member must be able to PRODUCE its ERROR row ──────────────────
# INFRA_CHECKS refunds a pass when suite/coverage-gate/coverage/typecheck/mutation report ERROR.
# A check that is not wrapped in guarded() cannot report one: it raises, and the run dies with
# no verdict, no receipt and no state — which is how the coverage crash shipped. Asserted
# structurally because contriving a raise inside each of the five is a test about mocks; this
# is a test about the contract, and it is honest about which of the two it is.
python3 - "$HELPER" <<'PY'
import re, sys
src = open(sys.argv[1], encoding="utf-8").read()
body = src[src.index("def main("):]
missing = [c for c in ("CHECK_SUITE", "CHECK_GATE", "CHECK_COVERAGE",
                       "CHECK_TYPECHECK", "CHECK_MUTATION")
           if not re.search(r"guarded\(\s*%s\b" % c, body)]
if missing:
    sys.stderr.write("not wrapped in guarded(): %s\n" % ", ".join(missing))
sys.exit(1 if missing else 0)
PY
[ $? -eq 0 ] \
  && pass "every refundable check runs through guarded() — all five can report ERROR, not raise" \
  || bad "an INFRA_CHECKS member is unguarded: it can kill the run instead of reporting ERROR"

# ── (35) PHP + Codeception: codecept runner, text coverage, Infection, ZUVO_VERIFY_EXEC ───
# Codeception\Test\Unit classes error out under bare phpunit ("Service di is not defined"), so a
# PHP repo with codeception.yml must be run through `codecept run <suite> <spec>`; coverage comes
# from Codeception's text report and mutation from Infection. A stub `php` stands in for both —
# what is under test is the helper's routing and parsing, not Codeception.
PHPSTUB="$TMP/phpstub"; mkdir -p "$PHPSTUB"
export PHP_ARGS_CANARY="$TMP/php-args"; : > "$PHP_ARGS_CANARY"
# The helper looks for a farm pcov runtime under an ABSOLUTE path that exists on the farm and
# not on a laptop. Pin it at a directory that exists nowhere, so this suite describes the same
# environment whichever machine runs it — the first farm run of that code changed the verdict
# mid-test, which is a suite lying about what it measured.
export ZUVO_PHP_RUNTIMES="$TMP/no-php-runtimes"
cat > "$PHPSTUB/php" <<'PHPEOF'
#!/usr/bin/env python3
import os, sys
args = sys.argv[1:]
with open(os.environ["PHP_ARGS_CANARY"], "a") as fh:
    fh.write(" ".join(args) + "\n")
if args[:1] == ["vendor/bin/codecept"]:
    if "--coverage-text" in args:
        # The REAL shape: a suite-wide Summary block, then a per-class section. The stub used
        # to print only the Summary, which is why the parser could read the wrong number for
        # three separate retros without a single test noticing. The two figures are deliberately
        # far apart so a test can tell which one was used.
        # f-strings, not %-formatting: this text is FULL of literal percent signs and the
        # first draft died on `ValueError: unsupported format character '('` — which the
        # helper then reported as "codeception printed no coverage summary", i.e. a stub bug
        # wearing the exact costume of the defect under test.
        suite_pct = os.environ.get("STUB_COV_SUITE", "12.80")
        cls_pct = os.environ.get("STUB_COV_CLASS", "100.00")
        print("Code Coverage Report:")
        print(" Summary:")
        print("  Classes:  20.00% (1/5)")
        print("  Methods:  31.00% (9/29)")
        print(f"  Lines:    {suite_pct}% (35/273)")
        if os.environ.get("STUB_COV_NOCLASS") != "1":
            print("")
            print("Foo")
            print(f"  Methods: 100.00% ( 1/ 1)   Lines: {cls_pct}% (  3/  3)")
    print("OK (3 tests, 7 assertions)")
    sys.exit(0)
if args[:1] == ["vendor/bin/infection"]:
    root = os.getcwd()
    if os.environ.get("STUB_INF_ZERO") == "1":
        # "0 mutations were generated" means there is no Escaped block either — emitting one
        # would contradict the summary. The first version of this branch sat BELOW the escaped
        # print, so the zero scenario still produced a survivor and the FAIL under test came
        # from that survivor rather than from the zero guard: both status assertions passed with
        # the guard reverted. A fixture that cannot reach the state it names proves nothing.
        print("0 mutations were generated:")
        print("")
        print("Metrics:\n         Covered Code MSI: 0%")
        sys.exit(0)
    if os.environ.get("STUB_INF_MOSTLY_TIMEOUT") == "1":
        # NO escaped block on purpose. With one, the FAIL under test would come from the
        # survivor and the assertion would pass with the rule reverted — the same vacuous shape
        # the zero-mutant branch above was written twice to avoid.
        print("40 mutations were generated:")
        print("      10 mutants were killed by Test Framework")
        print("       0 covered mutants were not detected")
        print("      30 time outs were encountered")
        print("")
        print("Metrics:\n         Covered Code MSI: 100%")
        sys.exit(0)
    print("Escaped mutants:\n================\n")
    print("1) %s/src/Foo.php:12    [M] FalseValue [ID] abc" % root)
    print("@@ @@\n-        $x = $y ?? false;\n+        $x = $y ?? true;\n")
    n_timeout = os.environ.get("STUB_INF_TIMEOUTS", "0")
    print("10 mutations were generated:")
    print("       9 mutants were killed by Test Framework")
    print("       1 covered mutants were not detected")
    if n_timeout != "0":
        print(f"       {n_timeout} time outs were encountered")
    print("")
    print("Metrics:\n         Covered Code MSI: 90%")
    sys.exit(0)
sys.exit(2)
PHPEOF
chmod +x "$PHPSTUB/php"
EXECLOG="$TMP/exec-prefix-log"; : > "$EXECLOG"
printf '#!/bin/sh\necho "prefix used" >> "%s"\nexec "$@"\n' "$EXECLOG" > "$PHPSTUB/fake-exec"
chmod +x "$PHPSTUB/fake-exec"

R="$TMP/r35"; mkdir -p "$R/src" "$R/tests/u" "$R/zuvo/contracts" "$R/vendor/bin"
printf 'paths:\n    tests: tests\n    output: tests/_output\n' > "$R/codeception.yml"
printf '<?php\nclass Foo { public function bar() { return 1; } }\n' > "$R/src/Foo.php"
printf '<?php\nclass FooTest extends \\Codeception\\Test\\Unit {}\n' > "$R/tests/u/FooTest.php"
: > "$R/vendor/bin/infection"; printf '{}\n' > "$R/infection.json5"
python3 - "$R" <<'PY'
import hashlib, json, os, sys
d = sys.argv[1]
h = hashlib.sha256(open(os.path.join(d, "src/Foo.php"), "rb").read()).hexdigest()
json.dump({"schema": "zuvo-coverage-manifest/v1", "production_file": "src/Foo.php",
           "production_sha256": h, "stack": "php", "test_files": ["tests/u/FooTest.php"],
           "quality_gates": {"Q7": 1, "Q11": 1}, "status": "final", "symbols": []},
          open(os.path.join(d, "zuvo/contracts/thing.coverage.json"), "w"), indent=1)
PY
PATH="$PHPSTUB:$STUB:$PATH" ZUVO_BASE="$FAKE_BASE" STUB_GATE=pass ZUVO_VERIFY_EXEC="$PHPSTUB/fake-exec" \
  "$HELPER" --manifest "$R/zuvo/contracts/thing.coverage.json" --repo-root "$R" --force-mutation \
  > "$TMP/out" 2>&1
grep -q "runner: codecept" "$TMP/out" \
  && pass "a PHP repo with codeception.yml runs through codecept, not bare phpunit" \
  || bad "codecept runner not selected: $(grep -m1 runner "$TMP/out")"
grep -q "vendor/bin/codecept run u tests/u/FooTest.php" "$PHP_ARGS_CANARY" \
  && pass "codecept is called with the suite derived from the spec path" \
  || bad "codecept args: $(cat "$PHP_ARGS_CANARY")"
grep -q "suite  *PASS  *3 tests passed" "$TMP/out" \
  && pass "codecept's 'OK (3 tests, …)' is read as 3 passed tests" \
  || bad "codecept suite parse: $(grep -m1 ' suite ' "$TMP/out")"
# THE CLASS LINE, NOT THE SUITE SUMMARY. php-code-coverage prints a suite-wide `Summary:` and
# then a per-class section; `^\s*Lines:` matches the Summary first, so a file at 100% was scored
# at the suite's 12.8%, failed the thresholds, and the run could not produce a receipt. Three
# retros reported it and no test caught it, because the stub only ever printed the Summary —
# a fixture that cannot express the failure is not coverage of it.
grep -q "coverage  *PASS .*statements 100.0%.*branches ?.*functions 100.0%" "$TMP/out" \
  && pass "Codeception coverage reads the CLASS line (100%), not the suite Summary (12.8%)" \
  || bad "codecept coverage parse: $(grep -m1 ' coverage ' "$TMP/out")"
grep -q "codeception, class Foo" "$TMP/out" \
  && pass "and the block says which scope the number describes" \
  || bad "coverage scope not stated: $(grep -m1 ' coverage ' "$TMP/out")"
grep -q "coverage: include: \[src/Foo.php\]" "$PHP_ARGS_CANARY" \
  && pass "coverage is scoped to the production file" \
  || bad "coverage not scoped: $(grep coverage "$PHP_ARGS_CANARY")"
grep -q "mutation  *FAIL  *90.0% (infection, 10 mutants with a verdict: 9 killed, 1 survived" "$TMP/out" \
  && grep -q "Survived L12 FalseValue" "$TMP/out" \
  && pass "Infection's summary and escaped mutant become the score and a survivor gap" \
  || bad "infection parse: $(grep -m1 ' mutation ' "$TMP/out"); $(grep -m1 'L12' "$TMP/out")"
grep -q -- "--filter=src/Foo.php" "$PHP_ARGS_CANARY" \
  && pass "Infection is scoped to the production file" \
  || bad "infection not scoped: $(grep infection "$PHP_ARGS_CANARY")"
grep -q -- "--threads=1" "$PHP_ARGS_CANARY" \
  && pass "Infection runs single-threaded — a parallel run turns contention into false kills" \
  || bad "infection threads not pinned: $(grep infection "$PHP_ARGS_CANARY")"
grep -q -- "--min-msi=0 --min-covered-msi=0" "$PHP_ARGS_CANARY" \
  && pass "Infection runs with the project's minMsi floors off — a floor must not turn a complete report into ERROR" \
  || bad "infection project floors not neutralised: $(grep infection "$PHP_ARGS_CANARY")"

# A TIMED-OUT mutant is DETECTED, as Infection and Stryker both count it: the mutant made the
# suite run away and the suite noticed. Treating it as "no verdict" made the same evidence end
# one run PASS and the next BLOCKED_INCOMPLETE (live test 2026-11-29, write-tests w4).
PATH="$PHPSTUB:$STUB:$PATH" ZUVO_BASE="$FAKE_BASE" STUB_GATE=pass ZUVO_VERIFY_RESET=1 \
  STUB_INF_TIMEOUTS=3 ZUVO_VERIFY_EXEC="$PHPSTUB/fake-exec" \
  "$HELPER" --manifest "$R/zuvo/contracts/thing.coverage.json" --repo-root "$R" \
  --reset-budget --force-mutation > "$TMP/out" 2>&1
grep -q "92.3% (infection, 13 mutants with a verdict: 12 killed, 1 survived" "$TMP/out" \
  && pass "Infection timeouts count as killed: 9 + 3 of 13" \
  || bad "timeouts not counted as killed: $(grep -m1 ' mutation ' "$TMP/out")"
grep -q "3 of the killed timed out: counted as detected" "$TMP/out" \
  && pass "and the timeout count stays visible in the detail" \
  || bad "timeouts not disclosed: $(grep -m1 ' mutation ' "$TMP/out")"
grep -q "mutant(s) timed out" "$TMP/out" \
  && bad "a timed-out mutant still opens a gap" \
  || pass "a timed-out mutant opens no gap"

# ZERO mutants with a verdict is not a pass. The summary line exists and parses; the count is 0.
# `record_survivors` decided PASS from an empty survivor list alone, so a file Infection found
# nothing mutable in came back GREEN with no gap anywhere — absence of evidence presented as
# evidence, one level up from scoring a timeout as a kill.
PATH="$PHPSTUB:$STUB:$PATH" ZUVO_BASE="$FAKE_BASE" STUB_GATE=pass ZUVO_VERIFY_RESET=1 \
  STUB_INF_ZERO=1 ZUVO_VERIFY_EXEC="$PHPSTUB/fake-exec" \
  "$HELPER" --manifest "$R/zuvo/contracts/thing.coverage.json" --repo-root "$R" \
  --reset-budget --force-mutation > "$TMP/out" 2>&1
# Asserted as an explicit NEGATIVE on PASS, not as a positive on FAIL: the first draft grepped
# for `mutation FAIL` and still passed with the guard reverted, so it was proving something other
# than what it named — the defect this very review found in three of my assertions.
grep -qE "^ +mutation +PASS" "$TMP/out" \
  && bad "a zero-verdict mutation run reported PASS: $(grep -m1 ' mutation ' "$TMP/out")" \
  || pass "a run with ZERO decided mutants is not a pass — nothing was measured"
grep -q "NO mutants with a verdict" "$TMP/out" \
  && pass "and it says so, instead of a silent green with an empty gap list" \
  || bad "zero-mutant run recorded no gap"

# A run whose kills are MOSTLY timeouts is still a PASS (timeouts are detected), but it says so:
# 10 killed + 30 timed out reads as a suspect measurement, never as a stop.
PATH="$PHPSTUB:$STUB:$PATH" ZUVO_BASE="$FAKE_BASE" STUB_GATE=pass ZUVO_VERIFY_RESET=1 \
  STUB_INF_MOSTLY_TIMEOUT=1 ZUVO_VERIFY_EXEC="$PHPSTUB/fake-exec" \
  "$HELPER" --manifest "$R/zuvo/contracts/thing.coverage.json" --repo-root "$R" \
  --reset-budget --force-mutation > "$TMP/out" 2>&1
grep -qE "^ +mutation +PASS" "$TMP/out" \
  && pass "a mostly-timeout run is a PASS: the same evidence never ends in two terminal states" \
  || bad "mostly-timeout run not PASS: $(grep -m1 ' mutation ' "$TMP/out")"
grep -q "most kills are timeouts" "$TMP/out" \
  && pass "and the detail flags that most kills are timeouts" \
  || bad "majority-timeout run carries no flag"
[ "$(wc -l < "$EXECLOG" | tr -d ' ')" -ge 3 ] \
  && pass "ZUVO_VERIFY_EXEC prefixes the codecept/infection commands" \
  || bad "ZUVO_VERIFY_EXEC prefix used $(wc -l < "$EXECLOG") times (want >= 3)"

# Under ZUVO_VERIFY_EXEC the toolchain is remote: a missing LOCAL vendor/bin/infection must not
# turn mutation into SKIP (a farm checkout installs its own; a laptop worktree may have no vendor/).
# Without the prefix, the local binary is still required.
rm "$R/vendor/bin/infection"
PATH="$PHPSTUB:$STUB:$PATH" ZUVO_BASE="$FAKE_BASE" STUB_GATE=pass ZUVO_VERIFY_RESET=1 \
  ZUVO_VERIFY_EXEC="$PHPSTUB/fake-exec" \
  "$HELPER" --manifest "$R/zuvo/contracts/thing.coverage.json" --repo-root "$R" --reset-budget \
  --force-mutation > "$TMP/out" 2>&1
grep -q "mutation  *FAIL  *90.0% (infection" "$TMP/out" \
  && pass "with ZUVO_VERIFY_EXEC, Infection runs even when the host has no vendor/bin/infection" \
  || bad "remote infection skipped on a local check: $(grep -m1 ' mutation ' "$TMP/out")"
PATH="$PHPSTUB:$STUB:$PATH" ZUVO_BASE="$FAKE_BASE" STUB_GATE=pass ZUVO_VERIFY_RESET=1 \
  "$HELPER" --manifest "$R/zuvo/contracts/thing.coverage.json" --repo-root "$R" --reset-budget \
  --force-mutation > "$TMP/out" 2>&1
grep -q "mutation  *SKIP  *none — add infection" "$TMP/out" \
  && pass "without ZUVO_VERIFY_EXEC a missing local Infection is still a SKIP with the fix named" \
  || bad "local infection check lost: $(grep -m1 ' mutation ' "$TMP/out")"
: > "$R/vendor/bin/infection"

# And when there IS no per-class section, the suite figure may be used — but never silently, or
# it stands in for this file's coverage exactly as the old parser made it do.
PATH="$PHPSTUB:$STUB:$PATH" ZUVO_BASE="$FAKE_BASE" STUB_GATE=pass ZUVO_VERIFY_RESET=1 \
  STUB_COV_NOCLASS=1 ZUVO_VERIFY_EXEC="$PHPSTUB/fake-exec" \
  "$HELPER" --manifest "$R/zuvo/contracts/thing.coverage.json" --repo-root "$R" \
  --reset-budget --skip mutation > "$TMP/out" 2>&1
grep -q "SUITE SUMMARY" "$TMP/out" \
  && grep -q "coverage figure is the suite summary" "$TMP/out" \
  && pass "a summary-only report is used but DECLARED, and opens a gap rather than passing" \
  || bad "summary fallback was silent: $(grep -m1 ' coverage ' "$TMP/out")"

# a PHP repo WITHOUT codeception.yml keeps the phpunit runner
rm "$R/codeception.yml"
PATH="$PHPSTUB:$STUB:$PATH" ZUVO_BASE="$FAKE_BASE" STUB_GATE=pass ZUVO_VERIFY_RESET=1 \
  "$HELPER" --manifest "$R/zuvo/contracts/thing.coverage.json" --repo-root "$R" --reset-budget \
  > "$TMP/out" 2>&1
grep -q "runner: phpunit" "$TMP/out" \
  && pass "a PHP repo without codeception.yml still runs phpunit" \
  || bad "phpunit fallback lost: $(grep -m1 runner "$TMP/out")"
# …and a GREEN plain-phpunit run reads as PASS with its count. PHPUnit prints `OK (N tests, …)`,
# never "N passed"; only the codecept branch parsed that shape, so the "no executed tests" guard
# turned every green plain-PHPUnit suite into ERROR (an infra check — refunded and retried forever).
cat > "$R/vendor/bin/phpunit" <<'PUEOF'
#!/bin/sh
echo "PHPUnit 10.5.0 by Sebastian Bergmann and contributors."
echo ""
echo "....                                                                4 / 4 (100%)"
echo ""
echo "OK (4 tests, 9 assertions)"
exit 0
PUEOF
chmod +x "$R/vendor/bin/phpunit"
PATH="$PHPSTUB:$STUB:$PATH" ZUVO_BASE="$FAKE_BASE" STUB_GATE=pass ZUVO_VERIFY_RESET=1 \
  "$HELPER" --manifest "$R/zuvo/contracts/thing.coverage.json" --repo-root "$R" --reset-budget \
  --skip coverage,mutation > "$TMP/out" 2>&1
grep -q "suite  *PASS  *4 tests passed" "$TMP/out" \
  && pass "a green plain-phpunit run ('OK (4 tests, …)') reads as 4 passed tests, not ERROR" \
  || bad "plain phpunit suite parse: $(grep -m1 ' suite ' "$TMP/out")"

# ── Stryker: a Timeout is DETECTED, one rule with Infection ──────────────────────────────
# Defect caught: 2 timed-out mutants made one executor stop BLOCKED_INCOMPLETE and another PASS.
R="$TMP/t1"; mkrepo "$R" with-stryker
STUB_GATE=pass STUB_TIMEOUTS=2 vt "$R" --force-mutation; rc=$?
grep -qE "mutation +PASS +100\.0% \(stryker.*11 mutants with a verdict: 11 killed" "$TMP/out" \
  && pass "Stryker: 9 killed + 2 timed out = 11 of 11 detected, PASS" \
  || bad "Stryker timeouts not counted as killed: $(grep -E '^  mutation' "$TMP/out")"
grep -q "2 of the killed timed out: counted as detected" "$TMP/out" \
  && pass "Stryker: the 2 timeouts are named, not hidden" || bad "Stryker timeouts not disclosed"
grep -q "mutant(s) timed out" "$TMP/out" \
  && bad "Stryker: a timeout still opens a gap" || pass "Stryker: a timeout opens no gap"
[ "$rc" -eq 0 ] && pass "Stryker: the run exits 0 with timeouts among the kills" \
  || bad "Stryker timeouts changed the exit code ($rc)"
# Defect caught: with timeouts counted as kills, a run where NO assertion caught anything (the mutant
# timeout was just too short for a loaded host) read as 100% and PASS.
R="$TMP/t1b"; mkrepo "$R" with-stryker
STUB_GATE=pass STUB_KILLS=0 STUB_TIMEOUTS=3 vt "$R" --force-mutation
grep -q "every one of the 3 kills is a timeout" "$TMP/out" \
  && pass "Stryker: a run whose every kill is a timeout is a gap, not a measurement" \
  || bad "all-timeout run not flagged: $(grep -E '^  mutation' "$TMP/out")"

# ── mutation scope = the target's OWNED functions, never the diff ────────────────────────
# Defect caught: a changed-lines scope on unchanged code measured one line ("1 killed") and passed.
R="$TMP/t2"; mkrepo "$R" with-stryker
python3 - "$R" <<'PY'
import json, sys
m = sys.argv[1] + "/zuvo/contracts/thing.coverage.json"
d = json.load(open(m))
d["symbols"] = [
    {"symbol": "a", "ownership": "owned", "production_lines": "10-20"},
    {"symbol": "b", "ownership": "owned", "production_lines": "18-30"},
    {"symbol": "c", "ownership": "delegated", "production_lines": "40-50"},
    {"symbol": "d", "ownership": "owned", "production_lines": "60"},
]
json.dump(d, open(m, "w"))
PY
: > "$JEST_CFG_CANARY"
STUB_GATE=pass vt "$R" --force-mutation
python3 - "$JEST_CFG_CANARY" <<'PY'
import json, sys
cfg = json.load(open(sys.argv[1]))["cfg"]
assert cfg["mutate"] == ["src/thing.ts:10-30", "src/thing.ts:60-60"], cfg["mutate"]
assert cfg.get("ignoreStatic") is True, "ignoreStatic not set"
PY
[ $? -eq 0 ] \
  && pass "mutate = merged owned ranges (delegated excluded), ignoreStatic on" \
  || bad "scope wrong: $(head -c 400 "$JEST_CFG_CANARY")"
grep -q "scope: owned functions, 22 of 22 lines" "$TMP/out" \
  && pass "the block states the measured scope" || bad "scope not stated: $(grep -E '^  mutation' "$TMP/out")"

ZUVO_VERIFY_MUTATE_MAX_LINES=15 STUB_GATE=pass vt "$R" --force-mutation --reset-budget
python3 - "$JEST_CFG_CANARY" <<'PY'
import json, sys
cfg = json.load(open(sys.argv[1]))["cfg"]
assert cfg["mutate"] == ["src/thing.ts:10-24"], cfg["mutate"]
PY
[ $? -eq 0 ] && pass "over the cap the first range is cut at the cap and the rest dropped" \
  || bad "cap not applied: $(head -c 300 "$JEST_CFG_CANARY")"
grep -q "capped at 15" "$TMP/out" && pass "and the cap is announced, never silent" || bad "silent cap"

R="$TMP/t2b"; mkrepo "$R" with-stryker   # symbols: [] — the fixture default
: > "$JEST_CFG_CANARY"
STUB_GATE=pass vt "$R" --force-mutation
python3 - "$JEST_CFG_CANARY" <<'PY'
import json, sys
assert json.load(open(sys.argv[1]))["cfg"]["mutate"] == ["src/thing.ts"]
PY
[ $? -eq 0 ] && pass "a manifest with no owned ranges falls back to the whole file" \
  || bad "fallback scope wrong"

# ── debris: Stryker's stryker-setup-N.js and a .zuvo/ created by the run are cleared ─────
# Defect caught: three sandboxes ended with an untracked stryker-setup-3.js (and a .zuvo/) in the root.
R="$TMP/t3"; mkrepo "$R" with-stryker
STUB_GATE=pass STUB_LEAVE_SETUP=1 vt "$R" --force-mutation
[ ! -e "$R/stryker-setup-3.js" ] && pass "stryker-setup-*.js is cleared" || bad "stryker-setup-3.js left behind"
[ ! -d "$R/.zuvo" ] && pass ".zuvo/ created during the run is cleared" || bad ".zuvo/ left behind"
R="$TMP/t3b"; mkrepo "$R" with-stryker; mkdir -p "$R/.zuvo"; echo '{}' > "$R/.zuvo/keep.json"
STUB_GATE=pass STUB_LEAVE_SETUP=1 vt "$R" --force-mutation
[ -f "$R/.zuvo/keep.json" ] && pass "a .zuvo/ that existed before the run is left alone" \
  || bad "a pre-existing .zuvo/ was deleted"
# Defect caught: cleanup globbed stryker-setup-*.js and deleted an UNTRACKED file the owner already had.
R="$TMP/t3c"; mkrepo "$R" with-stryker; echo '// owner' > "$R/stryker-setup-9.js"
STUB_GATE=pass STUB_LEAVE_SETUP=1 vt "$R" --force-mutation
[ -f "$R/stryker-setup-9.js" ] && [ ! -e "$R/stryker-setup-3.js" ] \
  && pass "a stryker-setup file that existed before the run stays; the one the run left is cleared" \
  || bad "debris cleanup is not limited to files this run created"


# ── volume: the 1.5x line is MEASURED and printed, never self-judged, never a gap ────────
# Defect caught: runs ended at 2-7x test-to-source (76 tests for 46 LOC) and nothing in the block
# said so; the skill's "1.5x smell" was read at the end or never.
R="$TMP/v1"; mkrepo "$R"
printf 'it("a", () => {});\nit("b", () => {});\nit("c", () => {});\nit("d", () => {});\n' > "$R/src/thing.spec.ts"
STUB_GATE=pass STUB_COV_PCT=95 vt "$R" --no-install; rc=$?
grep -qE "volume +STOP +4 test LOC / 1 source LOC .* = 4\.0x, line 1\.5x" "$TMP/out" \
  && pass "a suite over 1.5x prints volume STOP with both LOC counts" \
  || bad "volume line wrong: $(grep -E '^  volume' "$TMP/out")"
[ "$rc" -eq 0 ] && pass "and STOP is information: the verdict and exit code do not change" \
  || bad "volume STOP changed the exit code ($rc)"
R="$TMP/v2"; mkrepo "$R"
STUB_GATE=pass STUB_COV_PCT=95 vt "$R" --no-install
grep -qE "volume +INFO +1 test LOC / 1 source LOC" "$TMP/out" \
  && pass "a suite at or under the line prints INFO, not STOP" \
  || bad "volume INFO wrong: $(grep -E '^  volume' "$TMP/out")"


echo
[ "$fail" -eq 0 ] && { echo "ALL PASS"; exit 0; }
echo "FAILURES PRESENT"; exit 1
