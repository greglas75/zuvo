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


INDEX_LINE = re.compile(rb"(?m)^index ([0-9a-f]{4,64})\.\.([0-9a-f]{4,64})(?: [0-7]+)?$")


def git(*args):
    return subprocess.check_output(["git", *args], stderr=subprocess.DEVNULL)


def unique_object(pairs):
    obj = dict(pairs)
    if len(obj) != len(pairs):
        raise ValueError("duplicate JSON key")
    return ("object", tuple(pairs))


def number(kind, token):
    value = Decimal(token)
    return (kind, value, value.is_zero() and value.is_signed())


def structural_value(data):
    # Decimal avoids rounding large numbers. A tagged tuple keeps numbers distinct
    # from booleans and arrays, including arrays that look like decimal digits.
    def invalid_constant(token):
        raise ValueError("non-finite JSON number")

    return json.loads(
        data.decode("utf-8"), object_pairs_hook=unique_object,
        parse_int=lambda token: number("int", token),
        parse_float=lambda token: number("float", token),
        parse_constant=invalid_constant,
    )


def without_final_lf(data):
    return data[:-1] if data.endswith(b"\n") else data


def compare(old, new, path):
    before = git("cat-file", "blob", old)
    after = git("cat-file", "blob", new)
    line = without_final_lf(before)
    if b"\n" in line or b"\n" not in without_final_lf(after):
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


def normalize_note(note_text):
    # The preview backs up by up to three bytes to keep the last UTF-8 character whole.
    return re.sub(r"(?<= bytes cut to its first )19[7-9](?= — content omitted: over the chunk cap$)",
                  "200", note_text)


def git_path(path, quote_high_bytes):
    # Git uses C escapes and three-digit octal for bytes. core.quotePath controls high bytes only.
    escape = {7: rb"\a", 8: rb"\b", 9: rb"\t", 10: rb"\n", 11: rb"\v", 12: rb"\f",
              13: rb"\r", 34: rb'\"', 92: rb"\\"}
    encoded = bytearray()
    for byte in path:
        if byte in escape:
            encoded.extend(escape[byte])
        elif byte < 32 or byte == 127 or (quote_high_bytes and byte >= 128):
            encoded.extend(rb"\%03o" % byte)
        else:
            encoded.append(byte)
    return b'"' + encoded + b'"' if encoded != path else path


def check_patch_paths(header, path):
    raw = path.encode("utf-8")
    diff_paths, *lines = header.split(b"\n")
    file_paths = [line.rstrip(b"\t") for line in lines if line.startswith((b"--- ", b"+++ "))]
    for quote in (True, False):
        old, new = git_path(b"a/" + raw, quote), git_path(b"b/" + raw, quote)
        if diff_paths == old + b" " + new and file_paths == [b"--- " + old, b"+++ " + new]:
            return
    raise ValueError("inconsistent patch paths")


def verify_patch(filename, notes, blobs):
    sections = re.split(rb"(?m)^diff --git ", sys.stdin.buffer.read())
    blob_ids = dict(line.split("\t", 1) for line in blobs.splitlines())
    records = Path(filename).read_text().splitlines()
    remaining = {}
    for entry in notes.split("\n"):
        kind, text, _, section = entry.split("\x1f")
        text = normalize_note(text)
        if kind != "omitted" or text in remaining or not 1 <= int(section) < len(sections):
            raise ValueError("missing or ambiguous omitted section")
        remaining[text] = section
    seen = set()
    for raw in records:
        record = json.loads(raw)
        path = record["path"]
        if path in seen:
            raise ValueError("duplicate path in removal records")
        seen.add(path)
        if not re.fullmatch(r"[0-9a-f]{40}|[0-9a-f]{64}", record["old"]) or not re.fullmatch(
                r"[0-9a-f]{40}|[0-9a-f]{64}", record["new"]):
            raise ValueError("expected full blob IDs")
        section = remaining.pop(note(record))
        if blob_ids.get(section) != record["new"]:
            raise ValueError("the omitted section did not reconstruct the recorded blob")
        if raw != encode(compare(record["old"], record["new"], path)):
            raise ValueError("record does not match blobs")
        header, _, hunks = sections[int(section)].partition(b"\n@@ ")
        check_patch_paths(header, path)
        ids = INDEX_LINE.search(header)
        if not ids or not (record["old"].startswith(ids[1].decode())
                           and record["new"].startswith(ids[2].decode())):
            raise ValueError("patch blob IDs differ")
        removed = re.match(rb"-1(?:,1)? \+1(?:,\d+)? @@[^\n]*\n-([^\n]*)", hunks)
        if not removed or hashlib.sha256(removed[1]).hexdigest() != record["sha256"]:
            sys.exit("Removed JSON line comparison failed: removed line differs")
    if not records or remaining:
        raise ValueError("each omission needs its own record")
    print("\n".join(records))


def verify_pass(base, head, evidence, output):
    records, notes, blobs = (evidence.get(kind, []) for kind in ("R", "O", "B"))
    remaining = Counter(map(normalize_note, notes))
    seen = set()
    for raw in records:
        record = json.loads(raw)
        path = record["path"]
        if path in seen:
            raise ValueError("duplicate path in removal records")
        seen.add(path)
        if raw != encode(from_range(base, head, path)) or record["new"] not in blobs:
            raise ValueError("record does not match the reviewed range")
        remaining.subtract([note(record)])
        output[raw] = f"Removed line record for {path}: removed line 1 — {raw}"
    if any(remaining.values()):
        raise ValueError("unverified omission")


def verify_proof(base, head):
    evidence, output = {}, {}
    for line in sys.stdin:
        if line in ("P\n", "OK\n"):
            verify_pass(base, head, evidence, output)
            evidence.clear()
            if line == "OK\n":
                for message in output.values():
                    print(message)
                return
        else:
            kind, value = line.rstrip("\n").split(" ", 1)
            evidence.setdefault(kind, []).append(value)
    raise ValueError("missing end of proof")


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
    except (ValueError, KeyError, TypeError, InvalidOperation, OSError,
            subprocess.CalledProcessError, RecursionError):
        sys.exit("Removed JSON line comparison failed")
