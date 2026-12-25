## `zuvo:review`: rules that contradicted the skill's own tooling

- HEAD is checked before merging results and before persistence. When another session commits meanwhile,
  `Verified-against:` names the current HEAD, while the artifact and the tags end at the last reviewed commit.
- New scope `merge <sha>` reviews what a merge itself decided. `reviewed/*` tags name only commits this run
  reviewed in full, never the ones a merge brought in.
- An adversarial CRITICAL leaves MUST-FIX only through a disproof (quoted code or an executed probe).
  Re-scorer dissent is displayed and changes nothing.
- A run that writes a content-keyed artifact always makes a `--multi` pass, also at TIER 0 and for
  comment-only diffs.
- One table says what to run and record when a CodeSift tool is absent, times out, is denied or leaves files
  unanalysed; a failed call is never written as 0.
- Writes the user forbade are listed as `NOT PERSISTED (user constraint: "<quote>")`.
