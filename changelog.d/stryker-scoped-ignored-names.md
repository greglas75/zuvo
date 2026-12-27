## stryker-scoped-config runs on the farm in repos that ignore `.stryker-scoped-*`

The run files are then named `zuvo-mutation-<tag>.*` so `rt` ships them; `run_command` removes them and
`cleanup_command` does it after an `rt` run. TypeScript 7 is also detected from `package.json` when
nothing is installed yet.
