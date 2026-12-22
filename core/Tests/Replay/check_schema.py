"""Validate what anchor-replay writes against C6 and C10 (CORE-09).

core/Tests/AnchorReplayTests/ReplayCommandTests.swift checks that the command writes the
.log.jsonl and .widgets.jsonl files in this folder. This script checks each log with
core/Tests/SessionLog/check_schema.py (C6) and each line of a widget timeline with
core/Tests/WidgetCommands/check_schema.py (C10 and the thresholds of C3), whose own
self-tests it runs first, and that a timeline's t and seq only go up. It also checks the
scripted input, .observations.jsonl, against C2.

CI runs it in .github/workflows/core-widget-schema.yml. From the repository root:

    python core/Tests/Replay/check_schema.py            # the files here
    python core/Tests/Replay/check_schema.py FILE ...   # other files with those endings
"""

from __future__ import annotations

import argparse
import importlib.util
import json
import sys
from collections.abc import Iterator
from pathlib import Path
from types import ModuleType
from typing import Any

HERE = Path(__file__).resolve().parent
ENDINGS = (".log.jsonl", ".widgets.jsonl", ".observations.jsonl")


def checker(folder: str) -> ModuleType:
    """The check_schema.py of another folder; all of them have this file's name."""
    path = HERE.parent / folder / "check_schema.py"
    spec = importlib.util.spec_from_file_location(f"{folder}_check_schema", path)
    if spec is None or spec.loader is None:
        raise ImportError(str(path))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


LOGS = checker("SessionLog")
WIDGETS = checker("WidgetCommands")
validate = LOGS.validate  # contracts/validate.py


def c2_validator() -> Any:
    """The validator contracts/validate.py uses for C2."""
    base, contracts = validate.read_manifest()
    contract = next(c for c in contracts if c.id == "C2")
    return validate.validator_for(contract, base, validate.build_registry(base))


def timeline_problems(
    text: str, validator: Any, tau: dict[str, float]
) -> Iterator[str]:
    """Every way one widget timeline breaks C10 or its order, as /<line><pointer>: message."""
    last = (-1.0, -1)
    for number, line in enumerate(text.splitlines()):
        doc = json.loads(line)
        for problem in WIDGETS.problems(doc, validator, tau):
            yield f"/{number}{problem}"
        t, seq = doc["t"], doc["seq"]
        if t < last[0] or seq <= last[1]:
            yield f"/{number}: t {t}, seq {seq} after t {last[0]}, seq {last[1]}"
        last = (t, seq)
    if not text:
        yield "no lines: a session shows at least its first step"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("files", nargs="*", type=Path, help="default: *.jsonl here")
    files = parser.parse_args(argv).files or sorted(HERE.glob("*.jsonl"))
    c2, c6, c10 = c2_validator(), LOGS.c6_validator(), WIDGETS.c10_validator()
    tau = validate.load(WIDGETS.CONFIG)["tau"]
    failures = [*LOGS.self_test(c6), *WIDGETS.self_test(c10, tau)]
    if not files:
        failures.append(f"no .jsonl files in {HERE}")
    for path in files:
        text = path.read_bytes().decode("utf-8")  # no newline translation
        if path.name.endswith(".log.jsonl"):
            found = list(LOGS.problems(text, c6))
        elif path.name.endswith(".widgets.jsonl"):
            found = list(timeline_problems(text, c10, tau))
        elif path.name.endswith(".observations.jsonl"):
            doc = [json.loads(line) for line in text.splitlines()]
            found = [f"{p}: {m}" for p, m in validate.errors_of(c2, doc, True, None)]
        else:
            found = [f"not one of {', '.join(ENDINGS)}"]
        failures += [f"{path.name} {problem}" for problem in found]
        if not found:
            print(f"ok {path.name}: {len(text.splitlines())} lines")
    for line in failures:
        print("FAIL", line)
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
