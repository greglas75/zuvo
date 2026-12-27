- `hooks/pre-push-gate.sh --check` now judges the range a real push of the current branch would, instead of
  passing when stdin is empty. Exit 0 = evaluated and passes, 1 = a push would block, 2 = nothing was
  evaluated. It takes no agent or `ZUVO_ALLOW_ADHOC` exemption and does not read stdin (`--check --stdin` judges given
  ref lines); a real push behaves as before.
