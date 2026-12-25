## adversarial-review on macOS shortens large deleted files again, and verdicts record faster

- The pass that leaves out content no chunk can hold failed on every Mac: macOS `/usr/bin/awk` rejects a
  comparison among `printf` arguments without parentheses (#450). When the pass fails for any reason, the
  proof and the `--json` result now say so (`input_unsplittable`), not only stderr.
- `--record-disposition` drops unrelated ledger rows with one fixed-string `grep`, matches the whole batch in one
  scan and starts no process per verdict. What it accepts and refuses is unchanged.
