# Getting Started

## Prerequisites

- **One supported IDE/CLI:** Claude Code, Codex, Google Antigravity, Cursor, or Kimi Code
- **Node.js** 18+ (for package.json resolution and hook execution)
- **GNU coreutils** — required for adversarial review (`brew install coreutils` on macOS)
- **Bash** available (macOS/Linux native; Windows requires Git Bash or WSL — see below)
- **At least one cross-provider CLI** for adversarial review (see cross-provider table below)
- **Optional:** [codesift-mcp](https://github.com/nicobailey/codesift-mcp) for deep code exploration (semantic search, call chain tracing, complexity analysis). Zuvo works without it but runs in degraded mode.

## Windows

Windows is supported through **Git Bash** (WSL also works and behaves like Linux). Four things
differ from macOS/Linux, and all four are handled by the repo — this section says what to check if
something still misbehaves.

**1. Line endings.** Git for Windows defaults to `core.autocrlf=true`. A CRLF checkout turns every
script into a syntax error (`syntax error near unexpected token '{'`) and silently disables the git
hooks, i.e. the quality gates. `.gitattributes` pins the whole tree to LF, so a fresh clone is
correct. If you cloned BEFORE that file existed, fix an existing checkout once:

```bash
git rm --cached -r . && git reset --hard      # re-checkout under the new rules
```

Verify: `git ls-files --eol | grep -v 'i/lf'` should return only the one pinned CSV test vector.
Note `hooks/run-hook.cmd` is LF despite being a `.cmd`: it is a bash/batch polyglot that every hook
routes through, so bash reads it on macOS/Linux and does not tolerate CRLF. Its batch half uses
single-line conditionals so LF is safe for `cmd.exe` too — do not reformat them into multi-line
`( … )` blocks.

**2. `bash` on PATH.** Every Claude Code hook is invoked through `hooks/run-hook.cmd`, which probes
`C:\Program Files\Git\bin\bash.exe` before falling back to PATH. So the hooks work even with
Git's "Git Bash only" install option, which deliberately does NOT add bash to the system PATH.
If you install Git with "Git from the command line" instead, both paths work.

**3. Python.** `python3` is not a command on Windows — python.org installs `python` and `py`, and
Git Bash ships neither, so `#!/usr/bin/env python3` dies with `env: python3: No such file or
directory`. Nothing needs configuring: shell scripts resolve an interpreter via `zuvo_python`
(`scripts/lib/portable.sh`), and every Python helper in `~/.zuvo/` carries a sh/python polyglot
header that re-execs itself with whatever Python 3 the machine has. Resolution order is
`$ZUVO_PYTHON` → `python3` → `python` (major version checked, so a Python 2 or the Windows Store
stub is rejected) → `py -3`.

You still need **a** Python 3 installed. If it lives somewhere unusual, set
`ZUVO_PYTHON=/c/Python312/python.exe`; if none is found the tools say so rather than failing
obscurely.

**4. `sed`.** Git Bash ships GNU sed, where the BSD form `sed -i ''` dies with
`No such file or directory`. Repo scripts use the `sed_i` helper, which works on BSD, GNU and
busybox alike. Only relevant if you write new scripts here — use `sed_i`, not `sed -i ''`.

Regression-tested by `tests/hooks/test-windows-portability.sh`.

## Adversarial review providers (optional but recommended)

Zuvo uses cross-model adversarial review — a different AI reviews code written by your primary AI. Install one or more providers for best results. More providers = more diverse blind-spot coverage.

### Codex CLI (fastest — 5-23s)

```bash
npm install -g @openai/codex
codex auth login          # login with your ChatGPT account
```

Requires a ChatGPT Plus/Pro/Team subscription.

### Gemini CLI (free — 11s)

```bash
npm install -g @google/gemini-cli
gemini                    # first run: opens browser, login with Google account
```

Free tier — no credit card required.

### Cursor Agent CLI (11s)

```bash
# Comes with Cursor IDE — install from https://cursor.com
# Verify:
cursor-agent --version
```

No separate login needed if Cursor is already authenticated.

### Claude CLI

Already installed if you use Claude Code. No extra setup.

```bash
claude --version          # verify it works
```

### Gemini API (alternative — 15-60s, no CLI needed)

```bash
# Get a free API key from https://aistudio.google.com
export GEMINI_API_KEY=your_key_here
# Add to ~/.zshrc or ~/.bashrc to persist
```

Free tier: 250 requests/day, 10 RPM.

### What Zuvo auto-detects

Zuvo automatically detects which providers are available and uses them in priority order:

| Priority | Lane | Detection |
|----------|------|-----------|
| 1 | cursor-agent | `cursor-agent` binary in PATH |
| 2 | gemini | `agy` (Antigravity CLI) binary in PATH |
| 3 | claude | `claude` binary in PATH |
| 4 | muse | `muse` binary in PATH |
| 5 | kimi | `kimi` binary in PATH (`kimi-api` with `MOONSHOT_API_KEY` when the CLI is absent) |

Paid or plan-based lanes (`mimo`, `ling`, `deepseek`, `glm`, `openai-api`, `anthropic-api`, `qwen`) join only when you switch them on with their `ZUVO_ADV_*` flag and key. The codex lanes (`gpt-terra`, `gpt-luna`) run with `--provider`, and blind audit uses `gpt-terra`. See `docs/adversarial-providers.md`.

You don't need all of them. Even one provider gives you cross-model review. Two or more providers run in parallel for diverse coverage.

## Cross-provider requirements by platform

Zuvo auto-detects your host platform and **excludes its own provider** to ensure true cross-model review. This means you need at least one OTHER provider installed:

| Your platform | Auto-excluded | You need to install (pick one or more) |
|---|---|---|
| **Claude Code** | none: `claude` is kept and flips Opus↔Sonnet (blind audit excludes `claude` and `anthropic-api`) | `agy` (the `gemini` lane), `cursor-agent`, or `kimi` |
| **Codex** | every lane that can run the host's model: `gpt-terra`, `gpt-luna`, `openai-api`, and OpenRouter `openai/*` lanes | `claude`, `agy` (the `gemini` lane), or `cursor-agent` |
| **Antigravity** | `gemini` | `claude`, `cursor-agent`, or `kimi` |
| **Cursor** | `cursor-agent` | `agy` (the `gemini` lane), `claude`, or `kimi` |
| **Kimi Code** | `kimi`, `kimi-api` | `claude`, `agy` (the `gemini` lane), or `cursor-agent` |

Without at least one cross-provider, adversarial review and blind audit will be skipped with `no provider available`.

## Install

### Claude Code (primary)

> **Requires Claude Code 1.0.33+.** Check with `claude --version`, update with `claude update` or `npm update -g @anthropic-ai/claude-code`.

```bash
# Prerequisite (macOS)
brew install coreutils

# Add the Zuvo marketplace (one-time)
claude plugin marketplace add greglas75/zuvo-marketplace

# Install the plugin
claude plugin install zuvo
```

Restart Claude Code.

### Codex

```bash
# Clone the zuvo source
git clone https://github.com/greglas75/zuvo.git ~/zuvo-plugin

# Install (builds Codex distribution + copies to ~/.codex/)
cd ~/zuvo-plugin && ./scripts/install.sh
```

Restart Codex. Skills appear in `~/.codex/skills/`, scripts in `~/.codex/scripts/`.

### Antigravity

```bash
# Clone the zuvo source
git clone https://github.com/greglas75/zuvo.git ~/zuvo-plugin

# Install (builds Antigravity distribution + copies to ~/.gemini/antigravity/)
cd ~/zuvo-plugin && ./scripts/install.sh
```

Restart Antigravity. Skills appear in `~/.gemini/antigravity/skills/` (global scope). No workspace-level `.agent/skills/` symlinks needed.

### Kimi Code

```bash
# Clone the zuvo source
git clone https://github.com/greglas75/zuvo.git ~/zuvo-plugin

# Install (builds the Kimi distribution + copies to ~/.kimi-code/)
cd ~/zuvo-plugin && ./scripts/install.sh
```

Restart Kimi Code. Skills appear in `~/.kimi-code/skills/`, agent profiles in `~/.kimi-code/agents/`
(flat, skill-prefixed — `review-cq-auditor`, not `review/cq-auditor`), and hooks are merged into a
marked block in `~/.kimi-code/config.toml`.

Verify with Kimi's own config validator, which fails loudly on a malformed hook block:

```bash
kimi doctor           # expect: All checked config files are valid.
```

Unlike Codex, Cursor and Antigravity, Kimi has a real sub-agent tool — zuvo's audit skills run
multi-agent here, the same as on Claude Code.

### Cursor

```bash
# Clone the zuvo source
git clone https://github.com/greglas75/zuvo.git ~/zuvo-plugin

# Install (builds Cursor distribution + copies to ~/.cursor/)
cd ~/zuvo-plugin && ./scripts/install.sh
```

Restart Cursor. Skills appear in `~/.cursor/skills/`, agents in `~/.cursor/agents/`.

## Update

### Claude Code

```bash
claude plugin marketplace update zuvo-marketplace
claude plugin update zuvo@zuvo-marketplace
```

Restart Claude Code. Then verify the update applied:

```bash
echo "test" | ~/.claude/plugins/cache/zuvo-marketplace/zuvo/*/scripts/adversarial-review.sh --help 2>&1 | grep "mode spec"
```

If you see `--mode spec` — update successful.

If you don't, or skills behave oddly after update — do a clean reinstall:

```bash
claude plugin uninstall zuvo@zuvo-marketplace
claude plugin install zuvo
```

Restart Claude Code. This is a known Claude Code cache bug (stale SHA in `installed_plugins.json`), not a zuvo issue.

### Codex / Antigravity / Cursor / Kimi Code

```bash
cd ~/zuvo-plugin && git pull && ./scripts/install.sh
```

Restart the IDE.

## Check version

### Claude Code

```bash
claude plugin list | grep zuvo
```

### Codex / Antigravity / Cursor

```bash
head -1 ~/.codex/skills/using-zuvo/SKILL.md          # Codex
head -1 ~/.gemini/antigravity/skills/using-zuvo/SKILL.md  # Antigravity
head -1 ~/.cursor/skills/using-zuvo/SKILL.md          # Cursor
```

## Troubleshooting

| Problem | Fix |
|---------|-----|
| Skills don't load after update | Clean reinstall: `claude plugin uninstall zuvo@zuvo-marketplace && claude plugin install zuvo` |
| Skills load but skip adversarial review | Stale cache — clean reinstall |
| `timeout: command not found` in adversarial review | `brew install coreutils` |
| `/using-zuvo` shows "unknown command" | Plugin not loaded — restart Claude Code |

## Enable auto-updates

After installing, enable automatic updates so new skills and fixes arrive automatically:

```
/plugin
→ Select zuvo-marketplace
→ Enable auto-update
```

## Codex

Zuvo runs on OpenAI Codex. The SKILL.md format is natively compatible (agentskills.io open standard).

```bash
git clone https://github.com/greglas75/zuvo.git ~/zuvo-plugin
cd ~/zuvo-plugin && ./scripts/install.sh codex
```

Update: `cd ~/zuvo-plugin && git pull && ./scripts/install.sh codex`

Optional: bundle CodeSift MCP for deep code analysis:

```toml
# Add to ~/.codex/config.toml
[mcp_servers.codesift]
command = "npx"
args = ["-y", "codesift-mcp"]
```

Skills are invoked with `$skill-name` (Codex convention) instead of `/skill-name`. The skill router auto-discovers skills via description matching.

On Codex App (async mode), interactive skills like brainstorm run autonomously with `[AUTO-DECISION]` annotations. Review the generated spec before proceeding to plan.

The compressed response protocol is injected only in hook-enabled sessions. If you invoke skills in a degraded path without session hooks, skills still work, but terse working-mode defaults are not guaranteed.

## Cursor / Antigravity

```bash
git clone https://github.com/greglas75/zuvo.git ~/zuvo-plugin
cd ~/zuvo-plugin && ./scripts/install.sh cursor
```

Update: `cd ~/zuvo-plugin && git pull && ./scripts/install.sh cursor`

## Local development

```bash
git clone https://github.com/greglas75/zuvo.git
claude --plugin-dir ./zuvo
```

This loads the plugin for the current session only. Useful for testing changes before publishing.

## What happens at session start

When you start a Claude Code session with Zuvo installed:

1. The `SessionStart` hook fires (defined in `hooks/hooks.json`)
2. The hook script (`hooks/session-start`) reads the skill router from `skills/using-zuvo/SKILL.md`
3. The hook also reads `shared/includes/compressed-response-protocol.md` unless `ZUVO_RESPONSE_PROTOCOL=off`
4. Router and protocol content are injected as session context via `hookSpecificOutput`
5. Claude now knows about all 39 skills and will auto-route your requests to the right skill

You do not need to type skill names. The router matches your intent to skills automatically. Saying "review my changes" activates `zuvo:review`. Saying "add a notification feature" activates `zuvo:brainstorm` or `zuvo:build` depending on scope.

If the hook is unavailable or disabled, Zuvo still runs in degraded mode: explicit skill invocation works, but the global compression contract for working chatter is not guaranteed.

To disable the response protocol while keeping the router, start the session with:

```bash
ZUVO_RESPONSE_PROTOCOL=off claude
```

## Quick test

Start a session in any project and try:

```
Add a utility function that formats currency values as integer-cents
```

Zuvo should activate `zuvo:build` (scoped feature, 1-5 files). You will see:

1. **File loading checklist** -- the skill confirms it read its reference files
2. **Analysis agents** -- blast radius mapper and existing code scanner run in parallel
3. **Implementation plan** -- presented for your approval before any code is written
4. **TDD cycle** -- failing test first, then implementation, then quality gates
5. **CQ self-evaluation** -- CQ1-CQ40 scored with evidence before completion

If you ask for something larger ("build a user management module with roles, permissions, and audit logging"), the router will direct to `zuvo:brainstorm` instead, starting the full pipeline.

## Explicit invocation

You can always invoke a skill directly:

```
zuvo:review
zuvo:code-audit src/services/
zuvo:security-audit --live-url http://localhost:3000
zuvo:brainstorm
```

Slash commands also work: `/review`, `/build`, `/refactor` map to their `zuvo:` equivalents.

## Uninstalling

### Marketplace install

```bash
claude plugin uninstall zuvo
```

### Local install

Stop the session. The plugin is only active while `--plugin-dir` is specified.

To remove the marketplace source entirely:

```bash
claude plugin marketplace remove greglas75/zuvo-marketplace
```

Zuvo does not modify your project files during installation. All runtime artifacts (specs, plans, backlog) are written to `docs/specs/` and `memory/` within your project, which you can delete if unwanted.
