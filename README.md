# Zuvo

Auto-activating, multi-agent skill ecosystem for Claude Code, Codex, Cursor, Antigravity, and Kimi Code.

59 skills, 50 sub-agent definitions (48 distinct roles), quality gates, knowledge store, session recovery, and structured workflows — all in one plugin.

## Install

### Quick install (all platforms)

```bash
curl -fsSL https://raw.githubusercontent.com/greglas75/zuvo/main/scripts/quick-install.sh | bash
```

Installs to Claude Code + Codex + Cursor + Antigravity + Kimi Code in one command. Restart your IDE after install.

**Windows (Git Bash):** Git Bash's curl uses schannel, which fails with `CRYPT_E_NO_REVOCATION_CHECK (0x80092012)` when Windows cannot reach the certificate's revocation server. Add `--ssl-revoke-best-effort`:

```bash
curl --ssl-revoke-best-effort -fsSL https://raw.githubusercontent.com/greglas75/zuvo/main/scripts/quick-install.sh | bash
```

Or skip curl entirely: `git clone https://github.com/greglas75/zuvo.git && bash zuvo/scripts/quick-install.sh`. The installer needs Python 3 (`python3`, `python` or `py -3`). The Microsoft Store `python3` stub does not count; install Python from python.org or set `ZUVO_PYTHON=<path>`.

### Claude Code (recommended)

> Requires Claude Code 1.0.33+. Check with `claude --version`, update with `claude update`.

```bash
# Add the Zuvo marketplace (one-time)
claude plugin marketplace add greglas75/zuvo-marketplace

# Install
claude plugin install zuvo
```

### Codex

```bash
git clone https://github.com/greglas75/zuvo.git
cd zuvo
./scripts/install.sh codex
```

### Cursor

```bash
git clone https://github.com/greglas75/zuvo.git
cd zuvo
./scripts/install.sh cursor
```

### Antigravity

```bash
git clone https://github.com/greglas75/zuvo.git
cd zuvo
./scripts/install.sh antigravity
```

### All platforms (for plugin developers)

```bash
./scripts/install.sh
```

## Update

### Claude Code

```bash
claude plugin marketplace update zuvo-marketplace
claude plugin update zuvo@zuvo-marketplace
```

Or enable auto-updates:
```
/plugin → Select zuvo-marketplace → Enable auto-update
```

**If skills don't appear after update** (known Claude Code cache issue):
```bash
claude plugin uninstall zuvo@zuvo-marketplace
claude plugin install zuvo
```
Then start a new session.

### Codex / Cursor / Antigravity / Kimi Code

```bash
cd /path/to/zuvo
git pull
./scripts/install.sh codex   # or: cursor, antigravity, kimi, all
```

## What `install.sh` does

One script, five platforms:

| Platform | What it does |
|----------|-------------|
| Claude Code | Copies source files to plugin cache (`~/.claude/plugins/cache/...`) |
| Codex | Builds adapted distribution (path replacement, unicode normalization, TOML agent generation) then copies to `~/.codex/skills/` + `~/.codex/agents/` |
| Cursor | Builds adapted distribution (Cursor v3 agent frontmatter, flat agents with skill prefixes) then copies to `~/.cursor/skills/` + `~/.cursor/agents/` |
| Antigravity | Builds adapted distribution (`build-antigravity-skills.sh`) then copies to `~/.gemini/antigravity/skills/` + `~/.gemini/antigravity/shared/` |
| Kimi Code | Builds adapted distribution (`build-kimi-skills.sh`) then copies to `~/.kimi-code/skills/` + `~/.kimi-code/agents/`, and merges `[[hooks]]` into `~/.kimi-code/config.toml`. Keeps parallel sub-agents — Kimi has them |

```bash
./scripts/install.sh          # all platforms (default)
./scripts/install.sh claude   # Claude Code only
./scripts/install.sh codex    # Codex only
./scripts/install.sh cursor   # Cursor only
./scripts/install.sh antigravity   # Antigravity only
./scripts/install.sh kimi     # Kimi Code only
```

## Local development

For testing changes without committing:

```bash
# Edit files in zuvo-plugin/, then:
./scripts/install.sh

# Restart Claude Code / Codex to pick up changes
```

Optional: add CodeSift MCP for deep code analysis:

```toml
# ~/.codex/config.toml
[mcp_servers.codesift]
command = "npx"
args = ["-y", "codesift-mcp"]
```

## What's inside

- **Pipeline skills** — `zuvo:brainstorm` → `zuvo:plan` → `zuvo:execute` with multi-agent exploration, quality gates, and evidence-based review
- **54 non-pipeline skills** (5 pipeline + 54 = 59) — build, review, refactor, refactor-radar, debug, 17 audits, write-article, content-expand, design, docs, ship, deploy, canary, retro, incident, mutation-test, benchmark, and more
- **Release pipeline** — `zuvo:ship` → `zuvo:deploy` → `zuvo:canary` for the full post-code lifecycle
- **Knowledge Store** — JSONL-based project memory. Skills learn from past sessions (patterns, gotchas, decisions). Auto-primed at session start and per-skill
- **Session Recovery** — execution state persisted to `.zuvo/context/`. Resume after context compaction or crashes without losing progress
- **Adversarial review** — 5-provider cross-model verification with evidence enforcement (findings without file:line auto-downgraded)
- **Auto-activation** — routing engine matches your intent to the right skill automatically
- **CodeSift integration** — semantic search, community detection, call chain tracing, complexity analysis
- **Quality gates** — CQ1-CQ40 (code quality) and Q1-Q25 (test quality) with unified severity vocabulary

## Platform support

| Platform | Status | Install |
|----------|--------|---------|
| Claude Code | Stable | `claude plugin install zuvo` |
| Codex | Experimental | `./scripts/install.sh codex` |
| Cursor | Stable (v3 sub-agents) | `./scripts/install.sh cursor` |

## Skills

| Category | Count | Skills |
|----------|-------|--------|
| Pipeline | 5 | brainstorm, plan, execute, worktree, receive-review |
| Core | 5 | build, review, refactor, refactor-radar, debug |
| Code/Test audits | 5 | code-audit, test-audit, api-audit, security-audit, pentest |
| Infra audits | 7 | performance-audit, db-audit, dependency-audit, ci-audit, env-audit, infra-audit, container-audit |
| Structure/SEO/GEO | 6 | structure-audit, seo-audit, seo-fix, geo-audit, geo-fix, architecture |
| Content | 5 | content-audit, content-fix, content-migration, write-article, content-expand |
| Design | 4 | design, design-review, ui-design-team, typography |
| Testing | 5 | write-tests, fix-tests, write-e2e, tests-performance, mutation-test |
| Accessibility | 1 | a11y-audit |
| Release | 5 | ship, deploy, canary, release-docs, retro |
| Utility | 10 | docs, presentation, backlog, incident, benchmark, agent-benchmark, using-zuvo, context-audit, skill-eval, profile-session |
| Lead Generation | 1 | leads |

## Documentation

- [All 59 Skills](docs/skills.md)
- [Pipeline](docs/pipeline.md) — brainstorm → plan → execute
- [Quality Gates](docs/quality-gates.md) — CQ1-CQ40 + Q1-Q25 + CAP1-CAP29 + AP1-AP32
- [CodeSift Integration](docs/codesift-integration.md)
- [Adversarial Review Providers](docs/adversarial-providers.md) — which models cross-check the work, and how to authenticate them
- [Retro Learning Loop](docs/retro-learning-loop.md) — how zuvo mines its own runs for improvements
- [Configuration](docs/configuration.md)
- [Changelog](https://github.com/greglas75/zuvo/tags)

## For maintainers

### Release to marketplace (for end users)

```bash
./scripts/release.sh patch "fix: description"
./scripts/release.sh minor "feat: description"
```

This bumps version, commits, pushes, tags, updates marketplace SHA.

### Install locally (for development)

```bash
./scripts/install.sh
```

This syncs source to Claude Code cache + Codex + Cursor. No git push, no marketplace update.

### What `package.json` is for

Metadata only (name, version, description). There are no npm dependencies. No `npm install` needed. The version field is read by `release.sh` and `install.sh`.

## License

MIT
