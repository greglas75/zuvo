---
name: typography
description: >
  Audit and normalize typography across an existing application. Use for inconsistent
  font sizes between screens, a shared type scale, migrating components to semantic
  roles, or preventing typography drift in CI. Modes audit, standardize, fix and enforce.
category: Design
codesift_tools:
  always: [analyze_project, index_status, index_folder, index_file, plan_turn, get_file_tree, search_text, search_symbols]
  by_stack:
    react: [trace_component_tree]
---

# zuvo:typography

Apply the project's own type scale consistently. Keep the product's density, hierarchy and
legibility. A shared role has one definition and each renderer consumes it.

## Argument Parsing

| Mode | Scope |
|---|---|
| `audit [path]` | Read-only inventory of current usage, computed differences, prioritized findings and proposed mappings. Default for questions. |
| `standardize [path]` | Establish or reconcile the scale, defaults, framework aliases and contributor guidance. |
| `fix [path]` | Migrate consumers to the established roles and check affected screens. |
| `enforce [path]` | Add an automated guard and exercise its failure and success paths. |
| `--dry-run` | Preview all requested changes without writing project files. |

For an end-to-end standardization request run the four modes in order. Otherwise run
Phase 0, the requested phases and, for changes, Phase 5. With no path, cover every
first-party UI root. For a scoped request keep edits and enforcement inside the requested
scope. Trace shared roles to all consumers. If a change would affect screens outside scope,
report the shared change separately and use existing roles where possible.

Audit and `--dry-run` take precedence over every write step, including setup, CI, test
fixtures, reports and telemetry. Use read-only inspection and existing previews. For
commands that create files use an isolated disposable copy or report the check as unrun.
Return proposed changes in the conversation. Leave the working tree untouched.

## Mandatory File Loading

- [ ] Read repository instructions and the existing typography or design contract, including
  `.interface-design/system.json` or `system.md` when present.
- [ ] Read the active theme, global imports and overrides. Identify the real build, lint and
  browser commands, including required wrappers.
- [ ] Load `../../shared/includes/env-compat.md`, `../../shared/includes/codesift-setup.md`,
  `../../shared/includes/run-logger.md` and `../../shared/includes/retrospective.md` in a Zuvo install.
  In a standalone copy without these helpers, use native tools and report the missing integration.

## Phase 0 — Establish scope

Find UI entry points, shared controls, typography utilities and component-specific styles.
Index CSS shorthand and longhand, CSS-in-JS, template strings, utility variants, SVG labels,
nested token overrides and implicit browser defaults. Separate vendor, generated and historical
files. For native apps inspect the platform text styles and scaling settings.

For `fix` or `enforce`, identify an established role scale first. If none exists and
standardization is outside the request, return the inventory and a proposed mapping.
Do not enforce guessed roles.

## Phase 1 — Audit

Group by meaning before counting sizes. Compare the same heading, table header, cell, tab,
field, button, hint, dialog and metric across routes. Give file and line evidence and separate
source counts from rendered sizes. Check actual computed family, size, weight and line height
after fonts load, including responsive overrides. A successful HTTP response alone does not
establish that the intended view rendered. Mark inaccessible views and missing fixtures.

## Phase 2 — Standardize

Use the approved specification. If absent, propose the smallest role set covering the observed
hierarchy and apply it when authorized. State assumptions. Define sizes, available weights,
leading and family stacks once in the project's native theme. Expose semantic utilities from
those tokens. Keep rem-based spacing independent of text sizing. Document how to select and
change roles in the project's agent and contributor instructions.

## Phase 3 — Fix

Migrate shared primitives first, then feature screens. A 16px dialog title and a 16px table
cell can have different destinations. Check both shorthand resets and cascade order. Preserve
intentional geometry for initials, chart coordinates and measured virtual rows. Align canvas
measurements with the resolved tokens. Keep user font scaling and existing interactions intact.

## Phase 4 — Enforce

Prefer the project's existing parser and lint command. Check CSS, templates and style objects,
including shared constants, arbitrary values, breakpoints, shorthand and token redefinitions.
Permit approved references and inheritance. Avoid matching comments, colors or layout units.
Use narrow, documented exceptions for geometry. Verify a rejected drift example and a permitted
one. Keep the existing lint arguments working. Run the guard against the intended scope
before wiring it into CI. If unrelated violations remain, report them and limit the gate
to the requested scope. Never silently waive violations in changed code.

## Phase 5 — Verify each change

Recheck the affected screens at desktop, tablet and phone widths with realistic data. Inspect
long translations, large totals, zoom, clipping, wrapped labels and keyboard focus.
For supported locales include RTL and CJK samples where applicable. Check a
production build when CSS is generated or purged. Run the project's type-check and relevant
tests. Report outstanding drift, unavailable states and skipped checks explicitly.

## Completion

```text
TYPOGRAPHY COMPLETE
Modes and roots
Role mapping and source of truth
Before and after counts
Screens and viewport coverage
Guard command, results and exceptions
Unverified states and remaining issues
```

### Retrospective (REQUIRED)

For write modes in Zuvo follow `../../shared/includes/retrospective.md`, then append the Run line using
`~/.zuvo/append-runlog` as specified in `../../shared/includes/run-logger.md`. Record the
actual mode and coverage. Skip these writes in audit and dry-run modes.
