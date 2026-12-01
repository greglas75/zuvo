"""Lane names: the Python mirror of LANE_ALIASES / LANE_ROUTES in scripts/lib/adversarial-providers.sh.

A lane is named after its model; the old names stay accepted as aliases forever. Readers of history
(adversarial.log, findings logs, the provider-health ledger) map every lane through `canon` /
`history_canon` so an old row and a new row count as one lane. tests/hooks/test-lane-names.sh fails when
these tables and the bash ones differ; edit both together.
"""

from __future__ import annotations

import re

_ISO_DATE = re.compile(r"[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])([T ]|\Z)", re.ASCII)

# old name -> canonical name
ALIASES: dict[str, str] = {
    "agy": "gemini",
    "codex-5.3": "gpt-terra",
    "codex-5.4": "gpt-luna",
    "byteplus-alt": "deepseek",
    "zai": "glm",
    "openrouter-alt": "mimo",
    "openrouter-3": "ling",
}

# canonical lane -> the transport it is reached through (codex, agy, byteplus, zai, openrouter)
ROUTES: dict[str, str] = {
    "gpt-terra": "codex",
    "gpt-luna": "codex",
    "gemini": "agy",
    "byteplus": "byteplus",
    "deepseek": "byteplus",
    "byteplus-3": "byteplus",
    "glm": "zai",
    "openrouter": "openrouter",
    "mimo": "openrouter",
    "ling": "openrouter",
    "openrouter-4": "openrouter",
    "openrouter-mini": "openrouter",
    "openrouter-5": "openrouter",
}

# gemini rows before the cutoff belong to the retired CLI, not to the lane that carries the name now.
GEMINI_CLI_RETIRED_BEFORE = "2026-08-05"
GEMINI_CLI_RETIRED = "gemini-cli-retired"


def canon(lane: str) -> str:
    """The canonical name of a lane; a name that is not an alias passes through unchanged."""
    return ALIASES.get(lane, lane)


def route(lane: str) -> str:
    """The transport a lane is reached through. mock-* -> mock; an unknown lane routes to itself."""
    name = canon(lane)
    if name.startswith("mock-"):
        return "mock"
    return ROUTES.get(name, name)


def _before_cutoff(ts: str) -> bool:
    """True for a full ASCII YYYY-MM-DD (then end, `T` or a space) before the cutoff; anything else is False."""
    if not _ISO_DATE.match(ts):
        return False
    return ts[:10] < GEMINI_CLI_RETIRED_BEFORE


def history_canon(lane: str, ts: str) -> str:
    """`canon` for a row of history. Only the raw name `gemini` before the cutoff is the retired CLI (the old
    name `agy` is the Antigravity lane at any date); a missing or malformed date counts as after the cutoff."""
    if lane == "gemini" and _before_cutoff(ts or ""):
        return GEMINI_CLI_RETIRED
    return canon(lane)
