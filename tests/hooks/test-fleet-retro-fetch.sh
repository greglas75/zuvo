#!/usr/bin/env bash
# fleet-retro-pull.py fetch() — incremental pull of the collector namespace into a local cache.
#
# Medium integration test: the real fetch() runs against an `ssh` stub on PATH that executes the
# remote command with /bin/sh against a throwaway "collector" directory (REMOTE_DATA is pointed at
# it). Nothing leaves the machine. What it guards:
#   - a read failure on the collector (missing data dir, unreadable file) is a FAILED pull (None,
#     named on stderr), never an empty or partial namespace;
#   - only new or changed files are transferred; files gone from the collector leave the view;
#   - a transfer cut off half way keeps its complete files, returns nothing, and the next run
#     continues; previous output is not replaced meanwhile;
#   - zero bytes with rc 0 and a corrupt stream are named faults, not tracebacks;
#   - an unexpected remote file name never becomes a path or a command.
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SRC="$ROOT/scripts/zuvo-home/fleet-retro-pull.py"
TMP="$(mktemp -d)"; trap 'chmod -R u+rw "$TMP" 2>/dev/null; rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin" "$TMP/data"

# ssh stub: the remote command is the last argument; run it locally through /bin/sh, the way the
# collector's login shell would. Each `get` logs the names it asks for. SSH_STUB_MODE gives canned
# transport faults; SSH_STUB_VANISH names a file deleted before a `get` (rotated away after the
# listing); SSH_STUB_CUT=N truncates the `get` stream after N bytes (a link that dies mid-transfer).
cat > "$TMP/bin/ssh" <<'SH'
#!/usr/bin/env bash
for a; do last="$a"; done
case "${SSH_STUB_MODE:-run}" in
  empty)   exit 0 ;;
  corrupt) echo "retro-pull-note: vanished before it was read: x.jsonl" >&2
           printf '\037\213\010\000\000\000\000\000\000\003garbage-not-deflate'; exit 0 ;;
esac
echo "Warning: Permanently added 'collector' to the list of known hosts." >&2
tail_args="${last##*retro-pull-note: }"
case "$tail_args" in
  *" get "*)
    printf '%s\n' "${tail_args##* get }" >> "$SSH_LOG"
    [ "${SSH_STUB_MODE:-}" != killed ] || kill -9 $$
    [ -z "${SSH_STUB_FRAME:-}" ] || { printf '%b' "$SSH_STUB_FRAME"; exit 0; }
    [ -z "${SSH_STUB_VANISH:-}" ] || rm -f -- "$SSH_STUB_VANISH"
    if [ -n "${SSH_STUB_CUT:-}" ]; then /bin/sh -c "$last" | head -c "$SSH_STUB_CUT"; exit 255; fi ;;
esac
exec /bin/sh -c "$last"
SH
chmod +x "$TMP/bin/ssh"

ZUVO_HOME="$TMP/zuvo" SSH_LOG="$TMP/ssh.log" PATH="$TMP/bin:$PATH" python3 - "$SRC" "$TMP/data" <<'PY'
import io, os, sys, contextlib, shutil

src, data = sys.argv[1], sys.argv[2]
g = {"__name__": "stub"}
exec(compile(open(src, encoding="utf-8").read(), src, "exec"), g)
g["REMOTE_DATA"] = data
fails = []

def check(cond, msg):
    print(("  ✓ " if cond else "  ✗ ") + msg)
    if not cond:
        fails.append(msg)

def recs(out):
    """The non-blank lines, as the parser reads them (it skips the blank line after each file)."""
    return None if out is None else [l for l in out.splitlines() if l.strip()]

cache = g["CACHE"]
assert cache.startswith(os.environ["ZUVO_HOME"]), "the test must never touch the real ~/.zuvo"
log = os.environ["SSH_LOG"]

def run(mode="run", cold=True):
    os.environ["SSH_STUB_MODE"] = mode
    if cold:
        shutil.rmtree(cache, ignore_errors=True)
    open(log, "w").close()
    err = io.StringIO()
    with contextlib.redirect_stderr(err), contextlib.redirect_stdout(io.StringIO()):
        out = g["fetch"]("stub@collector")
    return out, err.getvalue()

def fetched():
    """File names asked for by the `get` commands of the last run."""
    with open(log) as fh:
        return sorted(w.strip("'") for l in fh for w in l.split())

def put(name, text):
    with open(os.path.join(data, name), "w") as fh:
        fh.write(text)

def cached():
    return sorted(os.listdir(cache)) if os.path.isdir(cache) else []

with open(os.path.join(data, "b.jsonl"), "w") as fh:
    fh.write('{"n": 2}\n')
with open(os.path.join(data, "a.jsonl"), "w") as fh:
    fh.write('{"n": 1}\n')
with open(os.path.join(data, "ignore.txt"), "w") as fh:
    fh.write("not a namespace file\n")
out, err = run()
check(recs(out) == ['{"n": 1}', '{"n": 2}'], "readable files arrive whole, in sorted order, *.jsonl only")
check(out == '{"n": 1}\n\n{"n": 2}\n\n', "exact stream: each file, then exactly one separating newline")
check("Permanently added" not in err, "ssh's own stderr (host-key notice) is not relayed as a pull note")

# The old glob's file set: a symlinked *.jsonl is followed, a dotfile is not; a missing final newline
# must not glue two records into one unparseable line.
outside = os.path.join(os.path.dirname(data), "linked-target")
with open(outside, "w") as fh:
    fh.write('{"n": 9}\n')
os.symlink(outside, os.path.join(data, "z.jsonl"))
with open(os.path.join(data, ".hidden.jsonl"), "w") as fh:
    fh.write('{"n": "hidden"}\n')
with open(os.path.join(data, "aa.jsonl"), "w") as fh:
    fh.write('{"n": 0}')            # no final newline
out, _ = run()
check(recs(out) == ['{"n": 1}', '{"n": 0}', '{"n": 2}', '{"n": 9}'],
      "glob semantics kept: symlink followed, dotfile skipped, newline-less file not glued to the next")

# A file rotated away between the listing and the read is gone, not a failed read.
os.environ["SSH_STUB_VANISH"] = os.path.join(data, "b.jsonl")
out, err = run()
os.environ.pop("SSH_STUB_VANISH")
check(recs(out) == ['{"n": 1}', '{"n": 0}', '{"n": 9}'] and "vanished before it was read" in err,
      "a file that vanishes after find is skipped AND named; the rest of the namespace still arrives")
for f in ("z.jsonl", ".hidden.jsonl", "aa.jsonl"):
    os.remove(os.path.join(data, f))

bad = os.path.join(data, "c.jsonl")
with open(bad, "w") as fh:
    fh.write('{"n": 3}\n')
os.chmod(bad, 0)
readable = os.access(bad, os.R_OK)
out, err = run()
os.chmod(bad, 0o644)
if readable:
    print("  - SKIP unreadable-file case: chmod 0 does not lock this user out (root?)")
else:
    check(out is None and "unreadable, pull failed" in err and "c.jsonl" in err,
          "an unreadable file fails the pull, the file and the reason named, never a silent partial namespace")

for f in os.listdir(data):
    os.remove(os.path.join(data, f))
out, err = run()
check(out == "" and err == "", "an empty data dir is a legitimate empty pull, not an error")

os.rmdir(data)
out, err = run()
check(out is None and "failed" in err, "a missing data dir fails the pull instead of reading as empty")
os.makedirs(data)

out, err = run("empty")
check(out is None and "no payload" in err, "zero bytes with rc 0 is a fault (gzip never writes nothing)")

out, err = run("corrupt")
check(out is None and "could not decompress" in err,
      "a damaged deflate body (zlib.error) is a named fault, not a traceback")
check("vanished before it was read: x.jsonl" in err,
      "the pipeline's tagged notes are relayed on the failure path too (they may explain it)")

# --- incremental ---------------------------------------------------------------------------------
put("2026-01-01.jsonl", '{"d": 1}\n'); put("2026-01-02.jsonl", '{"d": 2}\n')
first, _ = run()
again, _ = run(cold=False)
check(first == again == '{"d": 1}\n\n{"d": 2}\n\n' and fetched() == [],
      "a second run transfers no file and returns the same bytes")
put("2026-01-02.jsonl", '{"d": 2}\n{"d": 22}\n'); put("2026-01-03.jsonl", '{"d": 3}\n')
out, _ = run(cold=False)
check(fetched() == ["2026-01-02.jsonl", "2026-01-03.jsonl"] and recs(out)[-2:] == ['{"d": 22}', '{"d": 3}'],
      "only the changed and the new file are transferred")
os.remove(os.path.join(data, "2026-01-01.jsonl"))
out, _ = run(cold=False)
check('{"d": 1}' not in out and "2026-01-01.jsonl" not in cached(),
      "a file gone from the collector leaves the view and the cache")

# --- interrupted first fill ----------------------------------------------------------------------
for f in os.listdir(data):
    os.remove(os.path.join(data, f))
for i in range(1, 6):
    put("2026-02-0%d.jsonl" % i, '{"d": %d}\n' % i)
g["BATCH"] = 2
os.environ["SSH_STUB_CUT"] = "100"          # one whole frame of the newest file, then part of the next
out, err = run()
os.environ.pop("SSH_STUB_CUT")
kept = cached()
check(out is None and "not held locally" in err and 0 < len(kept) < 5,
      "a cut-off transfer returns nothing and says how many files are missing (kept %s)" % kept)
check("2026-02-05.jsonl" in kept and not [n for n in kept if n.startswith(".part")],
      "newest first; only complete files are in the cache")
out, _ = run(cold=False)
check(recs(out) == ['{"d": %d}' % i for i in range(1, 6)] and not set(fetched()) & set(kept),
      "the next run fetches only the rest and returns the whole view")

g["DRY"] = True
out, _ = run()
g["DRY"] = False
check(recs(out) == ['{"d": %d}' % i for i in range(1, 6)] and not os.path.exists(cache),
      "--dry-run returns the view and writes no cache")

# main(): an incomplete fill must leave the previous output alone and exit non-zero
g["collector_ssh"] = lambda: "stub@collector"
old = os.path.join(os.environ["ZUVO_HOME"], "remote", "fleet", "abcdef12", "retros.log")
os.makedirs(os.path.dirname(old), exist_ok=True)
with open(old, "w") as fh:
    fh.write("previous\n")
shutil.rmtree(cache, ignore_errors=True)
os.environ["SSH_STUB_CUT"] = "100"
sys.argv = ["fleet-retro-pull.py"]
with contextlib.redirect_stderr(io.StringIO()), contextlib.redirect_stdout(io.StringIO()):
    rc = g["main"]()
os.environ.pop("SSH_STUB_CUT")
with open(old) as fh:
    check(rc == 1 and fh.read() == "previous\n", "incomplete fill: exit 1, previous retros.log untouched")

for f in os.listdir(data):
    os.remove(os.path.join(data, f))
put("ok.jsonl", "{}\n")
put("a$(touch pwned).jsonl", "{}\n")
out, err = run()
check(recs(out) == ["{}"] and "unexpected name" in err and cached() == ["ok.jsonl"]
      and fetched() == ["ok.jsonl"],
      "a file with a shell-active name is named and never requested or cached")

# --- faults that must end as a named failure, never a traceback ----------------------------------
for f in os.listdir(data):
    os.remove(os.path.join(data, f))
put("a.jsonl", "{}\n"); put("b.jsonl", "{}\n")

def guarded(mode="run"):
    try:
        return run(mode)
    except Exception as e:
        return "raised", "traceback: %r" % e

def framed(frame):
    os.environ["SSH_STUB_FRAME"] = frame
    result = guarded()
    os.environ.pop("SSH_STUB_FRAME")
    return result

out, err = framed('["b.jsonl", 1, 5]\\nhello')
check(out is None and "damaged transfer" in err, "a frame that is not gzip is a damaged transfer: %s" % err[:120])
for length in ("-1", "1000000000000"):
    out, err = framed('["b.jsonl", 1, %s]\\nxx' % length)
    check(out is None and "impossible frame length" in err, "frame length %s is refused: %s" % (length, err[:120]))

real_store = g["_store"]
def full_disk(*a):
    raise OSError(28, "No space left on device")
g["_store"] = full_disk
out, err = guarded()
g["_store"] = real_store
check(out is None and "No space left" in err and "not held locally" in err,
      "a full disk while storing is named and keeps the previous output: %s" % err[:160])

g["BATCH"] = 1
out, err = guarded("killed")
check(out is None and len(fetched()) == 1, "ssh killed by a signal stops the pull (asked for %s)" % fetched())
g["BATCH"] = 16

script = g["REMOTE_SCRIPT"]
g["REMOTE_SCRIPT"] = script.replace("fh.read(st.st_size)", "fh.read(st.st_size)[:-1]")
out, err = guarded()
g["REMOTE_SCRIPT"] = script
check(out is None and "short read" in err and cached() == [], "a file truncated under the read fails: %s" % err[:160])

for value in ("abc", "0", "-5", "1.5"):
    os.environ["ZUVO_FLEET_PULL_BUDGET"] = value
    fresh, noise = {"__name__": "stub"}, io.StringIO()
    try:
        with contextlib.redirect_stderr(noise):
            exec(compile(open(src, encoding="utf-8").read(), src, "exec"), fresh)
    except Exception as e:
        noise.write("raised %r" % e)
    check(fresh.get("BUDGET") == 900 and "using 900" in noise.getvalue(),
          "ZUVO_FLEET_PULL_BUDGET=%s warns and uses 900" % value)
os.environ.pop("ZUVO_FLEET_PULL_BUDGET")

print("RESULT: FAIL=%d" % len(fails))
sys.exit(1 if fails else 0)
PY
