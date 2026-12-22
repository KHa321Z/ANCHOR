"""Writes the metrics of one or more session logs as Markdown and JSON.

    python -m anchor_eval.report --out DIR \\
        --session replay.log.jsonl clips/<clip_id>/events.jsonl --session live.log.jsonl

Each `--session` is a C6 log and, optionally, the C4 labels of the clip it replays.
Both files are stamped with the configuration hash in the logs' headers. Logs with
different hashes are refused.
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
from collections.abc import Sequence
from pathlib import Path
from typing import Any

from anchor_eval import metrics
from anchor_eval.logs import InputError, Session, read_session
from anchor_eval.metrics import Metric


def build(sessions: Sequence[Session]) -> dict[str, Any]:
    """The report as data: the stamp, the inputs and every metric."""
    hashes = sorted({s.config_hash for s in sessions})
    if len(hashes) != 1:
        raise InputError(
            "the logs were made with different configurations and cannot be pooled: "
            + ", ".join(hashes)
        )
    ids = [s.id for s in sessions]
    if len(set(ids)) != len(ids):
        raise InputError("the same session was given more than once")
    return {
        "config_hash": hashes[0],
        "code_revision": _code_revision(),
        "sessions": [
            {
                "session_id": s.id,
                "graph_id": s.header.get("graph_id"),
                "clip_id": s.clip_id,
                "seconds": s.seconds,
                "log_sha256": s.log_sha256,
                "labels_sha256": s.labels_sha256,
            }
            for s in sessions
        ],
        "metrics": [vars(metric(sessions)) for metric in metrics.ALL],
    }


def markdown(report: dict[str, Any]) -> str:
    sessions = report["sessions"]
    found = [Metric(**m) for m in report["metrics"]]
    replays = sum(s["clip_id"] is not None for s in sessions)
    labelled = sum(s["labels_sha256"] is not None for s in sessions)
    lines = [
        "# Metrics from session logs",
        "",
        f"- Configuration hash: `{report['config_hash']}`",
        f"- Code revision: `{report['code_revision']}`",
        (
            f"- Sessions: {len(sessions)}, of which {replays} replayed from a clip and "
            f"{labelled} with labels"
        ),
        "- The targets are provisional (report 4.4).",
        "",
        "| Requirement | Figure | Cases | Target | Verdict |",
        "| --- | --- | --- | --- | --- |",
    ]
    for m in found:
        lines.append(
            f"| {m.id} {m.name} | {_figure(m.value, m.unit)} | {m.cases} {m.cases_are} "
            f"| {m.target} | {m.verdict} |"
        )
    lines += [
        "",
        "*Undecided*: the timed cases meet the target, but too many could not be timed.",
    ]
    for m in found:
        lines += ["", f"## {m.id} {m.name}", "", f"Definition: {m.definition}.", ""]
        if m.value is None:
            lines.append(f"- No data: no {m.cases_are} in these inputs.")
        lines += [f"- {what}: {_number(n, what)}" for what, n in m.counts.items()]
        lines += [f"- Limit: {limit}" for limit in m.limits]
        if m.not_counted:
            lines += ["- Cases to look at:"]
            lines += [f"  - {case}" for case in m.not_counted]
    lines += [
        "",
        "## Inputs",
        "",
        "| Session | Clip | Graph | Length | Log SHA-256 | Labels SHA-256 |",
        "| --- | --- | --- | --- | --- | --- |",
    ]
    for s in sessions:
        lines.append(
            f"| {s['session_id']} | {s['clip_id'] or 'live'} | {s['graph_id']} "
            f"| {s['seconds']:g} s | `{s['log_sha256']}` "
            f"| {'`' + s['labels_sha256'] + '`' if s['labels_sha256'] else 'none'} |"
        )
    return "\n".join(lines) + "\n"


def _figure(value: float | None, unit: str) -> str:
    if value is None:
        return "no data"
    return {
        "share": f"{value:.1%}",
        "s": f"{value:.3f} s",
        "calls/min": f"{value:.2f} per minute",
    }[unit]


def _number(value: float, what: str) -> str:
    if what.startswith("share"):
        return f"{value:.1%}"
    return str(value) if isinstance(value, int) else f"{value:.2f}"


def _code_revision() -> str:
    """The commit this code is at, with `-dirty` if tracked files differ from it."""
    command = ["git", "describe", "--always", "--dirty", "--abbrev=40", "--exclude=*"]
    try:
        result = subprocess.run(
            command,
            cwd=Path(__file__).parent,
            capture_output=True,
            text=True,
            check=True,
        )
    except (OSError, subprocess.CalledProcessError):
        return "unknown"
    return result.stdout.strip()


def main(arguments: Sequence[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        prog="python -m anchor_eval.report", description="Metrics from session logs."
    )
    parser.add_argument(
        "--session",
        nargs="+",
        action="append",
        required=True,
        type=Path,
        metavar="FILE",
        help="a C6 log, then optionally its clip's C4 events.jsonl; repeat to pool",
    )
    parser.add_argument(
        "--out", required=True, type=Path, help="folder for metrics.md and metrics.json"
    )
    options = parser.parse_args(arguments)
    if any(len(files) > 2 for files in options.session):
        parser.error("--session takes one log and at most one events file")
    try:
        report = build([read_session(*files) for files in options.session])
    except InputError as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    options.out.mkdir(parents=True, exist_ok=True)
    text = json.dumps(report, indent=2, allow_nan=False) + "\n"
    (options.out / "metrics.json").write_text(text, encoding="utf-8")
    (options.out / "metrics.md").write_text(markdown(report), encoding="utf-8")
    print(f"wrote {options.out / 'metrics.md'} and {options.out / 'metrics.json'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
