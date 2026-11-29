## security-audit: one score whose caps move the grade, and no raw secret in any fallback

- Scoring: one S1-S15 formula with one denominator (N/A dimensions leave both sums). A confirmed CRITICAL
  finding or a tripped critical gate caps the score at 39, which is the CRITICAL band (a confirmed HIGH caps at 59, AT RISK: a confirmed exploitable HIGH must not read as NEEDS ATTENTION); the old "cap at 40"
  landed in AT RISK, so a cap never produced CRITICAL. The parallel Static Posture formula (Base 100 minus
  penalties) is gone: Static Posture is the final score, Runtime Exploitability is a display-only view.
  Five worked examples pin the arithmetic (`tests/skill-suite/test-security-score-model.sh` recomputes them).
- Redaction: new `~/.zuvo/secret-scan` helper reports location, rule and name with at most the first 4
  characters and the length of a value, never the matched line. `security-audit`, `pentest`, `code-audit` and
  the shared `codesift-setup.md` fallback for a missing `scan_secrets` point at it, and the bare
  `rg -n "password..."` forms are replaced by `rg -l` / `rg -o -r '$1'` forms with an explicit path.
  `tests/skill-suite/test-secret-fallback-redaction.sh` plants fake secrets and fails if any raw value is printed.
- `pentest` grade: any CRITICAL finding is grade `FAIL`, matching its verdict (the cap at 40 alone left grade D).
- Two new `security-audit` evals: a confirmed CRITICAL caps the grade, and the no-scanner fallback prints no secret.
