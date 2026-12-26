## Push gate: a file put back to its original content needs no review

- `pg_changed_production` on an un-pushed range skips a path whose content and mode at the tip equal
  what every boundary commit (the remote's side) already holds: the push changes nothing there, yet the
  gate demanded a review (rdesigner #23829). A mode change, another branch's pushed edit undone here and
  any git error keep the path.
- `pg_changed_lines` follows the same set, so a completely reverted file counts 0 lines instead of its churn;
  a partly reverted one still counts every edit.
