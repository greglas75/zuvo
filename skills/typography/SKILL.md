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

Start with discovery and the audit (Phases 0–1). An end-to-end request continues
through Phases 2–5. For individual modes run their corresponding phase and verify
all changes in Phase 5. With no path, cover all first-party UI roots. For a scoped
request, trace shared roles to all consumers and keep edits and enforcement inside
the requested scope. Do not change a shared default affecting out-of-scope screens.
Report that change separately and use the existing roles locally where possible.

Audit and `--dry-run` prohibit project writes, including setup, CI, test fixtures
and generated reports. Use read-only inspection and existing previews. Run commands
that write files in a disposable copy or report the check as unrun. Put proposed
changes in the response. Store any required Zuvo report outside the project tree.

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
Permit approved references and inheritance only for their mapped roles. Avoid matching comments, colors or layout units.
Use narrow, documented exceptions for geometry. Verify a rejected drift example and a permitted
one. Keep the existing lint arguments working. Run the guard against the intended scope
before wiring it into CI. Leave existing checks in place. If the new guard fails on
existing code, fix it when migration is authorized. Otherwise report the violations
and keep the guard runnable without making it a required CI step until the scope
passes. Never silently waive violations in changed code.

For each unambiguous slot, map its meaning to an approved role. Test a valid
token in the wrong slot as well as a raw size. For example, give a primary
company name the style of a secondary hint. Keep the adjacent hint valid.
Use a disposable copy of the candidate outside the checkout, including
pending guard and UI edits. Require the clean case to pass before injecting
each error. Confirm rejection at that slot, then discard the copy even on
failure. In dry runs preview missing checks without publishing or claiming
they ran. If its approved role is clear
but source analysis cannot follow it, check it in a rendered journey. Leave
ambiguous roles for review. Derive expectations independently of the component.

Record jobs observed on the candidate, including any rendered fallback.
For mandatory enforcement, require each check to reject the negative case
in a suite run by required CI. Report gaps explicitly.
Check path filters, conditions, allowed failures, bypasses and who may edit
the checks. Verify required status on the target branch. Report optional
checks as advisory and inaccessible settings as unknown. Neither proves
merge protection. Mark mandatory enforcement incomplete unless verified.
Obtain authorization before changing repository
protection or publishing a test branch.

## Phase 5 — Verify each change

Wait for the required text in each state before awaiting `document.fonts.ready` within the
test timeout. Verify the intended face and weight on representative
glyphs across scripts, currencies and numerals with browser font inspection. If unavailable, report the face
as unverified and the check as incomplete. Computed family alone
cannot establish that a face rendered. Measure each visible text owner,
including nested links, sort buttons and form controls. Include relevant
pseudo-elements such as `::placeholder`. Compare family, size, weight,
line height and letter spacing for the role at each breakpoint. Use an
browser reference with the contract’s font, expected parent and root sizes, language
and role styles. Let the browser resolve `em` and `rem`. For `normal`
compare computed keywords and rendered geometry using the same text. Check size separately.
A missing font, timeout or missing required observation prevents a passing
verdict. Identify unavailable evidence and mark the run incomplete.

Recheck the affected screens at desktop, tablet and phone widths with realistic data. Inspect
long translations, large totals, zoom, clipping, wrapped labels and keyboard focus.
For supported locales include RTL and CJK samples where applicable. Check a
production build when CSS is generated or purged. Run the project's type-check and relevant
tests. Report outstanding drift, unavailable states and skipped checks explicitly.

## Completion

Use PREVIEW for dry runs. Otherwise use INCOMPLETE for any failed or
unverified requirement and COMPLETE only for a verified requested scope.

```text
TYPOGRAPHY <COMPLETE | INCOMPLETE | PREVIEW>
Required jobs, exceptions and enforcement status
Modes and roots
Role mapping and source of truth
Before and after counts
Screens and viewport coverage
Guard command, results and exceptions
Unverified states and remaining issues
```

### Retrospective (REQUIRED)

In Zuvo follow `../../shared/includes/retrospective.md`, then append the Run line using
`~/.zuvo/append-runlog` as specified in `../../shared/includes/run-logger.md`. Record the
actual mode and coverage. Use the external Zuvo log directory in every mode.
