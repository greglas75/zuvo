## tests: a green run no longer ends red in its own summary

- `tests/run-all.sh` cut its "slowest children" list with `head`, which closed the pipe while `sort` was still
  writing. With `pipefail` the run then ended with exit 141 after every suite had passed, at random (135 of 400
  replays with 242 suites), and stopped the release. `awk` now reads the whole list.
