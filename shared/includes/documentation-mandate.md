# Documentation Mandate

**Purpose:** Every run that LANDS production code — `execute`, `build`, `refactor`, `ship` — MUST create or update documentation reflecting what changed. A 20-task feature merging with zero docs is a defect, not a default. This closes the recurring failure where the pipeline finishes, the retro/curate steps run, but no human-readable doc ever appears.

**Why a mandate and not prose:** the doc step was always *implied* (knowledge-curate, release-docs exist) but never *enforced*, so under time pressure it is silently skipped — the same drift pattern as the telemetry/review/no-pause gaps. This include makes documentation a **completion-gate item + a Final Summary section**: skipping it is a visible, deliberate, gated decision, never a silent omission.

---

## What to document (decide by change shape)

Pick the target(s) that match what actually changed — proportional to the change, never zero:

| Change shape | Documentation target |
|--------------|----------------------|
| New user-facing feature / capability | `README` section or a `docs/<feature>.md` page (what it does + how to use it) **+ changelog entry (if the repo has a changelog)** |
| New / changed API endpoint or public contract | API reference (`docs/api*`, OpenAPI, or inline contract doc) **+ changelog entry (if any)** |
| New module / subsystem | Architecture note or onboarding/README update (where it lives, what it owns) |
| Behavior / ops change (feature flag, env var, migration, config) | Runbook + `.env.example` / migration notes; changelog entry (if any) |
| Bugfix only | Changelog entry if the repo has one, else a line in the README or module doc (+ an inline comment if the fix is non-obvious) |

**Minimum floor:** even the smallest change updates some doc: the project's changelog if it has one (or its equivalent — release notes, a "Recent changes" doc section), else the README or the module doc. There is no run that lands code and touches zero docs.

**Never create a changelog the repo does not have.** If the project has no `CHANGELOG.md`, release-notes file or `changelog.d/`, do NOT add one (three live-test runs created `CHANGELOG.md` in a repo that had none, and some owners' repos forbid it in their `CLAUDE.md`): put a one-line entry in the README or the module doc instead and record `changelog: none-in-repo`. A repo's own rule against a changelog wins over this table. The floor is "some doc", not "a changelog".

**One exception, and it is a routing rule, not a waiver: a change on a FEATURE BRANCH does not edit
`CHANGELOG.md`.** `zuvo:ship` Phase 3 forbids it there, because `CHANGELOG.md` is prepended-to and
`VERSION` is one line, so two open PRs conflict by construction and the second to merge declares a
version that is already taken. The entry is still mandatory — it is written where it cannot
collide: a new `changelog.d/<branch-slug>.md` file, which the release step concatenates and
deletes. On the default branch the floor applies literally. Read together with `zuvo:ship` Phase 3;
a run that skips the note entirely satisfies neither document. (This paragraph exists because ship
Phase 1 and this file read as a direct contradiction in a 2026-08-09 field run.)

---

## How to produce it (proportional to size)

- **Substantial change (multi-file feature, new API, new subsystem):** dispatch `zuvo:docs update <target>` (README/API/runbook/onboarding) or `zuvo:release-docs` (diff-driven sync). Do NOT hand-wave — the docs skill reads the actual diff.
- **Small change (1–5 files, bugfix):** edit the relevant doc section inline + add the changelog line if the repo has a changelog. A dispatch is overkill here.
- Write from the ACTUAL change (the diff / the landed tasks), not from intent. Doc that contradicts the code is worse than no doc.

---

## The only valid "no docs" path

If the change genuinely needs no documentation — a pure internal refactor with **no** behavior, API, contract, config, or public-surface change — that is allowed, but it MUST be **declared**, never silently skipped:

```
[DOC: N/A — internal-only, no behavior/API/contract/config change]
```

A bare skip with no `[DOC: ...]` line is the defect. "I'll document it later" is not a valid N/A.

---

## Enforcement (wire into the calling skill)

1. **Completion Gate Check** — add the item:
   `[ ] Documentation created/updated for the landed change (or explicit [DOC: N/A — <reason>])`
   An unchecked box with no declared N/A means the run is INCOMPLETE — loop back and write the doc before emitting the completion block.

2. **Final Summary** — add a `### Documentation` section listing every doc file created/updated (path + one-line what), or the `[DOC: N/A — <reason>]` line. The user reads ONE place to see what was documented.

3. **Proportionality rule:** scale the doc to the change. A 20-task feature → real feature doc + API ref + changelog entry (if the repo has one). A one-line bugfix → one changelog (or README) line. Neither bloat the trivial nor skip the substantial.
