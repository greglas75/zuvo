## seo-audit: an auto-detected page profile can no longer turn a critical gate FAIL into N/A

- Phase 0 guesses `CONTENT_PROFILE` from the codebase, and Phase 4.1 then overrode the exempt gates (CG1, CG2, CG4, CG5, CG6 for `app-shell`; CG5 for `docs`) to `N/A`. A wrong guess (a public site that looks like a login shell) therefore hid a blocking FAIL and flipped the overall result to PASS.
  Now `PROFILE_SOURCE` is `flag` only for an explicit `--profile <p>` / `--content-profile <p>` (not `auto`); only then may a gate become `N/A`, and the flag is recorded in the gate evidence and the report header. An auto-detected profile still tunes D9/D10, keeps the raw gate status, and says which `--profile` would exempt the gate.
  `tests/seo-suite/test-seo-audit-skill-contract.sh` pins the rule in the skill, the profile registry and both agents.
