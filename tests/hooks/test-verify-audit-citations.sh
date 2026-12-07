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
EOF
out=$( cd "$TMP" && python3 "$BIN" "$PROBE" 2>&1 ); rc=$?
[ "$rc" -eq 0 ] && grep -q "unverified:        0" <<< "$out" \
  && grep -qF "NOTE: read as body text" <<< "$out" \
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
out=$(hybrid F1 "- F3 high-level design was fixed earlier" after); rc=$?
[ "$rc" -eq 0 ] && grep -q "unverified:        0" <<< "$out" \
  && pass "a compound word after the id (high-level) is prose, not a severity marker" \
  || bad "'high-level' read as a marker: rc=$rc $(echo "$out" | tail -3)"

# A bullet under a SCORING header (CQ3, dropped as a non-finding) is not swallowed with it.
printf '# Review — probe\n\n### CQ3 validation scores\n- F2 [x] uncited finding under a score header\nVerified-against: %s\n\n### F1 · HIGH · cited\n- `.github/workflows/ci.yml:2`\nVerified-against: %s\n' "$SHA" "$SHA" > "$PROBE"
out=$( cd "$TMP" && python3 "$BIN" "$PROBE" 2>&1 ); rc=$?
[ "$rc" -eq 2 ] && grep -qF "[F2] no file:line citation" <<< "$out" \
  && pass "a bullet under a non-finding header is verified, not dropped with that header" \
  || bad "bullet under CQ3 dropped unverified: rc=$rc $(echo "$out" | tail -3)"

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

# ── 25. a fenced example lends no citation, and an indented ``` is not a fence ──
cat > "$PROBE" <<EOF
# Review — probe

### F1 · HIGH · the only citation is inside a fenced example
\`\`\`
scripts/zuvo-home/poll-cost:1
\`\`\`
Verified-against: $SHA
EOF
out=$( cd "$TMP" && python3 "$BIN" "$PROBE" 2>&1 ); rc=$?
[ "$rc" -eq 2 ] && grep -qF "[F1] no file:line citation" <<< "$out" \
  && pass "a citation inside a fenced block does not back the finding" \
  || bad "fenced citation counted: rc=$rc $(echo "$out" | tail -3)"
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

echo
[ "$fail" -eq 0 ] && { echo "ALL PASS"; exit 0; }
echo "FAILURES PRESENT"; exit 1
