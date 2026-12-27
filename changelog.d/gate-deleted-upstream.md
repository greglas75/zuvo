## Push gate: a file the remote deleted no longer blocks a branch that had edited it

- A branch that changed a file in an un-pushed commit and then merged a main that had deleted it could
  never push: the file is absent at the tip, exactly as on the remote, but no un-pushed commit deletes it,
  so no review artifact could cover it. `pg_changed_production` now drops such a path.
- Still demanded: a deletion made by an un-pushed commit, a merge result that drops a file every parent
  holds or one a parent never had, and any case where git fails to answer.
