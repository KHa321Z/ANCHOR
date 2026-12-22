"""Reads session logs (C6) and the labelled events of a clip (C4 ``events.jsonl``).

It checks what the metrics depend on, not the whole schema: `contracts/validate.py` and
`core/Tests/SessionLog/check_schema.py` do that. Fields it does not know are ignored
(ADR-BOOT-03, "Readers").
"""

from __future__ import annotations

import hashlib
import json
import math
import re
from dataclasses import dataclass
from pathlib import Path
from typing import Any

SUPPORTED_VERSION = "0.1"  # C6 x-version, MAJOR.MINOR

# C6: the fields each event type must have, besides `t`.
LOG_EVENTS: dict[str, tuple[str, ...]] = {
    "session_start": ("state",),
    "state_change": ("state",),
    "step_shown": ("step", "group"),
    "step_done": ("step", "label"),
    "warning": ("widget", "label"),
    "warning_disputed": ("widget", "label"),
    "hazard": ("widget", "rule", "override"),
    "hazard_cleared": ("rule",),
    "vlm_call": ("vlm",),
    "graph_built": ("graph_id",),
    "question": (),
    "session_end": ("outcome",),
}
# C4: the fields each labelled event must have, besides `t`.
CLIP_EVENTS: dict[str, tuple[str, ...]] = {
    "state": ("fact", "value"),
    "step_visible": ("step",),
    "wrong_action_start": ("step", "mistake"),
    "hazard_start": ("rule",),
    "hazard_end": ("rule",),
    "marker": (),
    "note": ("text",),
}


class InputError(ValueError):
    """A log or an events file the metrics cannot be computed from."""


@dataclass(frozen=True)
class HazardMoment:
    """One staged hazard: from `start` up to, not including, `end`."""

    rule: str
    start: float
    end: float


@dataclass(frozen=True)
class Session:
    """One session log and, for a bench clip, its labels."""

    header: dict[str, Any]
    events: list[dict[str, Any]]
    log_sha256: str
    labels: list[dict[str, Any]] | None = None
    labels_sha256: str | None = None

    @property
    def id(self) -> str:
        return self.header["session_id"]

    @property
    def config_hash(self) -> str:
        return self.header["config_hash"]

    @property
    def clip_id(self) -> str | None:
        """The clip a replay was made from; None for a live session."""
        return self.header.get("replay", {}).get("clip_id")

    @property
    def seconds(self) -> float:
        """The session's length: `t` counts from its start (Table 4.10)."""
        return self.events[-1]["t"] if self.events else 0.0

    @property
    def ended(self) -> bool:
        return bool(self.events) and self.events[-1]["type"] == "session_end"

    def of_type(self, kind: str) -> list[dict[str, Any]]:
        return [e for e in self.events if e["type"] == kind]

    def labelled(self, kind: str) -> list[dict[str, Any]]:
        return [e for e in self.labels or [] if e["type"] == kind]

    def hazard_moments(self) -> list[HazardMoment]:
        return _hazard_moments(self.labels or [])


def read_session(log: Path, labels: Path | None = None) -> Session:
    """Reads one C6 log and, if given, the C4 ``events.jsonl`` of its clip."""
    header, events, log_hash = _read_log(log)
    if labels is None:
        return Session(header, events, log_hash)
    clip = header.get("replay", {}).get("clip_id")
    if clip is None:
        raise InputError(
            f"{log}: a live session cannot take labels: C6 does not say when the clip "
            "began on the session's clock"
        )
    if labels.resolve().parent.name != clip:
        raise InputError(
            f"{labels}: not the labels of clip {clip}, which {log} replays "
            "(C4: <clip_id>/events.jsonl)"
        )
    found, labels_hash = _read_lines(labels)
    _check_events(labels, found, CLIP_EVENTS, first_line=1)
    try:
        _hazard_moments(found)
    except InputError as error:
        raise InputError(f"{labels}: {error}") from None
    return Session(header, events, log_hash, found, labels_hash)


def _read_log(path: Path) -> tuple[dict[str, Any], list[dict[str, Any]], str]:
    lines, digest = _read_lines(path)
    if not lines or lines[0].get("type") != "header":
        raise InputError(f"{path}: line 1 is not the header")
    header, events = lines[0], lines[1:]
    version = str(header.get("schema_version"))
    if not version.startswith(SUPPORTED_VERSION + "."):
        raise InputError(
            f"{path}: written for C6 {version}; this reader is for {SUPPORTED_VERSION}"
        )
    if not re.fullmatch(r"[0-9a-f]{64}", str(header.get("config_hash"))):
        raise InputError(f"{path}: the header has no valid config_hash")
    if not header.get("session_id"):
        raise InputError(f"{path}: the header has no session_id")
    _check_events(path, events, LOG_EVENTS, first_line=2)
    return header, events, digest


def _read_lines(path: Path) -> tuple[list[dict[str, Any]], str]:
    try:
        raw = path.read_bytes()
        text = raw.decode()
    except (OSError, UnicodeDecodeError) as error:
        raise InputError(f"{path}: cannot be read: {error}") from error
    rows = text.removesuffix("\n").split("\n") if text else []
    lines = []
    for number, line in enumerate(rows, start=1):
        try:
            value = json.loads(line)
        except json.JSONDecodeError as error:
            raise InputError(f"{path}:{number}: not JSON: {error}") from error
        if not isinstance(value, dict):
            raise InputError(f"{path}:{number}: not a JSON object")
        lines.append(value)
    return lines, hashlib.sha256(raw).hexdigest()


def _check_events(
    path: Path,
    events: list[dict[str, Any]],
    required: dict[str, tuple[str, ...]],
    first_line: int,
) -> None:
    last = 0.0
    for number, event in enumerate(events, start=first_line):
        kind, t = event.get("type"), event.get("t")
        if kind not in required:
            raise InputError(f"{path}:{number}: unknown event type {kind!r}")
        if (
            isinstance(t, bool)
            or not isinstance(t, int | float)
            or not math.isfinite(t)
        ):
            raise InputError(f"{path}:{number}: t is not a number")
        if t < last:
            raise InputError(f"{path}:{number}: t goes back from {last} to {t}")
        last = t
        for field in required[kind]:
            if field not in event:
                raise InputError(f"{path}:{number}: {kind} has no {field}")


def _hazard_moments(labels: list[dict[str, Any]]) -> list[HazardMoment]:
    """The staged hazards; one with no end lasts to the end of the clip."""
    moments: list[HazardMoment] = []
    open_at: dict[str, float] = {}
    for event in labels:
        rule, t = event.get("rule"), event["t"]
        if event["type"] == "hazard_start":
            if rule in open_at:
                raise InputError(f"hazard {rule} starts again at {t} before it ended")
            open_at[rule] = t
        elif event["type"] == "hazard_end":
            if rule not in open_at:
                raise InputError(f"hazard {rule} ends at {t} but never started")
            moments.append(HazardMoment(rule, open_at.pop(rule), t))
    moments += [HazardMoment(rule, t, math.inf) for rule, t in open_at.items()]
    return sorted(moments, key=lambda m: (m.start, m.rule))
