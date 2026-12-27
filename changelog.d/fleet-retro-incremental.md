## fleet-retro-pull transfers only what changed

`fleet-retro-pull.py` caches the collector's daily files in `~/.zuvo/cache/fleet-retros/` and fetches
only new or changed ones, so a slow link no longer times out every run. While a first fill is
incomplete the previous output is kept and the run exits 1.
