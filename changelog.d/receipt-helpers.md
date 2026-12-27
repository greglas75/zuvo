## log-ideas / log-drive-by write a receipt only for a step that ran

An unknown flag or a missing `--skill` now writes nothing and says so (exit stays 0). `--help` anywhere
prints usage. Concurrent first writers no longer lose rows to the header write (#278).
