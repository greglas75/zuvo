# Skills Reference

Zuvo includes 59 skills organized into 13 categories. Each skill is invoked via the Skill tool with the `zuvo:` namespace prefix (e.g., `zuvo:review`). The skill router auto-matches your intent, so explicit invocation is optional.

---

## Pipeline Skills

These enforce a strict sequence for non-trivial features. See [pipeline.md](pipeline.md) for the full flow.

| Skill | Description | When to use |
|-------|-------------|-------------|
| `zuvo:brainstorm` | Explores codebase, researches the problem space, and produces an approved design spec. 3 parallel agents (Code Explorer, Domain Researcher, Business Analyst) followed by collaborative design dialogue. Spec includes per-component failure mode analysis with cost-benefit decisions, ship/success acceptance criteria split, validation methodology, rollback strategy, and backward compatibility. Spec Reviewer validates 14 checkpoints (C1-C12 including C7b failure modes and C8b success criteria traceability). | New feature touching 5+ files, unclear scope, needs design decisions |
| `zuvo:plan` | Decomposes an approved spec into ordered TDD tasks. 3 sequential agents (Architect, Tech Lead, QA Engineer) plus Team Lead synthesis. | After brainstorm produces a spec |
| `zuvo:execute` | Implements a plan task by task with TDD cycle and dual-review gates (spec compliance + quality). | After plan produces a task list |
| `zuvo:worktree` | Isolates work in a git worktree, created as a sibling `../<repo>-worktrees/` so nested checkouts never pollute indexers. CREATE sets one up; FINISH wraps up with merge/PR/cleanup options; PRUNE reclaims merged worktrees and migrates nested ones out. | Branch isolation before executing a plan, finishing worktree work, or cleaning up accumulated worktrees |
| `zuvo:receive-review` | Processes code review feedback with a 6-step protocol: understand, verify against code, decide fix-or-pushback, implement. | When you receive PR review comments |

---

## Core Skills

Scoped task execution for common development work.

| Skill | Description | When to use | Key flags |
|-------|-------------|-------------|-----------|
| `zuvo:build` | Scoped feature development (1-5 files). Runs blast radius and duplication analysis in parallel, then TDD implementation with CQ/Q quality gates. | Small feature with clear scope | `--auto` (skip plan approval), `--auto-commit` |
| `zuvo:review` | Structured code review with parallel audit agents, deployment risk scoring (LOW/MED/HIGH/CRIT), confidence-scored triage, and auto-fix. Closed-loop mode dispatches zuvo:build for MUST-FIX findings. | After coding, before push | Scope: `staged`, `HEAD~N`, `[path]`, `[commit range]`. Modes: `fix`, `blocking`, `auto-fix`, `tag`, `batch` |
| `zuvo:refactor` | ETAP workflow (Evaluate, Test, Act, Prove) with resumable CONTRACT and batch processing. | Extracting, splitting, moving, renaming, simplifying code | Modes: `full`, `batch <file>`. Flags: `plan-only`, `no-commit`, `continue` |
| `zuvo:refactor-radar` | Immutable git discovery (ΣCC × sqrt(fix + 1) × K), evidence-backed family hypotheses and temporary availability. Default DISCOVER saves raw JSON and a Markdown report without changing product code; G1–G5 validation separates raw rank from execution priority. Explicit REGISTER binds an approved queue to source and evidence; test LOC is never coverage. | Deciding WHAT to refactor; test-debt triage; validated batch preparation | `[path]`, `--top N`, `--validate N`, `--mode refactor\|tests`, `--ref`, `--scope`, `--cutoff`, `--json`, `--no-save`, `--register --decisions --queue`, `--history`, `--record-snapshot`, `--engine builtin\|codesift`, `--no-remote`, `--dry-run` |
| `zuvo:debug` | Five-phase bug investigation: reproduce, narrow, diagnose, fix, verify. Produces structured report with root cause analysis and regression test. | Any bug, error, or unexpected behavior | `--regression` (git bisect) |

---

## Audit Skills -- Code and Testing

| Skill | Description | When to use | Key flags |
|-------|-------------|-------------|-----------|
| `zuvo:code-audit` | Batch audit against CQ1-CQ40 gates and CAP1-CAP29 anti-patterns. Tiered output (A/B/C/D) with evidence-backed scoring. | Periodic health check, before releases, after adding many files | `all`, `[path]`, `[file]`, `--deep`, `--quick`, `--services`, `--controllers` |
| `zuvo:test-audit` | Batch audit against Q1-Q25 gates and AP1-AP32 anti-patterns. Flags orphan tests, phantom mocks, input echo assertions, weak matchers, tests worth removing, and untested behaviours with the defect a test would catch. | After mass test writing, when test quality is uncertain | `all`, `[path]`, `[file]`, `--deep`, `--quick`, `--include-e2e`, `--details` |
| `zuvo:api-audit` | API endpoint integrity across 10 dimensions (D1-D10): validation, payloads, pagination, errors, caching, auth, rate limiting, docs. | Before releases, after adding endpoints | `full`, `[path]`, `--static` |
| `zuvo:security-audit` | OWASP Top 10 + OWASP LLM Top 10, auth/authz, secrets, injection, multi-tenant isolation, AI/LLM security (S15: prompt injection, MCP, RAG poisoning, cost control), infrastructure. Sentry 3-tier confidence model. 15 dimensions (S1-S15). | Before releases, after auth/payment/AI changes, quarterly | `[path]`, `full`, `--live-url <url>`, `--static`, `--quick`, `--persist-backlog` |
| `zuvo:pentest` | Hybrid white-box + black-box penetration testing (PT1-PT7). Source-to-sink tracing with optional runtime exploit verification. | After security-audit flags issues, before releases, CMS testing | `[path]`, `--url <url>`, `--from-audit <dir>`, `--cms <type>`, `--quick`, `--verify-live` |

---

## Audit Skills -- Infrastructure

| Skill | Description | When to use | Key flags |
|-------|-------------|-------------|-----------|
| `zuvo:performance-audit` | Full-stack performance across 12 dimensions: rendering, bundles, assets, API, algorithms, memory, DB, caching, Web Vitals, runtime, concurrency. | Before releases, after heavy features, when users report slowness | `full`, `[path]`, `[file]`, `--frontend`, `--backend`, `--db`, `--bundle` |
| `zuvo:db-audit` | Database performance and safety across 13 dimensions (DB1-DB13). 70+ checks including migration deployment safety (DB13: destructive ops, lock duration, rollback plans, backward compatibility). Code-level for all ORMs, optional live analysis via PostgreSQL/MySQL. | After schema changes, before optimizing queries, before deploying migrations | `full`, `[path]`, `[file]`, `--schema`, `--queries`, `--connections`, `--live <conn>` |
| `zuvo:dependency-audit` | Dependency health and coupling across 11 dimensions for Node.js/TypeScript and PHP (Composer): supply chain, freshness, dead deps, licenses, bundle weight (Node only), circular deps, architecture violations. | Before releases, when adding major dependencies | `full`, `[path]`, `--supply-chain`, `--coupling`, `--dead`, `--bundle`, `--lock-in` |
| `zuvo:ci-audit` | CI/CD pipeline optimization across 10 dimensions (CI1-CI10): caching, parallelism, secrets, action pinning, Docker, test integration. Primary: GitHub Actions. | After changing CI workflows, when pipelines are slow | `full`, `[path]`, `--speed-only`, `--security-only` |
| `zuvo:env-audit` | Environment config across 8 dimensions (ENV1-ENV8): completeness, unused vars, validation, secret exposure, parity, type safety. | After adding env vars, before deploy, config-related debugging | `full`, `[path]`, `--secrets-only`, `--parity` |
| `zuvo:infra-audit` | Server and infrastructure security across 12 dimensions (IS1-IS12): SSH hardening, network exposure, container security, data-layer access, secret redaction. Multi-host fleet audit with internal+external vantage via SOCKS proxy, parallel analyst agents, and deterministic CVE evidence gate. | Before production deployments, quarterly infra reviews, after server provisioning | `[hosts.yaml]`, `--host user@addr`, `--quick`, `--dimensions <list>`, `--no-install`, `--dry-run`, `--resume <dir>`, `--proxy <url>`, `--external direct`, `--skip-external`, `--deep-scan`, `--confirm-targets` |
| `zuvo:container-audit` | Static Docker/container security audit across 6 dimensions (K1-K6): base image pinning, privilege/runtime hardening, secrets baked into layers, image minimalism, CVE scan (Trivy/Grype), and compose/orchestration hardening. Static-first (zero Docker/network, CI-safe); K5 uses Trivy/Grype when present else degrades to N/A. Reserved K7-K10 (Kubernetes) behind `--k8s`. Distinct from infra-audit (live host daemon) and ci-audit (build speed). | Before shipping a Dockerized service, after editing a Dockerfile/compose, pre-deploy | `[path]`, `--static`, `--scan`, `--dockerfile <p>`, `--compose <p>`, `--quick`, `--k8s`, `--persist-backlog` |

---

## Audit Skills -- Structure and SEO

| Skill | Description | When to use | Key flags |
|-------|-------------|-------------|-----------|
| `zuvo:structure-audit` | Codebase organization across 13 dimensions (SA1-SA13), JS/TS, Python and PHP: naming, depth, colocation, file size, dead code, complexity, duplication, hotspots. Tool-driven with CodeSift primary and CLI fallbacks. | When codebase feels messy, before major restructuring | `full`, `[path]`, `--naming`, `--size`, `--dead-code`, `--duplication`, `--hotspots`, `--quick`, `--fix` |
| `zuvo:seo-audit` | SEO/GEO audit across 13 dimensions with 6 critical gates. 74 checks across 13 dimensions on meta tags, structured data, AI crawlers, content, performance. Framework-aware. | Before launches, when SEO ranking drops | `full`, `[path]`, `--live-url <url>`, `--quick`, `--content-only`, `--geo`, `--persist-backlog` |
| `zuvo:seo-fix` | Apply SEO audit fixes with 3-tier safety model (SAFE/MODERATE/DANGEROUS). Reads audit JSON, applies framework-specific templates. | After seo-audit, to auto-fix findings | `--auto`, `--all`, `--dry-run`, `--fix-type`, `--finding` |
| `zuvo:content-audit` | Content file quality audit across 8 dimensions (CC1-CC8): encoding artifacts (NBSP, mojibake), markdown syntax, CMS migration artifacts, frontmatter, images, links, completeness, typography. Language-agnostic. | After CMS migration, content quality check, broken link detection | `[path]`, `--live-url <url>`, `--quick`, `--content-path <dir>`, `--lang <code>`, `--check-external`, `--persist-backlog` |
| `zuvo:content-fix` | Apply content audit fixes with 2-tier safety model (SAFE/MODERATE). Strips encoding artifacts, fixes broken markdown, removes CMS debris. | After content-audit, to auto-fix findings | `--auto`, `--dry-run`, `--fix-type`, `--finding` |
| `zuvo:write-article` | Write articles from scratch using a 6-phase pipeline: STORM-inspired research (3 parallel agents), multi-perspective outline, section-by-section drafting with research grounding, adaptive anti-slop enforcement, adversarial review, SEO with BlogPosting schema. Site-aware output with frontmatter auto-detection. | Writing blog posts, marketing content, technical articles | `<topic>`, `--lang`, `--tone`, `--length`, `--site-dir`, `--format`, `--keyword`, `--audience`, `--batch-mode` |
| `zuvo:content-expand` | Expand and optimize existing articles. Researches the topic, adds missing sections, deepens thin content, applies write-article quality pipeline (anti-slop, BLUF, humanization, multi-schema). Auto-discovers internal links from site collection. | Expanding thin articles, adding depth, improving existing content | `[file]`, `--dry-run`, `--lang`, `--tone`, `--site-dir`, `--domain`, `--skip-research`, `--light` |
| `zuvo:content-migration` | CMS-to-SSG content parity check. Compares old CMS page with new SSG page element-by-element via Playwright DOM extraction. Identifies missing headings, paragraphs, images, CTAs. Optionally fixes gaps in local .md files. | After CMS migration, content parity verification | `--old <url>`, `--new <url>`, `--fix`, `--source-file <path>` |
| `zuvo:architecture` | Three modes: review existing architecture (A1-A9), create ADRs, or design new systems. Uses CodeSift for module discovery and dependency mapping. | Architecture health check, documenting decisions, system design | `--mode review [path]`, `--mode adr`, `--mode design` |
| `zuvo:geo-audit` | GEO readiness audit across 12 dimensions, AI citation signals, schema graph, llms.txt. | Before launches, when AI search visibility is a concern, after SEO audit | `[path]`, `full`, `--live-url <url>`, `--quick`, `--persist-backlog` |
| `zuvo:geo-fix` | Apply GEO audit fixes — schema, robots.txt, canonical, sitemap, freshness. Reads audit JSON, applies fixes with safety tiers. | After geo-audit, to auto-fix GEO findings | `--auto`, `--all`, `--dry-run`, `--fix-type`, `--finding` |

---

## Design Skills

| Skill | Description | When to use | Key flags |
|-------|-------------|-------------|-----------|
| `zuvo:design` | Intent-first UI design with traceable decisions. Persists design system in `.interface-design/`. Domain exploration, component construction with checkpoints, craft validation. | Creating new UI, building design systems | `init`, `[component]`, `improve [path]`, `extract [path]`, `status`, `--quick`, `--dry-run` |
| `zuvo:design-review` | UI/UX consistency audit with DX1-DX20 checklist. Code-based + optional visual audit via chrome-devtools + WCAG accessibility via axe-core. DAP1-DAP12 anti-patterns. | After adding UI views, when UI feels inconsistent | `[path]`, `visual`, `--fix-critical`, `--dry-run`, `--max-files`, `--quick`, `loop` |
| `zuvo:typography` | Align role-based font sizes, weights and line heights across screens and guard them in CI. | Normalize an existing UI or prevent new local font sizes | `audit`, `standardize`, `fix`, `enforce`, `[path]`, `--dry-run` |
| `zuvo:ui-design-team` | Multi-agent UI review with 4 specialists: UX Researcher, Visual Designer, i18n/Multilingual QA, Accessibility/Performance Auditor. Lead Designer synthesizes into prioritized fixes. | Comprehensive UI review from multiple perspectives | `[file/path]`, `--screenshot`, `--mobile`, `--fix` |

---

## Testing Skills

| Skill | Description | When to use | Key flags |
|-------|-------------|-------------|-----------|
| `zuvo:write-tests` | Write tests for existing production code. Scans coverage gaps, classifies code types (11 categories), selects patterns per type, enforces Q1-Q25 gates. | Existing code lacking tests | `[path]`, `auto` (discover and loop), `--dry-run` |
| `zuvo:fix-tests` | Batch repair of systematic test anti-patterns (Jest/Vitest and PHPUnit/Pest/Codeception). Targets one pattern at a time across all matching files with production context. | Same anti-pattern across many test files | `--triage`, `--pattern [ID] [path]`, `--dry-run`, `--bundle-gates` |
| `zuvo:write-e2e` | Generate Playwright E2E tests from codebase analysis. Discovers routes, scores flows by criticality, generates .spec.ts with page objects and quality gates. | Web apps needing browser-level test coverage | `[path]`, `--live`, `--auto`, `--flows`, `--max-flows N`, `--dry-run` |
| `zuvo:tests-performance` | Test suite speed audit (Vitest, Jest, pytest, PHPUnit, Pest, Codeception). Measures baseline, audits runner config (TP1-TP17), identifies slow tests, ranks fixes by impact. | When test suite feels slow, after adding many tests | `full`, `baseline`, `verify`, `--no-run`, `--path <dir>` |
| `zuvo:mutation-test` | Mutation testing on two engines: the project's NATIVE runner (StrykerJS / Infection / mutmut / PIT / cargo-mutants) when configured — installed on explicit consent when not — plus an LLM engine for the classes native mutators cannot express (error paths, state, async, security guards). Fixes the surviving gaps in-run and emits the cross-tool stryker-mutator.io report schema. | After writing tests, to verify they actually catch bugs. When test-audit shows phantom mocks or weak assertions. When Q21 needs a real, reproducible score. | `[path]`, `full`, `--max N`, `--category SECURITY`, `--runner auto\|native\|llm\|hybrid`, `--break N`, `--no-install`, `--dry-run`, `--quick` |

---

## Audit Skills -- Accessibility

| Skill | Description | When to use | Key flags |
|-------|-------------|-------------|-----------|
| `zuvo:a11y-audit` | Dedicated WCAG 2.2 AA/AAA accessibility audit across 10 dimensions (A1-A10): semantic HTML, keyboard navigation, ARIA patterns, color/contrast, forms, images/media, responsive/zoom, motion, reading/content, legal compliance. Critical gates on keyboard (A2) and contrast (A4). | Before launches, when accessibility complaints arise, ADA/EAA compliance check, periodic health check | `[path]`, `full`, `--live-url <url>`, `--quick`, `--fix`, `--standard AA\|AAA`, `--legal ada\|eaa\|508` |
| `zuvo:benchmark` | Multi-provider AI coding benchmark with meta-judge quality scoring. Dispatches a task to all available providers (Claude, Codex, Gemini, Cursor-Agent) in parallel, scores responses on completeness/accuracy/actionability/no-hallucinations (0–20 composite), and generates a quality/speed/cost leaderboard. Corpus mode runs fixed OrderService + useSearchProducts tasks for apples-to-apples comparison across runs. Measures adversarial impact and self-eval bias. | Comparing provider quality, measuring adversarial impact, tracking model changes over time, evaluating which model to use for a project | `--mode corpus`, `--with-tests`, `--with-adversarial`, `--with-static-checks`, `--compare [id1] [id2]`, `--provider P`, `--show-costs` |

---

## Release Skills

| Skill | Description | When to use | Key flags |
|-------|-------------|-------------|-----------|
| `zuvo:ship` | Pre-merge release pipeline with auto-scaled review by diff size. Tests, version bump, changelog, tag, push or PR. | Code is ready to ship | `--full`, `--no-bump`, `--dry-run`, `patch`/`minor`/`major` |
| `zuvo:deploy` | Platform-aware deployment with health check and rollback. Detects Vercel, Fly, Netlify, Railway, GHA. | After ship, ready for production | `--url`, `--skip-ci-wait`, `--skip-health`, `#<number>` |
| `zuvo:canary` | Post-deploy monitoring with browser or HTTP mode. Configurable duration and interval. | After deploy, to verify production health | `--duration`, `--interval`, `--quick`, `--max-errors` |
| `zuvo:release-docs` | Diff-driven documentation sync. Delegates to zuvo:docs for changelog and staleness fixing. | After shipping, to keep docs current | `--dry-run`, `<range>` |
| `zuvo:retro` | Engineering retrospective from git metrics. Deployment frequency, lead time, churn, backlog health. | Periodically, or after a release cycle | `--since`, `--path`, `<range>` |

---

## Utility Skills

| Skill | Description | When to use | Key flags |
|-------|-------------|-------------|-----------|
| `zuvo:backlog` | Manage tech debt backlog. Supports add, list, fix, wontfix, delete, prioritize, and suggest. Used by audit and review skills to persist findings. Three grooming modes decide whether an entry is still TRUE and act on the answer: `verify` (a verdict plus a resolvable evidence line for every entry, never a sample; `--fleet` is read-only), `groom` (the dispositions those verdicts license — refuses on partial verification, delegates every closure), `doc` (the ranked working document under `zuvo/reports/`, refuses below full coverage unless `--partial`). | Viewing or managing accumulated tech debt; deciding what in it is still real | `list [category]`, `add [desc]`, `fix B-{N}`, `wontfix B-{N}`, `stats`, `prioritize`, `suggest`, `verify [--fleet]`, `groom [--dry-run]`, `doc [--partial]` |
| `zuvo:docs` | Write and update documentation from actual codebase analysis. README, API reference, runbook, onboarding guide, changelog. Update mode patches stale sections. | After building features, when docs are outdated | `readme [path]`, `api [path]`, `runbook [topic]`, `onboarding`, `update [file]`, `changelog [range]` |
| `zuvo:profile-session` | Attributes a session's wall-clock time to categories from the agent transcript's own timestamps: tests/build, sub-agent dispatch, adversarial review, model thinking, stalls, user-away. Ranks the biggest gaps and names the command behind each. Reads Claude Code session JSONL and Codex rollout JSONL. | "Why was that session so slow?" — before cutting anything for speed | `[transcript]`, `--last [N]`, `--skill <name>`, `--since <iso>`, `--compare <a> <b>`, `--json` |
| `zuvo:presentation` | Generate PowerPoint (PPTX) presentations using python-pptx. Consistent theming, speaker notes, visual variety. | Creating slide decks | `[topic]`, `from [file]`, `--slides N`, `--theme dark\|light\|corporate`, `--outline-only` |
| `zuvo:incident` | Incident response and postmortem generation from git/deploy context. Builds timeline, identifies suspect commits, assesses impact, generates structured postmortem with action items and comms templates. | When something breaks in production, after outages, post-incident review | `[description]`, `--since [time]`, `--service [name]`, `--sev [1-4]`, `--revert`, `--comms`, `--dry-run` |
| `zuvo:using-zuvo` | Meta-skill router, always loaded at session start. Routes user intent to the correct skill. | Automatic -- you never invoke this directly |
| `zuvo:context-audit` | Context health monitoring. Analyzes include loading trends from context-metrics.log, audits CLAUDE.md/rules/settings for bloat, scores setup health. | Periodic context health check, when context feels bloated, before/after adding rules or includes | `trend` (default), `--full`, `--baseline`, `--since N` |
| `zuvo:skill-eval` | Behavioral evaluator for zuvo skills. Runs a skill against its `evals/<skill>.evals.json` corpus in isolated executor sub-agents, grades each run transcript against the corpus assertions with an injection-hardened grader, and writes a per-assertion report to `zuvo/reports/`. Dev-only. | Measuring whether a skill's instructions produce correct behavior; comparing an old vs new skill version | `[skill-name]`, `--compare <ref>`, `--all-evals`, `--dry-run` |

---

## Skill count by category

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
| **Total** | **59** | |

## Shared Infrastructure

| Include | Purpose |
|---------|---------|
| `knowledge-prime.md` | Load project knowledge (patterns, gotchas, decisions) before work. Auto-primed at session start + per-skill |
| `knowledge-curate.md` | Extract and persist learnings after work. JSONL schema with timesSurfaced, confidence, provenance |
| `session-state.md` | Resume after context compaction/crashes. execution-state.md + project-context.md + active-plan.md |
| `severity-vocabulary.md` | Canonical mapping across all skill severity vocabularies (S1-S4) |
| `adversarial-loop.md` | Cross-model adversarial review with evidence enforcement (auto-downgrade without file:line) |
| `adversarial-loop-docs.md` | Same for document artifacts (specs, plans, audit reports) |
| `quality-gates.md` | CQ1-CQ40 + Q1-Q25 gate definitions, scoring, evidence format |
| `env-compat.md` | Multi-platform dispatch (Claude Code, Codex, Cursor, Antigravity, Kimi Code) |
| `banned-vocabulary.md` | Modular banned-vocabulary loader with shared core plus 32 language files (25 European + AR/ID/JA/KO/TH/VI/ZH) and tone-dependent thresholds |
| `prose-quality-registry.md` | PQ1-PQ18 content quality checks — readability, engagement, SEO, structure, authority, anti-slop |
| `article-output-schema.md` | JSON output contract for write-article; content-expand reuses it for its JSON report (its before/after scores and voice delta are report-level fields not yet in the schema — unification tracked in backlog) |

## Skill `codesift_tools` manifest

Every skill that uses CodeSift MCP declares its tool needs in YAML frontmatter so the orchestrator (`shared/includes/codesift-setup.md` Step 2.5) can issue ONE deterministic `ToolSearch` preload sized to the skill + the project's actual stack. This replaces a legacy 6-tool fallback that ignored both skill scope and detected framework.

### Shape

```yaml
codesift_tools:
  always:                       # tools every invocation needs
    - analyze_project           # stack detection (used by orchestrator)
    - index_status
    - plan_turn
    - search_text
    - ...skill-specific...      # e.g. review_diff, trace_route, scan_secrets
  by_stack:                     # per-language / per-framework groups
    typescript: [get_type_info]
    python: [python_audit, analyze_async_correctness]
    php: [php_project_audit, php_security_scan]
    kotlin: [...10 tools...]
    nextjs: [framework_audit, nextjs_route_map]
    astro: [astro_audit, astro_actions_audit, astro_hydration_audit]
    hono: [analyze_hono_app, audit_hono_security]
    react: [react_quickstart, analyze_hooks, analyze_renders]
    django: [analyze_django_settings, effective_django_view_security, taint_trace]
    prisma: [analyze_prisma_schema]
    postgres: [migration_lint]
    # acknowledgment placeholders (key matches but contributes 0 tools):
    express: []
    fastify: []
    jest: []
    drizzle: []
    javascript: []
    # ... etc
```

### Matching rules (codesift-setup.md Step 2.5)

For each key in `codesift_tools.by_stack`, include its tool group if ANY of:

1. Key equals `analyze_project.stack.language` (`typescript`, `python`, `php`, `kotlin`, ...)
2. Key equals `analyze_project.stack.framework` (`nextjs`, `astro`, `nestjs`, `hono`, `react`, ...)
3. Key equals `analyze_project.stack.test_runner` (`jest`, ...)
4. Key appears in dep manifest (`package.json` / `composer.json` / `pyproject.toml`). Monorepo (`stack.monorepo === true`) — scan all workspace package.json files.
5. Key matches a database driver in deps (postgres: `pg`, `psycopg2`, `@prisma/adapter-pg`, ...)
6. **Manifest-implies-language guard:** presence of `composer.json` → match `php`; presence of `pyproject.toml` / `requirements.txt` → match `python`; presence of `build.gradle.kts` / `build.gradle` → match `kotlin`. This handles hybrid projects (Yii+React, Django+React) and pure-language libraries where `analyze_project` may misclassify or fail.

Final preload = UNION of `always` + every matched `by_stack` group, issued as ONE `ToolSearch(query="select:mcp__codesift__a,mcp__codesift__b,...")` call before Step 3.

### Audit-specific extensions

Some skills override the standard group with extra tools where the audit is deeper in that direction:

| Skill | Extension |
|-------|-----------|
| `api-audit` | `hono` +6 (extract_api_contract, extract_response_types, trace_rpc_types, trace_middleware_chain, find_dead_hono_routes, visualize_hono_routes) |
| `db-audit` | `django` +1 (get_model_graph) |
| `dependency-audit` | `python` +1 (analyze_python_deps) |
| `structure-audit` | `hono` +1 (detect_hono_modules) |
| `seo-audit` / `seo-fix` / `geo-audit` / `geo-fix` | `nextjs` +1 (nextjs_metadata_audit) |
| `design-review` / `ui-design-team` / `a11y-audit` / `write-e2e` / `design` | `react` +1 (trace_component_tree) |
| `refactor` | `always` +rename_symbol (cross-file) |

### Sub-agents

Sub-agents (spawned via `Agent` tool) do **not** inherit the parent's preload state — each runs in its own Claude Code instance with a fresh tool list populated from the agent's own frontmatter `tools:` array. An agent that needs CodeSift tools must list them explicitly in `tools:` and (if those arrive deferred in the agent's session-start banner) call `ToolSearch` as its first action.

## Security detection coverage (v2 vuln classes) — 2026-06-10

pentest + security-audit now share a vuln-class registry covering 11 new classes
(XXE, prototype-pollution, ReDoS, GraphQL introspection/depth, LDAP injection,
insecure deserialization, mass-assignment, SSJI, JWT-weak, DOM-XSS), Java/Spring +
Kotlin/Ktor stack profiles, GraphQL/serverless source models, real scanners
(gitleaks history, SCA via osv-scanner, IaC via checkov/tfsec/trivy/dockle),
cross-skill finding reconciliation, coverage-gate parity (IC-2 surface / IC-5 class),
and a `--strict-v2` flag (no-op since 1.5.0: v2 classes always count at full weight).
Proven by tests/security-corpus/ (14 fixtures, scorer + smoke benchmark).
Spec/plan: docs/specs/2026-06-10-security-detection-coverage-{spec,plan}.md.
