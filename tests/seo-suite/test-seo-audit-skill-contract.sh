#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ASSERT_SH="$ROOT_DIR/tests/seo-suite/assert.sh"
SKILL_FILE="$ROOT_DIR/skills/seo-audit/SKILL.md"

# shellcheck source=tests/seo-suite/assert.sh
source "$ASSERT_SH"

assert_file_exists "$SKILL_FILE"

assert_contains "$SKILL_FILE" '| `--profile <marketing|docs|blog|ecommerce|app-shell>` |'
assert_contains "$SKILL_FILE" '| `--quick` | Technical + Assets |'
assert_contains "$SKILL_FILE" '| `--geo` | Technical + Content + Assets |'
assert_contains "$SKILL_FILE" 'Strengths'
assert_contains "$SKILL_FILE" 'Bot Policy Matrix'
assert_contains "$SKILL_FILE" 'Source vs Render Diff'
assert_contains "$SKILL_FILE" 'Content Table'
assert_contains "$SKILL_FILE" 'Fix Coverage Summary'
assert_contains "$SKILL_FILE" 'native agent dispatch is unavailable'
assert_contains "$SKILL_FILE" 'run the three agent analyses'
assert_contains "$SKILL_FILE" 'user-proxy'

# Critical gates are decidable without --live-url and read the page profile (Phase 4.1).
assert_contains "$SKILL_FILE" '`N/A` -- the active page profile exempts the gate'
assert_contains "$SKILL_FILE" 'Gates that need a live response are decided from source when source can decide them'
assert_contains "$SKILL_FILE" 'No `http://` refs is not proof of HTTPS.'
assert_contains "$SKILL_FILE" 'only upgrades subresources and is not proof'
assert_contains "$SKILL_FILE" 'applies it before Phase 4.2'
assert_contains "$SKILL_FILE" 'and no HTTPS enforcement is found'
assert_contains "$SKILL_FILE" '**CG3 probe:**'
assert_contains "$SKILL_FILE" 'seo-page-profile-registry.md` "Gate applicability"'

# An auto-detected profile never downgrades a critical gate; only an explicit flag may, and it is recorded.
# Catches: a wrong auto-detection (a public site that looks like a login shell) turning a blocking CG FAIL into N/A.
assert_contains "$SKILL_FILE" 'PROFILE_SOURCE  = [flag | auto-detected]'
assert_contains "$SKILL_FILE" '**Only `PROFILE_SOURCE = flag` may exempt a critical gate (Phase 4.1).**'
assert_contains "$SKILL_FILE" 'an auto-detected profile can never downgrade a critical gate'
assert_contains "$SKILL_FILE" 'An auto-detected profile never produces `N/A`.'
assert_contains "$SKILL_FILE" 'records the flag (`explicit --profile <p>` or `--content-profile <p>`, as the user typed it) in the gate'"'"'s evidence'
assert_contains "$SKILL_FILE" 'an `N/A` without the flag is invalid: restore the raw status'
assert_contains "$SKILL_FILE" 'Profile: [profile] ([PROFILE_SOURCE])'
# The N/A status definition carries the same <p>-not-auto condition (a stale definition would let an agent exempt on `--profile auto`).
assert_contains "$SKILL_FILE" 'flag with `<p>` not `auto`; not counted as FAIL or PROVISIONAL'
# Flag precedence: `--profile auto` must not swallow an explicit `--content-profile <p>`.
assert_contains "$SKILL_FILE" 'unless its value is `auto`, in which case the alias value is used'
# The exemption step is gated on the flag in the SAME paragraph that performs the override.
exempt_line=$(grep -F 'Profile applicability (read `CONTENT_PROFILE`' "$SKILL_FILE" || true)
case "$exempt_line" in *'only when `PROFILE_SOURCE = flag`'*) ;; *) fail "the Phase 4.1 exemption step must be gated on PROFILE_SOURCE = flag" ;; esac
# Every other place that says a profile exempts a gate carries the same condition.
assert_contains "$ROOT_DIR/shared/includes/seo-page-profile-registry.md" 'An auto-detected profile never exempts a gate'
assert_contains "$ROOT_DIR/skills/seo-audit/agents/seo-technical.md" 'only when the profile came from an explicit `--profile` / `--content-profile <p>` flag'
assert_contains "$ROOT_DIR/skills/seo-audit/agents/seo-assets.md" 'only when the profile came from an explicit `--profile` / `--content-profile <p>` flag'

pass "seo-audit skill contract"
