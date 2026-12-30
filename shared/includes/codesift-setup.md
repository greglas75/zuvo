# CodeSift Setup

> Discover, initialize, and fall back to built-ins when CodeSift is unavailable.
> **Tool usage rules are in `~/.claude/rules/codesift.md` (global memory) — not repeated here.**
> **Audit skills consuming this include must also emit the Tool Availability Block — see end of file.**

## Step 1: Discover Availability

At the start of any skill that analyzes code, check whether CodeSift MCP tools are available.

- **Claude Code / Codex / Cursor with MCP:** look for `mcp__codesift__*` tools in the tool list.
- **Deferred-tool MCP hosts:** if `mcp__codesift__*` tools appear under "deferred tools" in the system reminder rather than directly in the tool list, run Step 2.5 (Deferred Tool Preload) before any other CodeSift call. Calling deferred tools without preload returns `InputValidationError`.
- **If absent (not in tool list and not in deferred list):** do NOT immediately declare CodeSift unavailable — a `select:mcp__codesift__<name>` can return 0 simply because the `mcp__codesift__*` namespace has not been revealed in THIS session yet (a discovery-ordering artifact, not a real absence). First run the **namespace-reveal fallback**: a general *keyword* `ToolSearch(query="codesift plan_turn search_text search_symbols get_file_tree")` (keywords, NOT `select:`) to surface the namespace, THEN retry `ToolSearch(query="select:mcp__codesift__plan_turn")`. Only if the namespace is STILL absent after that keyword fallback is CodeSift genuinely unavailable → Degraded Mode. A single negative `select:` is a false alarm, never proof of absence.

Do not call `discover_tools` just to check availability — inspect the tool list directly.

## Step 2: Initialize (Once Per Session)

1. Repo auto-resolves from CWD — **skip `list_repos`** unless operating on multiple repos
2. If unsure whether project is indexed: `index_status()` — returns instantly
3. If not indexed: `index_folder(path=<project_root>)` — creates the index
4. After editing any file during a skill run: `index_file(path="/absolute/path")` (~9ms)

**Never** use `index_folder` for single-file updates. Never call `list_repos` more than once per session.

### Recovery When a Query Fails

If a CodeSift query fails with a repo/index error such as `Repository not found`, `not indexed`, or equivalent:

1. Run `index_status()` immediately.
2. If the repo is not indexed, run `index_folder(path=<project_root>)`.
3. Retry the original CodeSift query **once**.
4. If the retry still fails, print a degraded-mode note and fall back to native tools.

Do not abandon CodeSift after the first repo/index failure when initialization has not yet been attempted.

`search_text` reads `a|b` as literal text: pass `regex=true` for alternatives, or search each one.

If CodeSift succeeds at indexing/init but later queries fail with `Transport closed` (or equivalent transport/session teardown), stop retrying CodeSift for the rest of the current skill run. Print one degraded-mode note and switch to native tools immediately.

**Stale ON ARRIVAL (the index predates the working tree, before you changed anything).** Check this
once, right after Step 2, and REFRESH — do not carry it as a caveat. `index_status()` prints
`last_indexed`; compare it against the tree:

```bash
git log -1 --format=%cI          # newest commit
git status --porcelain | head -1 # any uncommitted work at all
```

If either is newer than `last_indexed`, the index describes a tree that no longer exists. Refresh
before the first symbol/pattern query: `index_file(path=…)` per file when `git diff --name-only`
lists a handful, `index_folder(path=<root>)` once when the gap is broad (a large merge, rebase or branch switch) or the count is unknown.
Then record `OK (N files / N symbols, reindexed)` in the availability block.

**This is NOT the after-an-edit case below, and the cost argument there does not transfer.** That
rule refuses `index_folder` because a full re-index is minutes of cost for ONE file you just
touched, and it is right. Here the whole discovery surface is stale before the audit begins, so
the same minutes buy the entire run its evidence — and "verify natively for this file only" has no
file to point at. Conflating the two is what produced an architecture review of tgm-survey-platform
on 2026-09-05 whose header read `OK (16984 files / 264275 symbols) | Discovery only; last indexed
September 3, older than working tree`: the agent applied the one-file remedy to a repo-wide
staleness, silently demoted CodeSift to discovery, and scored the dimensions off an older tree.

**Never present a finding from a knowingly stale index as a fact about the current tree.** Refresh,
or verify that specific finding on disk and say which. A caveat in the header does not license
scored conclusions underneath it — the reader takes the scores at face value.

**Stale index after an edit (the query SUCCEEDS but the answer is old).** This failure is silent — no error to react to. If `index_file` returns `skipped=true`, or `get_file_outline` / `analyze_complexity` / `search_symbols` still describe the **pre-edit** structure after an edit you confirmed on disk, the index is stale. Do **NOT** keep re-calling `index_file` and do **NOT** escalate to `index_folder(force=true)` — a re-index that was already skipped will be skipped again, and a full re-index is minutes of cost for a one-file staleness. Instead:

1. Confirm on disk, not through the index: `wc -l <file>` (size) + a bounded `Read` (offset/limit) of the changed region.
2. Do the affected check natively for this file only — `wc -l` for size, manual/`grep -c` counting for branch complexity, `git diff` for what actually changed.
3. Log it once and move on: `[DEGRADED: codesift index stale — manual verification for <file>]`, and record `codesift: degraded` in the run's telemetry.

**A quoted line count is advisory.** When a Read-block/hook message quotes a file's line count, that number comes from the index and can be stale for exactly the reason above. Before scoping a refactor (especially a SPLIT) off it, confirm with `wc -l`; treat a disagreement of more than a few lines as stale-index and use the `wc -l` value. (A stale 215-vs-457 count once nearly under-scoped a split by half.)

**Worktree path rejected by `index_file` (`skipped=true`):** this is NOT the stale-index case above, and the remedy is the opposite one. `skipped=true` on a worktree path means the worktree has **no index of its own** — auto-indexing refuses linked worktrees and defers to the parent checkout. So run `index_folder(path=<worktree toplevel>)` **once**, per step 2 of the worktree section below. That is not a re-index; it is the first index of a tree that has none, and it is what makes every later query describe *your* files.

Do **NOT** redirect the check to the canonical checkout: a worktree exists because it holds *different* code, and auditing the main checkout's copy reports on code you are not reviewing. Degrade to native commands (`wc -l`, bounded `Read`, `git -C <worktree> diff`) **only if `index_folder` on the worktree itself also fails**, and record `codesift: degraded` then — not before.

Recognize the state by its symptoms, because every one of them looks like success or like an empty result rather than an error: `index_status` reports `indexed=true` with a `last_indexed` older than your branch and a file count matching the PARENT; `index_file` returns `skipped=true`, or returns `symbol_count: 0` for a file you know has symbols; `scan_secrets`/`search_text` scoped to one of your files answers `scanned 0 files` / `{"matches":[]}`; `find_clones` returns hits from SIBLING worktrees. Measured 2026-08-10 on a `write-tests` run in a linked worktree: 15 CodeSift calls returned usable data twice, the run fell back to `grep`/`cat`, and that fallback cost **21.8M tokens — 13.2% of the whole run** — because this bullet used to say "do not index the worktree" while step 2 below says to index it. If those two ever disagree again, step 2 wins.

**Revealed but not callable:** if a tool appears after `describe_tools(..., reveal=true)` yet calls still fail, that is a *host-disabled* tool, not an index problem — go to "Host-disabled probe (degrade, don't false-abort)" in Step 2.5, record the substitution once, and never re-run the reveal.

### Worktree / branch-not-in-index scope (decide ONCE, up front — do not rediscover per agent)

CodeSift indexes a repo's **main checkout**. When the scope you are about to analyze is a **git
worktree** or a branch whose commits are not in the index, semantic tools silently scan the STALE
main checkout and miss the actual code — and every dispatched sub-agent re-discovers this
independently (the recurring, expensive failure across review/execute/refactor/plan). Resolve it
once, before dispatching agents, and pass the decision to them.

#### MANDATORY — resolve the scope with the helper, do not hand-derive it

```bash
# Canonical resolver (env-compat.md). Do NOT inline the sed/ls search here: env-compat.md marks
# that form as the pre-1.6.72 FALLBACK, and it fails SILENTLY — an empty $ZUVO_BASE turns the
# next line into `bash "/scripts/..."` with no diagnostic. `zuvo-base` writes its reason to
# stderr and nothing to stdout, so a failure stays a failure instead of becoming a bad path.
ZUVO_BASE="$(~/.zuvo/zuvo-base)"   # add --why to see which rule matched

bash "$ZUVO_BASE/scripts/codesift-worktree-scope.sh" "<scope-path>"
```

One call, no index/MCP/network touched (only `git rev-parse`), and it prints a stable KEY=VALUE
contract: `target_repo`, `git_common_dir`, `is_linked_worktree`, `codesift_scope_arg`, `action`,
`reason`. **`action` is the instruction, not a diagnosis** — `index_folder` means call
`index_folder(path=<target_repo>)` before any symbol/pattern query, `scope_only` means pass
`path=`/`repo=` explicitly anyway, `not_a_repo` means fall through to the multi-git-root rules at
the end of this section.

Hand-deriving this is what the helper replaces. The rules below were already written down and
correct, and the retro log still showed them being re-invented per session under ~10 different
names (`worktree-safe CodeSift indexing`, `worktree-aware CodeSift scan`, `codesift-current-worktree`,
`worktree index fallback`, `worktree CodeSift alias`, …). A rule nothing executes is a rule that
gets re-derived, and each re-derivation is a chance to get it backwards — the expensive direction
being *"`index_status` says indexed, so I'll skip it"*, which in a linked worktree reports the
PARENT checkout as healthy while describing files nobody is editing.

Two details the helper gets right that hand-derivation reliably gets wrong, so do not
reimplement them inline:

- **A linked worktree is `git-dir != git-common-dir`** — definitional. Comparing paths, branch
  names, or the presence of a `.git` *file* all have false negatives.
- **`--path-format=absolute` is load-bearing.** Bare `--git-common-dir` returns a RELATIVE `.git`
  from a main checkout and an absolute path from a linked worktree, so the two never compare equal
  and the identity key silently splits the repo it was meant to unify.

The rules the helper encodes, for when you need to reason about a case it reports:

```bash
# <scope-path> = a file you are ACTUALLY about to analyze, never a remembered or
# constructed worktree path. A repo can hold several worktrees at once (e.g. a
# harness-created `.claude/worktrees/<agent-id>/` alongside a human `<repo>-worktrees/<task>/`);
# indexing the wrong one indexes files nobody is editing and leaves yours invisible.
TARGET_REPO=$(git -C "<scope-path>" rev-parse --show-toplevel 2>/dev/null)
```

1. **Different toplevel than CWD?** You are in a worktree/secondary checkout. Pass `path=$TARGET_REPO`
   / `repo=$TARGET_REPO` **explicitly** to every CodeSift call (`search_text`, `search_symbols`,
   `find_references`, `scan_secrets`, `index_*`) so they target the right tree, not CWD.
2. **Branch commits not yet indexed?** Run `index_status(path=$TARGET_REPO)`. If the worktree's
   branch tip is not indexed, run `index_folder(path=$TARGET_REPO)` **BEFORE any symbol/pattern
   query** — otherwise the results describe the stale main checkout.
3. **Can't reindex the worktree** (transient / cost): fall back to **git-diff-scoped `grep`** over
   `git -C $TARGET_REPO diff <from>..<to>` — NOT a whole-CWD CodeSift scan, which would mislead.
4. **Tell the sub-agents.** Put `TARGET_REPO=<abs path>` + "use git/grep, branch not in CodeSift
   index" in the dispatch input so 4 agents don't each pay the rediscovery cost.

A worktree is NEVER a reason to drop the whole analysis to degraded mode — it is a `path=` argument.

**SIBLING worktrees in the index — a different failure from the stale one above.** When the indexed
root holds several linked worktrees of the same repo (or several repos), a query answers with hits
from *other* worktrees: same file path suffix, different tree, different branch. The stale-index
rules do not catch this — the index is perfectly fresh, it is just wider than your scope. Two rules:

- **Key by git-common-dir, not by path.**
  `git -C <scope> rev-parse --path-format=absolute --git-common-dir` is identical for every linked
  worktree of one repo and differs between repos, so it is the only stable repository identity
  here. `--path-format=absolute` is required, not cosmetic: bare `--git-common-dir` returns a
  RELATIVE `.git` from the main checkout and an absolute path from a linked worktree, so the two
  never compare equal and the key silently splits the repo it was meant to unify. Scope framework audits (`framework_audit`, `python_audit`,
  `analyze_hono_app`, the `astro_*` family) to that key; a path prefix does not separate siblings.
- **A sibling hit is not evidence about your target.** If results carry sibling-worktree paths,
  mark the staged-diff / scope checks **degraded** and treat the native current-worktree commands
  (`git -C <worktree> diff`, bounded `Read`, `wc -l`) as authoritative. Counting a sibling hit as
  target-scope evidence is how a check "passes" against code that is not in the change at all.

**A partial parse is not a clean result.** When `python_audit` (or any analyzer) reports `partial`,
a degraded parse, or a per-file parse error, its *silent* sections are unexamined, not clean. Say
which files failed to parse and re-check those natively; reporting the run's clean sections without
that caveat converts a coverage hole into false confidence. The same applies to any tool whose
response carries a `degraded`/`partial`/`errors[]` field — read it before quoting the result.

### A scan that failed or did not cover the target is never clean

| What happened | Record | Do |
|---|---|---|
| Call timed out | `call-failed(timeout) (<fallback>: <result>)` | narrow the scope and retry once, then fall back |
| Host refused the call (permission mode) | `call-failed(permission) (<fallback>: <result>)` | do not retry; use the `codesift` CLI if it has the command, else native |
| Language not parsed (`not_analyzed`, or `review_diff` / `changed_symbols` skip every changed file) | `not_analyzed(<language>) (<fallback>: <result>)` | do not retry; `git diff` + bounded `Read` |
| Tool does not support this scope (path, workspace, untracked files) | `call-failed(unsupported-scope) (<fallback>: <result>)` | fall back for that scope only |

The fallback is a tool or command that actually ran over the same files, and `<result>` is what it found
there, with the file count. If none ran, write `(<fallback>: not run)`: the check is unmet and its dimension
is unverified. A partly successful scan keeps its results and lists the unscanned part in one of these forms.

**Repositories over about 20k files:** run `audit_scan` once per workspace (`file_pattern=`) and `nest_audit`
once per workspace (`workspace=`); name the workspaces covered. The rest are unscanned, not clean.

**Multi-git-root workspace** (CWD is NOT a git repo but contains N sub-repos): detect via `git rev-parse --show-toplevel` failing at CWD but succeeding in subdirs. Then `analyze_hotspots` returns empty (churn cannot span sub-roots) and `analyze_project` reports the largest sub-repo's stack as the whole workspace. Fall back to per-sub-repo `git log --name-only` for churn, and detect stack per sub-repo from each manifest — do not trust root-level `analyze_project` here.

## Step 2.5: Deferred Tool Preload (MCP-host environments)

Some MCP hosts (Claude Code, Codex Plugins) defer tool schemas to keep the system prompt small. When `mcp__codesift__*` tools appear under "deferred tools" in the session-start system reminder rather than directly in the tool list, calling them produces `InputValidationError`.

**Detect:** scan the session-start banner for any `mcp__codesift__*` name appearing in a deferred-tools list. The preload mechanism described below uses Claude Code's `ToolSearch`; on other MCP hosts use the host's equivalent tool-schema preload mechanism that honors a `select:`-style allowlist. If no such mechanism exists on the host, fall through to Degraded Mode.

**If deferred:** run stack-aware preload BEFORE Step 3. Issue exactly ONE `ToolSearch(query="select:...")` call with the union of:

1. Tools from the calling skill's `codesift_tools.always` list (frontmatter)
2. Tools from `codesift_tools.by_stack[<key>]` for every key matched against the detected stack

If the calling skill has no `codesift_tools` manifest, fall back to the legacy 6-tool preload:

```
ToolSearch(query="select:mcp__codesift__search_text,mcp__codesift__get_file_tree,mcp__codesift__search_symbols,mcp__codesift__get_symbol,mcp__codesift__index_status,mcp__codesift__plan_turn")
```

### Stack detection (one-time per session)

Before issuing the ToolSearch, run `analyze_project()` ONCE. It returns:

```json
{
  "stack": {
    "language": "javascript|python|php|kotlin|...",
    "framework": "nextjs|django|astro|nestjs|hono|...|null",
    "test_runner": "pytest|jest|vitest|...|null",
    "package_manager": "npm|pnpm|pip|composer|...",
    "monorepo": true|false
  },
  "dependency_health": { ... }
}
```

**Profile file.** If `analyze_project()` wrote `.zuvo/project-profile.json` into the repository, move it to `$ZUVO_DIR/project-profile.json` (`report-output-location.md`, which resolves `ZUVO_DIR`; `mkdir -p` it first; `hooks/session-start` reads that path first) and remove the `.zuvo/` directory if it is empty. Do it after the run's last `analyze_project()` call. A hidden `.zuvo/` left in the repo root shows up as an untracked path after every run (5 of 8 Gemini live-test runs). Never stage it.

### Match `by_stack` keys against detected stack

For each key in the calling skill's `codesift_tools.by_stack`, include its tool group if ANY of the following match:

1. Key equals `analyze_project.stack.language` (e.g. `typescript`, `javascript`, `python`, `php`, `kotlin`)
2. Key equals `analyze_project.stack.framework` (e.g. `nextjs`, `django`, `astro`)
3. Key equals `analyze_project.stack.test_runner` (e.g. `pytest`, `jest`)
4. Key appears in the project's dependency manifest:
   - `package.json` (deps + devDeps): match keys like `react`, `prisma`, `drizzle`, `hono`, `vitest`
   - `composer.json` (require): match keys like `yii`, `laravel`, `symfony`
   - `pyproject.toml` / `requirements.txt`: match keys like `django`, `fastapi`, `celery`, `flask`, `pytest`
   - **Monorepo (`stack.monorepo === true`):** scan ALL workspace package.json files (`apps/*`, `packages/*`, plus paths from `workspaces` field) — not just root. Otherwise auditing a workspace dir with a different framework than root produces the wrong preload.
5. Key matches a database driver in deps. Postgres signal includes any of: `pg`, `psycopg2`, `psycopg2-binary`, `psycopg`, `postgresql`, `postgres`, `postgres-js`, `@prisma/adapter-pg`, `@neondatabase/serverless`, `@vercel/postgres`. MySQL: `mysql`, `mysql2`, `pymysql`, `mysqlclient`. SQLite: `sqlite3`, `better-sqlite3`, `aiosqlite`.
6. **Manifest-implies-language.** Match the language-level group based on the presence of a language-specific dep manifest. This handles three real-world scenarios:
   (a) hybrid projects where one language masks another (Yii2 backend + React frontend, Django backend + React SPA),
   (b) Android/JVM repos where JS tooling files confuse `analyze_project` (returns `language=javascript` for a Kotlin app), and
   (c) pure-language library projects where `analyze_project` may fail or return `partial` (a pure-Python MCP server, a pure-PHP Composer package).
   Triggers (presence-only — language manifests are overwhelmingly used for that language; tooling-only false positives are vanishingly rare):
   - **`composer.json` present** → implicitly match the `php` key, even if `stack.language` is `javascript`/`typescript`/`null`.
   - **`pyproject.toml` or `requirements.txt` present** → implicitly match the `python` key.
   - **`build.gradle.kts` or `build.gradle` present** (Gradle build script — Kotlin or Groovy DSL) → implicitly match the `kotlin` key.
   Rationale: rule #4 already handles the *framework* group (e.g. `yii`, `django`) for these cases, but the language-level group (`php_project_audit`, `python_audit`, `kotlin` Compose/Hilt/Room toolchain) was unreachable for hybrid, misclassified, or pure-language projects without a web-framework dep. This rule closes that gap symmetrically across all three languages — no asymmetric "framework dep required" caveats.
7. **Filesystem-implies-toolchain.** Some tool groups are gated by file *presence*, not dep manifest entries. Match these keys based on filesystem evidence:
   - **`.sql` files exist** anywhere under `TARGET_ROOT` (excluding `node_modules/`, `.git/`, `dist/`, `build/`) → match the `sql` key. Triggers the SQL toolchain (`sql_audit`, `analyze_schema`, `diff_migrations`, `trace_query`, `search_columns`). Rationale: `sql` is rarely a `package.json`/`composer.json` dep name (rule #4 misses it) and not a DB driver (rule #5 maps drivers to `postgres`/`mysql`/`sqlite`, not `sql`). Without this rule, projects with raw migration `.sql` files would get DB driver tools but miss the schema/migration linting toolchain — exactly the gap that left `sql_audit` skippable on tgm-survey-platform's 34 migrations.
   - **`prisma/schema.prisma` exists** → match `prisma` key (in addition to rule #4's `@prisma/client` dep match — handles edge case where schema exists but client lib not yet installed).
   - **`migrations/` directory exists** AND any rule has matched `postgres` → match `postgres` key (already triggered by rule #5, but reinforces in case driver dep is transitive-only).
   This rule applies regardless of `analyze_project` outcome — pure filesystem check.

Take the UNION of all matched groups + `always`. Build one `select:` query with all tool names prefixed `mcp__codesift__`. Issue ONE ToolSearch.

### MANDATORY — Use the deterministic preload helper

**Do NOT compute the matching trace by hand.** A deterministic helper exists at `~/.zuvo/compute-preload` that:

1. Reads the active `SKILL.md`. In Codex it uses `$CODEX_HOME/skills` (default `~/.codex/skills`).
   An explicit Claude plugin root takes precedence over client detection. Otherwise Claude Code
   selects the closest registered project installation for the target directory or the user installation.
   A selected installation missing the skill or an unreadable registry stops the command.
   Cache lookup supports older installations without a Zuvo registration. A registration for a different
   project cannot supply the active skill. Use two-space indentation in the manifest as in the source skills.
   For other clients and nested sessions, pin the active file as shown below.
   For a skill without a `codesift_tools` key it emits the six tools listed above. An empty declaration is an error.
2. Scans the project filesystem (root + monorepo workspaces, dep manifests, prisma schema, .sql files, Gradle, etc.).
3. Applies all 7 matching rules deterministically.
4. Emits the verbatim `[CodeSift matching trace]` block + the exact `ToolSearch(query="select:...")` line + the expected tool count.

**The agent's only job is:**

1. Run `~/.zuvo/compute-preload <skill_name> "$PWD"`. For a trace used to enforce the preload, always append
   `--skill-md "/absolute/path/to/<skill_name>/SKILL.md"` to select that exact copy, including
   standalone installs and nested clients. A missing pinned file or a mismatched skill name stops
   the command. Verify that the printed `skill_file` resolves to the file the client loaded. Auto-detection
   alone cannot establish provenance when nested shells inherit another client’s environment.
2. Copy the output trace block VERBATIM into the audit output.
3. Issue the helper's three printed steps in order, no edits:
   - **Step A** — `ToolSearch(query="select:mcp__codesift__describe_tools")` to bootstrap `describe_tools`. **If Step A returns 0 matches, do NOT conclude CodeSift is absent** — the `mcp__codesift__*` namespace may just be unrevealed in this session. Run the namespace-reveal fallback FIRST: a general *keyword* `ToolSearch(query="codesift plan_turn search_text search_symbols get_file_tree")`, then retry `select:mcp__codesift__describe_tools`. Only a 0 result AFTER the keyword fallback means genuine absence → Degraded Mode. (This closes the false-alarm where a first negative `select:` before namespace reveal wrongly forced degraded mode — 2026-07-01.)
   - **Step B** — `mcp__codesift__describe_tools(names=[...], reveal=true)` with the full union list. This makes CodeSift's hidden tools (~95 of 175, `is_core: false`) enter ListTools so the next ToolSearch can resolve them. Skipping this step is the most common cause of `[PRELOAD MATH MISMATCH]` — the `select:` query silently drops names that aren't yet visible.
   - **Step C** — `ToolSearch(query="select:...")` with the full union list to load every schema.
4. After Step C, print `[CodeSift loaded] tools=<N>` where `<N>` matches the helper's `[Expected after load] tools=<N>`.
5. If the count does not match: before aborting, run the **host-disabled probe** (below). Hard-abort with `[PRELOAD MATH MISMATCH] expected=<X> got=<Y>` ONLY for an *unexplained* delta (a select-string truncation — names that WERE resolvable but the query dropped them). When the delta is fully explained by host-disabled tools, do NOT abort — degrade and continue.

This eliminates LLM discretion in stack matching. The helper is the single source of truth — no hand-crafted `always` lists, no invented `matched=[...]` keys, no partial-group loads. If `~/.zuvo/compute-preload` is unavailable on the host, fall through to the manual algorithm below (Required matching trace section), but flag `compute_preload=missing` in the next retrospective so the install gap is surfaced.

Why this exists: agents repeatedly faked the matching trace despite the math gate and forbidden-pattern rules below. Specific failures observed in real audits:
- Claimed `vitest` matched when only `jest:[]` was in by_stack (hallucinated key).
- Loaded only `sql_audit` from the 5-tool sql group (silent dropout).
- Skipped `react`/`nextjs`/`typescript` groups despite all signals being present.
- Wrote `tools=20` while internally consistent math `17+2+5+1=25` had wrong inputs.

The helper closes all four failure modes at once because the trace is mechanically derived, not self-reported.

### Required matching trace (print BEFORE the ToolSearch call)

The orchestrator's stack-matching algorithm is deterministic. Its output must therefore be reproducible — every preload must be backed by a citable rule, not a hand-picked shortlist. Print the following block before issuing ToolSearch:

```
[CodeSift matching trace]
  analyze_project:
    language=<value> framework=<value> test_runner=<value> monorepo=<true|false>
    package_manager=<value>
  dep manifests scanned:
    <path1> [+ workspace package.jsons if monorepo]
    <path2> ...
  filesystem evidence:
    composer.json=<yes|no> pyproject.toml=<yes|no> requirements.txt=<yes|no>
    build.gradle.kts/build.gradle=<yes|no> prisma/schema.prisma=<yes|no>
    .sql files=<count> migrations/ dir=<yes|no>
  matched by_stack groups (rule cited, FULL tool list):
    <key1> (rule #N, evidence: <signal>) → [<tool1>, <tool2>, ...]   # MUST list every tool from manifest's by_stack[<key1>]
    <key2> (rule #N, evidence: <signal>) → [<tool1>, ...]
    ...
  skipped by_stack groups (no signal):
    <key3>, <key4>, ...   # MUST be a key from the calling skill's by_stack — never invent keys
  monorepo workspace scan (if stack.monorepo === true):
    <workspace_path1>: deps that triggered matches → <key>(rule #4)
    <workspace_path2>: deps that triggered matches → <key>(rule #4)
    ...
  union math:
    always.length = <N>
    matched: <key1>=<M1> + <key2>=<M2> + ... = <SUM_M>
    expected_tools = <N> + <SUM_M> = <TOTAL>
```

**Math validation gate.** The `tools=<N>` count printed in `[CodeSift loaded] tools=<N>` MUST equal the `expected_tools` computed in the union math line. If they differ, the preload is broken — likely causes (in priority order):
1. **Reveal step skipped.** CodeSift hides ~95 of 175 tools (`is_core: false`); without `describe_tools(..., reveal=true)` they never become ToolSearch-resolvable. This is the #1 cause and explains the original mismatch on `review`'s 6 hidden tools (`review_diff`, `changed_symbols`, `diff_outline`, `scan_secrets`, `sql_audit`, `resolve_constant_value`).
2. Matching algorithm dropped tools silently (manifest vs. trace divergence).
3. ToolSearch `select:` string was truncated.

Before aborting on a mismatch, run the **host-disabled probe** below. Hard-abort with `[PRELOAD MATH MISMATCH] expected=<X> got=<Y>` ONLY when the delta is a true select-string truncation (cause #3 — names that ARE in the deferrable pool but failed to load). If the delta is fully accounted for by host-disabled tools, degrade and continue instead of aborting.

### Frozen-tool-list hosts (Codex): there is nothing left to reveal

CodeSift ≥ 0.10.3 detects hosts that cache their tool list at session start (Codex) and enables the
**entire language-appropriate tool surface during the MCP handshake**, before the host's first
`tools/list`. Verified by handshake probe: Codex sees 181 tools where Claude Code sees 60, and a
TypeScript-only project correctly gets 148 (no Python/PHP/Kotlin tools).

Consequences for Step 2.5 on Codex:

- **Skip the reveal entirely. Call the tool.** Nothing is hidden there, so a preload/reveal round
  trip buys nothing. If a call genuinely fails, the CodeSift server predates 0.10.3 — say so
  explicitly rather than silently substituting.
- **A negative `select:` probe is not evidence of absence.** The Codex bridge answers `select:`
  with a semantic sample of the namespace rather than the requested names: measured 2026-07-30, a
  20-name `select:` returned 20-25 codesift tools of which *zero* were the ones asked for —
  including always-visible core tools like `search_text` and `plan_turn` that the same session then
  called successfully 44 times. Treat `select:` output as advisory; the only authoritative test is
  whether a direct call works.
- `plan_turn` returns an empty `reveal_required` and no `[hidden]` marks on these hosts, and
  `describe_tools(..., reveal=true)` answers with `reveal_ineffective: true` plus a `reveal_note`.
  When you see either, do not retry the reveal and do not mark the run BLOCKED on that basis.

This closes the 2026-07-30 failure mode where `write-tests` ended `BLOCKED_INFRA` and `test-audit`
ended `INCOMPLETE` purely because `find_dead_code` / `find_clones` / `scan_secrets` were revealed
but never became callable.

### Host-disabled probe (degrade, don't false-abort)

A non-deferrable or host-disabled manifest tool produces a `got < expected` delta even when the preload is correct. Aborting here blocks otherwise-valid brainstorm/audit/review/pentest/performance-audit runs. Before any abort:

1. For each manifest tool in `expected_tools` but absent from `got`, probe whether it is genuinely host-disabled: `ToolSearch(query="select:mcp__codesift__<name>")` returns `No matching deferred tools` AND `discover_tools(query="<name>")` shows no such tool (or `is_core:false` and not in this host's deferrable pool). **Reveal is not callability:** on some hosts (Codex MCP bridge) `describe_tools(..., reveal=true)` succeeds — the tool shows up in discovery — yet the callable surface never refreshes. If a tool is still not callable after Step C, classify it host-disabled and go straight to steps 2-3; do not re-run the reveal.
2. **Confirmed host-disabled with a known equivalent** → record `[PRELOAD SUBSTITUTION] <tool> -> <equivalent>`, route the affected dimension to the substitute, and count it as satisfied. **On a frozen-list host (Codex + CodeSift ≥ 0.10.3) this step does not apply — every applicable tool is already callable, so call it instead of substituting.** Known equivalences:
   - `find_clones` → `audit_scan` (CQ14)
   - `sql_audit` → `migration_lint` + `search_text` over `*.sql`
   - `review_diff` / `changed_symbols` / `diff_outline` / `scan_secrets` → `audit_scan` + `get_file_outline` + `impact_analysis` + `search_patterns` + `~/.zuvo/secret-scan` (the redacting secret scan: location, rule, name, first 4 characters + length, length alone under 12 characters). The secret-scan substitute **never prints a matched line or a value**: a raw `grep`/`rg -n` on a secret pattern copies every key it finds into the transcript, so when `~/.zuvo/secret-scan` is missing use `rg -l` (files only) or `rg -n -o -r '$1' <pattern> .` where group 1 is the variable NAME and never the value (the name only)
3. **Confirmed host-disabled with no equivalent** → record `[PRELOAD HOST-DISABLED tools=<names>]`, drop those names from `expected_tools`, route the affected dimensions to Degraded Mode, and recompute the gate so dropped tools count as satisfied.
4. Recompute: if `got` now equals the adjusted `expected_tools` (substitutions + host-disabled drops applied), continue — do NOT abort. Hard-abort only on a residual *unexplained* delta (cause #3, select-string truncation).
5. Print the delta ONCE, compactly (names only, never full tool descriptions): `[CodeSift capability delta] absent=[<names>] substitutions=[<tool>-><sub>, ...]`. Downstream phases, gates, and sub-agent dispatch inputs reuse this line verbatim — never re-run discovery for the same missing tools in the same session.

Then issue the three-step preload (bootstrap → reveal → load) as printed by the helper.

After ToolSearch returns, print:

```
[CodeSift preload] stack=<lang>/<framework>/<test_runner>[/monorepo], matched=[<key1>,<key2>,...], tools=<N>
[CodeSift loaded] tools=<N>
```

Both lines must contain a comma-separated `matched=[...]` list — never `manual-selection`, `handpicked`, `manual-set`, `full-set`, or any other non-rule-derived placeholder. Every key in `matched=[...]` must appear in the matching trace above with a cited rule.

### Forbidden preload patterns

These preload behaviors are explicit violations of Step 2.5. If you find yourself doing any of them, stop and run the matching trace algorithm above:

| Pattern | Why it's wrong |
|---------|----------------|
| `groups=manual-selection` (or `full-set`, `handpicked`, `manual-set`) | Bypasses the by_stack matching rules — defeats stack-aware preload entirely |
| Picking tools without citing a rule (`#1` language, `#2` framework, ..., `#7` filesystem) | Cannot be reproduced or audited; another agent re-running the same project would get a different preload |
| Citing a `matched=` key that is not in the calling skill's `by_stack` map (e.g. claiming `vitest` matched when only `jest:[]` exists) | Hallucinated match — the trace is fiction. Every key in `matched=[...]` MUST be a literal key from the skill's `codesift_tools.by_stack` |
| Skipping `react`/`prisma`/`hono`/etc. groups when the dep manifest contains the matching key | Rule #4 violation — workspace deps in monorepos must be scanned |
| Loading only some tools from a matched group (e.g. matching `sql` but loading only `sql_audit`, not the other 4 tools in the group) | The group is the unit of matching — partial-group loads are silent dropouts. Either match the key and load ALL its tools, or don't match it. |
| Skipping `sql`/`prisma` groups when filesystem evidence holds (.sql files, schema.prisma) | Rule #7 violation — filesystem-implies-toolchain |
| Skipping monorepo workspace deps scan when `stack.monorepo === true` | Rule #4 sub-clause violation — `apps/*` and `packages/*` package.json files are deps sources too. Common failure: `react` lives only in `apps/designer/package.json` but the orchestrator only scanned the root manifest. |
| Issuing more than the cap of `ToolSearch` calls (default 1, escape valve allows 2) without a phase-boundary justification | Mid-run discovery without planning is the failure mode the cap exists to prevent |
| Printing `tools=<N>` where N is smaller than `always.length + sum(matched_groups.length)` | Math mismatch — silently dropped tools that the manifest required. The math validation gate above catches this. |

Each of the above is detectable from the printed trace alone — that's why the trace is mandatory. A skill that can produce `[CodeSift preload]` with the explicit `matched=[...]` list and `[CodeSift matching trace]` with cited rules has demonstrably followed Step 2.5. A skill that only prints `tools=23, groups=manual-selection` has not.

### Worked example

Calling skill `code-audit` has manifest with `always` = 17 tools and `by_stack` = 13 groups.

Project is Next.js + React + Prisma + PostgreSQL + Vitest (TypeScript):
- `analyze_project` returns `language=typescript, framework=nextjs, test_runner=vitest`
- `package.json` deps include: `react`, `next`, `@prisma/client`, `pg`
- Matched groups: `typescript` (language), `nextjs` (framework), `react` (deps), `prisma` (deps), `postgres` (pg driver)
- Final preload: 17 always + 1 typescript + 2 nextjs + 3 react + 1 prisma + 1 postgres = **25 tools**
- Skipped: nestjs, astro, hono, javascript, python, django, fastapi, php, yii, sql (~16 tools)

Project is Django + Celery + pytest + PostgreSQL:
- `analyze_project` returns `language=python, framework=django, test_runner=pytest`
- `pyproject.toml` deps include: `django`, `celery`, `pytest`, `psycopg2`
- Matched groups: `python` (language), `django` (framework + deps), `postgres` (psycopg2)
- Final preload: 17 always + 2 python + 3 django + 1 postgres = **23 tools**

### Output format

After preload, mark all loaded tools as `DEFERRED-PRELOADED` in the Tool Availability Block. Print a one-line trace before continuing:

```
[CodeSift preload] stack=<lang>/<framework>/<test_runner>, groups=<N matched>, tools=<N total>
```

**Confirmation signal (REQUIRED).** Immediately AFTER the `ToolSearch(query="select:...")` call returns and the schemas are loaded, print exactly:

```
[CodeSift loaded] tools=<N>
```

This is the "tools are now callable" signal. Without it, downstream agents (and the user) cannot tell whether deferred schemas have arrived — leading to either premature direct calls (`InputValidationError`) or unnecessary waiting. The N here is the count of `mcp__codesift__*` tools now reachable; it should match the `tools=<N total>` from the preload trace above (preload + load are the same operation, two trace lines for two distinct guarantees: "preload requested" → "preload completed").

Source: skills/security-audit retro 2026-05-04 (proposal #5) — auditor was uncertain whether ToolSearch had completed until user manually said "Tool loaded."

### Constraints

- Run preload at most ONCE per session by default — gather all known tool needs into the initial UNION-based `select:` query.
- **Mid-run preload (escape valve):** long-running skills (audits, multi-phase pipelines) may genuinely discover a niche-tool need only at a phase boundary that was not predictable at session start. A second `ToolSearch` is permitted, but only:
  - At a phase boundary (not opportunistically).
  - For tools genuinely required by the upcoming phase (not "just in case").
  - When the missing tool was not available in the calling skill's `codesift_tools` manifest at session start.
  - Hard cap: **2 `ToolSearch` calls per session**. A third indicates a planning gap — surface it as `[CodeSift preload exceeded 2 calls]` rather than silently issuing it.
- If `ToolSearch` itself is unavailable: skip preload and treat CodeSift as unavailable (degraded mode). Do not attempt direct calls — they fail with `InputValidationError`.
- If `analyze_project` fails or returns `status=partial` with all-null stack: do NOT skip `by_stack` matching wholesale. Rules #4 (dep manifest), #5 (DB driver), and #6 (manifest-implies-language) operate directly on filesystem manifests (`package.json`, `composer.json`, `pyproject.toml`, `requirements.txt`, `build.gradle.kts`/`build.gradle`) and remain fully applicable without a stack object. Only rules #1 (language), #2 (framework), and #3 (test_runner) get skipped because they consume `analyze_project.stack.{language,framework,test_runner}` directly. If NO manifest files are readable either (e.g. truly markdown-only repo): preload only `always` tools.
- **Sub-agents do NOT inherit parent's deferred-tool preload state.** Each sub-agent (spawned via the `Agent` tool with a `subagent_type`) runs in its own Claude Code instance with a fresh tool list, populated only from the agent's frontmatter `tools:` array. Whatever the parent skill preloaded via `ToolSearch` in its own session is invisible to the child. Two consequences:
  1. **Agent frontmatter must explicitly list every CodeSift tool the agent needs** (e.g. `tools: [..., mcp__codesift__search_text, mcp__codesift__find_references, ToolSearch]`). Without this, calls fail with `InputValidationError`.
  2. **If those tools arrive deferred** in the agent's own session-start banner (host-dependent), the agent itself must call `ToolSearch(query="select:...")` as its first action. Several zuvo agents already encode this as a "CRITICAL: First action — load CodeSift schemas" preamble. The orchestrator's stack detection from the parent IS lost on the boundary, so an agent that needs stack-aware tools must either (a) re-detect via `analyze_project`, or (b) be granted a static superset in `tools:` covering all stacks the agent operates on.

## Step 3: Tool Usage

See `~/.claude/rules/codesift.md` (loaded into memory every session) for the complete task → tool mapping, hint codes, and ALWAYS/NEVER rules. That file is authoritative. Do not duplicate its content here.

Framework-specific tools (astro_*, nextjs_route_map, analyze_hono_app, trace_middleware_chain) — prefer these over generic search when the project's stack matches.

## Degraded Mode (CodeSift Unavailable)

Fall back to built-ins:

| CodeSift tool | Fallback | What you lose |
|---------------|----------|---------------|
| `search_text` / `search_symbols` | Grep | Nothing significant |
| `search_patterns` | Grep with regex | No built-in pattern library |
| `scan_secrets` | Grep for API keys | ~1100 fewer rules, more false negatives |
| `find_clones` / `analyze_complexity` / `analyze_hotspots` | **Skip** | No duplication/complexity/churn ranking |
| `trace_call_chain` / `trace_route` / `impact_analysis` | Grep + manual tracing | No call graph, slower |
| `find_dead_code` / `find_unused_imports` | Skip or manual grep | No automated detection |
| `analyze_project` | Manual file scanning | No auto-detected stack profile |
| `assemble_context` | Read files manually | Lower coverage, higher token cost |

### When the fallback itself is blocked (hooks active, MCP offline)

The table above assumes Grep/Read are available. On a host with CodeSift's **precheck hooks installed** (`codesift setup claude --hooks`) they may not be: those hooks redirect `Read` on large code files and `grep`/`rg`/`find` in Bash *to CodeSift*. If the MCP server is offline while the hooks stay active, the prescribed fallback is the exact thing the hooks block — CodeSift is unreachable and Grep is refused, so the run deadlocks and agents burn turns retrying both.

Recognize it by the shape: a CodeSift call fails/times out **and** a Grep or Bash `grep`/`rg` comes back with a hook message telling you to use CodeSift instead. When that happens, use the substitutions the hooks never intercept:

| Blocked | Use instead |
|---------|-------------|
| `Grep` / Bash `grep`/`rg` | `python3 -c` with `re` over the target files, or `git grep` scoped to a path |
| `Read` on a large file | bounded `Read` with `offset`+`limit` (always permitted), paged |
| `find` / file discovery | `git ls-files <glob>` |
| diff-scoped search | `git diff <range> -- <path>` piped into `python3 -c` |

Record the affected rows as `HOOKS-BLOCKED (<fallback used>)` in the Tool Availability block (that status string is in the vocabulary below) so the report shows *why* the analysis is degraded. Do not retry the blocked tool more than once, and never conclude "the codebase has no matches" from a hook-refused search — that is a blocked call, not a result.

### Text-Stub Languages

When `get_extractor_versions()` shows the project's language as text-stub only (kotlin, swift, dart, scala, php), **do NOT call** symbol-based tools — they return empty silently: `search_symbols`, `get_file_outline`, `get_symbol`, `find_references`, `trace_call_chain`.

These still work on text-stub languages: `search_text`, `get_file_tree`, `scan_secrets`, `analyze_project`.

**PHP specifically:** check `get_extractor_versions()` before symbol tools. If text-stub, fall back to `search_text`/Grep for Yii2/Laravel patterns like `::find()`, `->all()`, `->batch()`, `->with()`, `Yii::$app->cache`, `TagDependency`, `DbTarget`.

### Degraded-Mode Banner + Decision Gate (REQUIRED — silent degrade is FORBIDDEN)

A one-line "degraded mode" note is too easy to miss — whole refactor/audit sweeps have
run `codesift: unavailable` and quietly fallen back to grep, weakening every result with
nobody noticing. So the FIRST time CodeSift is found unavailable in a session, print this
banner **verbatim** (full width, impossible to miss) BEFORE any analysis work:

```
╔════════════════════════════════════════════════════════════════════════╗
║  ⚠   CODESIFT UNAVAILABLE  —  analysis would run DEGRADED               ║
╠════════════════════════════════════════════════════════════════════════╣
║  mcp__codesift__* tools are not loaded in this session.                 ║
║  Fallback = grep + Read only. You LOSE:                                 ║
║    • symbol & call-graph tracing (find_references, trace_call_chain)    ║
║    • complexity / hotspot / clone ranking (analyze_complexity, ...)     ║
║    • ~1100 secret-scan rules (scan_secrets)                             ║
║    • stack-aware tool preload + impact_analysis / blast-radius          ║
║  For refactor / audit / review this MATERIALLY weakens the result.      ║
╚════════════════════════════════════════════════════════════════════════╝
```

Then **STOP and ask the user** (exactly one question — "co dalej?"):

```
Co dalej? (CodeSift niedostępny)
  1) Kontynuuj w trybie degraded (grep/Read fallback) — wynik słabszy
  2) Zatrzymaj — naprawię CodeSift (uruchom MCP / index_folder), potem retry
  3) Przerwij skill
```

Wait for the answer before running ANY analysis.

- **Choice 1 (continue degraded):** record `[DEGRADED: CodeSift unavailable — user chose continue]`, use the Degraded Mode fallback table above, carry `codesift: unavailable` into the retro.
- **Choice 2 (fix it):** stop cleanly. Tell the user how to recover — start the codesift MCP server, or run `index_status()` / `index_folder(path=<root>)`, or re-open the session so the MCP re-attaches — then re-run the skill. Do NOT proceed.
- **Choice 3 (abort):** stop the skill, make no changes.

**Non-interactive override** (batch mode, `--auto`, an active `no-pause-protocol`, or CI):
a blocking question would hang an autonomous run. In those modes, still print the banner,
then auto-select choice 1, log `[DEGRADED: CodeSift unavailable — auto-continue (non-interactive)]`,
and carry `codesift: unavailable` into the retro so the degraded run stays auditable.
**The banner is NEVER skipped — not even non-interactively.**

Print the banner once per session; after the decision is recorded, do not repeat it.

## Tool Availability Block (REQUIRED in audit reports)

Audit skills MUST emit this block at the top of their report (after the audit title, before findings). Copy the template; replace status values. This is what makes degraded runs auditable after the fact.

```markdown
## Tool Availability

| Tool / Index       | Status                            | Used For   |
|--------------------|-----------------------------------|------------|
| CodeSift index     | OK (N files / N symbols)          | <dim list> |
| analyze_complexity | OK                                | <dim list> |
| analyze_hotspots   | OK                                | <dim list> |
| scan_secrets       | OK                                | <dim list> |
```

**Status vocabulary** (use exactly these strings — downstream grep-based gates depend on them):

- `OK` — tool ran, returned non-empty result
- `OK (N files / N symbols)` — index status with counts
- `DEFERRED-PRELOADED` — was deferred at session start, preloaded via ToolSearch (Step 2.5)
- `NOT INDEXED` — index missing at session start; ran `index_folder` to recover
- `TRANSPORT-CLOSED` — MCP transport died mid-run; switched to native fallback
- `EMPTY-RESULT (<fallback>)` — tool returned empty on a non-empty repo (anomaly); used `<fallback>`
- `UNAVAILABLE` — CodeSift MCP not present in tool list at all
- `call-failed(timeout) (<fallback>: <result>)`, `call-failed(permission) (…)`, `call-failed(unsupported-scope) (…)`,
  `not_analyzed(<language>) (…)` — see "A scan that failed or did not cover the target is never clean"
- `HOOKS-BLOCKED (<fallback>)` — CodeSift unreachable AND its precheck hooks refused the native fallback (Grep/Read/find); used `<fallback>` per "When the fallback itself is blocked"

### External CLI tools (madge, jscpd, radon, depcruise…) — availability is MEASURED, never assumed

The vocabulary above describes **CodeSift MCP tools only**: `UNAVAILABLE` means the MCP server is
absent from the tool list. It says nothing about a command-line tool, and borrowing it for one
produces a confident false statement.

That happened on 2026-09-05 in an architecture review of tgm-survey-platform, which reported
`madge / jscpd | UNAVAILABLE | Not installed in this checkout; native substitutes used`. Both were
one command away — the skill's own step names `npx madge` — and `npx madge --version` answers
`8.0.0`, `npx jscpd --version` answers `cpd 5.0.11`, in that very checkout. Two of the review's
dimensions fell back to a "lexical approximation, not AST analysis" for no reason at all.

**Rules:**

- **A tool is UNAVAILABLE only after you ran it and it failed.** Absence from `PATH`, from
  `package.json`, or from `node_modules` is NOT evidence — `npx` fetches on demand. Record the
  status from the invocation's exit code and error text, never from a lookup.
- **Use `npx --yes <tool>`.** Without `--yes`, npx asks for confirmation before fetching a package
  it has not cached; in a non-interactive agent shell that prompt is either a stall or an error,
  and it reads exactly like "the tool is missing".
- **This needs no install consent.** `npx` runs the package from its own cache and writes nothing
  into the project — no `package.json` entry, no lockfile change. The DD-3 consent gate exists for
  installs that MUTATE the project (`skills/mutation-test/SKILL.md` §0.1c); it does not apply here,
  so do not invent one and skip the tool for lack of permission.
- **Honour an explicit policy, and name it as the reason.** With `--no-install` or
  `ZUVO_NO_INSTALL=1`, skip the fetch and report `SKIPPED-NO-INSTALL (policy)` — which is a
  decision, not a capability claim.

Statuses for CLI tools, in addition to `OK`:

- `FETCH-FAILED (<first line of the error>)` — `npx --yes` was run and could not obtain the tool
  (offline, blocked registry, resolution error). Quote the error; "not installed" is not one.
- `RAN-FAILED (<exit code>)` — the tool was obtained and crashed on this repo.
- `SKIPPED-NO-INSTALL (policy)` — a `--no-install` / `ZUVO_NO_INSTALL` run.

A native substitute may stand in for any of those three, and the row must say so — but a substitute
chosen without an invocation is a downgrade of the audit reported as a property of the machine.

**One status per row.** Do NOT concatenate values with `|` inside a cell — that breaks downstream grep parsing of acceptance gates. If a tool was unavailable for one dimension and `OK` for another, emit two separate rows scoped by dimension:

```markdown
| analyze_hotspots (SA13)   | EMPTY-RESULT (git fallback used)  | SA13       |
| analyze_hotspots (other)  | OK                                | <dims>     |
```
