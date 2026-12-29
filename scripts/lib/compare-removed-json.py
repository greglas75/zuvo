"""Generate and verify evidence for a one-line JSON file reformatted across lines.

Run from the repository root: python3 compare-removed-json.py generate BASE HEAD PATH
Concatenate records for multiple files and pass the file to --removed-line-record.
"""
from collections import Counter
from decimal import Decimal, InvalidOperation
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys


def git(*args):
    return subprocess.check_output(["git", *args], stderr=subprocess.DEVNULL)


def unique_object(pairs):
    obj = dict(pairs)
    if len(obj) != len(pairs):
        raise ValueError("duplicate JSON key")
    return obj


def structural_value(data):
    # Decimal avoids rounding large numbers. A tagged tuple keeps numbers distinct
    # from booleans and arrays, including arrays that look like decimal digits.
    def invalid_constant(token):
        raise ValueError("non-finite JSON number")

    return json.loads(data.decode("utf-8"), object_pairs_hook=unique_object,
                      parse_int=lambda token: (Decimal(token),),
                      parse_float=lambda token: (Decimal(token),),
                      parse_constant=invalid_constant)


def compare(old, new, path):
    before = git("cat-file", "blob", old)
    after = git("cat-file", "blob", new)
    line = before.removesuffix(b"\n")
    if b"\n" in line or b"\n" not in after.removesuffix(b"\n"):
        raise ValueError("expected one line reformatted across multiple lines")
    if structural_value(before) != structural_value(after):
        raise ValueError("JSON value changed")
    return dict(path=path, old=old, new=new, line=1, bytes=len(line),
                sha256=hashlib.sha256(line).hexdigest(), method="structural-json",
                result="equal")


def encode(record):
    return json.dumps(record, separators=(",", ":"))


def from_range(base, head, path):
    def oid(ref):
        return git("rev-parse", "--verify", "--end-of-options", ref + ":" + path).decode().strip()

    return compare(oid(base), oid(head), path)


def note(record):
    return (f"{record['path']}: removed line 1 of {record['bytes']} bytes cut to its first "
            "200 — content omitted: over the chunk cap")


def verify_patch(filename, notes, blobs):
    patch = sys.stdin.buffer.read()
    sections = re.split(rb"(?m)^diff --git ", patch)[1:]
    records = Path(filename).read_text().splitlines()
    remaining = Counter(notes.splitlines())
    for raw in records:
        record = json.loads(raw)
        path = record["path"]
        if not re.fullmatch(r"[0-9a-f]{40}|[0-9a-f]{64}", record["old"]) or not re.fullmatch(
                r"[0-9a-f]{40}|[0-9a-f]{64}", record["new"]):
            raise ValueError("expected full blob IDs")
        if record["new"] not in blobs.splitlines() or raw != encode(compare(record["old"], record["new"], path)):
            raise ValueError("record does not match blobs")
        header = f"a/{path} b/{path}\n".encode()
        matches = [section for section in sections if section.startswith(header)]
        if len(matches) != 1:
            raise ValueError("missing or ambiguous patch section")
        section = matches[0]
        ids = re.search(rb"(?m)^index ([0-9a-f]+)\.\.([0-9a-f]+)(?: [0-7]+)?$", section)
        removed = re.search(rb"(?m)^@@ -1(?:,1)? \+1(?:,\d+)? @@.*\n-([^\n]*)", section)
        if not ids or not all(record[key].startswith(prefix.decode()) for key, prefix in
                              zip(("old", "new"), ids.groups())):
            raise ValueError("patch blob IDs differ")
        if not removed or hashlib.sha256(removed[1]).hexdigest() != record["sha256"]:
            raise ValueError("removed line differs")
        remaining.subtract([note(record)])
    if not records or any(remaining.values()):
        raise ValueError("each omission needs its own record")
    print("\n".join(records))


def verify_proof(base, head):
    records, notes, blobs = [], [], set()
    for line in sys.stdin:
        if line == "OK\n":
            break
        kind, value = line.rstrip("\n").split(" ", 1)
        if kind == "R":
            records.append(value)
        elif kind == "O":
            notes.append(value)
        elif kind == "B":
            blobs.add(value)
    if not blobs and not records:
        return
    remaining = Counter(notes)
    for raw in records:
        record = json.loads(raw)
        if raw != encode(from_range(base, head, record["path"])) or record["new"] not in blobs:
            raise ValueError("record does not match the reviewed range")
        remaining.subtract([note(record)])
        print(f"Removed line record for {record['path']}: removed line 1 — {raw}")
    if any(remaining.values()):
        raise ValueError("unverified omission")


if __name__ == "__main__":
    try:
        mode, *args = sys.argv[1:]
        if mode == "generate":
            print(encode(from_range(*args)))
        elif mode == "patch":
            verify_patch(*args)
        elif mode == "proof":
            verify_proof(*args)
        else:
            raise ValueError("unknown mode")
    except (ValueError, KeyError, TypeError, InvalidOperation, OSError, subprocess.CalledProcessError, RecursionError):
        sys.exit("Removed JSON line comparison failed")
