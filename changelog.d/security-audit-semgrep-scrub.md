## security-audit: the semgrep scrub drops every field that copies matched source

- The Phase 2.1 scrub removed only `extra.lines`. Semgrep also copies matched text into `extra.fixed_lines` and
  `extra.fix` (autofix), `extra.metavars.*.abstract_content` (what a metavariable bound to), the propagated
  constant and `extra.dataflow_trace`, so a secret reached `semgrep.json`, the report and the transcript.
  The scrub is now `~/.zuvo/semgrep-scrub` (installed with the other zuvo-home helpers): it is an allowlist (rule id, path,
  positions, severity, metadata, the message with bound values redacted), so a field semgrep adds later is dropped, not leaked,
  and it writes nothing on input it cannot parse. The pipeline runs under `pipefail`, so a failed semgrep leaves no file.
  `tests/skill-suite/test-semgrep-scrub-redaction.sh` plants a fake secret in each field and fails if it survives.
