## `zuvo:review` and friends write the push-gate artifact with a script, not by hand

- New `scripts/write-review-artifact.sh` (installed as `~/.zuvo/write-review-artifact.sh`) is the only writer of
  `memory/reviews/<base7>..<head7>-<slug>.md`: `--base <ref> --head <ref> --slug <slug> --proof <path>
  [--verdict V]`. It computes the range, `files:` (every path a commit of the
  range touches, as the push gate counts) and `adversarial:` from git and the proof, writes into the checkout's own
  `memory/reviews/` (also in a linked worktree), stamps
  `generator: write-review-artifact.sh 1`, lints the result with `review-artifact-sync.sh --check` and archives the
  pair. It refuses (nothing written) for a missing proof, fewer than 2 distinct providers, a proof that is not
  `adversarial-review.sh` output (REVIEW BY lines typed by hand or in a review body), a truncated or blind-audit
  record, a proof whose `reviewed_blob=` ids do not cover the head's content, a changed
  binary, and a verdict of a run that did not complete. Before this, the skills said
  "persist the artifact" with no executable way to do it, and sub-agents wrote the file by hand (PR #441, #442).
- `review-artifact-sync.sh --check` warns (never fails) about an artifact without the `generator:` stamp.
- `skills/review`, `build`, `execute`, `write-tests`, `refactor` and `shared/includes/review-artifact.md` now run the
  script and forbid hand-writing the artifact.
