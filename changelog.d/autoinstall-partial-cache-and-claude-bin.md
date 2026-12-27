## install: a leftover cache dir or a switched-off review lane no longer blocks a release

- A plugin version dir that lost `shared/` or `rules/` is completed instead of failing the whole install.
- `release-autoinstall` no longer reads `ZUVO_CLAUDE_BIN`, which some hosts set to a missing path to keep
  Claude out of reviews; there the plugin was never updated. Its own override is `ZUVO_AUTOINSTALL_CLAUDE_BIN`.
  A host that pinned a working `claude` for the updater through `ZUVO_CLAUDE_BIN` must set the new name.
