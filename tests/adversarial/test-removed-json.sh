# A cut JSON deletion needs evidence for the entire old line, including bytes beyond the preview.
set -e
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY ZUVO_ADV_CHUNK
repo=$(mktemp -d "$ADV_TEST_HOME/removed.XXXXXX")
trap 'rm -rf "$repo"' EXIT
cd "$repo"
export HOME="$repo/home" ZUVO_HOME="$repo/home/.zuvo" GIT_CONFIG_GLOBAL=/dev/null
export ZUVO_ADVERSARIAL_TEST_HARNESS=1 ZUVO_REVIEW_TEST_PROVIDERS="mock-success mock-b"
export PATH="$repo:$HERE/mocks:$PATH"
mkdir -p "$ZUVO_HOME" zuvo/proofs
cp "$HERE/mocks/mock-success" mock-b
git init -q -b main
git config user.email test@example.org
git config user.name test
git config commit.gpgsign false
git config core.hooksPath /dev/null
git config core.quotePath true

comparator="$ROOT/scripts/lib/compare-removed-json.py"

commit_json() {
  git add data.json
  git commit -qm "$1"
}
compare() {
  python3 "$comparator" generate main HEAD data.json
}
review() {
  bash "$ROOT/scripts/adversarial-review.sh" --mode code --multi --diff main \
    --artifact "zuvo/proofs/$1" "${@:2}" >out 2>err
}
write() {
  bash "$ROOT/scripts/write-review-artifact.sh" --base main --slug "$1" --proof "zuvo/proofs/$1" >out 2>err
}
refused() {
  local rc=0
  write "$1" || rc=$?
  assert_eq 1 "$rc" "$1 is refused"
  if compgen -G "memory/reviews/*$(git rev-parse --short=7 HEAD)-$1.md" >/dev/null; then fail "$1 published an artifact"; fi
}
incomplete() {
  local rc=0
  review "$1" "${@:2}" || rc=$?
  assert_eq "${expected_rc:-0}" "$rc" "$1 review exit"
  if grep -q '^reviewed_blob=' "zuvo/proofs/$1"; then fail "$1 credited an incomplete input"; fi
  refused "$1"
}

python3 -c 'import json; print(json.dumps(list(range(8000))))' > data.json
python3 -c 'print("x"*40000)' > other.txt
git add other.txt
commit_json base
git checkout -qb feature
python3 -m json.tool data.json > pretty
mv pretty data.json
commit_json formatted
start_test "A formatted JSON deletion with a verified record covers the full head blob"
review missing
assert_contains "$(cat zuvo/proofs/missing)" "input_omitted=data.json: removed line 1" "the original line was cut"
refused missing
compare > record
review valid --removed-line-record record
assert_contains "$(cat zuvo/proofs/valid)" "reviewed_blob=$(git rev-parse HEAD:data.json)" "full post-image credited"
write valid || { cat err >&2; exit 1; }
artifact=$(cat memory/reviews/*-valid.md)
assert_contains "$artifact" "data.json: removed line 1" "artifact names the cut line"
assert_contains "$artifact" "$(cat record)" "artifact embeds the tool record"
assert_contains "$(cat record)" "$(git show main:data.json | python3 -c 'import hashlib,sys; print(hashlib.sha256(sys.stdin.buffer.read().rstrip(b"\n")).hexdigest())')" "digest covers every byte before the newline"

start_test "A chunked removal proof needs every part in order from the original run"
assert_contains "$(cat zuvo/proofs/valid)" $'\nreview_chunk=2/' "the original proof has a continuation"
awk '/^=== APPENDED PASS / { exit } { print }' zuvo/proofs/valid > zuvo/proofs/missing-chunks
assert_exit_code 1 "$(rc_of write missing-chunks)" "a closed first header alone cannot certify the group"
review fresh --removed-line-record record
{ cat zuvo/proofs/missing-chunks; sed -n '/^=== APPENDED PASS /,$p' zuvo/proofs/fresh; } > zuvo/proofs/mixed-chunks
assert_exit_code 1 "$(rc_of write mixed-chunks)" "matching part numbers from a second run cannot certify the group"

start_test "An omission-only proof is refused even when a separate proof covers the head"
assert_exit_code 1 "$(rc_of bash "$ROOT/scripts/write-review-artifact.sh" --base main --slug combined \
  --proof zuvo/proofs/valid,zuvo/proofs/missing)" "a complete proof cannot cover a separate incomplete pass"

start_test "Appended complete passes publish one copy of the comparison"
cp zuvo/proofs/valid zuvo/proofs/repeated
review repeated --append-artifact --removed-line-record record
assert_eq 2 "$(grep -c '^removed_line_record=' zuvo/proofs/repeated)" "both passes carry the comparison"
write repeated
assert_eq 1 "$(grep -c '^Removed line record for data.json:' memory/reviews/*-repeated.md)" "one evidence line"

start_test "An appended pass with an unverified omission is refused"
cp zuvo/proofs/valid zuvo/proofs/partial-append
review partial-append --append-artifact
refused partial-append

head_blob=$(git rev-parse HEAD:data.json)
removed_note=$(sed -n 's/^input_omitted=//p' zuvo/proofs/valid)
printf -v omission 'omitted\037%s\037(zuvo-omit #1)\0371' "$removed_note"
printf -v section_blob '1\t%s' "$head_blob"
git diff main...HEAD > original.patch

start_test "A patch has at most one comparison record per path"
cat record record > repeated.record
assert_exit_code 1 "$(rc_of python3 "$comparator" patch repeated.record "$omission
$omission" "$section_blob" < original.patch)" "duplicate path refused"

start_test "The old-line digest is checked with otherwise matching patch evidence"
sed '/^-/s/7999/7998/' original.patch > altered.patch
assert_exit_code 0 "$(rc_of python3 "$comparator" patch record "$omission" "$section_blob" < original.patch)" \
  "the matching section passes"
patch_rc=0
python3 "$comparator" patch record "$omission" "$section_blob" < altered.patch >out 2>err || patch_rc=$?
assert_eq "1:Removed JSON line comparison failed: removed line differs" "$patch_rc:$(cat err)" \
  "the digest guard rejects the altered removal with reconstruction evidence present"

start_test "The record must match the paths in the hunk headers"
sed 's|^+++ b/data.json|+++ b/moved.json|' original.patch > wrong-path.patch
assert_exit_code 1 "$(rc_of python3 "$comparator" patch record "$omission" "$section_blob" < wrong-path.patch)" \
  "the post-image is attributed to the hunk's actual path"

start_test "Only the record's own section can establish the post-image"
printf -v unrelated_blob '2\t%s' "$head_blob"
assert_exit_code 1 "$(rc_of python3 "$comparator" patch record "$omission" "$unrelated_blob" < original.patch)" \
  "even with the expected blob in the review, the omission's section must reconstruct it"

start_test "The index line needs real Git blob abbreviations"
sed -E 's/^index ([0-9a-f])[0-9a-f]*\.\.([0-9a-f])[0-9a-f]*/index \1..\2/' original.patch > short-index.patch
assert_exit_code 1 "$(rc_of python3 "$comparator" patch record "$omission" "$section_blob" < short-index.patch)" \
  "single hex digits are insufficient"

start_test "An altered removed line beyond byte 200 cannot borrow the valid record"
bash "$ROOT/scripts/adversarial-review.sh" --mode code --multi --artifact zuvo/proofs/altered \
  --removed-line-record record < altered.patch >out 2>err
if grep -q '^reviewed_blob=' zuvo/proofs/altered; then fail "altered removal credited"; fi
refused altered

start_test "A wrong digest or either stale blob cannot authorize the cut"
sed 's/"sha256":"./"sha256":"0/' record > wrong
incomplete wrong --removed-line-record wrong
sed "s/\"old\":\"[^\"]*/\"old\":\"$(git rev-parse HEAD:data.json)/" record > stale
incomplete stale --removed-line-record stale
sed "s/\"new\":\"[^\"]*/\"new\":\"$(git rev-parse main:data.json)/" record > stale
incomplete stale-new --removed-line-record stale
sed '/^removed_line_record=/d' zuvo/proofs/valid > zuvo/proofs/stripped
refused stripped
sed 's/"sha256":"./"sha256":"0/' zuvo/proofs/valid > zuvo/proofs/edited
refused edited

start_test "A changed value beyond the preview invalidates the comparison"
sed 's/7999/8000/' data.json > changed
mv changed data.json
commit_json changed
if compare > changed-record 2>err; then fail "changed value certified"; else pass "tool rejected changed value"; fi
incomplete changed --removed-line-record record
refused valid

start_test "A second omission needs its own record"
git show HEAD~1:data.json > data.json
echo replacement > other.txt
git add other.txt data.json
git commit -qm other
incomplete extra --removed-line-record record

start_test "An over-cap addition stays incomplete even with valid deletion evidence"
git show main:other.txt > other.txt
python3 -c 'print("y"*40000)' > added.txt
git add other.txt added.txt
git commit -qm added
expected_rc=4 incomplete added --removed-line-record record

start_test "An omitted fixture addition cannot use the removal record"
mkdir fixtures
git mv added.txt fixtures/added.json
git commit -qm fixture
incomplete fixture --removed-line-record record
assert_contains "$(cat zuvo/proofs/fixture)" "added fixture line 1" "the addition was cut"

start_test "A fixture whose Git-quoted name contains a tab still gets an omission"
git checkout -qb fixture-tab main
mkdir -p fixtures
tab_fixture=$'fixtures/with\ttab.json'
python3 -c 'import json; print(json.dumps("x" * 40000))' > "$tab_fixture"
git add -- "$tab_fixture"
git commit -qm 'add a large fixture with a tab in its name'
bash "$ROOT/scripts/adversarial-review.sh" --mode code --chunk-plan --json --diff main >out 2>err
assert_eq 'true|false|false' "$(jq -r '[.input_omitted,.input_unsplittable,.chunks[0].truncated] | join("|")' out)" \
  "fixture is omitted without truncating the review"
assert_contains "$(jq -r '.omission_notes[0]' out)" 'fixtures/with\ttab.json: added fixture line 1' \
  "the diagnostic keeps Git’s printable path"

start_test "A single review can credit a cut when the formatted file fits one chunk"
git checkout -qb single main
python3 -c 'print(" " * 40000 + "{\"count\": 1}")' > data.json
commit_json padded
git branch padded
python3 -m json.tool data.json > pretty
mv pretty data.json
commit_json small
python3 "$comparator" generate padded HEAD data.json > small-record
bash "$ROOT/scripts/adversarial-review.sh" --mode code --multi --diff padded \
  --artifact zuvo/proofs/small --removed-line-record small-record >out 2>err || { tail -5 err >&2; exit 1; }
bash "$ROOT/scripts/write-review-artifact.sh" --base padded --slug small --proof zuvo/proofs/small >out 2>err || { cat err >&2; exit 1; }
assert_contains "$(cat memory/reviews/*-small.md)" "$(cat small-record)" "single pass records the comparison"

expect_changed_json() {
  printf '%s\n' "$2" > data.json
  commit_json "before $1"
  printf '%s\n' "$3" > data.json
  commit_json "after $1"
  assert_exit_code 1 "$(rc_of python3 "$comparator" generate HEAD~1 HEAD data.json)" "$1 is refused"
}

start_test "A reformat preserves JSON types, negative zero and the order of object keys"
expect_changed_json 'integer converted to float' '[1]' $'[\n1.0\n]'
expect_changed_json 'integer converted to exponent' '[100]' $'[\n1e2\n]'
expect_changed_json 'float zero changed sign' '[0.0]' $'[\n-0.0\n]'
expect_changed_json 'integer zero changed sign' '[0]' $'[\n-0\n]'
expect_changed_json 'integer zero converted to negative float zero' '[0]' $'[\n-0.0\n]'
expect_changed_json 'nested object keys reordered' '[{"a":1,"b":2}]' $'[\n{"b":2,"a":1}\n]'

start_test "The comparison rejects invalid JSON and keeps large numbers exact"
expect_changed_json 'duplicate keys in both blobs' '{"a":1,"a":2}' $'{\n"a":1,"a":2\n}'
expect_changed_json 'NaN in both blobs' '[NaN]' $'[\nNaN\n]'
expect_changed_json 'Infinity in both blobs' '[Infinity]' $'[\nInfinity\n]'
expect_changed_json 'adjacent large integers' '[9007199254740992]' $'[\n9007199254740993\n]'

start_test "Git-quoted paths and separator tabs reach the writer with their original names"
git checkout -qb names main
polish='zażółć"gęślą\jaźń.json'
space='with spaces.json'
python3 -c 'import json; print(" " * 40000 + json.dumps(list(range(2600))))' > "$polish"
cp -- "$polish" "$space"
git add -- "$polish" "$space"
git commit -qm 'before path reformats'
git branch names-base
python3 -m json.tool "$polish" > pretty
mv pretty "$polish"
cp -- "$polish" "$space"
git add -- "$polish" "$space"
git commit -qm 'after path reformats'
python3 "$comparator" generate names-base HEAD "$polish" > paths.record
python3 "$comparator" generate names-base HEAD "$space" >> paths.record
bash "$ROOT/scripts/adversarial-review.sh" --mode code --multi --diff names-base \
  --artifact zuvo/proofs/names --removed-line-record paths.record >out 2>err
assert_contains "$(cat zuvo/proofs/names)" "input_omitted=$polish: removed line 1" "Git C quotes decoded"
assert_contains "$(cat zuvo/proofs/names)" "input_omitted=$space: removed line 1" "separator tab stripped"
assert_contains "$(cat zuvo/proofs/names)" "review_chunk=2/" "the comparison covers omissions in different parts"
assert_exit_code 0 "$(rc_of bash "$ROOT/scripts/write-review-artifact.sh" --base names-base \
  --slug names --proof zuvo/proofs/names)" "both paths are covered"

start_test "A cut through UTF-8 certifies the real shorter prefix"
git checkout -qb utf8 main
python3 -c 'print("[\"" + "a" * 197 + "é\", " + " " * 40000 + "1]")' > data.json
commit_json 'before UTF-8 reformat'
git branch utf8-base
printf '[\n  "%s",\n  1\n]\n' "$(printf '%197s' '' | tr ' ' a)é" > data.json
commit_json 'after UTF-8 reformat'
python3 "$comparator" generate utf8-base HEAD data.json > utf8.record
bash "$ROOT/scripts/adversarial-review.sh" --mode code --multi --diff utf8-base \
  --artifact zuvo/proofs/utf8 --removed-line-record utf8.record >out 2>err
assert_contains "$(cat zuvo/proofs/utf8)" "cut to its first 199" "valid UTF-8 preview"
assert_exit_code 0 "$(rc_of bash "$ROOT/scripts/write-review-artifact.sh" --base utf8-base \
  --slug utf8 --proof zuvo/proofs/utf8)" "the shorter preview has evidence"

start_test "The installed help points to the installed comparator"
assert_contains "$(bash "$ROOT/scripts/adversarial-review.sh" --help)" '~/.zuvo/lib/compare-removed-json.py' \
  "documented helper works outside the plugin checkout"
