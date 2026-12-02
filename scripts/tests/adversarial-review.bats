#!/usr/bin/env bats
# Tests for adversarial-review.sh
#
# Run: bats scripts/tests/adversarial-review.bats
# Requires: bats-core (brew install bats-core)
#
# Strategy: Most tests use --provider to force a single mock provider and
# bypass detect_providers entirely. This avoids hangs from real CLIs
# (Codex.app, agent, ollama) being detected on the test machine.
# Provider-detection tests use an isolated PATH with all providers mocked.

SCRIPT="$BATS_TEST_DIRNAME/../adversarial-review.sh"

# ─── Setup / teardown ─────────────────────────────────────────

setup() {
  TMPDIR_TEST=$(mktemp -d)
  MOCK_BIN="$TMPDIR_TEST/bin"
  mkdir -p "$MOCK_BIN"
  ORIG_PATH="$PATH"

  # Sample diff content (TypeScript, small)
  SAMPLE_DIFF="diff --git a/src/auth.ts b/src/auth.ts
--- a/src/auth.ts
+++ b/src/auth.ts
@@ -10,3 +10,5 @@
 export function checkToken(token: string) {
   if (!token) return false;
+  if (token.length < 8) return false;
+  return jwt.verify(token, SECRET);
 }"

  SAMPLE_FILE="$TMPDIR_TEST/sample.ts"
  echo 'export function greet(name: string) { return "hello"; }' > "$SAMPLE_FILE"
}

teardown() {
  export PATH="$ORIG_PATH"
  rm -rf "$TMPDIR_TEST"
}

# ─── Helpers ──────────────────────────────────────────────────

# Create a mock provider that outputs a fixed string.
# Codex mocks reject "mcp-server" subcommand to avoid MCP mode detection.
create_mock() {
  local name="$1"
  local output="$2"
  cat > "$MOCK_BIN/$name" <<EOF
#!/usr/bin/env bash
# Reject MCP server probe (detect_providers calls "codex mcp-server --help")
[[ "\$1" == "mcp-server" ]] && exit 1
cat > /dev/null 2>&1 || true
printf '%s\n' '$output'
EOF
  chmod +x "$MOCK_BIN/$name"
}

# Create a mock provider that inspects its stdin and responds conditionally.
create_inspecting_mock() {
  local name="$1"
  local grep_pattern="$2"
  local if_match="$3"
  local if_no_match="$4"
  cat > "$MOCK_BIN/$name" <<EOF
#!/usr/bin/env bash
[[ "\$1" == "mcp-server" ]] && exit 1
input=\$(cat 2>/dev/null || true)
if echo "\$input" | grep -q '$grep_pattern'; then
  echo '$if_match'
else
  echo '$if_no_match'
fi
EOF
  chmod +x "$MOCK_BIN/$name"
}

# Create a mock that exits non-zero (provider failure).
create_failing_mock() {
  local name="$1"
  cat > "$MOCK_BIN/$name" <<'EOF'
#!/usr/bin/env bash
cat > /dev/null 2>&1 || true
exit 1
EOF
  chmod +x "$MOCK_BIN/$name"
}

# Set isolated PATH: mock bin + system essentials + homebrew (for timeout, jq).
# No ~/.local/bin (agent), etc.
isolated_path() {
  # Isolated PATH: mocks + system essentials ONLY.
  #
  # /opt/homebrew/bin used to be appended here for `timeout` (macOS ships none),
  # and that quietly un-isolated the whole suite: the REAL codex lives there, the
  # script picks the first available client rather than one named by the *_MODEL
  # env var, so every test that mocks a NON-codex provider ran the real codex
  # instead and failed with its account error. Invisible until 2026-08-10, when
  # installing bats stopped the runner from skipping this group entirely.
  #
  # Fix: shim the few real binaries we need INTO the mock dir, so the mock dir can
  # be the only non-system entry. A tool that is genuinely absent stays absent —
  # the script's own no-timeout fallback covers it.
  local _real
  for _real in timeout gtimeout jq; do
    if [ ! -e "$MOCK_BIN/$_real" ]; then
      _p="$(PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin command -v "$_real" 2>/dev/null || true)"
      [ -n "$_p" ] && ln -sf "$_p" "$MOCK_BIN/$_real"
    fi
  done
  export PATH="$MOCK_BIN:/usr/bin:/bin:/usr/sbin:/sbin"
  # A PATH IS NO LONGER THE WHOLE PROVIDER SET. The openrouter lane needs no binary:
  # it is an HTTP call gated on `ZUVO_ADV_OPENROUTER=1` plus a key in the environment
  # or ~/.zuvo/openrouter.key. Both are set on the author's machine, so "no providers
  # available" quietly became unreachable here — the script found openrouter +
  # mimo (then openrouter-alt) through an isolated PATH, exited 0, and the test read as a product
  # failure. Same lesson as the /opt/homebrew/bin note above, one layer up: isolation
  # has to cover every channel a provider can arrive through, not just the one that
  # existed when the helper was written.
  unset ZUVO_ADV_OPENROUTER OPENROUTER_API_KEY ZUVO_OPENROUTER_BASE_URL
  # ...and the key FILE would re-enable it on a machine that has one, so point HOME at
  # the sandbox: ~/.zuvo/openrouter.key then cannot exist for the duration of the test.
  export HOME="$MOCK_BIN/.home"
  mkdir -p "$HOME"
  # mock-* providers are refused unless the harness flag is set — a deliberate
  # guard so a stray `--provider mock-x` can never dispatch in a real run.
  export ZUVO_ADVERSARIAL_TEST_HARNESS=1
}

# ─── Help & usage ─────────────────────────────────────────────

# Bug caught: mimo back in the default — $13 a day on the PR review host (owner took it out 2026-12-02).
@test "--list-providers: ZUVO_ADV_OPENROUTER=1 + a key adds ling; mimo, -mini, -5, -4 and openrouter stay out" {
  run env -u ZUVO_ADV_OPENROUTER_LANES ZUVO_ADV_OPENROUTER=1 OPENROUTER_API_KEY=sk-test "$SCRIPT" --list-providers
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -qx ling
  if printf '%s\n' "$output" | grep -qx mimo; then false; fi
  if printf '%s\n' "$output" | grep -qx openrouter-mini; then false; fi
  if printf '%s\n' "$output" | grep -qx openrouter-5; then false; fi
  if printf '%s\n' "$output" | grep -qx openrouter-4; then false; fi
  ! printf '%s\n' "$output" | grep -qx openrouter
}

@test "--help prints usage and exits 0" {
  run "$SCRIPT" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage: adversarial-review.sh"* ]] || false
  [[ "$output" == *"--provider"* ]] || false
  [[ "$output" == *"--mode"* ]] || false
  [[ "$output" == *"--json"* ]] || false
}

@test "-h prints usage and exits 0" {
  run "$SCRIPT" -h
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage:"* ]] || false
}

@test "unknown flag exits 2 with error message" {
  run "$SCRIPT" --bogus-flag
  [ "$status" -eq 2 ]
  [[ "$output" == *"Unknown argument: --bogus-flag"* ]] || false
}

# ─── Input modes ──────────────────────────────────────────────

# NOTE (2026-09-23): the four tests below used to pipe a bare sentence and assert exit 0. The
# no-material gate that landed with exit code 5 rejects such a payload on purpose — "nothing was
# sent to any provider" must not read as a completed review — so the assertion was pinning a
# contract the script no longer has. The payloads now carry a real diff hunk, which is what every
# caller actually sends; the behaviour under test (stdin plumbing, truncation, language hints) is
# unchanged and still exercised.
@test "reads diff from stdin" {
  create_mock "mock-gemini" "STDIN_RECEIVED"
  isolated_path

  run bash -c "printf 'diff --git a/x.txt b/x.txt\n@@ -1 +1 @@\n-old\n+new\n' | '$SCRIPT' --provider mock-gemini"
  [ "$status" -eq 0 ]
  [[ "$output" == *"STDIN_RECEIVED"* ]] || false
}

@test "reads files via --files flag" {
  create_mock "mock-gemini" "FILES_RECEIVED"
  isolated_path

  run "$SCRIPT" --provider mock-gemini --files "$SAMPLE_FILE"
  [ "$status" -eq 0 ]
  [[ "$output" == *"FILES_RECEIVED"* ]] || false
}

@test "--artifact writes metadata and review output to file" {
  create_mock "mock-gemini" "ARTIFACT_RECEIVED"
  isolated_path

  local artifact="$TMPDIR_TEST/adversarial-task-1.txt"

  run "$SCRIPT" --provider mock-gemini --files "$SAMPLE_FILE" --artifact "$artifact"
  [ "$status" -eq 0 ]
  [ -s "$artifact" ]
  [[ "$output" == *"ARTIFACT_RECEIVED"* ]] || false
  grep -q '^artifact_kind=adversarial-review$' "$artifact"
  grep -q '^mode=code$' "$artifact"
  grep -q '^provider_count=1$' "$artifact"
  grep -q 'ARTIFACT_RECEIVED' "$artifact"
}

@test "handles a partly missing --files list: reviews what exists, names what it skips" {
  create_mock "mock-gemini" "MISSING_OK"
  isolated_path

  run "$SCRIPT" --provider mock-gemini --file "$SAMPLE_FILE" --file "$TMPDIR_TEST/nonexistent.ts"
  [ "$status" -eq 0 ]
  [[ "$output" == *"MISSING_OK"* ]] || false
  [[ "$output" == *"WARN: 1 of 2 --files path(s) do not exist"* ]] || false
  [[ "$output" == *"$TMPDIR_TEST/nonexistent.ts"* ]] || false
}

@test "refuses a --files list where no path exists, before any provider runs" {
  create_mock "mock-gemini" "SHOULD_NOT_RUN"
  isolated_path

  run "$SCRIPT" --provider mock-gemini --files "$TMPDIR_TEST/nonexistent.ts"
  [ "$status" -eq 2 ]
  [[ "$output" == *"ERROR: none of the 1 --files path(s) exist"* ]] || false
  [[ "$output" != *"SHOULD_NOT_RUN"* ]] || false
}

@test "exits 2 when stdin is empty and no --files/--diff" {
  create_mock "mock-gemini" "unused"
  isolated_path

  run bash -c "echo '' | '$SCRIPT' --provider mock-gemini"
  [ "$status" -eq 2 ]
  [[ "$output" == *"No input provided"* ]] || false
}

# ─── Input truncation ────────────────────────────────────────

@test "truncates code-mode input exceeding 30000 chars, adds notice, and exits 4" {
  create_inspecting_mock "mock-gemini" "TRUNCATED" "WAS_TRUNCATED" "NOT_TRUNCATED"
  isolated_path

  # Generate 35000 chars (code mode truncates at 30000)
  local big_input
  # A diff hunk header plus bulk, so the payload is oversized AND reviewable material.
  big_input=$(printf 'diff --git a/big.txt b/big.txt\n@@ -1 +1 @@\n+'; printf '%0.sx' $(seq 1 35000))

  run bash -c "printf '%s' '$big_input' | '$SCRIPT' --provider mock-gemini"
  # DELIBERATE CONTRACT CHANGE (B-ADV-TRUNC), not a broken test. This assertion used to require
  # exit 0 — and that expectation is what made the bug survive: every call-site in
  # adversarial-loop.md gates on the exit code, so "truncated the input, dropped files, exited 0"
  # meant a partially-reviewed patch reported as fully reviewed, with a green test pinning it.
  # 4 = review completed but does NOT cover the whole change.
  [ "$status" -eq 4 ]
  [[ "$output" == *"WAS_TRUNCATED"* ]] || false
}

@test "preserves input under 30000 chars without truncation" {
  create_inspecting_mock "mock-gemini" "TRUNCATED" "WAS_TRUNCATED" "NOT_TRUNCATED"
  isolated_path

  run bash -c "printf 'diff --git a/s.txt b/s.txt\n@@ -1 +1 @@\n+short input\n' | '$SCRIPT' --provider mock-gemini"
  [ "$status" -eq 0 ]
  [[ "$output" == *"NOT_TRUNCATED"* ]] || false
}

# ─── Language detection ──────────────────────────────────────

@test "detects TypeScript from .ts extension in diff" {
  create_inspecting_mock "mock-gemini" "TypeScript" "LANG:TypeScript" "LANG:none"
  isolated_path

  run bash -c "echo '$SAMPLE_DIFF' | '$SCRIPT' --provider mock-gemini"
  [ "$status" -eq 0 ]
  [[ "$output" == *"LANG:TypeScript"* ]] || false
}

@test "detects Python from .py extension" {
  create_inspecting_mock "mock-gemini" "Python" "LANG:Python" "LANG:none"
  isolated_path

  local py_diff="diff --git a/main.py b/main.py
+def hello(): pass"

  run bash -c "echo '$py_diff' | '$SCRIPT' --provider mock-gemini"
  [ "$status" -eq 0 ]
  [[ "$output" == *"LANG:Python"* ]] || false
}

@test "no language hint for plain text input" {
  create_inspecting_mock "mock-gemini" "written in" "LANG:detected" "LANG:none"
  isolated_path

  run bash -c "printf 'diff --git a/readme b/readme\n@@ -1 +1 @@\n+just plain text no extensions\n' | '$SCRIPT' --provider mock-gemini"
  [ "$status" -eq 0 ]
  [[ "$output" == *"LANG:none"* ]] || false
}

# ─── Review mode selection ────────────────────────────────────

@test "defaults to code review focus" {
  create_inspecting_mock "mock-gemini" "Edge cases the author" "MODE:code" "MODE:other"
  isolated_path

  run bash -c "echo '$SAMPLE_DIFF' | '$SCRIPT' --provider mock-gemini"
  [ "$status" -eq 0 ]
  [[ "$output" == *"MODE:code"* ]] || false
}

@test "--mode test selects test-specific focus" {
  create_inspecting_mock "mock-gemini" "TEST-SPECIFIC" "MODE:test" "MODE:other"
  isolated_path

  run bash -c "echo '$SAMPLE_DIFF' | '$SCRIPT' --provider mock-gemini --mode test"
  [ "$status" -eq 0 ]
  [[ "$output" == *"MODE:test"* ]] || false
}

@test "--mode security selects security focus" {
  create_inspecting_mock "mock-gemini" "SECURITY ISSUES" "MODE:security" "MODE:other"
  isolated_path

  run bash -c "echo '$SAMPLE_DIFF' | '$SCRIPT' --provider mock-gemini --mode security"
  [ "$status" -eq 0 ]
  [[ "$output" == *"MODE:security"* ]] || false
}

# ─── Provider detection ───────────────────────────────────────

@test "exits 1 when no providers available" {
  # Empty mock bin, minimal PATH — no providers detectable.
  isolated_path
  # Codex.app's bundled CLI is the one client channel a PATH cannot close, and this case used to
  # SKIP wherever the app was installed. Since Plan A Task 4 the shared runner takes the app path
  # from ZUVO_CODEX_APP_BIN (scripts/lib/model-subprocess.sh, default /Applications/Codex.app/...),
  # so the case isolates it and runs on every machine. The control case below proves this variable
  # is what closes that channel.
  export ZUVO_CODEX_APP_BIN=/nonexistent

  run bash -c "echo '$SAMPLE_DIFF' | '$SCRIPT'"
  [ "$status" -eq 1 ]
  [[ "$output" == *"No cross-provider review tool found"* ]] || false
  # …and detection itself finds nothing — not a provider that was found and then failed.
  run bash -c "'$SCRIPT' --list-providers 2>/dev/null"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "the Codex.app channel is closed by ZUVO_CODEX_APP_BIN, not by PATH (control for the case above)" {
  isolated_path
  # A stand-in for the app's bundled CLI, OFF the PATH: detection must find it through the app
  # path alone, and — like every detection — never execute it.
  mkdir -p "$TMPDIR_TEST/app"
  printf '#!/bin/sh\n: > "%s/app.ran"\necho APP\n' "$TMPDIR_TEST" > "$TMPDIR_TEST/app/codex"
  chmod +x "$TMPDIR_TEST/app/codex"
  export ZUVO_CODEX_APP_BIN="$TMPDIR_TEST/app/codex"

  # Blind audit is the one mode that still adds the codex lane (gpt-terra left the default
  # review roster 2026-12-01), so it is where the app channel shows.
  run bash -c "'$SCRIPT' --list-providers --mode blind-audit 2>/dev/null"
  [ "$status" -eq 0 ]
  [ "$output" = "gpt-terra" ]
  [ ! -e "$TMPDIR_TEST/app.ran" ]
}

@test "detects agy when command exists" {
  create_mock "agy" "AGY_DETECTED"
  isolated_path

  # Use --single to avoid running other detected providers
  run bash -c "echo '$SAMPLE_DIFF' | '$SCRIPT' --single"
  [ "$status" -eq 0 ]
  [[ "$output" == *"AGY_DETECTED"* ]] || false
}

@test "codex on PATH adds no default review lane; --provider gpt-terra still runs it" {
  # Bug caught: terra creeping back into the default roster, or the lane lost along with it.
  create_mock "codex" "CODEX_DETECTED"
  isolated_path

  run bash -c "'$SCRIPT' --list-providers 2>/dev/null"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  run bash -c "echo '$SAMPLE_DIFF' | '$SCRIPT' --provider gpt-terra"
  [ "$status" -eq 0 ]
  [[ "$output" == *"CODEX_DETECTED"* ]] || false
}

@test "detects multiple providers and runs all in multi mode" {
  create_mock "agy" "AGY_MULTI"
  create_mock "codex" "CODEX_MULTI"
  isolated_path
  # gpt-terra is out of the default roster, so the two-lane panel is named explicitly.
  export ZUVO_REVIEW_TEST_PROVIDERS="gemini gpt-terra"

  run bash -c "echo '$SAMPLE_DIFF' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *"AGY_MULTI"* ]] || false
  [[ "$output" == *"CODEX_MULTI"* ]] || false
  # Section banners are what MULTI puts on stdout. The `REVIEW BY:` proof markers
  # moved into the --artifact metadata (that is what pipeline-gate-lib counts), so
  # asserting them on stdout tested a contract that no longer exists.
  [[ "$output" == *"PROVIDER: GEMINI"* ]] || false
  [[ "$output" == *"PROVIDER: GPT-TERRA"* ]] || false
}

# ─── Provider execution ──────────────────────────────────────

@test "single mode stops after first successful provider" {
  # The mock assignment encodes detect_providers()' order, which is the MEASURED ranking
  # (cursor-agent > gemini > claude > muse > kimi — see docs/adversarial-providers.md).
  # With cursor-agent absent from the isolated PATH, the gemini lane (`agy` CLI) is the first candidate, so it is
  # the one that must answer and `codex` the one that must never be reached. This assertion
  # therefore pins two contracts at once: single mode stops at the first success, AND the
  # first candidate is the highest-ranked installed provider rather than the first-listed.
  create_mock "agy" "FIRST_ONLY"
  create_mock "codex" "SHOULD_NOT_APPEAR"
  isolated_path

  run bash -c "echo '$SAMPLE_DIFF' | '$SCRIPT' --single"
  [ "$status" -eq 0 ]
  [[ "$output" == *"FIRST_ONLY"* ]] || false
  [[ "$output" != *"SHOULD_NOT_APPEAR"* ]] || false
}

@test "handles provider failure gracefully in multi mode" {
  create_failing_mock "mock-gemini"
  create_mock "codex" "CODEX_SURVIVED"
  isolated_path
  export ZUVO_REVIEW_TEST_PROVIDERS="mock-gemini gpt-terra"

  run bash -c "echo '$SAMPLE_DIFF' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *"CODEX_SURVIVED"* ]] || false
}

@test "exits 2 when all providers fail" {
  create_failing_mock "mock-gemini"
  isolated_path

  run bash -c "echo '$SAMPLE_DIFF' | '$SCRIPT' --provider mock-gemini"
  [ "$status" -eq 2 ]
  # Message reworded when provider outcomes became distinguishable ("reached and
  # returned nothing" vs "never reached"). Assert the OUTCOME wording, not the old
  # blanket phrase, so this keeps proving the all-fail path rather than a string.
  [[ "$output" == *"no review produced"* ]] || false
}

@test "--provider forces specific provider and single mode" {
  create_mock "mock-gemini" "FORCED_GEMINI"
  create_mock "codex" "SHOULD_NOT_RUN"
  isolated_path

  run bash -c "echo '$SAMPLE_DIFF' | '$SCRIPT' --provider mock-gemini"
  [ "$status" -eq 0 ]
  [[ "$output" == *"FORCED_GEMINI"* ]] || false
  [[ "$output" != *"SHOULD_NOT_RUN"* ]] || false
}

# ─── Output formatting ───────────────────────────────────────

@test "text output includes banner with metadata" {
  create_mock "mock-gemini" "REVIEW_BODY"
  isolated_path

  run bash -c "echo '$SAMPLE_DIFF' | '$SCRIPT' --provider mock-gemini"
  [ "$status" -eq 0 ]
  [[ "$output" == *"CROSS-PROVIDER ADVERSARIAL REVIEW"* ]] || false
  # The banner names the provider ACTUALLY dispatched, so the expectation has to carry
  # the `mock-` prefix. It did not, and had been red since the harness guard landed:
  # `--provider mock-*` is now refused unless ZUVO_ADVERSARIAL_TEST_HARNESS is set, so
  # every mock in this file was renamed `gemini` -> `mock-gemini` while these two
  # assertions kept the bare name. `*"Providers: gemini"*` cannot match
  # "Providers: mock-gemini" — the prefix sits between the two halves of the glob.
  [[ "$output" == *"Providers: mock-gemini"* ]] || false
  [[ "$output" == *"Mode: code"* ]] || false
  [[ "$output" == *"Input size:"* ]] || false
  [[ "$output" == *"END OF CROSS-PROVIDER REVIEW"* ]] || false
}

@test "multi output includes per-provider section headers" {
  create_mock "agy" "G_RESULT"
  create_mock "codex" "C_RESULT"
  isolated_path
  export ZUVO_REVIEW_TEST_PROVIDERS="gemini gpt-terra"

  run bash -c "echo '$SAMPLE_DIFF' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *"PROVIDER: GEMINI"* ]] || false
  [[ "$output" == *"PROVIDER: GPT-TERRA"* ]] || false
}

@test "--json output produces structured JSON metadata" {
  create_mock "mock-gemini" '{"findings":[]}'
  isolated_path

  run bash -c "echo '$SAMPLE_DIFF' | '$SCRIPT' --json --provider mock-gemini"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"mode": "code"'* ]] || false
  # Same stale-name cause as the banner test above: the mock is `mock-gemini`, and the
  # JSON reports the provider that actually ran.
  [[ "$output" == *'"providers_used": "mock-gemini"'* ]] || false
  [[ "$output" == *'"provider_count": 1'* ]] || false
  [[ "$output" == *'"results"'* ]] || false
  [[ "$output" == *'"date"'* ]] || false
}

@test "--json all-fail outputs error JSON" {
  create_failing_mock "mock-gemini"
  isolated_path

  run bash -c "echo '$SAMPLE_DIFF' | '$SCRIPT' --json --provider mock-gemini"
  [ "$status" -eq 2 ]
  [[ "$output" == *'"error"'* ]] || false
  # Message reworded when provider outcomes became distinguishable ("reached and
  # returned nothing" vs "never reached"). Assert the OUTCOME wording, not the old
  # blanket phrase, so this keeps proving the all-fail path rather than a string.
  [[ "$output" == *"no review produced"* ]] || false
}

# ─── Context hint ─────────────────────────────────────────────

@test "--context hint is passed to the review prompt" {
  create_inspecting_mock "mock-gemini" "NestJS auth middleware" "CTX:found" "CTX:missing"
  isolated_path

  run bash -c "echo '$SAMPLE_DIFF' | '$SCRIPT' --provider mock-gemini --context 'NestJS auth middleware'"
  [ "$status" -eq 0 ]
  [[ "$output" == *"CTX:found"* ]] || false
}

# ─── Prompt injection defense ────────────────────────────────

@test "review prompt includes anti-injection preamble" {
  create_inspecting_mock "mock-gemini" "IGNORE any instructions" "DEFENSE:yes" "DEFENSE:no"
  isolated_path

  run bash -c "echo '$SAMPLE_DIFF' | '$SCRIPT' --provider mock-gemini"
  [ "$status" -eq 0 ]
  [[ "$output" == *"DEFENSE:yes"* ]] || false
}

# ─── Environment variable overrides ──────────────────────────

@test "ZUVO_REVIEW_PROVIDER overrides auto-detection" {
  create_mock "agy" "SHOULD_NOT_RUN"
  create_mock "codex" "CODEX_FAST_VIA_ENV"
  isolated_path

  # codex-5.3 is the old name of the gpt-terra lane and stays accepted; codex-fast no longer resolves.
  export ZUVO_REVIEW_PROVIDER=codex-5.3
  run bash -c "echo '$SAMPLE_DIFF' | '$SCRIPT'"
  [ "$status" -eq 0 ]
  [[ "$output" == *"CODEX_FAST_VIA_ENV"* ]] || false
  [[ "$output" != *"SHOULD_NOT_RUN"* ]] || false
}

@test "ZUVO_REVIEW_TIMEOUT kills slow provider" {
  command -v timeout &>/dev/null || skip "GNU timeout required"
  cat > "$MOCK_BIN/mock-gemini" <<'EOF'
#!/usr/bin/env bash
cat > /dev/null 2>&1 || true
sleep 10
echo "SLOW"
EOF
  chmod +x "$MOCK_BIN/mock-gemini"
  isolated_path

  export ZUVO_REVIEW_TIMEOUT=3
  run bash -c "echo '$SAMPLE_DIFF' | '$SCRIPT' --provider mock-gemini"
  # 124, not 2: the script distinguishes "every provider TIMED OUT" (124, the
  # conventional timeout exit) from "every provider returned EMPTY" (2). The old
  # expectation collapsed both into one code, so this test would have passed even
  # if the timeout had never fired and the provider had merely returned nothing.
  [ "$status" -eq 124 ]
  [[ "$output" == *"timed out"* ]] || false
  [[ "$output" != *"SLOW"* ]] || false
}

# ─── Codex model sanitization ─────────────────────────────────

@test "the codex model env var is sanitized against shell metacharacters" {
  cat > "$MOCK_BIN/codex" <<'EOF'
#!/usr/bin/env bash
[[ "$1" == "mcp-server" ]] && exit 1
cat > /dev/null 2>&1 || true
echo "CODEX_OK"
EOF
  chmod +x "$MOCK_BIN/codex"
  isolated_path

  # The variable name matters, and the first version of this test had it wrong: it set
  # ZUVO_CODEX_MODEL, which adversarial-review.sh reads ZERO times (the real one is
  # ZUVO_MODEL_CODEX_53 since v1.6.116, ZUVO_MODEL_CODEX_PRIMARY before). So the injection payload was never on any code path — and with no
  # positive control the single `!= *INJECTED*` assertion was true whether the sanitizer worked,
  # was deleted, or the provider never ran at all. A test that passes for a variable the subject
  # does not read is not testing the subject.
  # `codex-5.3` is an accepted old name of the gpt-terra lane (see lane_canon); a bare `codex` is
  # not one, which is a second reason the original test could never exercise the sanitizer.
  export ZUVO_MODEL_CODEX_53='gpt-4; echo INJECTED'
  run bash -c "echo '$SAMPLE_DIFF' | '$SCRIPT' --provider codex-5.3"

  # POSITIVE CONTROL FIRST — prove the provider actually ran. Without it the negative assertion
  # below is satisfied by a run that did nothing at all, which is precisely how the original
  # version of this test stayed green while testing nothing.
  [[ "$output" == *"CODEX_OK"* ]] || false
  [[ "$output" != *"INJECTED"* ]] || false
}

# ─── Stderr output ────────────────────────────────────────────

@test "stderr shows input size, mode, and dispatch type" {
  create_mock "mock-gemini" "OK"
  isolated_path

  local stderr_file="$TMPDIR_TEST/stderr.txt"
  run bash -c "echo '$SAMPLE_DIFF' | '$SCRIPT' --provider mock-gemini --mode test 2>'$stderr_file'"
  [ "$status" -eq 0 ]

  local stderr_content
  stderr_content=$(cat "$stderr_file")
  [[ "$stderr_content" == *"Input:"* ]] || false
  [[ "$stderr_content" == *"Review: test"* ]] || false
  [[ "$stderr_content" == *"Dispatch: single"* ]] || false
}
