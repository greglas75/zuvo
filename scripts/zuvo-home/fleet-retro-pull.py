#!/bin/sh
# Polyglot sh/python header. `#!/usr/bin/env python3` fails on Windows: python.org installs
# `python` and `py`, Git Bash ships neither, and the shebang dies with
#     env: python3: No such file or directory
# (reproduced). /bin/sh executes the next line, which re-execs this file with whatever Python 3
# the machine actually has; Python parses that same line as a string literal and ignores it.
# Keep it on ONE line and do not "tidy" the quoting — both interpreters depend on it exactly.
''''exec "$(command -v python3 || command -v python || echo python3)" "$0" "$@" # '''
"""fleet-retro-pull.py — bring OTHER INSTALLS' zuvo retros down into the mining loop.

The uplink has worked for a while and nobody could see it. Zuvo retros ride the CodeSift
telemetry payload (`/ingest/codesift`, open + anonymous — the only channel that reaches anyone;
`/ingest/zuvo` is token-gated behind SSH to a tailnet host, so it holds exactly one install: this
machine). Those payloads land on the collector and stop there: `retro-mine.py` reads
`~/.zuvo/retros.md` plus `~/.zuvo/remote/*/`, and NOTHING ever wrote the fleet's rollups into
either. Measured 2026-08-12: 30 installs reporting, 4 of them carrying zuvo retro blocks, of which
3 are other people — and every digest ever generated saw zero of them.

This is the missing half. It pulls the collector's `codesift` namespace, keeps the `retros`
rollups, drops this machine's own anon id, and writes one canonical `retros.log` per foreign
install under `~/.zuvo/remote/fleet/<anon8>/` — the exact path+format `retro-mine.py` already
globs (`remote/*/` then `*/`), so no change is needed there.

The rollup is anonymous by omission: day / skill / code_type / friction / context_gap / counts and
medians. No project, no branch, no sha, no free text — those fields are never collected. The
canonical retros.log line has 17 fields, so the ones that do not exist in a rollup are written as
`N/A`; `count: N` becomes N lines, because the miner counts occurrences. Those N lines are NOT
always identical: a rollup also reports how many of its runs ran the blind audit / adversarial
review, so the expansion splits accordingly (see `_step_verdict`) — the rollup carries a ran-count
and no verdict, and a count is not a value of those columns' enums.

Usage:
  fleet-retro-pull.py            # pull, rewrite ~/.zuvo/remote/fleet/, print a summary
  fleet-retro-pull.py --dry-run  # show what would be written, touch nothing
  fleet-retro-pull.py --days 30  # only rollups whose day is within N days (default: all)

The collector's files are cached in ~/.zuvo/cache/fleet-retros/ and only new or changed ones are
transferred. ZUVO_FLEET_PULL_BUDGET (seconds, default 900) bounds the file transfers of one run; the
listing before them has its own timeout and is not cut off by it.

Exit: 0 = pulled (or nothing configured, stated out loud); 1 = the collector could not be read in
full (the previous output is left as it was).
"""
import gzip
import json
import os
import re
import shlex
import signal
import subprocess
import sys
import tempfile
import threading
import time
import zlib
from collections import defaultdict
from datetime import datetime, timedelta, timezone

ZUVO = os.environ.get("ZUVO_HOME", os.path.expanduser("~/.zuvo"))
FLEET = os.path.join(ZUVO, "remote", "fleet")
SELF = os.path.join(ZUVO, "remote", "self")   # --restore-self target; retro-mine reads remote/*/*/
REMOTE_DATA = "/opt/telemetry-collector/data/codesift"
SSH_TIMEOUT = 25          # hard wall: an unreachable collector must fail, never hang a cron job
NOTE_TAG = "retro-pull-note: "   # the remote script's own stderr lines; nothing else there is relayed
CACHE = os.path.join(ZUVO, "cache", "fleet-retros")
NAME_OK = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]*\.jsonl\Z")
BATCH = 16                # files per SSH


def _budget():
    """Seconds of transfer per run. A bad value is reported, never a crash at import."""
    raw = os.environ.get("ZUVO_FLEET_PULL_BUDGET") or "900"
    try:
        seconds = int(raw)
    except ValueError:
        seconds = 0
    if seconds > 0:
        return seconds
    print(f"fleet-retro-pull: ZUVO_FLEET_PULL_BUDGET={raw!r} is not a positive number of seconds — using 900",
          file=sys.stderr)
    return 900


BUDGET = _budget()
DRY = False               # --dry-run: nothing on disk changes, the cache included


def collector_ssh():
    """Same resolution rule as zuvo-collector-host.sh: env, then collector.conf, no default."""
    v = os.environ.get("ZUVO_COLLECTOR_SSH")
    if v:
        return v.strip()
    conf = os.path.join(ZUVO, "collector.conf")
    try:
        with open(conf, encoding="utf-8", errors="ignore") as fh:
            for line in fh:
                m = re.match(r"\s*ZUVO_COLLECTOR_SSH\s*=\s*(.+)", line)
                if m:
                    val = m.group(1).split("#", 1)[0].strip().strip("'\"").strip()
                    if val:
                        return val
    except OSError:
        pass
    return ""


def local_anon_id():
    """This machine's own id — its rollups are already in ~/.zuvo/retros.log, not foreign data."""
    for p in (os.path.join(os.path.expanduser("~/.codesift"), "telemetry-id"),
              os.path.join(os.environ.get("CODESIFT_DATA_DIR", ""), "telemetry-id")):
        if p and os.path.isfile(p):
            try:
                return open(p, encoding="utf-8", errors="ignore").read().strip()
            except OSError:
                pass
    return ""


# What runs on the collector (python3 -c, so nothing is installed there). `list` prints the gzipped
# JSON [name, size, mtime_ns] of every namespace file; `get` streams one frame per requested name:
# a JSON header line [name, mtime_ns, length] followed by that many bytes of gzip.
REMOTE_SCRIPT = r"""
import gzip, json, os, stat, sys
data, tag, mode = sys.argv[1:4]
out = sys.stdout.buffer

def note(msg):
    sys.stderr.write(tag + "".join(c if c.isprintable() else " " for c in msg) + "\n")

if mode == "list":
    found = []
    for n in os.listdir(data):
        if n.startswith(".") or not n.endswith(".jsonl"):
            continue
        try:
            st = os.stat(os.path.join(data, n))
        except FileNotFoundError:
            continue
        if stat.S_ISREG(st.st_mode):
            found.append([n, st.st_size, st.st_mtime_ns])
    out.write(gzip.compress(json.dumps(found).encode()))
else:
    failed = 0
    for n in sys.argv[4:]:
        try:
            with open(os.path.join(data, n), "rb") as fh:
                st = os.fstat(fh.fileno())
                body = fh.read(st.st_size)
            if len(body) != st.st_size:
                raise OSError("short read: %d of %d bytes" % (len(body), st.st_size))
        except FileNotFoundError:
            note("vanished before it was read: " + n)
            out.write(json.dumps([n, None, 0]).encode() + b"\n")
            continue
        except OSError as e:
            sys.stderr.write("unreadable, pull failed: %s: %s\n" % (n, e))
            failed = 1
            continue
        z = gzip.compress(body, 6)
        out.write(json.dumps([n, st.st_mtime_ns, len(z)]).encode() + b"\n" + z)
        out.flush()
    sys.exit(failed)
"""


def _ssh_cmd(vps, *args):
    # One quoted word per argument: ssh runs the line through the remote user's LOGIN shell, which may
    # be dash — nothing here needs anything beyond POSIX quoting.
    remote = " ".join(shlex.quote(a) for a in ("python3", "-c", REMOTE_SCRIPT, REMOTE_DATA, NOTE_TAG) + args)
    return ["ssh", "-o", "BatchMode=yes", "-o", f"ConnectTimeout={SSH_TIMEOUT}",
            "-o", "ServerAliveInterval=15", "-o", "ServerAliveCountMax=4", vps, remote]


def _ssh_failed(vps, rc, stderr):
    errors = "\n".join(l for l in stderr.decode("utf-8", "replace").splitlines()
                       if not l.startswith(NOTE_TAG)).strip()
    print(f"fleet-retro-pull: ssh to {vps} failed (rc={rc}): {errors[-300:]}", file=sys.stderr)


def _listing(vps):
    """{name: (size, mtime_ns)} of the collector's namespace, or None."""
    try:
        out = subprocess.run(_ssh_cmd(vps, "list"), capture_output=True, timeout=SSH_TIMEOUT * 4)
    except subprocess.TimeoutExpired:
        print(f"fleet-retro-pull: collector {vps} did not answer in {SSH_TIMEOUT * 4}s", file=sys.stderr)
        return None
    _relay_notes(out.stderr, vps)
    if out.returncode != 0:
        _ssh_failed(vps, out.returncode, out.stderr)
        return None
    if not out.stdout:
        # an empty namespace still arrives as gzipped "[]" — zero bytes is a fault, not "nothing there"
        print(f"fleet-retro-pull: {vps} returned no payload at all (rc 0) — nothing pulled", file=sys.stderr)
        return None
    try:
        rows = json.loads(gzip.decompress(out.stdout).decode("utf-8"))
        listed = {str(n): (int(size), int(mtime)) for n, size, mtime in rows}
    except (OSError, EOFError, zlib.error, ValueError, TypeError) as e:
        # zlib.error is not an OSError: a valid gzip header over a damaged deflate body raises it.
        print(f"fleet-retro-pull: could not decompress the payload from {vps}: {e}", file=sys.stderr)
        return None
    # A name becomes a local path and a word in a remote command: allowlisted, or not used at all.
    for name in sorted(n for n in listed if not NAME_OK.match(n)):
        print(f"fleet-retro-pull: {vps}: ignoring file with an unexpected name: {name[:80]!r}", file=sys.stderr)
        del listed[name]
    return listed


def _kill(proc):
    try:
        if hasattr(os, "killpg"):
            os.killpg(proc.pid, signal.SIGKILL)
        else:
            proc.kill()
    except OSError:
        pass


def _get(vps, names, sizes, deadline, keep):
    """Fetch `names` over one SSH, handing each COMPLETE file to keep(name, mtime_ns, bytes|None, wire_bytes) as
    it arrives, so a run cut off half way keeps what it got. False = the link is unusable, stop."""
    wanted = set(names)
    expired = threading.Event()
    broken = ""
    with tempfile.TemporaryFile() as err:
        proc = subprocess.Popen(_ssh_cmd(vps, "get", *names), stdout=subprocess.PIPE, stderr=err,
                                start_new_session=True)

        def expire():
            expired.set()
            _kill(proc)

        timer = threading.Timer(max(0.0, deadline - time.monotonic()), expire)
        timer.start()
        try:
            while True:
                head = proc.stdout.readline()
                if not head:
                    break
                try:
                    name, mtime, length = json.loads(head)
                    if name not in wanted:
                        raise ValueError("a file that was not asked for")
                    # Slack for gzip's overhead on incompressible data and for a file that grew since the listing.
                    limit = sizes[name] + sizes[name] // 100 + (16 << 20)
                    if type(length) is not int or not 0 <= length <= limit:
                        raise ValueError(f"impossible frame length for {name}: {length!r}")
                    body = proc.stdout.read(length)
                    if len(body) != length:
                        raise EOFError("stream ended inside a file")
                    data = None if mtime is None else gzip.decompress(body)
                    keep(name, None if mtime is None else int(mtime), data, length)
                except (EOFError, gzip.BadGzipFile, zlib.error, ValueError, TypeError) as e:
                    broken = f"damaged transfer: {e}"
                    _kill(proc)
                    break
                except OSError as e:
                    broken = f"could not store a file in {CACHE}: {e}"
                    _kill(proc)
                    break
            rc = proc.wait()
        finally:
            timer.cancel()
            if proc.poll() is None:
                _kill(proc)
                proc.wait()
            proc.stdout.close()
        err.seek(0)
        stderr = err.read()
    _relay_notes(stderr, vps)
    if expired.is_set():
        print(f"fleet-retro-pull: collector {vps}: time budget spent mid-transfer", file=sys.stderr)
        return False
    if rc > 1:
        _ssh_failed(vps, rc, stderr)
        return False
    if broken:
        print(f"fleet-retro-pull: {vps}: {broken}", file=sys.stderr)
        return False
    if rc:
        _ssh_failed(vps, rc, stderr)
    # 1 = the script's own "unreadable": the other batches still come. Negative = ssh died on a signal.
    return rc >= 0


def _cached(name, size, mtime):
    try:
        st = os.stat(os.path.join(CACHE, name))
    except OSError:
        return False
    return st.st_size == size and st.st_mtime_ns // 1000 == mtime // 1000


def _store(name, mtime, data):
    """Atomic: a cache entry is complete or absent. It carries the collector's mtime, which with the
    size is what says on the next run that it is still current."""
    fd, tmp = tempfile.mkstemp(dir=CACHE, prefix=".part-")
    try:
        with os.fdopen(fd, "wb") as fh:
            fh.write(data)
        os.utime(tmp, ns=(mtime, mtime))
        os.replace(tmp, os.path.join(CACHE, name))
    finally:
        if os.path.exists(tmp):
            os.remove(tmp)


def _prune(listed):
    """Drop what the collector no longer has, and temp files a killed run left behind."""
    for name in os.listdir(CACHE):
        path = os.path.join(CACHE, name)
        try:
            if name.startswith(".part-"):
                if time.time() - os.path.getmtime(path) > 86400 * 2:
                    os.remove(path)
            elif NAME_OK.match(name) and name not in listed:
                os.remove(path)
        except OSError:
            pass


def fetch(vps):
    """The whole namespace as one text, transferring only what changed. None = could not be read.

    The collector keeps one file per day and only the newest ones still grow, so each file is cached
    under CACHE and fetched again only when its size or mtime differs. Newest first, in batches, each
    file stored as soon as it is complete: the link is slow enough that the first fill can outlast a
    run, and the next one continues where it stopped.

    What this must keep true:
      - a read that fails, FAILS the pull, with the file named: a missing data dir or an unreadable
        file must never read as an empty or smaller namespace (the fleet view silently stops
        advancing). A file rotated away after the listing is gone, not failed, and is named.
      - nothing is returned until EVERY listed file is held locally, so a view built from part of the
        data never replaces the previous one.
      - dotfiles are skipped, symlinked *.jsonl followed, files concatenated in name order with one
        newline after each (a file without a final newline must not glue onto the next).
      - only the script's NOTE_TAG lines are relayed from the collector's stderr on success; a file
        name cannot forge one.
    """
    deadline = time.monotonic() + BUDGET
    listed = _listing(vps)
    if listed is None:
        return None
    if not DRY:
        os.makedirs(CACHE, exist_ok=True)
        _prune(listed)
    stale = sorted((n for n in listed if not _cached(n, *listed[n])), reverse=True)
    held = {}       # --dry-run only: fetched, used for this view, never written
    arrived = set()
    wire = [0]

    def keep(name, mtime, data, length):
        if data is None:                # vanished on the collector
            listed.pop(name, None)
            if not DRY and os.path.exists(os.path.join(CACHE, name)):
                os.remove(os.path.join(CACHE, name))
            return
        if DRY:
            held[name] = data
        else:
            _store(name, mtime, data)
        arrived.add(name)
        wire[0] += length

    for i in range(0, len(stale), BATCH):
        sizes = {n: listed[n][0] for n in stale[i:i + BATCH] if n in listed}
        if time.monotonic() >= deadline or not _get(vps, stale[i:i + BATCH], sizes, deadline, keep):
            break

    missing = [n for n in stale if n in listed and n not in arrived]
    if stale:
        print(f"fleet-retro-pull: fetched {len(arrived)} new or changed file(s), {wire[0]} bytes "
              f"transferred; {len(listed) - len(arrived) - len(missing)} unchanged")
    if missing:
        print(f"fleet-retro-pull: {len(missing)} of {len(listed)} file(s) from {vps} are not held locally "
              "yet — previous output kept; the next run continues", file=sys.stderr)
        return None

    parts = []
    try:
        for name in sorted(listed):
            data = held.get(name)
            if data is None:
                with open(os.path.join(CACHE, name), "rb") as fh:
                    data = fh.read()
            parts.append(data.decode("utf-8", "replace") + "\n")
    except OSError as e:
        print(f"fleet-retro-pull: could not read the local cache: {e}", file=sys.stderr)
        return None
    return "".join(parts)


def _relay_notes(stderr, vps):
    """The remote script's own tagged notes — a pull can succeed and still have skipped a rotated
    file, and saying so is the point. Only NOTE_TAG lines: ssh banners and host-key notices on the
    same stream are not about the data."""
    for note in stderr.decode("utf-8", "replace").splitlines():
        if note.startswith(NOTE_TAG):
            print(f"fleet-retro-pull: {vps}: {note[len(NOTE_TAG):]}", file=sys.stderr)


# Canonical retros.log layout (17 fields after `RETRO: `). Only the ones a rollup actually carries
# are filled; the rest are N/A by construction, not by scrubbing — see the module docstring.
def _step_verdict(override, ran_this_one):
    """Canonical column value for a step whose rollup carries only a RAN-COUNT.

    The rollup reports `blind_audit_ran` / `adversarial_ran` = how many of the bucket's `count`
    runs executed the step, and NO verdict — those are never collected. Writing that count into
    the column (`blind=2`) is what every fleet row did until 2026-08-29: a value outside the
    column's enum, so "ran and came back clean" and "never ran at all" read identically. There is
    no verdict to recover, so do not invent one; state the fact that IS known, per run:

      key absent   -> N/A          this rollup does not carry the field at all
      ran_this_one -> ran:unknown  the step ran, the verdict was never collected
      otherwise    -> not_run      the step did not run

    One limit worth stating rather than papering over: `not_run` is defined as "applies, did not
    happen", and a rollup cannot tell us whether the step APPLIES to the skill that produced the
    bucket — it carries a ran-count and nothing else. So a fleet-origin `not_run` asserts only the
    observable half ("it did not run"); do not read fleet rows as evidence about which skills have
    a blind-audit step. The alternative — calling it `N/A` — would throw away the half we DO know.

    `ran:unknown` is a real value of both enums (see retrospective.md fields 14-15) and is
    accepted by append-retro's validator — the emitted rows stay canonical.
    """
    if override is not None:
        return override
    return "ran:unknown" if ran_this_one else "not_run"


def _ran_count(r, key, n):
    """(rows_where_the_step_ran, verdict_override) for this bucket. Count clamped to [0, n].

    The value arrives on the OPEN, anonymous ingestion channel, so it is untrusted: a string, a
    float, a negative, or 1e9 must not decide how many rows claim the step ran. Out-of-range
    clamps rather than raising — one poisoned rollup must not kill the pull for every other
    install.

    A garbage value is NOT silently read as zero. `"yes"`, `2.9` and `null` would all have become
    `0`, i.e. `not_run` on every row — indistinguishable from a legitimate "the step applies and
    nobody ran it", which is the exact class of collapse this whole change exists to remove. An
    unusable value means the field is unusable, so the rows get `N/A` (the "we cannot say" value)
    and the caller counts the rollup so the summary can say it happened. `2.9` is rejected rather
    than floored: a fractional run-count means the producer is broken or the payload was tampered
    with, and truncating it would quietly understate how many rows claim the step ran.
    """
    v = r.get(key)
    if v is None:
        return 0, "N/A"
    if isinstance(v, bool) or not isinstance(v, (int, float)):
        return 0, "N/A"                       # bool is an int subclass — never a run count
    if isinstance(v, float) and v != int(v):
        return 0, "N/A"
    return max(0, min(n, int(v))), None


def rollup_to_line(day, r, blind_ran=False, adv_ran=False, blind_na=None, adv_na=None):
    ts = f"{day}T00:00:00Z"
    # Every value below comes from the OPEN ingestion channel. A "\n" in any of them
    # would close this row and open a forged one — retros.log is newline-delimited TSV and
    # the miner would count the forgery as a real run. Neutralize separators at the join.
    def _f(v):
        return str(v).replace("\t", " ").replace("\r", " ").replace("\n", " ")
    return "RETRO: " + "\t".join([_f(x) for x in [
        ts,
        str(r.get("skill") or "unknown"),          # 1 skill      — miner: skills[f[1]]
        "fleet",                                    # 2 project    — never collected
        str(r.get("code_type") or "N/A"),           # 3 code_type
        str(r.get("friction") or "other"),          # 4 friction   — miner: frictions[f[4]]
        "N/A",                                      # 5 note       — never collected
        str(r.get("context_gap") or "N/A"),         # 6 context gap
        str(r.get("median_turns") or "N/A"),        # 7 turns
        str(r.get("median_tool_calls") or "N/A"),   # 8 tool calls
        str(r.get("median_files_read") or "N/A"),   # 9 files read
        str(r.get("median_files_modified") or "N/A"),  # 10 files modified
        "N/A",                                      # 11 branch    — never collected
        "N/A",                                      # 12 sha       — never collected
        _step_verdict(blind_na, blind_ran),               # 13 BLIND_AUDIT  (enum, never a count)
        _step_verdict(adv_na, adv_ran),                   # 14 ADVERSARIAL   (enum, never a count)
        str(r.get("codesift") or "N/A"),            # 15
        str(r.get("routing") or "N/A"),             # 16
    ]])


def local_earliest_day():
    """Oldest RETRO day still in ~/.zuvo/retros.log, or "" if unreadable/empty.

    This is the overlap fence for --restore-self. Rollups are AGGREGATES: re-importing a day the
    local log still covers would count those runs twice in the miner, and the second count would be
    indistinguishable from real activity. Restoring strictly BELOW this day makes double-counting
    impossible by construction rather than by care.
    """
    try:
        days = []
        with open(os.path.join(ZUVO, "retros.log"), encoding="utf-8", errors="ignore") as fh:
            for line in fh:
                if line.startswith("RETRO:"):
                    d = line[6:].strip().split("\t")[0][:10]
                    if len(d) == 10 and d[4] == "-":
                        days.append(d)
        return min(days) if days else ""
    except OSError:
        return ""


def main():
    global DRY
    dry = DRY = "--dry-run" in sys.argv
    restore_self = "--restore-self" in sys.argv
    days = None
    if "--days" in sys.argv:
        try:
            days = int(sys.argv[sys.argv.index("--days") + 1])
        except (IndexError, ValueError):
            print("fleet-retro-pull: --days needs a number", file=sys.stderr)
            return 1
    cutoff = ""
    if days:
        cutoff = (datetime.now(timezone.utc) - timedelta(days=days)).strftime("%Y-%m-%d")

    # --restore-self: pull THIS install's own rollups back down, for days the local retros.log no
    # longer covers. The collector is the only surviving copy after a local truncation (measured
    # 2026-08-15: retros.log went 143486 -> 70167 bytes and lost 02-11.08 with no archive).
    # Restored rows land in remote/self/<anon8>/, NOT in retros.log: they are lossy reconstructions
    # (no project, note, branch or sha7 — the rollup never carried them), so writing them into the
    # canonical log would make reconstructions indistinguishable from real rows. remote/ is where
    # retro-mine already looks for exactly this kind of second-hand data.
    before = ""
    if restore_self:
        if "--before" in sys.argv:
            try:
                before = sys.argv[sys.argv.index("--before") + 1]
            except IndexError:
                print("fleet-retro-pull: --before needs YYYY-MM-DD", file=sys.stderr)
                return 1
        else:
            before = local_earliest_day()
        if not before:
            print("fleet-retro-pull: --restore-self needs --before YYYY-MM-DD "
                  "(could not read the oldest day from retros.log, so the overlap fence is unknown)",
                  file=sys.stderr)
            return 1
        print(f"fleet-retro-pull: restore-self — importing own rollups STRICTLY BEFORE {before} "
              f"(the oldest day retros.log still holds)")

    vps = collector_ssh()
    if not vps:
        # Loud, not silent: every other helper here soft-skips with no output, which is how five
        # days of dead sync went unnoticed. Say why nothing happened.
        print("fleet-retro-pull: no collector configured "
              f"(set ZUVO_COLLECTOR_SSH in {ZUVO}/collector.conf) — nothing pulled")
        return 0

    raw = fetch(vps)
    if raw is None:
        return 1

    mine = local_anon_id()
    # (anon, day, skill, code_type, friction, context_gap, …) -> emitted line, with its count
    per_install = defaultdict(list)
    seen = set()
    skipped_self = 0
    unusable = 0        # ran-count fields present but not a usable integer — reported, not hidden
    for line in raw.splitlines():
        line = line.strip()
        if not line:
            continue
        try:
            rec = json.loads(line)
        except ValueError:
            continue
        if not isinstance(rec, dict):        # a bare JSON array crashes .get()
            continue
        payload = rec.get("payload") or rec
        if not isinstance(payload, dict):
            continue
        anon = rec.get("anon_id") or payload.get("anon_id") or ""
        rollups = payload.get("retros")
        if not isinstance(rollups, list):    # a scalar/dict here would iterate wrongly
            continue
        if not anon or not rollups:
            continue
        is_self = bool(mine) and anon == mine
        if is_self and not restore_self:
            skipped_self += 1
            continue
        if restore_self and not is_self:
            continue          # restore mode is about THIS install only
        for r in rollups:
            if not isinstance(r, dict):
                continue
            day = str(r.get("day") or "")[:10]
            if not day or (cutoff and day < cutoff):
                continue
            if before and day >= before:
                continue      # the local log still covers this day — importing it would double-count
            # str() every element: a list-valued field would make the tuple unhashable and
            # kill the sync loop on seen.add().
            key = (anon, day, str(r.get("skill")), str(r.get("code_type")),
                   str(r.get("friction")), str(r.get("context_gap")), str(r.get("count")))
            if key in seen:          # the same rollup is re-sent on every flush until the cursor moves
                continue
            seen.add(key)
            try:
                # count is untrusted: 1e9 would allocate the list until the process dies,
                # and the poison payload stays on the collector, so every later run dies too.
                n = min(10000, max(1, int(r.get("count") or 1)))
            except (TypeError, ValueError):
                n = 1
            # A bucket is not uniform: `count: 4, adversarial_ran: 2` means two of those four runs
            # ran the review and two did not. Emitting one line repeated n times can only tell one
            # of those two stories, so split the expansion instead — the first `ran` rows carry
            # ran:unknown, the remainder not_run. Lossless at bucket level, and no row claims a
            # step ran when the rollup says it did not.
            #
            # THE MARGINALS ARE EXACT; THE JOINT IS NOT IDENTIFIABLE. Assigning both prefixes from
            # index 0 makes rows 0..1 carry ran:unknown in BOTH columns, which reads as "these two
            # runs ran both steps" — the rollup never said that, it reported two independent
            # totals. Any per-row cross-tab of columns 14x15 over fleet rows therefore measures
            # this loop, not the fleet. Every consumer in this repo (retro-mine's per-column
            # histograms) reads the marginals only, which the split reproduces exactly. Documented
            # rather than "fixed": no assignment can recover a joint distribution the channel does
            # not carry, and one aggregate row per bucket would break the miner's count-occurrences
            # contract and the overlap fence built on it.
            blind_ran, blind_na = _ran_count(r, "blind_audit_ran", n)
            adv_ran, adv_na = _ran_count(r, "adversarial_ran", n)
            if blind_na and r.get("blind_audit_ran") is not None:
                unusable += 1
            if adv_na and r.get("adversarial_ran") is not None:
                unusable += 1
            per_install[anon].extend(
                rollup_to_line(day, r, blind_ran=i < blind_ran, adv_ran=i < adv_ran,
                               blind_na=blind_na, adv_na=adv_na)
                for i in range(n)
            )

    if not per_install:
        print(f"fleet-retro-pull: 0 foreign retro rollups on {vps} "
              f"(own uploads skipped: {skipped_self})")
        return 0

    total = 0
    for anon, lines in sorted(per_install.items()):
        # anon_id arrives from the open/anonymous collector namespace, so it is untrusted
        # input on a filesystem path: "../../.." survives split("-")[0][:8] intact and
        # os.path.join then escapes FLEET, overwriting an arbitrary retros.log. Allowlist
        # the characters instead of trying to detect traversal.
        short = re.sub(r"[^A-Za-z0-9]", "", anon)[:8] or "unknown"
        d = os.path.join(SELF if restore_self else FLEET, short)
        total += len(lines)
        if dry:
            print(f"  would write {len(lines):>5} retros -> {d}/retros.log")
            continue
        os.makedirs(d, exist_ok=True)
        # Atomic replace: retro-mine may read this file while we rewrite it.
        fd, tmp = tempfile.mkstemp(dir=d, prefix=".retros.", suffix=".tmp")
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write("\n".join(sorted(lines)) + "\n")
        os.replace(tmp, os.path.join(d, "retros.log"))
        print(f"  {len(lines):>5} retros -> remote/{'self' if restore_self else 'fleet'}/{short}/retros.log")

    kind = "own (restored)" if restore_self else "foreign"
    print(f"fleet-retro-pull: {total} retros from {len(per_install)} {kind} install(s)"
          f"{' [dry-run]' if dry else ''}; own uploads skipped: {skipped_self}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
