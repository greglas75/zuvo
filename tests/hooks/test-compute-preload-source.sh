#!/usr/bin/env bash
# Exercise the public CLI with conflicting installations in a disposable HOME.
set -eu
helper="$(cd "$(dirname "$0")/../.." && pwd)/scripts/zuvo-home/compute-preload"
home=$(mktemp -d)
trap 'rm -rf "$home"' EXIT
project="$home/project"
cache="$home/.claude/plugins/cache/zuvo-marketplace/zuvo"
mkdir -p "$project"
fails=0

skill() {
  mkdir -p "$1/skills/review"
  printf '%s\n' '---' 'name: review' 'codesift_tools:' '  always:' "    - $2" '---' > "$1/skills/review/SKILL.md"
}

preload() { env -i PATH="$PATH" HOME="$home" "$@"; }
check() {
  local name=$1 expected=$2 out
  shift 2
  if out=$(preload "$@" 2>&1) && grep -Fxq "ToolSearch(query=\"select:$expected\")" <<< "$out"; then
    echo "PASS $name"
  else
    echo "FAIL $name ($out)" | head -n 1
    fails=$((fails+1))
  fi
}

mkdir -p "$home/.codex/skills/typography"
printf '%s\n' '---' 'name: typography' 'description: Audit typography' '---' > "$home/.codex/skills/typography/SKILL.md"
legacy=mcp__codesift__search_text,mcp__codesift__get_file_tree,mcp__codesift__search_symbols,mcp__codesift__get_symbol,mcp__codesift__index_status,mcp__codesift__plan_turn
check 'Codex-only typography gets the six documented tools without a manifest' "$legacy" \
  CODEX_THREAD_ID=test "$helper" typography "$project"

# The source form of typography declares both lists inline.
cat > "$home/.codex/skills/typography/SKILL.md" <<'MD'
---
name: typography
codesift_tools:
  always: [analyze_project, index_status]
  by_stack:
    react: [trace_component_tree]
---
MD
printf '%s\n' '{"dependencies":{"react":"19"}}' > "$project/package.json"
check 'inline always tools survive alongside a matching stack' \
  mcp__codesift__analyze_project,mcp__codesift__index_status,mcp__codesift__trace_component_tree \
  CODEX_THREAD_ID=test "$helper" typography "$project"

skill "$cache/2.0.0" cache
skill "$home/.codex" codex
skill "$home/custom profile" profile
skill "$home/active" active
check 'Codex ignores the Claude cache even inside a Claude shell' mcp__codesift__codex \
  CODEX_THREAD_ID=test CLAUDECODE=1 "$helper" review "$project"
check 'custom CODEX_HOME wins over both default installations' mcp__codesift__profile \
  CODEX_HOME="$home/custom profile" "$helper" review "$project"
check 'Claude plugin root wins over the cache and an exported CODEX_HOME' mcp__codesift__active \
  CLAUDECODE=1 CLAUDE_PLUGIN_ROOT="$home/active" CODEX_HOME="$home/.codex" "$helper" review "$project"
check 'explicit active file wins over automatic detection' mcp__codesift__active \
  CODEX_THREAD_ID=test "$helper" review "$project" --skill-md "$home/active/skills/review/SKILL.md"
check 'plain CLI retains the Claude cache fallback' mcp__codesift__cache "$helper" review "$project"

printf '{"plugins":{"zuvo@zuvo-marketplace":[{"installPath":"%s/active"}]}}\n' "$home" > "$home/.claude/plugins/installed_plugins.json"
check 'Claude honors its registered installation over a different cache copy' mcp__codesift__active \
  CLAUDECODE=1 "$helper" review "$project"

reject() {
  local name=$1 expected=$2
  shift 2
  if preload "$@" > "$home/out" 2> "$home/err" ||
     [ -s "$home/out" ] || ! grep -Fq "$expected" "$home/err"; then
    echo "FAIL $name"
    fails=$((fails+1))
  else
    echo "PASS $name"
  fi
}
reject 'missing Codex skill cannot borrow a Claude manifest' "$home/empty" \
  CODEX_HOME="$home/empty" "$helper" review "$project"
reject 'a missing explicit path cannot fall back to a working registry' "$home/missing" \
  "$helper" review "$project" --skill-md "$home/missing/review/SKILL.md"
reject 'a pinned skill cannot preload the wrong skill' 'review/SKILL.md' \
  "$helper" review "$project" --skill-md="$home/.codex/skills/typography/SKILL.md"
printf '%s\n' '---' 'name: review' 'codesift_tools:' '  always: []' '---' > "$home/.codex/skills/review/SKILL.md"
reject 'empty declared manifest cannot trigger the legacy fallback' 'codesift_tools' \
  CODEX_THREAD_ID=test "$helper" review "$project"
printf '{"plugins":{"zuvo@zuvo-marketplace":[{"installPath":"%s/active","projectPath":"~"},{"installPath":"%s/custom profile","projectPath":"~/project"}]}}\n' "$home" "$home" > "$home/.claude/plugins/installed_plugins.json"
check 'the most specific registered project wins even from a different directory' mcp__codesift__profile \
  CLAUDECODE=1 "$helper" review "$project"
printf '{' > "$home/.claude/plugins/installed_plugins.json"
reject 'an unreadable registry cannot select a stale cache' 'installed_plugins.json' \
  CLAUDECODE=1 "$helper" review "$project"
check 'explicit plugin root wins over inherited sandbox markers' mcp__codesift__active \
  CLAUDE_PLUGIN_ROOT="$home/active" CODEX_SANDBOX=seatbelt "$helper" review "$project"
manifest="$home/.codex/skills/review/SKILL.md"
printf '%s\n' '---' 'name: review' '"codesift_tools" : ' '  by_stack:' '    react: []' '---' > "$manifest"
reject 'an empty stack group cannot masquerade as a missing manifest' 'codesift_tools' \
  CODEX_THREAD_ID=test "$helper" review "$project"
printf '%s\n' '---' 'name: review' 'codesift_tools:' '  always: ["search_text",' "    'get_symbol']" '  by_stack:' '    react: ["trace_component_tree"]' '---' > "$manifest"
check 'quoted names survive multiline and stack lists without literal quotes' \
  mcp__codesift__search_text,mcp__codesift__get_symbol,mcp__codesift__trace_component_tree \
  CODEX_THREAD_ID=test "$helper" review "$project"
printf '%s\n' '---' 'name: design' '---' > "$manifest"
reject 'a pinned file under the right path cannot declare another skill' 'name' \
  "$helper" review "$project" --skill-md="$manifest"
printf '%s\n' '---' '"name" : review' 'codesift_tools:' '  always: [index_status]' '  by_stack:' '    "react": [get_symbol]' '---' > "$manifest"
check 'quoted stack and name keys preserve the active group' mcp__codesift__index_status,mcp__codesift__get_symbol \
  "$helper" review "$project" --skill-md "$manifest"
preload CODEX_THREAD_ID=test "$helper" review "$project" > "$home/trace"
grep -Fxq "  skill_file: $(cd "$(dirname "$manifest")" && pwd -P)/SKILL.md" "$home/trace" ||
  { echo 'FAIL trace lacks selected manifest'; fails=$((fails+1)); }
printf '%s\n' '---' 'name: review' 'codesift_tools:' '  always: [one]' 'codesift_tools:' '  always: [two]' '---' > "$manifest"
reject 'duplicate manifests cannot silently replace each other' 'codesift_tools' \
  CODEX_THREAD_ID=test "$helper" review "$project"
printf '{"plugins":{"zuvo@zuvo-marketplace":[{"installPath":"%s/active","projectPath":"~/other"}]}}\n' "$home" > "$home/.claude/plugins/installed_plugins.json"
reject 'a different project registration cannot supply a cached manifest' 'project' \
  CLAUDECODE=1 "$helper" review "$project"
[ "$fails" -eq 0 ] || { echo "$fails FAILED"; exit 1; }
echo 'ALL PASS'
