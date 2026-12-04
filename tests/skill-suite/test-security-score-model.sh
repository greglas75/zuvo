#!/usr/bin/env bash
# security-audit scoring: ONE score, ONE formula, caps that move the grade.
# Catches: a cap (the old "CRITICAL finding -> cap at 40") that lands in the AT RISK band instead of CRITICAL;
# an N/A dimension left in the denominator; a second "static posture" formula (Base=100 minus per-finding
# penalties) next to the S1-S15 rollup; a worked example whose arithmetic is wrong.
#
# The test recomputes every row of the worked-examples table in skills/security-audit/SKILL.md section 10.1
# with its own independent implementation of the documented rules, and checks the cap table against the
# grade bands.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
command -v python3 >/dev/null 2>&1 || { echo "SKIP: python3 not installed"; exit 0; }

python3 - "$ROOT/skills/security-audit/SKILL.md" <<'PY'
import math, re, sys

text = open(sys.argv[1], encoding="utf-8").read()
fails = []
def bad(msg): fails.append(msg)

for marker in ("### 10.1 Score Calculation", "**Step 4: caps.**", "**Step 5: grade**", "**Worked examples**"):
    if marker not in text:
        print("FAIL: skills/security-audit/SKILL.md section 10.1 lacks %r (one formula, a cap table and worked examples)" % marker)
        sys.exit(1)

MAX = {1: 10, 2: 8, 3: 8, 4: 10, 5: 10, 6: 8, 7: 8, 8: 5, 9: 8, 10: 5, 11: 5, 12: 5, 13: 5, 14: 5, 15: 10}
assert sum(MAX.values()) == 110

# grade bands are read from Step 5 of the skill, so a changed threshold fails here instead of drifting
step5 = text[text.index("**Step 5: grade**"):].split("\n\n")[0]
bands = re.search(r">=\s*(\d+)\s+HEALTHY,\s*>=\s*(\d+)\s+and\s*<\s*(\d+)\s+NEEDS ATTENTION,\s*>=\s*(\d+)\s+and\s*<\s*(\d+)\s+AT RISK,\s*<\s*(\d+)\s+CRITICAL", step5)
if not bands:
    print("FAIL: Step 5 grade bands are not in the documented form '>= N HEALTHY, >= N and < N NEEDS ATTENTION, ...'")
    sys.exit(1)
B_H, B_NA, B_NA_TOP, B_AR, B_AR_TOP, B_C = (int(x) for x in bands.groups())
if (B_NA_TOP, B_AR_TOP) != (B_H, B_NA) or B_C != B_AR:
    print("FAIL: Step 5 band edges are not contiguous: %s" % (bands.groups(),))
    sys.exit(1)

def band(score):
    return "HEALTHY" if score >= B_H else "NEEDS ATTENTION" if score >= B_NA else "AT RISK" if score >= B_AR else "CRITICAL"

def floor1(x): return math.floor(x * 10 + 1e-9) / 10

# the documented maxima: the rubric block in 10.1 must say the same as the table above
sec101 = text[text.index("### 10.1 Score Calculation"):text.index("### 10.2")]
rubric = dict((int(n), int(m)) for n, m in re.findall(r"S(\d+)=\[0-(\d+)\]", sec101))
if rubric != MAX:
    bad("rubric block in 10.1 differs from the canonical maxima: %s" % sorted(set(rubric.items()) ^ set(MAX.items())))

# ONE formula: no second 0-100 static score built from per-finding penalties
if re.search(r"Base\s*=\s*100", text) or "Static Posture Score:** S1-S14" in text:
    bad("a second Static Posture formula (Base=100 minus penalties) is still defined next to the S1-S15 rollup")
if re.search(r"cap\s+at\s+40\b", text, re.I):
    bad("'cap at 40' is still in the skill: 40 is the AT RISK band, not CRITICAL")

# cap table: every cap must land in the band of the grade it claims
sec = text[text.index("**Step 4: caps.**"):text.index("**Step 5: grade**")]
rows = re.findall(r"^\|\s*(?!Trigger|---)(.+?)\s*\|\s*(\d+)\s*\|\s*([A-Z ]+?)\s*\|\s*$", sec, re.M)
if len(rows) != 4:
    print("FAIL: expected 4 cap rows in Step 4, found %d" % len(rows))
    sys.exit(1)
caps = {}
for trig, cap, grade in rows:
    if band(int(cap)) != grade:
        bad("cap %s (%s) lands in %s, not %s" % (cap, trig[:40], band(int(cap)), grade))
    caps[trig.split(",")[0][:12]] = int(cap)
crit_cap = [int(c) for t, c, g in rows if "CRITICAL finding" in t]
high_cap = [int(c) for t, c, g in rows if "HIGH finding" in t]
gate_cap = [int(c) for t, c, g in rows if "critical gate" in t]
med_cap = [int(c) for t, c, g in rows if "MEDIUM" in t]
if not (crit_cap and high_cap and gate_cap and med_cap):
    print("FAIL: cap table lacks a gate, CRITICAL, HIGH or MEDIUM row")
    sys.exit(1)
crit_cap, high_cap, gate_cap, med_cap = crit_cap[0], high_cap[0], gate_cap[0], med_cap[0]
# decision: a confirmed HIGH must not read NEEDS ATTENTION (caught: HIGH capped at 60 gave a WARN verdict to an exploitable bug)
if band(high_cap) != "AT RISK":
    bad("the confirmed-HIGH cap %d lands in %s; a confirmed HIGH must grade AT RISK (not NEEDS ATTENTION, and below CRITICAL, which is for CRITICAL findings)" % (high_cap, band(high_cap)))

# gate triggers and the MEDIUM threshold come from the table, not from this test
gate_row = [t for t, c, g in rows if "critical gate" in t][0]
gate_rules = [(int(n), op, int(v)) for n, op, v in re.findall(r"S(\d+)\s*([=<])\s*(\d+)", gate_row)]
if sorted(n for n, o, v in gate_rules) != [1, 4, 5, 7, 15]:
    bad("gate triggers in Step 4 are not S1, S4, S5, S7, S15: %s" % gate_rules)
med_row = [t for t, c, g in rows if "MEDIUM" in t][0]
med_m = re.search(r"More than (\d+) MEDIUM", med_row)
if not med_m:
    print("FAIL: MEDIUM row is not 'More than N MEDIUM findings'")
    sys.exit(1)
MED_MAX = int(med_m.group(1))

# worked examples
ex_text = sec101[sec101.index("**Worked examples**"):]
ex_rows = re.findall(r"^\|\s*([A-Z])\s*\|(.+)\|\s*$", ex_text, re.M)
if len(ex_rows) < 5:
    bad("expected at least 5 worked-example rows, found %d" % len(ex_rows))
by_ex = {}
for ex, rest in ex_rows:
    cols = [c.strip() for c in rest.split("|")]
    by_ex[ex] = cols
    dims_cell, na_cell, sums, raw_s, findings, cap_s, final_s, grade = cols
    if dims_cell == "same as A":
        dims_cell = by_ex["A"][0]
    dims = dict((int(n), (int(e), int(m))) for n, e, m in re.findall(r"S(\d+) (\d+)/(\d+)", dims_cell))
    na = set(int(n) for n in re.findall(r"S(\d+)", na_cell))
    for n, (e, m) in dims.items():
        if MAX[n] != m: bad("%s: S%d max printed %d, rubric says %d" % (ex, n, m, MAX[n]))
        if not 0 <= e <= m: bad("%s: S%d earned %d outside 0-%d" % (ex, n, e, m))
    if set(dims) & na or set(dims) | na != set(MAX):
        bad("%s: scored and N/A dimensions must partition S1-S15 (scored %s, N/A %s)" % (ex, sorted(dims), sorted(na)))
    earned = sum(e for e, m in dims.values())
    denom = sum(MAX[n] for n in MAX if n not in na)
    if sums != "%d/%d" % (earned, denom):
        bad("%s: sums printed %s, recomputed %d/%d" % (ex, sums, earned, denom))
    raw = earned / denom * 100
    if raw_s != "%.1f" % floor1(raw):
        bad("%s: raw printed %s, recomputed %.1f" % (ex, raw_s, floor1(raw)))
    # caps from the findings cell and the gates, recomputed independently
    applied = []
    gate = any(n in dims and ((dims[n][0] == v) if op == "=" else (dims[n][0] < v)) for n, op, v in gate_rules)
    if gate: applied.append(gate_cap)
    m = re.search(r"(\d+) CRITICAL", findings)
    if m and int(m.group(1)) >= 1: applied.append(crit_cap)
    m = re.search(r"(\d+) HIGH", findings)
    if m and int(m.group(1)) >= 1: applied.append(high_cap)
    m = re.search(r"(\d+) MEDIUM", findings)
    if m and int(m.group(1)) > MED_MAX: applied.append(med_cap)
    final = min([raw] + applied)
    if (str(min(applied)) if applied else "none") != cap_s:
        bad("%s: cap printed %s, recomputed %s" % (ex, cap_s, min(applied) if applied else "none"))
    if final_s != "%.1f" % floor1(final):
        bad("%s: final printed %s, recomputed %.1f" % (ex, final_s, floor1(final)))
    if grade != band(final):
        bad("%s: grade printed %s, recomputed %s" % (ex, grade, band(final)))

# the examples must show the three behaviours the rules exist for
need = {"a CRITICAL finding yields CRITICAL": any(c[7] == "CRITICAL" and "CRITICAL" in c[4] for c in by_ex.values()),
        "a tripped gate alone yields CRITICAL": any(c[7] == "CRITICAL" and "gate" in c[4] for c in by_ex.values()),
        "N/A dimensions leave the denominator": any(c[2].split("/")[1] != "110" for c in by_ex.values())}
for what, ok in need.items():
    if not ok: bad("worked examples do not show: " + what)

# pentest shares the verdict: any CRITICAL finding is FAIL, so its grade list must say so too
ded = open(sys.argv[1].replace("security-audit/SKILL.md", "../shared/includes/pentest-dedup-scoring.md"), encoding="utf-8").read()
if not re.search(r"`FAIL`:[^\n]*any CRITICAL finding", ded):
    bad("pentest-dedup-scoring.md grade list lacks a FAIL grade for any CRITICAL finding")

if fails:
    for f in fails: print("FAIL: " + f)
    sys.exit(1)
print("PASS: security-audit score model: %d worked examples recomputed, 4 caps land in their bands" % len(by_ex))
PY
