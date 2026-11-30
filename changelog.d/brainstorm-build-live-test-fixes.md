## brainstorm and build: the defects a live test of both skills turned up

Live test 2026-11-30 (Sonnet 5.5, Codex Sol, Gemini Hydrogen on a small TypeScript fixture; report in
`audits/2026-11-21-audit-skills/live-test-brainstorm-build.md`).

- **build: a hotspot needs history.** Below 50 commits in 90 days the signal is `n/a (history too short)`;
  above it a file needs the top 10, 5+ commits and 3x the median, and a bulk/initial commit never counts.
  A one-commit repo had promoted LIGHT builds to STANDARD and DEEP (one run timed out).
- **build: pre-existing defects outside the changed lines go to the backlog, not into the diff.** The old
  "fix it now if the file is already open" contradicted the scope fence. CQ scoring covers changed lines
  only; a repo with no linter scores CQ40 N/A (same text as the sibling write-tests/debug PR).
- **build: test volume is a binding stop** (`[TEST-VOLUME]`, 3.4b): above 1.5x test/source the build merges
  tests into table rows and deletes tests with no nameable bug BEFORE the commit. `test-contract.md` no
  longer asks for a test on each side of every branch. LIGHT builds get one adversarial pass.
- **No invented changelog or knowledge base** (`documentation-mandate.md`, build 4.7): a repo with none gets
  none; the note goes in the README or the module doc. `.zuvo/project-profile.json` moves under `zuvo/`.
- **Non-interactive hosts never end a turn on the plan or on "dispatching".** Auditors and the test-audit run
  inline when dispatch is unavailable; `env-compat.md` states that Antigravity may or may not dispatch.
- **build: review range base is `BUILD_BASE`** (the merge-base is HEAD on the default branch); one proof
  report per build; the LIGHT plan has an AP line; commit style follows the repo.
- **brainstorm:** a vague async request picks ONE concern a single build run can implement; adversarial
  WARNINGs asking for out-of-request behaviour go to Out of Scope; the rollback section no longer forces a
  kill switch; the spec is committed alone; run-line VERDICT/TIER and `adversarial_review` values are
  defined; spec filename date is UTC; the model warning prints once.
- **`append-runlog` rejects a duration in the TIER column** (`35min`).
