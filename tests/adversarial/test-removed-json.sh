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

commit_json() {
  git add data.json
  git commit -qm "$1"
}
compare() {
  python3 "$ROOT/scripts/lib/compare-removed-json.py" generate main HEAD data.json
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
if write missing; then fail "missing record accepted"; else assert_contains "$(cat err)" "no reviewed_blob=" "missing record refused"; fi
compare > record
review valid --removed-line-record record
assert_contains "$(cat zuvo/proofs/valid)" "reviewed_blob=$(git rev-parse HEAD:data.json)" "full post-image credited"
write valid || { cat err >&2; exit 1; }
artifact=$(cat memory/reviews/*-valid.md)
assert_contains "$artifact" "data.json: removed line 1" "artifact names the cut line"
assert_contains "$artifact" "$(cat record)" "artifact embeds the tool record"
assert_contains "$(cat record)" "$(git show main:data.json | python3 -c 'import hashlib,sys; print(hashlib.sha256(sys.stdin.buffer.read().rstrip(b"\n")).hexdigest())')" "digest covers every byte before the newline"

start_test "An altered removed line beyond byte 200 cannot borrow the valid record"
git diff main...HEAD | sed '/^-/s/7999/7998/' > altered.patch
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

start_test "A single review can credit a cut when the formatted file fits one chunk"
git checkout -qb single main
python3 -c 'print(" " * 40000 + "{\"count\": 1}")' > data.json
commit_json padded
git branch padded
python3 -m json.tool data.json > pretty
mv pretty data.json
commit_json small
python3 "$ROOT/scripts/lib/compare-removed-json.py" generate padded HEAD data.json > small-record
bash "$ROOT/scripts/adversarial-review.sh" --mode code --multi --diff padded \
  --artifact zuvo/proofs/small --removed-line-record small-record >out 2>err || { tail -5 err >&2; exit 1; }
bash "$ROOT/scripts/write-review-artifact.sh" --base padded --slug small --proof zuvo/proofs/small >out 2>err || { cat err >&2; exit 1; }
assert_contains "$(cat memory/reviews/*-small.md)" "$(cat small-record)" "single pass records the comparison"
