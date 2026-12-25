## verify-audit: valid reports are no longer rejected, and four vacuous or borrowed passes are closed

- Citable now: dot paths (`.github/workflows/ci.yml:2`), root files (`Dockerfile:44`, `Makefile:3`) and
  route segments (`app/(shop)/[slug]/page.tsx:12`). A path inside a URL and a malformed range are not citations.
- Not read as findings: a list item whose id another finding defines (roadmap, summary, prose), items under
  DROPPED / DISCARDED / REJECTED and untagged items under QUESTIONS, and gate scores (`Q11=0(…)`, `CQ8=1`,
  `Q1–Q25`). Each skipped item is printed as a NOTE. An id that no finding defines is still a finding.
- Now verified, previously passed with zero findings: `- **R-1 [MUST-FIX]** …`, `### **R-1** [MUST-FIX] …`,
  `R-1 [MUST-FIX, FIXED] …`.
- A finding no longer borrows a citation from the section after it, and every citation on its `File:` line
  must resolve.
- When the report's metadata names the audited commit (`Audited commit:`, a `Commit` row, `range: a..b`),
  citations and `Verified-against` are checked there instead of against whatever the checkout has out. If HEAD
  already contains that commit, the cited file must be unchanged since. A commit that no branch or tag
  contains, or a tree described as dirty, falls back to the checkout.
- A heading such as `### CQ8: no timeout on outbound call` is a finding. It is a score only with a verdict
  (`CQ8=1`, `CQ8 PASS`), without a title, or as a scorecard range (`Q1–Q25 evaluation`).
