#!/usr/bin/env bash
# Medium integration test for verify-audit's citation pattern (isolated filesystem + git).
#
# Why this exists: the pattern required a file EXTENSION from a fixed list, and this repo ships its
# Python helpers WITHOUT one — `scripts/zuvo-home/poll-cost` carries a polyglot sh/python header
# because `#!/usr/bin/env python3` does not resolve on Windows. So a finding about any of those
# files could not be verified however correct it was, and the only ways past the gate were a fake
# citation to a neighbouring file or the audited override. Both defeat the gate rather than pass it.
#
# The widening must not become a hole: a citation still has to resolve to a real file, inside the
# project, at a line that exists. The negative cases below are the point of this file.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BIN="$ROOT/scripts/zuvo-home/verify-audit"
fail=0
pass() { printf 'PASS: %s\n' "$1"; }
bad()  { printf 'FAIL: %s\n' "$1"; fail=1; }

command -v python3 >/dev/null 2>&1 || { echo "SKIP: python3 not available"; exit 0; }
[ -f "$BIN" ] || { bad "scripts/zuvo-home/verify-audit does not exist"; exit 1; }

TMP="$(mktemp -d)" || exit 1
trap 'rm -rf "$TMP"' EXIT
# Root discovery follows the report, so create a real repository around it. Never rely on
# the source checkout's .git (absent on rt) or write probes into its review history.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null GIT_CONFIG_NOSYSTEM=1
unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES
unset GIT_CONFIG GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT
unset ZUVO_SKIP_AUDIT_VERIFY
FIXTURE="$TMP/repo"
mkdir -p "$FIXTURE/memory/reviews" "$FIXTURE/scripts/zuvo-home" "$FIXTURE/tests/hooks" "$FIXTURE/.github/workflows"
git -C "$FIXTURE" init -q || exit 1
cp "$ROOT/scripts/zuvo-home/poll-cost" "$FIXTURE/scripts/zuvo-home/poll-cost"
cp "$ROOT/tests/hooks/test-verify-audit-citations.sh" "$FIXTURE/tests/hooks/test-verify-audit-citations.sh"
# A dot-directory path and an extensionless root file: every ci-audit cites both shapes.
printf 'name: CI\non: push\njobs: {}\n' > "$FIXTURE/.github/workflows/ci.yml"
printf 'FROM alpine:3\nRUN true\n' > "$FIXTURE/Dockerfile"
git -C "$FIXTURE" add scripts/zuvo-home/poll-cost tests/hooks/test-verify-audit-citations.sh .github/workflows/ci.yml Dockerfile || exit 1
git -C "$FIXTURE" -c user.name=Test -c user.email=test@example.invalid -c core.hooksPath=/dev/null commit -qm fixture || exit 1
PROBE="$FIXTURE/memory/reviews/probe.md"
SHA=$(git -C "$FIXTURE" rev-parse --short=7 HEAD) || exit 1

report() {   # report <citation>  → writes a one-finding report, echoes verify-audit output
  cat > "$PROBE" <<EOF
# Review — probe

**R-1 [MUST-FIX] probe finding**
  File: \`$1\`
  Verified-against: $SHA
  Evidence: synthetic.
EOF
  ( cd "$TMP" && python3 "$BIN" "$PROBE" 2>&1 )
}

# ── 1. an extensionless helper IS citable ────────────────────────────────────
lines=$(wc -l < "$FIXTURE/scripts/zuvo-home/poll-cost" | tr -d ' ')
out=$(report "scripts/zuvo-home/poll-cost:$((lines / 2))"); rc=$?
[ "$rc" -eq 0 ] && grep -q "unverified:        0" <<< "$out" \
  && pass "an extensionless polyglot helper can be cited" \
  || bad "extensionless citation rejected: $(echo "$out" | tail -3)"

# ── 2. a line past the end of that file is still rejected ────────────────────
out=$(report "scripts/zuvo-home/poll-cost:$((lines + 5000))"); rc=$?
[ "$rc" -eq 2 ] && grep -q "out of range" <<< "$out" \
  && pass "an out-of-range line is rejected even without an extension" \
  || bad "out-of-range line accepted: $(echo "$out" | tail -3)"

# ── 3. a path that does not exist is still rejected ──────────────────────────
out=$(report "scripts/zuvo-home/no-such-helper:3"); rc=$?
[ "$rc" -eq 2 ] && grep -q "does not exist" <<< "$out" \
  && pass "a non-existent extensionless path is rejected" \
  || bad "non-existent path accepted: $(echo "$out" | tail -3)"

# ── 4. a bare word is not a citation ─────────────────────────────────────────
# The widened shape requires a directory separator, so prose like `step 3: 12` cannot masquerade
# as a citation and silently satisfy the gate.
out=$(report "someword:12"); rc=$?
[ "$rc" -eq 2 ] && grep -q "no file:line citation" <<< "$out" \
  && pass "a bare word with no separator is not treated as a citation" \
  || bad "a bare word satisfied the citation requirement: $(echo "$out" | tail -3)"

# ── 5. a URL is not a citation ───────────────────────────────────────────────
out=$(report "https://example.com/x:12"); rc=$?
[ "$rc" -eq 2 ] && grep -qE "no file:line citation|does not exist|path escapes" <<< "$out" \
  && pass "a URL does not satisfy the citation requirement" \
  || bad "a URL was accepted as a citation: $(echo "$out" | tail -3)"

# ── 6. the original extension shape still works ──────────────────────────────
out=$(report "tests/hooks/test-verify-audit-citations.sh:5"); rc=$?
[ "$rc" -eq 0 ] && grep -q "unverified:        0" <<< "$out" \
  && pass "a conventional .sh citation still verifies" \
  || bad "the pre-existing shape regressed: $(echo "$out" | tail -3)"

# ── 7. a path under a dot-directory is cited with its dot ────────────────────
# The pattern opened with `\b`, and there is no word boundary between a backtick (or a space) and
# `.`, so the match began one character late: `.github/workflows/ci.yml:2` was resolved as
# `github/workflows/ci.yml` and rejected as missing. Every GitHub Actions ci-audit failed this way.
out=$(report ".github/workflows/ci.yml:2"); rc=$?
[ "$rc" -eq 0 ] && grep -q "unverified:        0" <<< "$out" \
  && pass "a .github/ path keeps its leading dot" \
  || bad "dot-directory citation rejected: $(echo "$out" | tail -3)"

# ── 8. a conventional extensionless root file is citable ─────────────────────
out=$(report "Dockerfile:2"); rc=$?
[ "$rc" -eq 0 ] && grep -q "unverified:        0" <<< "$out" \
  && pass "a root Dockerfile can be cited" \
  || bad "Dockerfile citation rejected: $(echo "$out" | tail -3)"

# ── 9. ...and stays bounded by its real line count ───────────────────────────
out=$(report "Dockerfile:400"); rc=$?
# The report footer always says "out of range", so match the per-citation error, not the footer.
[ "$rc" -eq 2 ] && grep -qF "Dockerfile:400 out of range" <<< "$out" \
  && pass "an out-of-range Dockerfile line is rejected" \
  || bad "out-of-range Dockerfile line accepted: $(echo "$out" | tail -3)"

# ── 10. a dot-path that does not exist is still rejected under its real name ──
out=$(report ".github/workflows/missing.yml:1"); rc=$?
[ "$rc" -eq 2 ] && grep -qF "does not exist: .github/workflows/missing.yml" <<< "$out" \
  && pass "a missing dot-path is rejected under its real name" \
  || bad "missing dot-path accepted or misnamed: $(echo "$out" | tail -3)"

# ── 11. a bullet that MENTIONS a finding id is prose in a heading-style report (C-376) ──
# ci-audit findings open with `**F3 · …**`. A bullet like `- F3 z poprzedniego audytu …` inside
# another finding used to open a NEW section with no citation, and the valid report was rejected.
cat > "$PROBE" <<EOF
# CI audit — probe

**F1 · HIGH · probe finding**
- \`.github/workflows/ci.yml:2\`
- F3 z poprzedniego audytu jest już naprawione, bez cytatu
Verified-against: $SHA

### F3 · LOW · fixed earlier
- \`Dockerfile:1\`
Verified-against: $SHA
EOF
out=$( cd "$TMP" && python3 "$BIN" "$PROBE" 2>&1 ); rc=$?
[ "$rc" -eq 0 ] && grep -q "unverified:        0" <<< "$out" \
  && grep -qF "NOTE: not read as a finding" <<< "$out" \
  && pass "a bullet mentioning a finding id stays body text (and is reported) when findings use headings" \
  || bad "bullet in heading-style report parsed as a finding: rc=$rc $(echo "$out" | tail -3)"

# ── 12. ...but a bullet-only report still has its bullets verified as findings ──
cat > "$PROBE" <<EOF
# Review — probe

- R-1 [MUST-FIX] \`scripts/zuvo-home/poll-cost:1\` real
  Verified-against: $SHA
- R-2 [MUST-FIX] no citation at all
  Verified-against: $SHA
EOF
out=$( cd "$TMP" && python3 "$BIN" "$PROBE" 2>&1 ); rc=$?
[ "$rc" -eq 2 ] && grep -qF "[R-2] no file:line citation" <<< "$out" && ! grep -qF "[R-1]" <<< "$out" \
  && pass "control: in a bullet-only report an uncited bullet finding is still rejected" \
  || bad "bullet-only report no longer verified: rc=$rc $(echo "$out" | tail -3)"

# ── 13. a report mixing both shapes verifies a MARKED bullet finding on its own ──
# The heading above it has a citation; the bullet must not borrow it.
cat > "$PROBE" <<EOF
# Review — probe

### F1 · HIGH · cited heading finding
- \`.github/workflows/ci.yml:2\`
- F2 [MUST-FIX] uncited bullet finding
Verified-against: $SHA
EOF
out=$( cd "$TMP" && python3 "$BIN" "$PROBE" 2>&1 ); rc=$?
[ "$rc" -eq 2 ] && grep -qF "[F2] no file:line citation" <<< "$out" \
  && pass "a marked bullet finding after a cited heading is verified on its own" \
  || bad "hybrid report let a marked uncited bullet borrow the heading's citation: rc=$rc $(echo "$out" | tail -3)"

# ── 14. a heading quoted in a fenced block does not switch a bullet-only report into heading mode ──
cat > "$PROBE" <<EOF
# Review — probe

Format of the old report:
\`\`\`
**F9 · HIGH · quoted example**
\`\`\`
- R-1 uncited bullet finding without a marker
  Verified-against: $SHA
EOF
out=$( cd "$TMP" && python3 "$BIN" "$PROBE" 2>&1 ); rc=$?
[ "$rc" -eq 2 ] && grep -qF "[R-1] no file:line citation" <<< "$out" \
  && pass "a fenced heading example leaves bullet findings verified" \
  || bad "fenced example switched modes or opened a section: rc=$rc $(echo "$out" | tail -3)"

# ── 15. a URL tail and a malformed range are not citations ──
out=$(report "https://example.com/scripts/zuvo-home/poll-cost.sh:1"); rc=$?
[ "$rc" -eq 2 ] && grep -qF "no file:line citation" <<< "$out" \
  && pass "the path tail of a URL is not read as a citation" \
  || bad "URL tail cited: rc=$rc $(echo "$out" | tail -3)"
out=$(report "scripts/zuvo-home/poll-cost:1–999x"); rc=$?
[ "$rc" -eq 2 ] && grep -qF "no file:line citation" <<< "$out" \
  && pass "a malformed range is refused, not shortened to its first line" \
  || bad "malformed range accepted: rc=$rc $(echo "$out" | tail -3)"

# ── 16. an UNCLOSED fence does not hide the findings after it ──
cat > "$PROBE" <<EOF
# Review — probe

\`\`\`
never closed
- R-1 [MUST-FIX] uncited finding after a broken fence
  Verified-against: $SHA
EOF
out=$( cd "$TMP" && python3 "$BIN" "$PROBE" 2>&1 ); rc=$?
[ "$rc" -eq 2 ] && grep -qF "[R-1] no file:line citation" <<< "$out" \
  && pass "an unclosed fence is ignored, not allowed to hide later findings" \
  || bad "unclosed fence hid a finding: rc=$rc $(echo "$out" | tail -3)"

# ── 17. an inline triple-backtick span is not a fence opener ──
cat > "$PROBE" <<EOF
# Review — probe

\`\`\`inline\`\`\` span at the start of a line
### H1 · HIGH · uncited heading finding
Verified-against: $SHA

\`\`\`
a real fenced block after it
\`\`\`
EOF
out=$( cd "$TMP" && python3 "$BIN" "$PROBE" 2>&1 ); rc=$?
[ "$rc" -eq 2 ] && grep -qF "[H1] no file:line citation" <<< "$out" \
  && pass "an inline triple-backtick span does not open a fence" \
  || bad "inline span opened a fence: rc=$rc $(echo "$out" | tail -3)"

# ── 18. a repo path in a URL query or userinfo is not a citation ──
out=$(report "https://example.com/?f=scripts/zuvo-home/poll-cost:1"); rc=$?
[ "$rc" -eq 2 ] && grep -qF "no file:line citation" <<< "$out" \
  && pass "a repo path inside a URL query is not a citation" \
  || bad "URL query path cited: rc=$rc $(echo "$out" | tail -3)"
out=$(report "https://user@scripts/zuvo-home/poll-cost:1"); rc=$?
[ "$rc" -eq 2 ] && grep -qF "no file:line citation" <<< "$out" \
  && pass "a repo path after URL userinfo is not a citation" \
  || bad "URL userinfo path cited: rc=$rc $(echo "$out" | tail -3)"

# ── 19. a citation right after a colon still counts ──
out=$(report "Evidence:scripts/zuvo-home/poll-cost:1"); rc=$?
[ "$rc" -eq 0 ] && grep -q "unverified:        0" <<< "$out" \
  && pass "a citation directly after a colon is still recognised" \
  || bad "colon-adjacent citation lost: rc=$rc $(echo "$out" | tail -3)"

# ── 20. a severity WORD later in a same-family prose bullet does not make it a finding ──
cat > "$PROBE" <<EOF
# CI audit — probe

**F1 · HIGH · probe finding**
- \`.github/workflows/ci.yml:2\`
- F3 see the HIGH-level design note, no citation needed
Verified-against: $SHA

### F3 · LOW · fixed earlier
- \`Dockerfile:1\`
Verified-against: $SHA
EOF
out=$( cd "$TMP" && python3 "$BIN" "$PROBE" 2>&1 ); rc=$?
[ "$rc" -eq 0 ] && grep -q "unverified:        0" <<< "$out" \
  && pass "a marker word later in a same-family bullet keeps it prose" \
  || bad "prose bullet with a marker word became a finding: rc=$rc $(echo "$out" | tail -3)"

# ── 21. '+' bullets are list items too ──
cat > "$PROBE" <<EOF
# Review — probe

+ R-1 [MUST-FIX] uncited plus-bullet finding
  Verified-against: $SHA
EOF
out=$( cd "$TMP" && python3 "$BIN" "$PROBE" 2>&1 ); rc=$?
[ "$rc" -eq 2 ] && grep -qF "[R-1] no file:line citation" <<< "$out" \
  && pass "a '+' bullet finding is parsed and named by its id" \
  || bad "plus bullet not parsed: rc=$rc $(echo "$out" | tail -3)"

# ── 22. an unmarked bullet of ANOTHER id family under heading findings is still a finding ──
cat > "$PROBE" <<EOF
# Review — probe

### F1 · HIGH · cited heading finding
- \`.github/workflows/ci.yml:2\`
- R-2 uncited bullet finding with no marker
Verified-against: $SHA
EOF
out=$( cd "$TMP" && python3 "$BIN" "$PROBE" 2>&1 ); rc=$?
[ "$rc" -eq 2 ] && grep -qF "[R-2] no file:line citation" <<< "$out" \
  && pass "an unmarked bullet of another id family is verified on its own" \
  || bad "unmarked other-family bullet borrowed the heading's citation: rc=$rc $(echo "$out" | tail -3)"

# ── 23. same-family bullets that must still be verified (review of C-376, 2026-12-07) ──
# Each probe: a cited `### F1`/`### C1` heading, then an UNCITED bullet that is a real finding.
hybrid() {   # hybrid <heading-id> <bullet> <position: before|after>
  if [ "$3" = before ]; then
    printf '# Review — probe\n\n%s\nVerified-against: %s\n\n### %s · HIGH · cited\n- `.github/workflows/ci.yml:2`\nVerified-against: %s\n' \
      "$2" "$SHA" "$1" "$SHA" > "$PROBE"
  else
    printf '# Review — probe\n\n### %s · HIGH · cited\n- `.github/workflows/ci.yml:2`\n%s\nVerified-against: %s\n' \
      "$1" "$2" "$SHA" > "$PROBE"
  fi
  ( cd "$TMP" && python3 "$BIN" "$PROBE" 2>&1 )
}
for probe in "F1|- F2 uncited finding before any heading|before|F2" \
             "F1|- F4 unmarked, and no finding defines F4|after|F4" \
             "C1|- C2 SQL injection in login|after|C2" \
             "F1|- F4:HIGH glued marker|after|F4:HIGH" \
             "F1|- F4 [conf 90] [HIGH] confidence tag first|after|F4" \
             "F1|- F4 Severity: INFO labelled marker|after|F4"; do
  IFS='|' read -r hid bullet pos fid <<< "$probe"
  out=$(hybrid "$hid" "$bullet" "$pos"); rc=$?
  [ "$rc" -eq 2 ] && grep -qF "[$fid] no file:line citation" <<< "$out" \
    && pass "verified on its own: '$bullet' ($pos the heading)" \
    || bad "'$bullet' ($pos) was not verified on its own: rc=$rc $(echo "$out" | tail -3)"
done
out=$(hybrid F1 "- F1 high-level design was fixed earlier" after); rc=$?
[ "$rc" -eq 0 ] && grep -q "unverified:        0" <<< "$out" \
  && pass "a compound word after the id (high-level) is prose, not a severity marker" \
  || bad "'high-level' read as a marker: rc=$rc $(echo "$out" | tail -3)"

# A bullet under a SCORING header (CQ1-CQ40, dropped as a non-finding) is not swallowed with it.
printf '# Review — probe\n\n### CQ1-CQ40 validation scores\n- F2 [x] uncited finding under a score header\nVerified-against: %s\n\n### F1 · HIGH · cited\n- `.github/workflows/ci.yml:2`\nVerified-against: %s\n' "$SHA" "$SHA" > "$PROBE"
out=$( cd "$TMP" && python3 "$BIN" "$PROBE" 2>&1 ); rc=$?
[ "$rc" -eq 2 ] && grep -qF "[F2] no file:line citation" <<< "$out" \
  && pass "a bullet under a non-finding header is verified, not dropped with that header" \
  || bad "bullet under CQ1-CQ40 dropped unverified: rc=$rc $(echo "$out" | tail -3)"

# ── 24. citations next to links and dashes are still citations ──
for cite in "[run](https://ci.example/1),scripts/zuvo-home/poll-cost:1" \
            "|https://ci.example/1|scripts/zuvo-home/poll-cost:1|" \
            "scripts/zuvo-home/poll-cost:1-based"; do
  out=$(report "$cite"); rc=$?
  [ "$rc" -eq 0 ] && grep -q "unverified:        0" <<< "$out" \
    && pass "cited next to a link or dash: $cite" \
    || bad "valid citation lost: $cite rc=$rc $(echo "$out" | tail -3)"
done

out=$(report "https://ci.example/job(1)?f=scripts/zuvo-home/poll-cost:1"); rc=$?
[ "$rc" -eq 2 ] && grep -qF "no file:line citation" <<< "$out" \
  && pass "a URL with balanced parentheses is removed whole" \
  || bad "URL path after (…) read as a citation: rc=$rc $(echo "$out" | tail -3)"

# ── 25. a citation in a fence is evidence (a grep output, a fenced File: line); an indented ``` is no fence ──
cat > "$PROBE" <<EOF
# Review — probe

### F1 · HIGH · the citation is inside a fence
\`\`\`
scripts/zuvo-home/poll-cost:1
\`\`\`
Verified-against: $SHA
EOF
out=$( cd "$TMP" && python3 "$BIN" "$PROBE" 2>&1 ); rc=$?
[ "$rc" -eq 0 ] && grep -q "unverified:        0" <<< "$out" \
  && pass "a citation inside a fenced block backs its finding" \
  || bad "fenced citation ignored: rc=$rc $(echo "$out" | tail -3)"
cat > "$PROBE" <<EOF
# Review — probe

### F1 · HIGH · cited
- \`.github/workflows/ci.yml:2\`
Verified-against: $SHA

    \`\`\`
### F2 · HIGH · uncited, between an indented and a real fence line
Verified-against: $SHA
\`\`\`
EOF
out=$( cd "$TMP" && python3 "$BIN" "$PROBE" 2>&1 ); rc=$?
[ "$rc" -eq 2 ] && grep -qF "[F2] no file:line citation" <<< "$out" \
  && pass "a four-space-indented \`\`\` is code, not a fence that hides the next finding" \
  || bad "indented fence hid F2: rc=$rc $(echo "$out" | tail -3)"

# Advancing the fixture HEAD must invalidate a previously valid stamp. This proves
# the positive cases did not pass through the verifier's no-git fallback.
git -C "$FIXTURE" -c user.name=Test -c user.email=test@example.invalid -c core.hooksPath=/dev/null commit --allow-empty -qm advance || exit 1
out=$(report "scripts/zuvo-home/poll-cost:1"); rc=$?
[ "$rc" -eq 2 ] && grep -q "does not match current SHA" <<< "$out" \
  && pass "a stale stamp is rejected against the fixture HEAD" \
  || bad "stale stamp accepted or wrong failure: $out"

# ── a report kept in the MAIN checkout, verified from a linked worktree, is checked against the worktree ──
# A linked worktree's memory/reviews is often the main checkout's (a symlink, or the gate's fallback). Its
# findings cite the worktree's branch; resolving the root from the report's location checked them against
# whatever the main checkout had out, and every citation of a new file came back "does not exist".
WM="$TMP/wm"; mkdir -p "$WM"
git -C "$WM" init -q -b main && git -C "$WM" -c user.name=T -c user.email=t@t commit -q --allow-empty -m base || exit 1
git -C "$WM" worktree add -q -b feat "$TMP/wm-wt" || exit 1
mkdir -p "$TMP/wm-wt/src" && printf 'x = 1\ny = 2\n' > "$TMP/wm-wt/src/only.py"
git -C "$TMP/wm-wt" add src/only.py && git -C "$TMP/wm-wt" -c user.name=T -c user.email=t@t commit -qm only || exit 1
mkdir -p "$WM/memory/reviews"
cat > "$WM/memory/reviews/wt.md" <<EOF
# Review — worktree
**R-1 [MUST-FIX] probe finding**
  File: \`src/only.py:2\`
  Verified-against: $(git -C "$TMP/wm-wt" rev-parse --short=7 HEAD)
  Evidence: synthetic.
EOF
out=$( cd "$TMP/wm-wt" && python3 "$BIN" "$WM/memory/reviews/wt.md" 2>&1 ); rc=$?
[ "$rc" -eq 0 ] && grep -q "unverified:        0" <<< "$out" \
  && pass "a report in the main checkout, verified from the linked worktree, resolves against the worktree" \
  || bad "worktree report from the main checkout: rc=$rc out=$out"
out=$( cd "$WM" && python3 "$BIN" "$WM/memory/reviews/wt.md" 2>&1 ); rc=$?
[ "$rc" -ne 0 ] && grep -q "does not exist\|not exist\|does not match" <<< "$out" \
  && pass "control: verified from the main checkout itself, the same report is checked against main (the file is not there)" \
  || bad "main-checkout control: rc=$rc out=$out"
out=$( cd "$FIXTURE" && python3 "$BIN" "$WM/memory/reviews/wt.md" 2>&1 ); rc=$?
[ "$rc" -ne 0 ] && grep -q "Current SHA: $(git -C "$WM" rev-parse --short HEAD)" <<< "$out" \
  && pass "control: from ANOTHER repository's checkout the report keeps its own root, the main checkout (a different git common dir)" \
  || bad "foreign-repo control: rc=$rc out=$out"

# ── D3 (live review test 2026-11-21): the SKILL's own finding example parsed to zero findings ──
# `R-1 [MUST-FIX] title` with no `##`/`**`/`-` opener matched nothing, and a report of such findings
# exited 0 having verified nothing.
lines=$(wc -l < "$FIXTURE/scripts/zuvo-home/poll-cost" | tr -d ' ')
cat > "$PROBE" <<EOF
# Review — bare shape

R-1 [MUST-FIX] bare finding
  File: \`scripts/zuvo-home/poll-cost:$((lines + 5000))\`
  Verified-against: $SHA
EOF
out=$( cd "$TMP" && python3 "$BIN" "$PROBE" 2>&1 ); rc=$?
[ "$rc" -eq 2 ] && grep -q "out of range" <<< "$out" \
  && pass "D3: a bare 'R-1 [MUST-FIX]' finding is parsed and its citation checked" \
  || bad "D3: bare-shape finding not verified (rc=$rc): $(echo "$out" | tail -2)"
cat > "$PROBE" <<EOF
# Review — unparseable

1) [MUST-FIX] tenant filter dropped (see scripts/zuvo-home/poll-cost:3)
EOF
out=$( cd "$TMP" && python3 "$BIN" "$PROBE" 2>&1 ); rc=$?
[ "$rc" -eq 2 ] \
  && pass "D3: severity-tagged findings that parse to zero sections are rejected, not passed vacuously" \
  || bad "D3: unparseable tagged findings exited $rc (vacuous pass)"
# A clean report mentions a severity tag and a file:line in different places: not a finding (the first
# D3 fix rejected it with a whole-file co-occurrence check).
cat > "$PROBE" <<EOF
# Review — clean

0 [MUST-FIX] findings. DEPLOYMENT RISK [LOW]: none.
QUALITY WINS: scripts/zuvo-home/poll-cost:3 reads cleanly.
EOF
out=$( cd "$TMP" && python3 "$BIN" "$PROBE" 2>&1 ); rc=$?
[ "$rc" -eq 0 ] \
  && pass "D3: a clean report with a tag and a citation in different lines is not rejected" \
  || bad "D3: clean report rejected (rc=$rc): $(echo "$out" | tail -2)"
# 'R-1 — [MUST-FIX] title' (dash before the tag) is a header too, so its citation is checked.
cat > "$PROBE" <<EOF
# Review — dash shape

R-1 — [MUST-FIX] dashed finding
  File: \`scripts/zuvo-home/poll-cost:$((lines + 5000))\`
  Verified-against: $SHA
EOF
out=$( cd "$TMP" && python3 "$BIN" "$PROBE" 2>&1 ); rc=$?
[ "$rc" -eq 2 ] && grep -q "out of range" <<< "$out" \
  && pass "D3: 'R-1 — [MUST-FIX]' is parsed and its citation checked" \
  || bad "D3: dash-shape finding not verified (rc=$rc): $(echo "$out" | tail -2)"

# Round-2 review: a tag-only line with the citation on the NEXT line was passed as "0 findings".
cat > "$PROBE" <<EOF
# Review — tag then citation

- [MUST-FIX] tenant filter dropped in the list query
  scripts/zuvo-home/poll-cost:3
EOF
out=$( cd "$TMP" && python3 "$BIN" "$PROBE" 2>&1 ); rc=$?
[ "$rc" -eq 2 ] \
  && pass "D3: a tagged line whose citation is on the next line is rejected, not passed vacuously" \
  || bad "D3: tag-then-citation report exited $rc"
# One parsed finding must not vouch for a second, unparsed one in the same report.
cat > "$PROBE" <<EOF
# Review — mixed

## R-1 — parsed finding
  File: \`scripts/zuvo-home/poll-cost:3\`
  Verified-against: $SHA

1) [MUST-FIX] second finding the header grammar skips (scripts/zuvo-home/poll-cost:$((lines + 5000)))
EOF
out=$( cd "$TMP" && python3 "$BIN" "$PROBE" 2>&1 ); rc=$?
[ "$rc" -eq 2 ] && grep -q "not in a recognised header shape" <<< "$out" \
  && pass "D3: an unparsed tagged finding next to a parsed one is rejected, its citation never verified" \
  || bad "D3: mixed report exited $rc: $(echo "$out" | tail -2)"
SHA=$(git -C "$FIXTURE" rev-parse --short=7 HEAD)   # earlier cases moved the fixture's HEAD
# Round-2 review (Carbon): a subordinated NIT bullet, and the Pre-existing block's "[NIT] (true severity
# [MUST-FIX])" line, carry a citation and no finding ID. They are not findings the gate verifies, so they
# must not turn a good report into a rejection (exit 0 beside a parsed finding, and in a report that has none).
cat > "$PROBE" <<EOF
# Review — NIT bullets

## R-1 — parsed finding
  File: \`scripts/zuvo-home/poll-cost:3\`
  Verified-against: $SHA

Pre-existing (outside changed lines):
  - [NIT] (true severity [MUST-FIX]) tenant filter missing, scripts/zuvo-home/poll-cost:3
  - [NIT] rename x in scripts/zuvo-home/poll-cost:4
EOF
out=$( cd "$TMP" && python3 "$BIN" "$PROBE" 2>&1 ); rc=$?
[ "$rc" -eq 0 ] \
  && pass "D3: NIT bullets with a citation and no ID do not reject a report with a parsed finding" \
  || bad "D3: NIT bullets rejected a good report (rc=$rc): $(echo "$out" | head -8)"
cat > "$PROBE" <<EOF
# Review — NIT only

0 [MUST-FIX] findings.
  - [NIT] rename x in scripts/zuvo-home/poll-cost:4
EOF
out=$( cd "$TMP" && python3 "$BIN" "$PROBE" 2>&1 ); rc=$?
[ "$rc" -eq 0 ] \
  && pass "D3: a NIT-only report with a cited bullet is not rejected as unparseable" \
  || bad "D3: NIT-only report rejected (rc=$rc): $(echo "$out" | tail -2)"
# CRITICAL-1 (8-letter prefix) is a header, its citation is checked.
cat > "$PROBE" <<EOF
# Review — long prefix

CRITICAL-1 [CRITICAL] long id finding
  File: \`scripts/zuvo-home/poll-cost:$((lines + 5000))\`
  Verified-against: $SHA
EOF
out=$( cd "$TMP" && python3 "$BIN" "$PROBE" 2>&1 ); rc=$?
[ "$rc" -eq 2 ] && grep -q "out of range" <<< "$out" \
  && pass "D3: an 8-letter finding prefix is parsed and its citation checked" \
  || bad "D3: CRITICAL-1 finding not verified (rc=$rc): $(echo "$out" | tail -2)"

# Round-3: a prefix that is not CRITICAL/HIGH (BLOCKER-1, SECURITY-1) is a header too, and a summary line
# that restates a parsed finding (`- [MUST-FIX] R-1 ... file:line`) is not a second unparsed finding.
cat > "$PROBE" <<EOF
# Review — long non-severity prefix

BLOCKER-1 [MUST-FIX] long id finding
  File: \`scripts/zuvo-home/poll-cost:$((lines + 5000))\`
  Verified-against: $SHA
EOF
out=$( cd "$TMP" && python3 "$BIN" "$PROBE" 2>&1 ); rc=$?
[ "$rc" -eq 2 ] && grep -q "out of range" <<< "$out" \
  && pass "D3: BLOCKER-1 [MUST-FIX] is parsed as a header and its citation checked" \
  || bad "D3: BLOCKER-1 finding not verified (rc=$rc): $(echo "$out" | tail -2)"
cat > "$PROBE" <<EOF
# Review — summary restates a finding

## R-1 [MUST-FIX] parsed finding
  File: \`scripts/zuvo-home/poll-cost:3\`
  Verified-against: $SHA

Summary:
  - [MUST-FIX] R-1 fixed in scripts/zuvo-home/poll-cost:3
EOF
out=$( cd "$TMP" && python3 "$BIN" "$PROBE" 2>&1 ); rc=$?
[ "$rc" -eq 0 ] \
  && pass "D3: a summary line naming a parsed finding ID is not an unparsed second finding" \
  || bad "D3: summary restatement rejected (rc=$rc): $(echo "$out" | head -6)"

# A skipped-steps bullet naming a gate range (`- Q1-Q25: ...`, `- CQ1-CQ40: ...`) is scoring vocabulary, not a finding.
cat > "$PROBE" <<EOF
# Review — gate ranges

## R-1 [MUST-FIX] parsed finding
  File: \`scripts/zuvo-home/poll-cost:3\`
  Verified-against: $SHA

## SKIPPED STEPS
- Q1-Q25: not printed, no test file
- CQ1-CQ40: compact
EOF
out=$( cd "$TMP" && python3 "$BIN" "$PROBE" 2>&1 ); rc=$?
[ "$rc" -eq 0 ] \
  && pass "D3: a 'Q1-Q25' / 'CQ1-CQ40' gate-range bullet is not read as a finding without a citation" \
  || bad "D3: gate-range bullet rejected (rc=$rc): $(echo "$out" | head -6)"

# ── lists that name findings without raising them, and the real findings next to them ──
GOOD="  File: \`scripts/zuvo-home/poll-cost:3\`
  Verified-against: $SHA"
verify() { cat > "$PROBE"; out=$( cd "$TMP" && python3 "$BIN" "$PROBE" 2>&1 ); rc=$?; }
accepted() {   # accepted <number of findings verified> <what>
  [ "$rc" -eq 0 ] && grep -qE "^  verified: +$1\$" <<< "$out" && pass "$2" \
    || bad "$2: rc=$rc $(tail -6 <<< "$out")"
}
uncited() {    # uncited <id> <what>: exactly this finding is reported as having no citation
  [ "$rc" -eq 2 ] && [ "$(grep -c '^  \[' <<< "$out")" -eq 1 ] && grep -qF "[$1] no file:line citation" <<< "$out" \
    && pass "$2" || bad "$2: rc=$rc $(tail -12 <<< "$out")"
}

# Roadmap references (#417), in a report whose findings are headings and in one whose findings are bullets.
verify <<EOF
### R-1 [MUST-FIX] first
$GOOD
### R-2 [NIT] second
$GOOD
## Roadmap
- R-1: filter by tenant (P2)
1. R-2 rename it (P3)
EOF
accepted 2 "roadmap items naming defined findings are references"
verify <<EOF
## Findings
- R-1 [MUST-FIX] first
$GOOD
## Roadmap
- R-1 filter by tenant (P2)
EOF
accepted 1 "a roadmap reference to a bullet finding is not a second, uncited finding"
verify <<EOF
### R-1 [MUST-FIX] first
$GOOD
## Roadmap
- R-1: filter by tenant (P2)
- R-7: the export leaks the tenant id (P1)
EOF
uncited R-7 "an id that only the roadmap names is still a finding"
for late in "### R-8 — uncited heading" "**R-8 — uncited bold**" "R-8 [MUST-FIX] uncited bare" "- R-8 [MUST-FIX] uncited bullet"; do
  verify <<EOF
### R-1 [MUST-FIX] first
$GOOD
## Roadmap
- R-1: filter by tenant (P2)

$late
EOF
  uncited R-8 "after a roadmap, still verified: '$late'"
done

# DROPPED / DISCARDED / QUESTIONS lists, opened by a heading, a bold label or a caps label.
for title in "## Dropped" "**Discarded (verified false):**" "DROPPED ISSUES" "## Rejected (pass 2)" "QUESTIONS FOR AUTHOR"; do
  verify <<EOF
### R-1 [MUST-FIX] first
$GOOD

$title
- R-4 the guard already covers it
- R-5: is the retry intended?
EOF
  accepted 1 "ids listed under '$title' are not findings"
  verify <<EOF
### R-1 [MUST-FIX] first
$GOOD

$title
- R-4 the guard already covers it

## Findings, part 2
- R-9 uncited finding after the list
EOF
  uncited R-9 "a finding in the section after '$title' is still verified"
done
verify <<EOF
### R-1 [MUST-FIX] first
$GOOD
**Dropped**
- R-4 the guard already covers it
**Findings**
- R-9 uncited finding after the label
EOF
uncited R-9 "a label line ends a dropped list"
for probe in "## Dropped|### R-4 [MUST-FIX] heading finding" "## Questions for author|- R-4 [MUST-FIX] tagged finding" \
             "## Rejected or deferred|- R-4 still open" "## Dropped tenant filter in the list query|- R-4 leaks rows"; do
  verify <<EOF
### R-1 [MUST-FIX] first
$GOOD
${probe%%|*}
${probe#*|}
EOF
  uncited R-4 "not hidden by its section: '${probe#*|}' under '${probe%%|*}'"
done
verify <<EOF
### R-1 [MUST-FIX] uncited
Evidence: none.
**Dropped**
- R-4 the guard at \`scripts/zuvo-home/poll-cost:3\` covers it
EOF
uncited R-1 "a citation in a dropped item does not back the finding above it"
verify <<EOF
### R-1 [MUST-FIX] uncited
Evidence: none.
## Quality wins
- \`scripts/zuvo-home/poll-cost:3\` reads cleanly
EOF
uncited R-1 "the last finding does not borrow a citation from the next section"
verify <<EOF
## Dropped
- R-4 the guard already covers it

## MUST-FIX
- tenant filter dropped in the list query
EOF
[ "$rc" -eq 2 ] && grep -qF "NOT ONE finding section" <<< "$out" \
  && pass "exempt items do not turn an unparseable MUST-FIX section into an informational report" \
  || bad "vacuous pass beside a dropped list: rc=$rc $(tail -4 <<< "$out")"

# An exempt list must not hide a finding that only stands near it, or that reuses an id.
BAD="src/gone.ts:999"
bad_citation() {   # bad_citation <id> <what>
  [ "$rc" -eq 2 ] && grep -F "[$1]" <<< "$out" | grep -qF "file does not exist: src/gone.ts" && pass "$2" \
    || bad "$2: rc=$rc $(tail -8 <<< "$out")"
}
verify <<EOF
### R-1 [MUST-FIX] first
$GOOD
**Dropped (verified false):**
- X-1 nope

- R-2 [MUST-FIX] made up, $BAD
EOF
bad_citation R-2 "a tagged finding after the blank line that ends a labelled dropped list"
verify <<EOF
### R-1 [MUST-FIX] first
$GOOD
## Rejected by the server: unvalidated inputs
- R-2 [CRITICAL] no validation, $BAD
EOF
bad_citation R-2 "a findings section titled 'Rejected by …: …' is not a dropped list"
verify <<EOF
### R-1 [MUST-FIX] first
$GOOD
## Rejected after re-reading:
- R-2 the guard covers $BAD
EOF
accepted 1 "'Rejected after re-reading:' is still a dropped list"
verify <<EOF
## Auth
- F1 [HIGH] first
$GOOD
## Priority findings
- F1 [CRITICAL] another defect, $BAD
EOF
bad_citation F1 "an item that reuses a defined id must still cite something real"
verify <<EOF
### F1 [HIGH] first
$GOOD
## Roadmap
- F1 (P1): guard \`scripts/zuvo-home/poll-cost:3\`
EOF
accepted 1 "a reference with a citation that resolves stays a reference"

# The File: rule covers the finding's own location, not tool output or an aside.
verify <<EOF
### R-1 [MUST-FIX] first
$GOOD
\`\`\`
Location: build/out.js:12
\`\`\`
EOF
accepted 1 "a Location: line in fenced tool output is not the finding's location"
verify <<EOF
### R-1 [MUST-FIX] first
  File: scripts/zuvo-home/poll-cost:3 (docker image node/app:20)
EOF
accepted 1 "an aside in parentheses on the File: line is not a location"
verify <<EOF
\`\`\`
R-1 [MUST-FIX] first
File: scripts/zuvo-home/poll-cost:3, $BAD
\`\`\`
EOF
bad_citation R-1 "a fenced finding's File: line must still resolve"

# A long run of spaces after an id must not stall the hook (it took minutes).
{ printf '### R-1 [MUST-FIX] first\n%s\n- **R-1' "$GOOD"; printf '%6000s' ''; printf 'x\n'; } > "$PROBE"
out=$( cd "$TMP" && python3 - "$BIN" "$PROBE" 2>&1 <<'PY'
import subprocess, sys
try:
    sys.exit(subprocess.run([sys.executable, *sys.argv[1:]], timeout=20).returncode)
except subprocess.TimeoutExpired:
    print("timed out"); sys.exit(9)
PY
); rc=$?
[ "$rc" -ne 9 ] && grep -q "findings detected" <<< "$out" && pass "a padded line is parsed in time" || bad "padded line: rc=$rc $(tail -3 <<< "$out")"

# Gate scores, and finding ids that look like them.
verify <<EOF
### R-1 [MUST-FIX] first
$GOOD
## Gates
- Q11=0(path:42)
- CQ8=1
- Q1–Q25: compact
- CQ3/CQ4: typed
### CQ1–CQ40
EOF
accepted 1 "gate scores and en-dash gate ranges are not findings"
for probe in "CQ8-001|- CQ8-001 swallowed error" "CQ8.1|- CQ8.1 swallowed error" "CQ8=0|- CQ8=0 [MUST-FIX] swallowed error"; do
  verify <<EOF
### R-1 [MUST-FIX] first
$GOOD
${probe#*|}
EOF
  uncited "${probe%%|*}" "a finding named after a gate is verified: '${probe#*|}'"
done

# A heading is a score only with an explicit score, bare gate ids, or a range from gate 1 (a scorecard title).
for probe in "CQ8|### CQ8: no timeout on outbound call" "Q7|### Q7 — asserts nothing" "CQ8|**CQ8: no timeout on outbound call**" \
             "CQ8|### CQ8: fail-open guard" "CQ3/CQ4|### CQ3/CQ4 untyped boundary" "CQ3=0(src/auth.ts:41)|### CQ3=0(src/auth.ts:41) [MUST-FIX] token" \
             "CQ3=0(src/auth.ts:41)|- CQ3=0(src/auth.ts:41) [MUST-FIX] token" "CQ3=0(app/(a)/x.ts:41)|CQ3=0(app/(a)/x.ts:41) [MUST-FIX] token"; do
  verify <<EOF
### R-1 [MUST-FIX] first
$GOOD

${probe#*|}
EOF
  [ "$rc" -eq 2 ] && grep -qF "[${probe%%|*}] " <<< "$out" && pass "verified, not read as a score: '${probe#*|}'" \
    || bad "read as a score: '${probe#*|}' rc=$rc $(tail -4 <<< "$out")"
done
for head in "### CQ8" "### CQ8=1 timeouts set" "### Q21: N/A for this scope" "**CQ8 PASS**" "## Q1–Q25 test-file evaluation"; do
  verify <<EOF
### R-1 [MUST-FIX] first
$GOOD
$head
EOF
  accepted 1 "a score heading: '$head'"
done
verify <<EOF
### R-1 [MUST-FIX] first
- CQ8=0
  File: \`scripts/zuvo-home/poll-cost:3\`
  Verified-against: 0000000
EOF
[ "$rc" -eq 2 ] && grep -qF "[R-1] Verified-against: 0000000 does not match" <<< "$out" \
  && pass "a score item does not cut off the File: line and stamp after it" || bad "score item closed its finding: rc=$rc $(tail -12 <<< "$out")"
verify <<EOF
- R-1 [MUST-FIX] uncited
**Gates**
- CQ8=0
  see \`scripts/zuvo-home/poll-cost:3\`
EOF
uncited R-1 "a score's own evidence does not back the finding above it"
verify <<EOF
### CQ8:TIMEOUT no timeout
$GOOD
- CQ8:RETRY no retry
EOF
uncited "CQ8:RETRY" "ids that differ in their suffix are different findings"
verify <<EOF
### R-1 [MUST-FIX] first
$GOOD
\`\`\`
### R-2 — fenced, untagged
\`\`\`
EOF
accepted 1 "an untagged header in a fence is not a finding"
grep -q "^NOTE: .*R-2 — fenced" <<< "$out" && pass "... and it is reported" || bad "fenced header dropped silently: $out"

# Header shapes that used to parse to nothing, so the report passed with zero findings checked.
for head in "- **R-1 [MUST-FIX]** uncited" "### **R-1** [MUST-FIX] uncited" "R-1 [MUST-FIX, FIXED] uncited"; do
  verify <<EOF
# Review
$head
EOF
  uncited R-1 "parsed, not passed vacuously: '$head'"
done
verify <<EOF
\`\`\`
### R-1 [MUST-FIX] uncited, the whole report pasted as one code block
\`\`\`
EOF
uncited R-1 "findings inside a fence are verified"

# ── citations: root files, route segments, the File: line ──
printf 'all:\n\ttrue\n' > "$FIXTURE/Makefile"
mkdir -p "$FIXTURE/app/(shop)/[...slug]" && printf 'a\nb\n' > "$FIXTURE/app/(shop)/[...slug]/page.tsx"
mkdir -p "$FIXTURE/github/workflows" && printf 'x\n' > "$FIXTURE/github/workflows/only-undotted.yml"
for cite in "Makefile:2" "app/(shop)/[...slug]/page.tsx:2"; do
  out=$(report "$cite"); rc=$?; accepted 1 "citable: $cite"
done
for cite in "Makefile:9" "app/(shop)/[id]/page.tsx:2" ".github/workflows/only-undotted.yml:1"; do
  out=$(report "$cite"); rc=$?
  [ "$rc" -eq 2 ] && grep -qF "every cited file:line is unverifiable" <<< "$out" \
    && pass "does not resolve, rejected: $cite" || bad "accepted: $cite rc=$rc $(tail -3 <<< "$out")"
done
verify <<EOF
### R-1 [MUST-FIX] two locations
  File: \`scripts/zuvo-home/poll-cost:3\`, \`src/gone.ts:4\`
EOF
[ "$rc" -eq 2 ] && grep -qF "File: line cites a location that does not resolve: file does not exist: src/gone.ts" <<< "$out" \
  && pass "every citation on the File: line must resolve" || bad "half-resolved File: line: rc=$rc $(tail -4 <<< "$out")"
verify <<EOF
### R-1 [MUST-FIX] prose names a bare file
$GOOD
  Evidence: same guard as poll-cost.sh:12.
EOF
accepted 1 "an abbreviated path in prose does not reject a located finding"

# ── citations are checked against the commit the report audited (#415) ──
AU="$TMP/audited"; mkdir -p "$AU/memory/reviews" "$AU/src"; PROBE="$AU/memory/reviews/probe.md"
g() { git -C "$AU" -c user.name=T -c user.email=t@example.invalid -c core.hooksPath=/dev/null "$@"; }
g init -q -b main; printf 'a\nb\n' > "$AU/src/same.py"; printf 'a\nb\nc\nd\n' > "$AU/src/fixed.py"
g add src && g commit -qm base || exit 1
BASE=$(g rev-parse HEAD)
g checkout -q -b other && printf 'a\nb\n' > "$AU/src/branch.py" && g add src && g commit -qm other || exit 1
OTHER=$(g rev-parse HEAD)
g checkout -q main && printf 'a\n' > "$AU/src/fixed.py" && g add src && g commit -qm fix || exit 1
audited() {   # audited <metadata line> <citation> [stamp]
  verify <<EOF
# Audit
$1

### R-1 [MUST-FIX] probe
File: $2
${3:+Verified-against: $3}
EOF
}
unresolved() { [ "$rc" -eq 2 ] && grep -qF "$1" <<< "$out" && pass "$2" || bad "$2: rc=$rc $(tail -12 <<< "$out")"; }
for meta in "Audited commit: $OTHER" "| Commit | other @ ${OTHER:0:9} |" "range: ${BASE:0:7}..${OTHER:0:7}"; do
  audited "$meta" src/branch.py:2 "${OTHER:0:7}"
  accepted 1 "a file that only the audited commit has resolves there: '${meta%% *}'"
done
audited "Audited commit: $OTHER" src/branch.py:3
unresolved "src/branch.py:3 out of range" "a line past the end at the audited commit is rejected"
audited "Audited commit: $OTHER" src/none.py:1
unresolved "does not exist: src/none.py at audited commit" "a file the audited commit lacks is rejected"
audited "Scope: src" src/branch.py:2
unresolved "file does not exist: src/branch.py" "without an audited commit the checkout decides"
audited "Scope: src" src/same.py:2 "${OTHER:0:7}"
unresolved "does not match current SHA" "a stamp alone does not name the audited commit"
audited "Audited commit: $OTHER (dirty)" src/branch.py:2
unresolved "file does not exist: src/branch.py" "an audit of a dirty tree is checked against the checkout"
audited "Audited commit: $BASE" src/same.py:2 "${BASE:0:7}"
accepted 1 "a finding in a file unchanged since the audited commit stands"
audited "Audited commit: $BASE" src/fixed.py:1 "${BASE:0:7}"
unresolved "changed since audited commit" "a finding in a file HEAD has changed since must be re-read"
audited "Audited commit: $BASE" src/fixed.py:4
unresolved "src/fixed.py:4 out of range" "without a stamp the citation must still resolve in the checkout"
g checkout -q -b linked && ln -s same.py "$AU/src/link.py" && g add src && g commit -qm link || exit 1
LINKED=$(g rev-parse HEAD)
g checkout -q --detach && printf 'a\nb\n' > "$AU/src/orphan.py" && g add src && g commit -qm orphan || exit 1
ORPHAN=$(g rev-parse HEAD)
g checkout -q main
audited "Audited commit: $OTHER" src/branch.py:2
grep -qF "checked at ${OTHER:0:7}, a commit HEAD does not contain" <<< "$out" \
  && pass "a check outside HEAD's history is announced" || bad "silent check outside HEAD's history: $out"
audited "Audited commit: $LINKED" src/link.py:2
accepted 1 "a symlink is read through, inside the audited tree"
audited "Audited commit: $LINKED" src/link.py:3
unresolved "src/link.py:3 out of range (file has 2 lines" "a symlink's target decides the line count"
audited "Audited commit: $ORPHAN" src/orphan.py:2
unresolved "file does not exist: src/orphan.py" "a commit no branch or tag contains is not an audited commit"
grep -q "WARN: .*no branch or tag" <<< "$out" && pass "the unreachable commit is reported" || bad "no WARN for an orphan: $out"
g tag audited-tag "$ORPHAN"
audited "Audited commit: $ORPHAN" src/orphan.py:2
accepted 1 "a tag makes the audited commit reachable"
for meta in "Audited commit: $(tr a-f A-F <<< "$OTHER")" "- Range: ${BASE:0:7}..${OTHER:0:7}" "| Range | \`${BASE:0:7}..${OTHER:0:7}\` |" \
            "Audited commit: $OTHER
Working tree: clean, no uncommitted changes" "Audited commit: $OTHER
Status: no modified or untracked files"; do
  audited "$meta" src/branch.py:2
  accepted 1 "audited commit read from '$meta'"
done
for state in "Working tree: dirty" "| Status | 3 uncommitted files |" "Status: 3 modified files, 0 untracked files" \
             "State: uncommitted changes, not yet staged"; do
  audited "Audited commit: $OTHER
$state" src/branch.py:2
  unresolved "file does not exist: src/branch.py" "a dirty tree stated on its own line: '$state'"
done
printf 'a\nb\n' > "$AU/src/target.py"; ln -s target.py "$AU/src/moved.py"; g add src && g commit -qm target || exit 1
LINKBASE=$(g rev-parse HEAD); printf 'fixed\n' > "$AU/src/target.py"; g add src && g commit -qm retarget || exit 1
audited "Audited commit: $LINKBASE" src/moved.py:1 "${LINKBASE:0:7}"
unresolved "changed since audited commit" "a change behind a symlink is a change"

echo
[ "$fail" -eq 0 ] && { echo "ALL PASS"; exit 0; }
echo "FAILURES PRESENT"; exit 1
