#!/usr/bin/env python3
"""Lint eval fixtures for leaked answer keys.

An eval fixture is the code the skill under test is asked to audit. If a comment
inside it names the planted defect ("PLANTED", "SAFE:", "# EXPECT: D7 critical",
"must not be flagged", a gate ID, a diagnosis), the eval measures reading comments,
not auditing. The answer belongs only in `expected_output` and `assertions`.

Only COMMENT text inside `fixtures[].content` is inspected, so legitimate code
that merely contains an identifier such as `D7` or `S3` is not a hit. A fixture
whose file is itself prose (.md/.txt/.rst docs) is scanned line by line, since
every line there can carry a hint, but only for the strong markers (not the
gate-ID pattern), because gate-ID-like tokens are ordinary text in prose.

Usage:
  lint-eval-fixtures.py [--evals-dir DIR] [FILE ...]   # default: evals/*.evals.json
Exit 0 clean, 1 on findings (one line per hit: file, eval id, fixture path, line, reason).
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

# Strong markers: a verdict, a label or an instruction aimed at the auditor.
STRONG = [
    (re.compile(r"\bPLANTED\b", re.I), "PLANTED marker"),
    (re.compile(r"\bSAFE\s*:", re.I), "SAFE: label"),
    # Upper-case only: "Expected: exit 0" is ordinary plan-document prose, "# EXPECT: D7" is a key.
    (re.compile(r"\bEXPECT(?:ED|S)?\s*:"), "EXPECT: label"),
    (re.compile(r"\b(?:must|should|do(?:es)?)(?:\s+not|n['’]t)\s+be\s+(?:flagged|reported)\b", re.I),
     "must-not-be-flagged hint"),
    (re.compile(r"\b(?:not|never)\s+(?:a|an)\s+"
                r"(?:finding|violation|vulnerabilit(?:y|ies)|issue|bug)\b", re.I),
     "not-a-finding hint"),
    (re.compile(r"\bfalse[\s-]positive\b", re.I), "false-positive hint"),
    (re.compile(r"\b(?:intentional(?:ly)?|deliberate(?:ly)?)\s+(?:vulnerab|bug|insecure|broken|missing|bad|slow|leak|unsafe|violat)",
                re.I), "deliberate-defect hint"),
    (re.compile(r"\b(?:vulnerable|insecure|bug(?:gy)?|"
                r"violat(?:es|ion)|anti-?pattern)\s*(?:here|below|above|:|!|-|—)", re.I),
     "defect label"),
    (re.compile(r"\b(?:this|the)\s+(?:line|call|query|function|handler|route|endpoint|block|loop)\s+"
                r"(?:is|are)\s+(?:vulnerable|insecure|unsafe|a\s+(?:bug|violation|leak|race|n\+1))", re.I),
     "diagnosis comment"),
    (re.compile(r"\b(?:critical|blocking)\s+gate\b", re.I), "gate wording"),
    (re.compile(r"\bWCAG\s*\d", re.I), "WCAG criterion"),
    (re.compile(r"\b(?:decoy|god[- ]file|extraction target|proves nothing|dead dependency)\b", re.I),
     "label word"),
    (re.compile(r"\bMISSING\s*:"), "MISSING: label"),
    # Naming the vulnerability class or the expected verdict in a comment is the answer itself.
    (re.compile(r"\b(?:SQL\s*injection|N\+1|IDOR|BOLA|SSRF"
                r"|XSS|CSRF|path traversal|command injection)\b", re.I),
     "vulnerability class named"),
    (re.compile(r"\bVERDICT\s*[=:]", re.I), "verdict label"),
    # Verdict adjectives: a comment that grades the code it sits on.
    (re.compile(r"\b(?:safe|unsafe|vulnerable|insecure|buggy|inefficient|efficient|hard-?coded|"
                r"unpinned|unbounded|unvalidated|violates?|violations?|correct direction|"
                r"clean dag)\b", re.I), "verdict adjective"),
    (re.compile(r"\bconsistent\s*:", re.I), "verdict label"),
    (re.compile(r"\b(?:will|would|should)\s+(?:be\s+)?(?:flag|trip|fail|score|tier|trigger)", re.I),
     "verdict wording"),
]

# Gate / dimension / check IDs. Only checked inside comments of code fixtures.
GATE_ID = re.compile(
    r"(?<![\w.$/-])(?:CQ\d{1,2}|CAP\d{1,2}|AP\d{1,2}|DB\d{1,2}|SA\d{1,2}|ENV\d{1,2}|DX\d{1,2}|DAP\d{1,2}|"
    r"PT\d{1,2}|IS\d{1,2}|CG-?\d{1,2}|CI\d{1,2}|CC\d{1,2}|TP\d{1,2}|Q\d{1,2}|K(?:10|[1-9])|[ADS]\d{1,2})(?!\w)"
)

# Corpora owned by an open PR; their answer keys are removed there, not here.
# Delete an entry the moment its PR merges (the lint then covers the file).
EXEMPT: dict[str, str] = {}

PROSE_EXT = {".md", ".markdown", ".txt", ".rst", ".mdx"}

# Comment openers per line. `//` must not be part of a URL scheme.
_OPENERS = r"(?:(?<!:)//|{hash}(?:^|\s)--\s|<!--|/\*+|^\s*\*(?!/)\s)"
LINE_COMMENT = re.compile(_OPENERS.format(hash=r"(?:^|\s)#+(?![!\[{(])|"))
# Languages where `#` starts no comment (CSS ids, private class fields, ...): a glued `#x` is not an opener.
NO_HASH_EXT = {".css", ".scss", ".less", ".html", ".htm", ".js", ".jsx", ".mjs", ".cjs", ".ts", ".tsx",
               ".json", ".java", ".go", ".c", ".cpp", ".h", ".rs", ".swift", ".kt", ".cs", ".mts", ".cts"}
LINE_COMMENT_NO_HASH = re.compile(_OPENERS.format(hash=""))
BLOCK_OPEN = re.compile(r"/\*|<!--")
BLOCK_CLOSE = re.compile(r"\*/|-->")


def comment_text(line: str, path: str) -> str | None:
    """Return the comment portion of a line, or None if there is none."""
    if Path(path).suffix.lower() in PROSE_EXT:
        return line
    rx = LINE_COMMENT_NO_HASH if Path(path).suffix.lower() in NO_HASH_EXT else LINE_COMMENT
    for m in rx.finditer(line):
        # `#` that starts a shebang or a CSS colour literal is not a comment; keep looking for a later opener.
        rest = line[m.start():]
        if rest.lstrip().startswith("#!") or re.match(r"\s*#[0-9a-fA-F]{3,8}(?![\w:])", rest):
            continue
        return rest
    return None


def scan_content(path: str, content: str) -> list[tuple[int, str, str]]:
    hits: list[tuple[int, str, str]] = []
    suffix = Path(path).suffix.lower()
    prose = suffix in PROSE_EXT
    in_block = False  # inside /* ... */, <!-- ... --> or a Python triple-quoted string
    delim = ""
    text: str | None
    for n, line in enumerate(content.split("\n"), 1):
        if in_block:
            text = line
            if suffix == ".py":
                if delim in line:
                    in_block = False
            elif BLOCK_CLOSE.search(line):
                in_block = False
        else:
            text = comment_text(line, path)
            tq = next((q for q in ('"""', "'''") if q in line), "")
            if suffix == ".py" and tq:
                text = line  # a docstring line is comment-like text, one-line or opening
                if line.count(tq) % 2 == 1:
                    in_block, delim = True, tq
            elif text is not None and suffix != ".py":
                m = BLOCK_OPEN.search(text)
                if m and not BLOCK_CLOSE.search(text[m.end():]):
                    in_block = True
        if text is None:
            continue
        for rx, why in STRONG:
            if rx.search(text):
                hits.append((n, why, line.strip()[:110]))
                break
        else:
            if not prose and GATE_ID.search(text.lstrip("/#*<!-> \t")):
                hits.append((n, "gate/dimension ID in comment", line.strip()[:110]))
    return hits


# A prompt must not tell the auditor that the fixtures carry labels, in either word order.
PROMPT_HINTS = [
    re.compile(r"\b(?:PLANTED|SAFE\s*:|EXPECT\s*:)", re.I),
    re.compile(r"\b(?:labell?ed|annotated|marked)\b(?:(?!\.\s).){0,80}\b"
               r"(?:comments?|labels?|defects?|violations?)\b", re.I),
    re.compile(r"\b(?:comments?|annotations?)\b(?:(?!\.\s).){0,80}\b"
               r"(?:mark(?:ed|s)?|nam(?:e|es|ed|ing)|says?|tells?|reveal\w*|indicat\w*)\b", re.I),
]


# A fixture file name that states the verdict is an answer key too.
PATH_LEAK = re.compile(r"(?:^|[/_.-])(?:planted|vulnerable|insecure|decoy|god[-_]?file|mega|bad|buggy)"
                       r"(?:[/_.-]|$)", re.I)


def lint_file(path: Path) -> list[str]:
    out: list[str] = []
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as exc:
        return [f"{path}: cannot parse ({exc})"]
    for ev in data.get("evals") or []:
        for fx in ev.get("fixtures") or []:
            if PATH_LEAK.search(fx.get("path") or ""):
                out.append(f"{path.name} eval {ev.get('id')} fixture {fx.get('path')}:0: "
                           "file name states the verdict")
            for n, why, snippet in scan_content(fx.get("path") or "", fx.get("content") or ""):
                out.append(f"{path.name} eval {ev.get('id')} fixture {fx.get('path')}:{n}: {why}: {snippet}")
        # A prompt must not point the auditor at labels inside the fixtures.
        prompt = re.sub(r"\s+", " ", ev.get("prompt") or "")
        if any(rx.search(prompt) for rx in PROMPT_HINTS):
            out.append(f"{path.name} eval {ev.get('id')} prompt: points the auditor at labels")
    return out


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("files", nargs="*")
    ap.add_argument("--evals-dir", default=str(Path(__file__).resolve().parent.parent / "evals"))
    args = ap.parse_args(argv)
    files = [Path(f) for f in args.files] or sorted(Path(args.evals_dir).glob("*.evals.json"))
    findings: list[str] = []
    scanned = skipped = 0
    for f in files:
        if f.name in EXEMPT and not args.files:
            if lint_file(f):
                skipped += 1
            else:
                print(f"lint-eval-fixtures: stale exemption for {f.name} ({EXEMPT[f.name]}): "
                      "the corpus is clean now, "
                      "delete the EXEMPT entry", file=sys.stderr)
                scanned += 1
            continue
        scanned += 1
        findings.extend(lint_file(f))
    if scanned == 0:
        print("lint-eval-fixtures: no corpus files scanned (empty or missing evals dir)", file=sys.stderr)
        return 1
    for line in findings:
        print(line)
    if findings:
        print(f"lint-eval-fixtures: {len(findings)} answer-key hit(s)", file=sys.stderr)
        return 1
    print(f"lint-eval-fixtures: {scanned} corpus file(s) clean, {skipped} exempt skipped")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
