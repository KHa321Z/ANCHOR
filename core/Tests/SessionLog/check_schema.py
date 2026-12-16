"""Validate the session logs that AnchorCore's writer writes against C6 (CORE-08).

core/Tests/AnchorCoreTests/SessionLogWriterTests.swift checks that the Swift writer
(core/Sources/AnchorCore/SessionLog/) writes the .jsonl files in this folder byte for
byte. This script checks each of their lines against contracts/log.schema.json, with
the schema registry and validator of contracts/validate.py. It also checks the two
rules C6 leaves to the writer: the header comes first and only there, and t never
decreases. And it checks that a reader splitting lines as validate.py does
(str.splitlines) reads the same lines as one splitting on line feeds.

First it checks itself: every C6 case in contracts/fixtures/log/invalid.yaml, a header
moved to the second line and a time that goes back must each fail.

CI runs it as `make check-log-schema`, in the ci-boot job of .github/workflows/ci.yml.
From the repository root:

    python core/Tests/SessionLog/check_schema.py            # the .jsonl files here
    python core/Tests/SessionLog/check_schema.py FILE ...   # any other C6 logs
"""

from __future__ import annotations

import argparse
import json
import sys
from collections.abc import Iterator
from pathlib import Path
from typing import Any

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
sys.path.insert(0, str(ROOT / "contracts"))

import validate  # contracts/validate.py, the contracts' own validator

FIXTURES = ROOT / "contracts/fixtures/log"


def c6_validator() -> Any:
    """The validator contracts/validate.py uses for C6."""
    base, contracts = validate.read_manifest()
    contract = next(c for c in contracts if c.id == "C6")
    return validate.validator_for(contract, base, validate.build_registry(base))


def problems(text: str, validator: Any) -> Iterator[str]:
    """Every way one log's text breaks C6, as /<line><pointer>: message."""
    if not text.endswith("\n"):
        yield "the last line has no line feed"
        return
    lines = text.split("\n")[:-1]
    if text.splitlines() != lines:
        yield "str.splitlines splits a line that holds no line feed"
    if not lines:
        yield "no lines: a log has at least its header"
    last_t = None
    for number, line in enumerate(lines):
        try:
            doc = json.loads(line)
        except json.JSONDecodeError as exc:
            yield f"/{number}: not JSON: {exc}"
            continue
        for error in validator.iter_errors(doc):
            yield f"/{number}{validate.pointer(error.absolute_path)}: {error.message}"
        if not isinstance(doc, dict):
            continue
        if (doc.get("type") == "header") != (number == 0):
            yield f"/{number}/type: the header comes first, and only there"
        t = doc.get("t")
        if isinstance(t, int | float) and not isinstance(t, bool):
            if last_t is not None and t < last_t:
                yield f"/{number}/t: {t} is before {last_t}; t never decreases"
            last_t = t


def self_test(validator: Any) -> Iterator[str]:
    """What this check must fail, and does not."""
    for case in validate.load(FIXTURES / "invalid.yaml"):
        lines = validate.apply_patch(
            validate.load(FIXTURES / case["base"]), case["patch"]
        )
        text = "".join(json.dumps(line) + "\n" for line in lines)
        if not any(True for _ in problems(text, validator)):
            yield f"self-test: invalid case {case['rule']!r} passed"
    good = (FIXTURES / "valid/fixture-session.jsonl").read_text("utf-8").splitlines()
    broken = {
        "a header on line 1": [good[1], good[0], *good[2:]],
        "a time that goes back": [good[0], good[1], good[3], good[2], *good[4:]],
    }
    for name, lines in broken.items():
        if not any(True for _ in problems("\n".join(lines) + "\n", validator)):
            yield f"self-test: {name} passed"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("files", nargs="*", type=Path, help="default: *.jsonl here")
    args = parser.parse_args(argv)
    files = args.files or sorted(HERE.glob("*.jsonl"))
    validator = c6_validator()
    failures = list(self_test(validator))
    if not files:
        failures.append(f"no .jsonl files in {HERE}")
    for path in files:
        text = path.read_bytes().decode("utf-8")  # no newline translation
        found = [f"{path.name} {p}" for p in problems(text, validator)]
        failures += found
        if not found:
            print(f"ok {path.name}: {text.count(chr(10))} lines")
    for line in failures:
        print("FAIL", line)
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
