## test-audit: the SHORT (AUTO TIER-D) format no longer claims a critical-gate result it never scored

- The SHORT format scores no Q yet its `Critical gate:` line read `[each of Q7 Q11 Q13 Q15 Q17 that is 0 ...; or "none"]`, so an AUTO TIER-D file reported "none" for gates nobody evaluated, against `audit-postamble.md` section 1 row 1 (a gate trips on evidence). The line is now `Critical gate: not evaluated (SHORT)`, with an optional list of a gate seen at 0; it is never `none` or PASS. The run-line section says such a file trips nothing and certifies nothing.
  `tests/skill-suite/test-test-audit-subprocess-dispatch.sh` pins the wording in the batch prompt and the skill.
