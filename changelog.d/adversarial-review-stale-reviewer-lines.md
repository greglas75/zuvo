## adversarial-review: a reused --artifact path no longer keeps an old pass's REVIEW BY lines

- When an `--artifact` path was reused and the new input was too small to review (`REVIEW SKIPPED: below-min-words`, exit 5), the skip record was appended below the previous run's `REVIEW BY:` lines. The push gate counts `REVIEW BY:` anywhere in the file, so proof of the OLD content stayed valid for the new content.
  The skip now starts a fresh artifact at that path and moves the old file to `<path>.superseded-<utc>.<pid>.<n>` (gate-invisible, evidence kept; when the move fails it is copied aside and the path truncated, never deleted), also under `--append-artifact`.
  `tests/adversarial/test-short-report-context.sh` (SR.7, SR.7b) fails on the old behaviour.
