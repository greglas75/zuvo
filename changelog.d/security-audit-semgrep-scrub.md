## security-audit: the semgrep scrub drops every field that copies matched source

- The Phase 2.1 scrub removed only `extra.lines`. Semgrep also copies matched text into `extra.fixed_lines` and
  `extra.fix` (autofix), `extra.metavars.*.abstract_content` (what a metavariable bound to), the propagated
  constant and `extra.dataflow_trace`, so a secret reached `semgrep.json`, the report and the transcript.
  The scrub is now `~/.zuvo/semgrep-scrub` (installed with the other zuvo-home helpers): it drops all of them,
  keeps rule id, path and positions, and writes nothing on input it cannot parse.
  `tests/skill-suite/test-semgrep-scrub-redaction.sh` plants a fake secret in each field and fails if it survives.
