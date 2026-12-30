# Content-Keyed Review Artifact (pipeline-entry signal)

**Written by `zuvo:review`, `zuvo:build`, and `zuvo:execute` on SUCCESSFUL completion only, by running `~/.zuvo/write-review-artifact.sh` — never by hand (see "Writing the artifact").**
A crashed / aborted / early-exit run writes **nothing** — a failed run must never grant
pipeline coverage (crash-safe by construction).

This artifact is the content-keyed signal the pipeline-entry gates read
(`hooks/lib/pipeline-gate-lib.sh` → `pg_range_reviewed`). The gates ask **"is THIS
range / file-set reviewed?"**, not "did a pipeline run recently" — so the path encodes the
reviewed commit range and the header records the exact files. There is **no whitelist**:
a review of files X never grants coverage to unrelated files Y.

## Path

```
memory/reviews/<base7>..<head7>-<slug>.md
```

- `<base7>` — 7-char SHA (`git rev-parse --short=7`) where the reviewed range starts: the **merge-base with the
  default branch** for a branch review, the named start for an explicit range (`A..B`, `HEAD~N`)
- `<head7>` — 7-char SHA of the last commit **reviewed**: `HEAD` at completion, unless the range ended earlier or
  another session committed during the review (review SKILL "Two ways HEAD moves after a review")
- `<slug>`  — kebab-case feature / scope slug

**Where `memory/reviews/` is.** The checkout's own — also in a linked worktree that keeps no other
`memory/` content; the script creates the directory (keep it git-ignored). The pipeline gate reads a
checkout's own `memory/reviews/` when that exists, else the main checkout's (`pg_reviews_dir`), so once a
worktree has its own, artifacts kept only in the main checkout no longer count there. The proof file
stays in the worktree's own `zuvo/proofs/`, where the gate resolves it.

## Writing the artifact (REQUIRED — run the script, NEVER write the file by hand)

```bash
# The range the review ACTUALLY covered, from its own scope. REVIEWED_FROM / REVIEWED_THROUGH are set for a
# frozen range, a merge or a single commit (that commit's parent .. the commit); unset = plain branch review.
~/.zuvo/write-review-artifact.sh --base "${REVIEWED_FROM:-origin/<default-branch>}" \
    --head "${REVIEWED_THROUGH:-HEAD}" --slug <slug> \
    --proof zuvo/proofs/<slug>-adversarial.txt --verdict PASS      # --proof may repeat
```

The script is the only writer. It computes everything the gate reads: the range
(`merge-base(<BASE>, <head>)..<head>`, full SHAs in `range:`, the 7-char forms in the file name),
`files:` (every path a commit of the range touches, plus the net diff; renames as delete+add — a superset of what the
push gate counts), the `adversarial:` header and a
`generator: write-review-artifact.sh <n>` stamp. It lands in the checkout's own `memory/reviews/`, then lints
itself with `review-artifact-sync.sh --check` and archives the pair.

**It refuses (exit 1, nothing written) unless** every cited proof:
- is repo-relative, exists, and is a record `adversarial-review.sh` wrote — the full header (`artifact_kind`,
  `created_at`, `status`, `mode`, `providers_used`, `provider_count`, `input_truncated=false`, `count_method`,
  `review_input_oid`) closed
  by `---`; a `REVIEW BY:` line in a review's body, or in a hand-typed file, counts for nothing;
- holds `REVIEW BY:` lines from at least 2 distinct providers, each named in that record's `providers_used`
  (`--allow-single-provider` accepts one provider only when the driver itself wrote a `single_provider_note=`);
- is not a blind-audit record and is not truncated (the gate refuses both too);
- covers the head's content: every file of the range has, at head, a blob listed in a proof's `reviewed_blob=` lines —
  the driver rebuilds these from the patch it actually sent to the providers (deleted, submodule, empty and
  content-unchanged files need none). A changed binary the gate counts as production (a PDF, an archive, a program)
  is refused: no reviewer can see it. Any other changed binary (an image, a font, audio, video) is left out of
  `files:` and named in `not-reviewed:`. A renamed or copied file
  needs its content reviewed too — git's rename form carries none, so pipe `git diff --no-renames <base> <head>` into
  the driver. A file edited after the review, or left out of the reviewed diff, is refused:
  re-run `adversarial-review.sh --diff <base> --artifact <proof>` on the current head. The id is per file, so it
  cannot prove every earlier hunk of a file was shown: review from the range's base, not from the last commit.

`--verdict` takes the verdicts of a review that COMPLETED (`APPROVE|CONDITIONAL|CHANGES|MUST-FIX-FOUND|RECOMMENDED-FOUND|PASS`);
a review with findings is a completed review and its artifact says so. The gate reads range, files and proof, never the verdict. A failed,
BLOCKED or INCOMPLETE run writes no artifact at all.

**Hand-writing the file is forbidden** — Write/Edit tool, heredoc, `printf >`, `cp` of another artifact. A typed
artifact looks exactly like a real one, which is the failure the script exists to close (PR #441 and #442: sub-agents
wrote the file themselves). `review-artifact-sync.sh --check` prints a WARN for an artifact that has no `generator:`
stamp (older artifacts still grant coverage; the stamp is not a gate). When the script refuses, fix the cause it names
and run it again; do not edit the output, the proof or the script's checks to get past it. `ZUVO_ALLOW_ADHOC=1` and `--no-verify` are no way around a refusal either: each needs the owner's explicit consent for that one push.

The same header, field by field, is described next so a reader can verify the output; it is not a template to type.
**The one hand-written form** is the PROVISIONAL artifact (see "Provisional form"): it names `range: <base>..WORKTREE`, so it
grants no coverage by construction, and the script cannot produce it because it requires committed content. Commit the work and
run the script for the real artifact.

## Machine-readable header (the FIRST lines of the file)

```
<!-- zuvo-review -->
generator: write-review-artifact.sh 1   # stamped by the script; --check warns when it is absent
range: <base_sha>..<head_sha>
files: path/one.ts, path/two.ts        # union of reviewed production files (or `*` = whole range)
not-reviewed: logo.png                  # only when present: changed binaries the gate does not count (media, or any under docs/, tests/…)
adversarial: zuvo/proofs/<slug>-adversarial.txt   # REQUIRED (see Proof-of-work) — real cross-model run
verdict: APPROVE|CONDITIONAL|CHANGES|MUST-FIX-FOUND|RECOMMENDED-FOUND|PASS   # review: table in review/SKILL.md "Verdict values"
-->
```

## Archiving (automatic on Claude Code; a REQUIRED step everywhere else)

The artifact and its proof are BOTH gitignored and per-checkout, so a review run inside a worktree
loses its evidence the moment that worktree is removed — and then no sync can recover it. Measured
2026-09-18 on tgm-survey-platform: 158 artifacts pointed at a missing proof, and a search across
243 checkouts and 3811 proof filenames recovered **3**. The other 155 reviews happened and their
evidence is gone.

On Claude Code this is handled for you: the PostToolUse hook `zuvo-archive-review-artifact.sh`
fires on the write itself and copies the pair to `${ZUVO_HOME:-~/.zuvo}/review-archive/<repo>/`, outside every
checkout. Each proof is stored under `proofs/<artifact-stem>/<repo-relative path>`, so two proofs
that share a basename do not collide, and `adv-proof:` and comma-listed proofs are archived too.
**On any host without that hook run it (`write-review-artifact.sh` already does, because a script run from Bash never triggers the hook):**

```bash
~/.zuvo/review-artifact-sync.sh --archive . --slug "<artifact filename without .md>"
~/.zuvo/review-artifact-sync.sh --restore .        # when a header points at a proof that is missing here
```

Do not treat this as optional bookkeeping. An artifact whose proof is gone grants **no coverage**
— it is indistinguishable from a review that never ran, and that is how 44% of one repo's 881
artifacts ended up dead weight.

**The three header bugs that make a real review invisible to the gate.** Each one produces a push
BLOCKED on files that WERE reviewed, and each is a seconds-long fix — never a reason to re-review
or to reach for `ZUVO_ALLOW_ADHOC=1`. Lint them with `~/.zuvo/review-artifact-sync.sh --check` (it applies the push gate's own verdict, so it fails
whenever the gate would refuse the artifact):

1. **`files:` separated by spaces.** The parser splits on **commas only** (it cannot split on
   spaces: a path may contain one). A space-separated list parses as a single impossible filename
   and matches nothing, so every file in it reads as unreviewed.
2. **Missing `<!-- zuvo-review -->` marker.** An unmarked file is ignored outright — the headers
   below are never even read.
3. **The artifact travelled without its proof.** Coverage is this `.md` AND every
   `zuvo/proofs/…` file its `adversarial:` header cites. All are per-checkout and gitignored, so
   a review run in a worktree leaves the main checkout seeing nothing. Move them together with
   `~/.zuvo/review-artifact-sync.sh` — copying only the `.md` fails proof-of-work instead, which
   reads as "the review never happened" (diagnosed that way twice before the helper existed).

Coverage is per file and per CONTENT, not per commit range: a file is covered iff it is in a
`files:` set AND its blob at that artifact's reviewed head equals its blob now. That is why
per-task reviews legitimately cover a large later push — and why "these artifacts cover per-task
ranges, not this push" is a misreading of the gate, not a finding about it. Full triage table:
`docs/pipeline.md` → "BLOCKED at push — triage before you choose".

- `range:` — the full (non-abbreviated) `<base>..<head>` the review covered.
- `files:` — comma-separated reviewed **production** files, OR a single `*` meaning the whole range.
- `adversarial:` — path (repo-relative) to the adversarial run's saved output. **Required for any
  artifact written on/after 2026-07-23** — see Proof-of-work below. It may cite several proofs:
  repeat the line (`adv-proof:` is an alias) or give a comma list. Only the header block holding
  the first such line is read, at most 16 refs / 64 comma items / 4096 characters, and prose instead
  of a path is refused. Exceeding a cap refuses the artifact (`too-many-refs`); the list is never
  truncated. **Every cited proof must pass.**
- `verdict:` — the review/build/execute outcome.

## Proof-of-work (REQUIRED for coverage — content-key alone is not enough)

The content-key proves an artifact is **fresh** (its reviewed content is what is shipped), NOT
that a review **happened**. A fabricated artifact — `range: <base>..HEAD`, `files: *`, the
marker, and zero actual review — passes the content-key trivially, because its head *is* the
push head so every blob matches itself. This was demonstrated and done in the field. So the
artifact must also cite a real cross-model adversarial run, the most expensive thing to fake
here (it shells out to external provider CLIs).

**How to satisfy it (the skill already runs adversarial — just SAVE the output):**

```bash
# When you run the mandatory adversarial pass, save it with --artifact:
git diff <range> | ~/.zuvo/adversarial-review --multi --mode code --artifact "zuvo/proofs/<slug>-adversarial.txt"
# then put that path in the header:
#   adversarial: zuvo/proofs/<slug>-adversarial.txt
```

`hooks/lib/pipeline-gate-lib.sh :: pg_artifact_proven` (a wrapper over `pg_artifact_proof_verdict`,
which prints a verdict and reason per proof) verifies, for any artifact newer than
`PG_REVIEW_PROOF_CUTOFF` (2026-07-23T00:00:00Z), that each cited proof (every cited proof must pass)
**resolves inside the repo** (no `..` traversal, no absolute path) and holds **≥2 `REVIEW BY:` provider lines** (a
genuine multi-model run). A genuine single-provider machine still produces a file with **one**
`REVIEW BY:` line plus a single-provider note — that is accepted too. The bare literal
`single_provider_only` with **no file** is NOT accepted: that was a "type the magic words"
shortcut. An artifact that fails this does not grant coverage, exactly as if it had no marker.

**Honest limits (this is a guardrail, not a security boundary — extends B-gate-6).**
- The referenced file is still agent-writable, so coverage is not *unforgeable* — this only
  raises the cost of a fake from one text edit to fabricating a convincing multi-provider
  transcript (an overtly dishonest act).
- Enforced **forward-only**: every artifact already on disk predates the cutoff and is
  grandfathered, so rollout false-blocks nobody (measured: 0 proofless post-cutoff artifacts
  back unpushed work).
- Grandfathering keys on the artifact **file mtime**, which does not survive `git clone`. In
  repos that COMMIT their review artifacts (memory/reviews tracked), a fresh clone stamps every
  file with "now" → legacy artifacts look post-cutoff. On CI this is handled — the CI entry
  script sets `PG_PROOF_OPTIONAL=1`, degrading an absent proof to the content-key backstop
  (proof files are gitignored and absent server-side anyway; **the proof-of-work is a LOCAL
  anti-fabrication layer, CI stays content-key as before**). A local fresh clone of such a repo
  is the one residual false-block; the escape is a fresh review or `ZUVO_ALLOW_ADHOC=1`.
- `touch -t` backdating a new artifact under the cutoff evades it — filesystem forgery, the same
  category this layer never claimed to defend against.

**Coverage is content-keyed by file CONTENT (blob), not by commit range.** A change is covered
iff EVERY changed production file's CURRENT content was reviewed by some artifact: file `F`
(current blob `B`) is covered by artifact `A` iff `F` is in `A`'s `files:` set (or `files: *`)
AND `F`'s blob at `A`'s reviewed head (the `<head>` of its `range:`) equals `B`. Consequences:
- **"review already ran in the producing pipeline"** (`write-tests`/`build`/`execute`/`review`
  all write this artifact on success) → the file's content is already reviewed → **no
  redundant standalone review** is demanded.
- **multi-agent shared branch:** a push passes iff EVERY file in it was reviewed by SOME
  pipeline — regardless of which agent authored which commit. A contaminated `merge-base..HEAD`
  range does NOT force re-reviewing other agents' already-reviewed work.
- **no permanent whitelist:** re-editing a reviewed file changes its blob, so the old artifact
  (different content) no longer covers it — a fresh review is required.
- **the incident still caught:** a genuinely freelanced file (raw `Edit`/`Write`, no pipeline)
  has unreviewed content → not covered → blocked.

After the header, the normal human-readable report body follows.

## Who READS it — the gates, and `zuvo:ship`'s review scoping

For a long time the artifact had exactly one reader: the pipeline-entry gates, asking a yes/no
question at push time (`pg_range_reviewed`). `zuvo:ship` Phase 2 is the second reader, and it asks a
different question — *which* files still need review — via `pg_uncovered_files` in the same library (callable from a shell
as `~/.zuvo/pg-uncovered-files "<base>..<head>"`).

This matters because ship was the largest duplicated cost in the pipeline. Ship *wrote* an artifact
and *diagnosed* artifacts when the push gate blocked, but never *consulted* one when deciding review
depth: it scaled purely on `DIFF_LOC` over the whole range, so a release made minutes after a
`zuvo:refactor` re-ran `review-light` + `zuvo:review` (TIER 2/3) + a `--multi` adversarial pass over
content that already had all three, plus its own proof. Measured on a 2026-08-16 session: four full
pipelines over one set of changes.

The rule ship applies:

| `pg_uncovered_files` result | Ship's review |
|-----------------------------|---------------|
| rc 0, empty | `reused` — no reviewer runs; the covering artifacts are printed per file as evidence |
| rc 0, non-empty | scoped to those files only (`partial:<n>-files`) |
| rc 2 (could not compute) | full depth over the whole range |
| rc 3 (no production files) | full depth over the whole range |

Three properties make this a scoping decision rather than an escape hatch, and all three are
load-bearing:

- **It is derived, not declared.** There is no `zuvo:ship` flag that expresses reuse. The only way
  to reach the `reused` row is to genuinely hold the reviewed content, because the answer comes
  from comparing blobs on disk.
- **Empty output is ambiguous, so ship reads the CODE.** rc 2 (a missing library, an unresolvable
  range) prints nothing, exactly like "all covered". Collapsing them would turn an infrastructure
  failure into a skipped review — which is why `pg_uncovered_files` signals through the exit status
  and never through emptiness alone.
- **The reader can invalidate its own coverage.** Any fix ship applies after measuring changes that
  file's blob and drops its coverage. Ship re-computes after its fix steps; a file the run edited
  can never be reported `reused`.

What ship does NOT reuse, and never will: the secret scan (unconditional on every path), the full
test suite and build on the final HEAD, base freshness against the target branch, the push-gate
preflight, CI, and the merge. Those are integration checks about *this* release, not statements
about file content, so no artifact can stand in for them.

**Worktrees make this the failure case to get right.** The artifact and its proof are a per-checkout
PAIR (see below), and the canonical shape of the problem is a refactor run in a worktree followed by
a ship — precisely the case the reuse path exists for. If ship treated an absent pair as "never
reviewed", it would fall back to a full review in exactly the scenario that motivated the feature.
So ship attempts `~/.zuvo/review-artifact-sync.sh --from <other checkout> --to <here>` across the
repo's other worktrees and re-computes once before accepting any file as uncovered.

## The artifact and its proof are a PAIR (worktrees / multiple checkouts)

Coverage is TWO files: the `memory/reviews/*.md` artifact AND the proof file its
`adversarial:` header references. Both are per-checkout (`zuvo/proofs/` is
gitignored even where `memory/reviews/` is tracked). Consequences, learned from
a real incident (2026-07-31 — six worktree-pipeline refactors read as "never
reviewed" because their pairs lived only in the worktrees):

- **A pipeline running in a worktree writes the pair to the MAIN checkout too**
  (worktree-safe protocol) — a pair that exists only in a disposable worktree
  dies with it.
- **Never copy the `.md` alone** between checkouts: without its proof the gate
  rejects the artifact whole, which looks identical to "review never happened".
  Move pairs with `~/.zuvo/review-artifact-sync.sh --from <src> --to <dst>`.
  **Use the `~/.zuvo/` path, not `scripts/…`** — the repo-relative form resolves only inside
  zuvo-plugin itself, so in the repo you are actually shipping the remediation command a blocked
  push prints does not exist. `install.sh` puts the helper in `~/.zuvo/` alongside
  `adversarial-review` for exactly that reason (Codex/Cursor/Antigravity builds get their own
  absolute copies under `~/.codex/scripts/`, `~/.cursor/scripts/`, `~/.gemini/antigravity/scripts/`).
- **After writing an artifact, lint it:** `~/.zuvo/review-artifact-sync.sh
  --check` catches the malformed headers the gate otherwise skips silently —
  missing `<!-- zuvo-review -->` marker, space-separated `files:` (the parser
  splits on commas ONLY) — and gives the gate's verdict on every cited proof
  (missing, truncated, blind-audit, weak, prose).
- When a push is blocked, the gate prints a per-file reason
  (`pg_explain_uncovered`): proof-missing, stale-content, marker-missing, and
  no-artifact each have a DIFFERENT fix — only the last one means re-review.

## Provisional form (reviewed edits not yet committed)

When a run completes its review while the reviewed **production edits are still uncommitted**
(no-commit session, "I'll commit later"), the normal form is a lie waiting to happen: `HEAD`
does not contain the reviewed blobs, so the artifact either fails the content-key silently or
tempts a fabricated range. Write the PROVISIONAL form instead — honest, machine-checkable, and
deliberately **coverage-inert** until upgraded:

```
memory/reviews/<base7>..worktree-<slug>.md
```

```
<!-- zuvo-review -->
status: PROVISIONAL
range: <base_sha>..WORKTREE
files: path/one.ts, path/two.ts
blobs: path/one.ts=<git hash-object of the WORKING-TREE file>, path/two.ts=<...>
adversarial: zuvo/proofs/<slug>-adversarial.txt
verdict: APPROVE|CHANGES|...
-->
```

- `blobs:` — `git hash-object <path>` of each reviewed working-tree file at review time.
  This is what was actually reviewed, recorded in the same currency (blob SHA) the gates use.
- A PROVISIONAL artifact **grants no pipeline coverage** — by construction: its `range:` head
  is not a commit, so `pg_range_reviewed` never matches it. That is intended, not a bug.
  Gates parse only the headers they know; the extra lines are ignored.

**Upgrade (after the edits are committed):** run `~/.zuvo/write-review-artifact.sh` for the committed range (it refuses
a proof that does not cover each file's blob at head), then delete the PROVISIONAL file. A refusal means a file changed AFTER the
review or was never sent to it; a fresh review is required, never a silent upgrade. An abandoned PROVISIONAL
artifact expires harmlessly (it never granted anything).

## When each skill writes it

| Skill | When | Notes |
|-------|------|-------|
| `zuvo:review` | Report Persistence (Phase 3), on completion | Already writes a `memory/reviews/` report — this just standardizes the header + content-keyed name. |
| `zuvo:build`  | Phase 4, **only after** verify + acceptance pass | Skip on any FAIL/BLOCKED. |
| `zuvo:execute`| Phase Final-2, **only after** the aggregate review passes | Skip on BLOCKED/abort. |
| `zuvo:ship` | After the release review passes, before the push | Scopes itself with `pg_uncovered_files`, so its artifact covers only what still needed review. |
| `zuvo:write-tests` | After the per-file pipeline completes (inventory → write → gate → verify → audit) | Lists the production file under test plus the test file written for it. |

**This table is the writer set, and it is checked against the tree, not remembered.** It listed
`zuvo:refactor` until 2026-09-18 — a skill whose SKILL.md references neither this include nor
`memory/reviews/` — while omitting `ship` and `write-tests`, which both do. Nothing broke, because
the archive hook matches on the PATH rather than on a skill name; the cost was that the SSOT and
the hook citing it as its rationale named two different, non-overlapping sets. Verify with:

```bash
for f in skills/*/SKILL.md; do grep -lq -e review-artifact.md -e 'memory/reviews/' "$f" && basename "$(dirname "$f")"; done
```
