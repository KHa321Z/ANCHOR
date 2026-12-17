"""Validate the widget commands that AnchorCore's trigger policy writes against C10 (CORE-06).

core/Tests/AnchorCoreTests/WidgetCommandsCodingTests.swift checks that the Swift policy
(core/Sources/AnchorCore/Widgets/) writes the .json files in this folder byte for byte.
This script checks each of them against contracts/widget-commands.schema.json, with the
schema registry, validator and cross-field checks of contracts/validate.py (ids, the W1 of
each hazard W5, the part-widget limit from C3, the priority order). It also checks the rule
C10 leaves to the policy: a widget that is not a safety override carries a confidence at or
above its class threshold in C3 (report 6.6.1 step 2), a hazard's W1 at the W5 threshold
(report 5.9.1).

First it checks itself: every case in contracts/fixtures/widget-commands/invalid.yaml, and
a widget below its threshold, must each fail.

CI runs it in .github/workflows/core-widget-schema.yml. From the repository root:

    python core/Tests/WidgetCommands/check_schema.py            # the .json files here
    python core/Tests/WidgetCommands/check_schema.py FILE ...   # any other C10 snapshots
"""

from __future__ import annotations

import argparse
import copy
import sys
from collections.abc import Iterator
from pathlib import Path
from typing import Any

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
sys.path.insert(0, str(ROOT / "contracts"))

import validate  # contracts/validate.py, the contracts' own validator

FIXTURES = ROOT / "contracts/fixtures/widget-commands"
CONFIG = ROOT / "config/anchor.default.json"


def c10_validator() -> Any:
    """The validator contracts/validate.py uses for C10."""
    base, contracts = validate.read_manifest()
    contract = next(c for c in contracts if c.id == "C10")
    return validate.validator_for(contract, base, validate.build_registry(base))


def below_threshold(doc: Any, tau: dict[str, float]) -> Iterator[str]:
    """Each widget shown with a confidence under its class threshold."""
    for index, widget in enumerate(doc.get("widgets", [])):
        p = widget.get("confidence")
        if widget.get("override") or not isinstance(p, int | float):
            continue
        name = "W5" if "for_hazard" in widget else widget.get("class")
        if name in tau and p < tau[name]:
            yield f"/widgets/{index}/confidence: {p} is below tau.{name} = {tau[name]}"


def problems(doc: Any, validator: Any, tau: dict[str, float]) -> Iterator[str]:
    """Every way one snapshot breaks C10 or the threshold rule, as <pointer>: message."""
    check = validate.CHECKS["widget_commands"]
    for place, message in validate.errors_of(validator, doc, False, check):
        yield f"{place or '/'}: {message}"
    if isinstance(doc, dict):
        yield from below_threshold(doc, tau)


def self_test(validator: Any, tau: dict[str, float]) -> Iterator[str]:
    """What this check must fail, and does not."""
    for case in validate.load(FIXTURES / "invalid.yaml"):
        doc = validate.apply_patch(
            validate.load(FIXTURES / case["base"]), case["patch"]
        )
        if not any(True for _ in problems(doc, validator, tau)):
            yield f"self-test: invalid case {case['rule']!r} passed"
    normal = validate.load(FIXTURES / "valid/normal.json")
    for index, widget in enumerate(normal["widgets"]):
        if widget["override"]:
            continue
        doc = copy.deepcopy(normal)
        name = widget["class"]
        doc["widgets"][index]["confidence"] = tau[name] / 2
        if not any(True for _ in below_threshold(doc, tau)):
            yield f"self-test: a {name} below tau.{name} passed"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("files", nargs="*", type=Path, help="default: *.json here")
    args = parser.parse_args(argv)
    files = args.files or sorted(HERE.glob("*.json"))
    validator = c10_validator()
    tau = validate.load(CONFIG)["tau"]
    failures = list(self_test(validator, tau))
    if not files:
        failures.append(f"no .json files in {HERE}")
    for path in files:
        doc = validate.load(path)
        found = [f"{path.name} {p}" for p in problems(doc, validator, tau)]
        failures += found
        if not found:
            print(
                f"ok {path.name}: {len(doc['widgets'])} widgets, {doc['screen_state']}"
            )
    for line in failures:
        print("FAIL", line)
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
