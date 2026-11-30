## evals: answer keys out of fixtures, six oracles corrected, fixture lint

- Removed every gate ID, `PLANTED`, `SAFE:`, `# EXPECT:` and diagnosis comment from fixture contents in 19
  `evals/*.evals.json` corpora. The answer now lives only in `expected_output` and `assertions`, so an eval
  measures auditing, not reading comments.
- Corrected oracles the skill text could not produce: api-audit (D9 presence vs D12 BOLA), container-audit
  (denominators 90/75/78/63 by scanner and compose availability), structure-audit (fixtures large enough for FULL
  mode), dependency-audit (fixtures carry a lockfile; a manifest-only tree is a STOP), seo-audit (canonical is the
  blocking gate, title/description are scored hygiene), performance-audit (request waterfall is D4, an unbounded
  `Promise.all` is a D12 critical), code-audit (parameterised query, no AUTO TIER-D short format).
- New process cases under the #375 verdict rule: a critical gate with fewer than 4 critical findings is FAIL
  (code, container, performance), a missing required tool is INCOMPLETE (db-audit), no lockfile is a STOP
  (dependency-audit).
- New `scripts/lint-eval-fixtures.py` (own test `tests/skill-suite/test-eval-fixture-lint.sh`, also run by
  `scripts/validate-skills.sh`) fails when comment text in a fixture carries an answer key or a prompt points at
  labels. `write-tests` and `debug` corpora are exempt until #419 lands.
