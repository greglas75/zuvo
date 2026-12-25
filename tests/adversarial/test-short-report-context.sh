# test-short-report-context.sh — a SHORT report (--mode audit|tests) reviewed with the files it cites.
#
# The gap under contract: a narrowed test-audit re-audit is a few lines, the driver answers exit 5 ("report too
# short") and no provider ever sees it, so the pass was recorded as skipped on the caller's say-so alone. Now:
#   --with-cited-files appends the files the report names (inside the repo only) and the minimum is measured on
#   report + context; exit 5 stays when that is still short, and then the driver itself writes
#   `REVIEW SKIPPED: below-min-words words=<n> min=<m>` to stderr and the artifact.
# Sourced by run.sh. Uses a stub provider (mock-echo-prompt answers with the prompt it received): no model is called.

ADV="$ROOT/scripts/adversarial-review.sh"
MOCKS="$HERE/mocks"

export ZUVO_ADVERSARIAL_TEST_HARNESS=1
export PATH="$MOCKS:$PATH"
export ZUVO_HOME="$ADV_TEST_HOME/zuvo-home"
mkdir -p "$ZUVO_HOME"

SR_TMP="$ADV_TEST_HOME/short-report"
rm -rf "$SR_TMP"; mkdir -p "$SR_TMP/repo/src" "$SR_TMP/outside"
git -C "$SR_TMP/repo" init -q 2>/dev/null
# sr_words <n> <tag> — n words, the first of them <tag>.
sr_words() { printf '%s' "$2"; local i; for ((i = 1; i < $1; i++)); do printf ' w%d' "$i"; done; printf '\n'; }

sr_words 600 INREPO-MARKER > "$SR_TMP/repo/src/cited.ts"         # 600 words, inside the repo
sr_words 700 OUTSIDE-MARKER > "$SR_TMP/outside/leak.txt"         # 700 words, OUTSIDE the repo: would cross the minimum alone
ln -s "$SR_TMP/outside/leak.txt" "$SR_TMP/repo/src/link.ts"      # a symlink inside the repo that leaves it
sr_words 99 SMALL-MARKER > "$SR_TMP/repo/src/small.ts"
printf 'Q7 fails at src/cited.ts:42 and src/cited.ts:50-60; see also src/nope.ts.\n' > "$SR_TMP/repo/report-short.md"
sr_words 392 REPORT-BODY > "$SR_TMP/repo/report-392.md"
printf 'cites src/small.ts\n' >> "$SR_TMP/repo/report-392.md"

# sr_run <args…> — the driver in the temp repo, a stub provider; stdout → $SR_OUT, stderr → $SR_ERR, status → $SR_RC.
sr_run() {
  SR_RC=0
  SR_OUT="$(cd "$SR_TMP/repo" && ZUVO_REVIEW_TEST_PROVIDERS="mock-echo-prompt" bash "$ADV" --single "$@" 2>"$SR_TMP/err")" || SR_RC=$?
  SR_ERR="$(cat "$SR_TMP/err")"
}

start_test "SR.1 a short report with a cited file is reviewed together with it"
rm -f "$SR_TMP/art1.txt"
sr_run --mode tests --with-cited-files --files report-short.md --artifact "$SR_TMP/art1.txt"
assert_exit_code "0" "$SR_RC" "600 cited words + the report reach the minimum (stderr: $SR_ERR)"
assert_contains "$SR_OUT" "=== CONTEXT FILE: src/cited.ts ===" "the provider got the cited file under its header"
assert_contains "$SR_OUT" "INREPO-MARKER" "the provider got the cited file's body"
assert_contains "$(cat "$SR_TMP/art1.txt")" "context_file=src/cited.ts" "the artifact names the context file"
if grep -q 'REVIEW SKIPPED' "$SR_TMP/art1.txt"; then fail "a reviewed run carries no skip record"; else pass "a reviewed run carries no skip record"; fi

start_test "SR.2 the same report WITHOUT the option still exits 5 and the DRIVER records why"
rm -f "$SR_TMP/art2.txt"
sr_run --mode tests --files report-short.md --artifact "$SR_TMP/art2.txt"
assert_exit_code "5" "$SR_RC" "refused as before"
assert_contains "$SR_ERR" "REVIEW SKIPPED: below-min-words words=" "stderr carries the record"
art2="$(cat "$SR_TMP/art2.txt")"
assert_contains "$art2" "REVIEW SKIPPED: below-min-words words=" "the artifact carries the record"
assert_contains "$art2" " min=500" "the record names the minimum"
assert_contains "$art2" "status=no_material" "the artifact status says nothing was reviewed"
if [[ "$art2" == *"REVIEW BY:"* || "$art2" == *"reviewed_blob="* ]]; then fail "a skip record claims no review and no reviewed bytes" "$art2"; else pass "a skip record claims no review and no reviewed bytes"; fi

start_test "SR.3 report + context still under the minimum → exit 5, words counted over both, scaffold headers not counted"
rm -f "$SR_TMP/art3.txt"
sr_run --mode tests --with-cited-files --files report-392.md --artifact "$SR_TMP/art3.txt"
assert_exit_code "5" "$SR_RC" "392 report words + 99 cited words is under 500"
# Input = `=== FILE: report-392.md ===` (4 words) + 392 + `cites src/small.ts` (2) + the 99 cited = 497 with the
# driver's own context headers EXCLUDED; counting them would have crossed 500 and let this through.
assert_contains "$(cat "$SR_TMP/art3.txt")" "REVIEW SKIPPED: below-min-words words=497 min=500" "context counted, scaffold headers not"

start_test "SR.4 a path outside the repo is ignored, and a symlink that leaves the repo is refused"
printf 'Q7 fails at %s and ../outside/leak.txt and src/link.ts\n' "$SR_TMP/outside/leak.txt" > "$SR_TMP/repo/report-out.md"
rm -f "$SR_TMP/art4.txt"
sr_run --mode tests --with-cited-files --files report-out.md --artifact "$SR_TMP/art4.txt"
assert_exit_code "5" "$SR_RC" "the 700-word outside file added nothing, so the report stays short"
assert_contains "$SR_ERR" "leaves the repository" "the escaping symlink is named as refused"
if grep -q 'OUTSIDE-MARKER' "$SR_TMP/art4.txt"; then fail "no outside byte reaches the artifact"; else pass "no outside byte reaches the artifact"; fi

start_test "SR.5 an outside path next to a good one: only the in-repo file is sent"
printf 'Q7 fails at %s, src/link.ts and src/cited.ts\n' "$SR_TMP/outside/leak.txt" > "$SR_TMP/repo/report-mixed.md"
sr_run --mode tests --with-cited-files --files report-mixed.md
assert_exit_code "0" "$SR_RC" "reviewed with the in-repo file"
assert_contains "$SR_OUT" "INREPO-MARKER" "the in-repo file reached the provider"
if [[ "$SR_OUT" == *OUTSIDE-MARKER* ]]; then fail "the outside file never reaches the provider"; else pass "the outside file never reaches the provider"; fi

start_test "SR.6 --with-cited-files on a code review is a usage error"
sr_run --mode code --with-cited-files --files src/cited.ts
assert_exit_code "2" "$SR_RC" "refused with exit 2"
assert_contains "$SR_ERR" "--with-cited-files reviews a REPORT" "the error says what the option is for"

start_test "SR.7 a secret-named cited file is never sent, and a skip never leaves an earlier proof's REVIEW BY: lines valid"
sr_words 700 SECRET-MARKER > "$SR_TMP/repo/src/secrets.yml"
printf 'Q7 fails at src/secrets.yml:3\n' > "$SR_TMP/repo/report-secret.md"
printf 'REVIEW BY: CLAUDE\nREVIEW BY: KIMI\nEARLIER-PASS-PROOF\n' > "$SR_TMP/art7.txt"
sr_run --mode tests --with-cited-files --files report-secret.md --artifact "$SR_TMP/art7.txt"
assert_exit_code "5" "$SR_RC" "the 700-word secrets file added nothing"
art7="$(cat "$SR_TMP/art7.txt")"
assert_contains "$art7" "REVIEW SKIPPED: below-min-words" "the skip record is at the path"
# Catches: the skip appended to a reused path, leaving two stale REVIEW BY: lines a push gate counts as proof of NEW content.
if [[ "$art7" == *"REVIEW BY:"* || "$art7" == *EARLIER-PASS-PROOF* ]]; then fail "no earlier REVIEW BY: line survives at the artifact path" "$art7"; else pass "no earlier REVIEW BY: line survives at the artifact path"; fi
assert_eq "0" "$(grep -c 'REVIEW BY:' "$SR_TMP/art7.txt")" "the gate's own count of REVIEW BY: lines is zero"
sup7="$(ls "$SR_TMP"/art7.txt.superseded-* 2>/dev/null | head -1)"
if [[ -n "$sup7" ]] && grep -q 'EARLIER-PASS-PROOF' "$sup7"; then pass "the earlier proof is kept beside the artifact, not at its path"; else fail "the earlier proof is kept beside the artifact, not at its path"; fi
if [[ "$art7" == *SECRET-MARKER* ]]; then fail "no secret byte in the artifact"; else pass "no secret byte in the artifact"; fi

start_test "SR.7b --append-artifact on a reused proof path does not keep the old REVIEW BY: lines on a skip either"
printf 'REVIEW BY: CLAUDE\nREVIEW BY: KIMI\nEARLIER-PASS-PROOF\n' > "$SR_TMP/art7b.txt"
sr_run --mode tests --files report-short.md --append-artifact "$SR_TMP/art7b.txt"
assert_exit_code "5" "$SR_RC" "short report refused"
assert_eq "0" "$(grep -c 'REVIEW BY:' "$SR_TMP/art7b.txt")" "no REVIEW BY: line at the path after the skip"
assert_contains "$(cat "$SR_TMP/art7b.txt")" "REVIEW SKIPPED: below-min-words" "the skip record is there"

start_test "SR.8 secret-looking cited files are not sent: env/tfvars/token names, git-ignored files, private-key content, a nested .git"
mkdir -p "$SR_TMP/repo/sub/.git" "$SR_TMP/repo/cfg"
printf 'local-notes.txt\n' > "$SR_TMP/repo/.gitignore"
for n in cfg/prod.env cfg/.envrc cfg/vars.tfvars cfg/api_token.txt cfg/local-notes.txt cfg/deploy.txt sub/.git/config; do
  sr_words 700 "LEAK-$(printf '%s' "$n" | tr -c 'A-Za-z0-9\n' '-')" > "$SR_TMP/repo/$n"
done
{ echo '-----BEGIN RSA PRIVATE KEY-----'; sr_words 700 LEAK-PEM-BODY; } > "$SR_TMP/repo/cfg/deploy.txt"   # an innocent name, a key inside
for n in cfg/prod.env cfg/.envrc cfg/vars.tfvars cfg/api_token.txt cfg/local-notes.txt cfg/deploy.txt sub/.git/config; do
  printf 'Q7 fails at %s:1\n' "$n" > "$SR_TMP/repo/report-leak.md"
  sr_run --mode tests --with-cited-files --files report-leak.md
  assert_exit_code "5" "$SR_RC" "$n adds no context, so the short report stays short"
done

start_test "SR.9 --dry-run writes no artifact, and an existing file with no pass in it is overwritten, not appended to"
rm -f "$SR_TMP/art9.txt"
sr_run --mode tests --dry-run --files report-short.md --artifact "$SR_TMP/art9.txt"
if [[ -e "$SR_TMP/art9.txt" ]]; then fail "a dry run leaves the artifact path alone"; else pass "a dry run leaves the artifact path alone"; fi
printf 'UNRELATED-STALE-CONTENT\n' > "$SR_TMP/art9.txt"
sr_run --mode tests --files report-short.md --artifact "$SR_TMP/art9.txt"
assert_exit_code "5" "$SR_RC" "short report refused"
art9="$(cat "$SR_TMP/art9.txt")"
assert_contains "$art9" "REVIEW SKIPPED: below-min-words" "the skip record is there"
if [[ "$art9" == *UNRELATED-STALE-CONTENT* ]]; then fail "a file with no pass in it is not kept"; else pass "a file with no pass in it is not kept"; fi
