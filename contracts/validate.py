"""Validate the contracts and their fixtures (PLAN.md Section 5, BOOT-03).

Run from the repository root:

    python contracts/validate.py            # everything
    python contracts/validate.py --only C1  # one contract

For each contract listed in contracts/contracts.yaml it checks that:

1. the schema is a valid JSON Schema 2020-12 document (C5: a valid OpenAPI 3.1 document);
2. every file under `<fixtures>/valid/` validates (a .jsonl file line by line);
3. every case in `<fixtures>/invalid.yaml` fails, and fails at the place the case names.
   A case is a valid fixture with one change applied as a JSON Patch, or a file of its own.
   Every error must sit at the named place, inside it, or on the path to it, so a case
   cannot pass because of an unrelated mistake.

It also runs the checks JSON Schema cannot express (CHECKS below): comparisons between two
settings of C3, and agreement between contracts, such as C2's reading sources and C9's
signal names. Exit status 0 when everything passes, 1 otherwise.
"""

from __future__ import annotations

import argparse
import copy
import json
import sys
from collections.abc import Callable, Iterator
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

import yaml
from jsonschema import Draft202012Validator
from jsonschema.exceptions import ValidationError
from referencing import Registry, Resource
from referencing.jsonschema import DRAFT202012

ROOT = Path(__file__).resolve().parent.parent
CONTRACTS = ROOT / "contracts"
FORMATS = {".json": "json", ".jsonl": "jsonl", ".yaml": "yaml", ".yml": "yaml"}

Json = Any


# ---------------------------------------------------------------- loading


def load(path: Path) -> Json:
    """Load a JSON, JSON Lines (as a list of lines) or YAML file."""
    text = path.read_text(encoding="utf-8")
    kind = FORMATS.get(path.suffix)
    if kind == "json":
        return json.loads(text)
    if kind == "jsonl":
        return [json.loads(line) for line in text.splitlines() if line.strip()]
    if kind == "yaml":
        return yaml.safe_load(text)
    raise ValueError(f"{path}: unknown file type")


def build_registry(base: str) -> Registry:
    """Every schema under contracts/, under its $id, plus the OpenAPI document."""
    resources = []
    for path in sorted(CONTRACTS.glob("*.schema.json")):
        doc = load(path)
        resources.append((doc["$id"], Resource.from_contents(doc, default_specification=DRAFT202012)))
    for path in sorted(CONTRACTS.glob("*.openapi.yaml")):
        doc = load(path)
        resources.append((base + path.name, Resource(contents=doc, specification=DRAFT202012)))
    return Registry().with_resources(resources)


# ---------------------------------------------------------------- JSON Patch (RFC 6902: add, replace, remove)


def _split(pointer: str) -> list[str]:
    if pointer == "":
        return []
    if not pointer.startswith("/"):
        raise ValueError(f"bad JSON pointer {pointer!r}")
    return [p.replace("~1", "/").replace("~0", "~") for p in pointer[1:].split("/")]


def _child(node: Json, key: str) -> Json:
    return node[int(key)] if isinstance(node, list) else node[key]


def apply_patch(doc: Json, ops: list[dict[str, Any]]) -> Json:
    """Return a copy of doc with the add, replace and remove operations applied."""
    doc = copy.deepcopy(doc)
    for op in ops:
        parts = _split(op["path"])
        if not parts:
            raise ValueError("a patch cannot replace the whole document")
        parent = doc
        for key in parts[:-1]:
            parent = _child(parent, key)
        last = parts[-1]
        kind = op["op"]
        if isinstance(parent, list):
            index = len(parent) if last == "-" else int(last)
            if kind == "add":
                parent.insert(index, op["value"])
            elif kind == "replace":
                parent[index] = op["value"]
            elif kind == "remove":
                del parent[index]
            else:
                raise ValueError(f"unsupported patch op {kind!r}")
        else:
            if kind in ("add", "replace"):
                if kind == "replace" and last not in parent:
                    raise KeyError(f"replace: {op['path']} does not exist")
                parent[last] = op["value"]
            elif kind == "remove":
                del parent[last]
            else:
                raise ValueError(f"unsupported patch op {kind!r}")
    return doc


# ---------------------------------------------------------------- errors


def pointer(path: Any) -> str:
    return "".join("/" + str(p).replace("~", "~0").replace("/", "~1") for p in path)


def related(found: str, expected: str) -> bool:
    """True if found is expected, inside it, or on the path to it. The root matches only itself."""
    if expected == "":
        return found == ""
    a, b = found + "/", expected + "/"
    return a.startswith(b) or b.startswith(a)


@dataclass
class Report:
    failures: list[str] = field(default_factory=list)
    passed: int = 0

    def ok(self) -> None:
        self.passed += 1

    def fail(self, message: str) -> None:
        self.failures.append(message)


# ---------------------------------------------------------------- checks JSON Schema cannot express

Check = Callable[[Json], Iterator[str]]


def check_config(doc: Json) -> Iterator[str]:
    """C3: the gate's two thresholds, and W5 lowest of the class thresholds (report 5.5.2, 5.9.2)."""
    if doc["c_low"] >= doc["c_high"]:
        yield "c_low_below_c_high"
    theta = doc["theta"]
    if any(theta["W5"] > v for v in theta.values()):
        yield "theta_w5_lowest"


def check_classes(doc: Json) -> Iterator[str]:
    """C9: every class name is unique across the detectors, and every signal name is unique."""
    names = [c["name"] for det in doc["detectors"].values() for c in det["classes"]]
    if len(names) != len(set(names)):
        yield "class_names_unique"
    signals = [s["name"] for s in doc["signals"]]
    if len(signals) != len(set(signals)):
        yield "signal_names_unique"


def check_model_card(doc: Json) -> Iterator[str]:
    """C7: one deployment threshold for each of the model's own classes, and no other (report 7.1.3)."""
    if set(doc["deploy_thresholds"]) != set(doc["classes"]):
        yield "thresholds_for_own_classes"


def check_asset_manifest(doc: Json) -> Iterator[str]:
    """C8: asset names are unique, since graphs and widgets refer to assets by name."""
    names = [a["name"] for a in doc["assets"]]
    if len(names) != len(set(names)):
        yield "asset_names_unique"


def check_widget_commands(doc: Json) -> Iterator[str]:
    """C10: ids, the W1 that goes with each hazard W5 (report 5.9.1), and the part-anchor limit.

    The limit is C3 `widget_limit` from config/anchor.default.json, so fixtures follow the default.
    """
    widgets = doc["widgets"]
    ids = [w["id"] for w in widgets]
    if len(ids) != len(set(ids)):
        yield "widget_ids_unique"
    w5_ids = {w["id"] for w in widgets if w["class"] == "W5"}
    if any(w.get("for_hazard") not in w5_ids for w in widgets if "for_hazard" in w):
        yield "for_hazard_names_a_w5"
    rule_w5 = {w["id"] for w in widgets if w["class"] == "W5" and w["origin"] == "hazard_rule"}
    if not rule_w5 <= {w.get("for_hazard") for w in widgets}:
        yield "hazard_w5_has_its_w1"
    limit = load(ROOT / "config/anchor.default.json")["widget_limit"]
    if sum(1 for w in widgets if w["anchor"] == "part") > limit:
        yield "part_widgets_within_limit"


CHECKS: dict[str, Check] = {
    "config": check_config,
    "classes": check_classes,
    "model_card": check_model_card,
    "asset_manifest": check_asset_manifest,
    "widget_commands": check_widget_commands,
}


# ---------------------------------------------------------------- one contract


@dataclass
class Contract:
    id: str
    name: str
    schema: str
    fixtures: Path
    pointer: str = ""
    check: str | None = None
    also_valid: list[Path] = field(default_factory=list)

    def label(self) -> str:
        return f"{self.id} {self.name}"


def validator_for(contract: Contract, base: str, registry: Registry) -> Draft202012Validator:
    uri = base + contract.schema + (("#" + contract.pointer) if contract.pointer else "")
    return Draft202012Validator({"$ref": uri}, registry=registry, format_checker=Draft202012Validator.FORMAT_CHECKER)


def errors_of(validator: Draft202012Validator, doc: Json, lines: bool, check: Check | None) -> list[tuple[str, str]]:
    """(place, message) for every error; a JSON Lines document is validated line by line."""
    found: list[tuple[str, str]] = []
    items = list(enumerate(doc)) if lines else [(None, doc)]
    for index, item in items:
        prefix = "" if index is None else f"/{index}"
        item_errors = [(prefix + pointer(e.absolute_path), _message(e)) for e in validator.iter_errors(item)]
        if check is not None and not item_errors:
            item_errors = [(f"{prefix}#{name}", f"check {name} failed") for name in check(item)]
        found.extend(item_errors)
    return found


def _message(error: ValidationError) -> str:
    text = error.message
    return text if len(text) < 160 else text[:157] + "..."


def run_contract(contract: Contract, base: str, registry: Registry, report: Report) -> None:
    validator = validator_for(contract, base, registry)
    check = CHECKS.get(contract.check) if contract.check else None
    valid_dir = contract.fixtures / "valid"
    files = sorted(p for p in valid_dir.glob("*") if p.suffix in FORMATS) + contract.also_valid
    if not files:
        report.fail(f"{contract.label()}: no valid fixtures in {valid_dir.relative_to(ROOT)}")
    for path in files:
        doc = load(path)
        lines = FORMATS[path.suffix] == "jsonl"
        errors = errors_of(validator, doc, lines, check)
        if errors:
            for place, message in errors[:5]:
                report.fail(f"{contract.label()}: {path.relative_to(ROOT)} {place or '/'}: {message}")
        else:
            report.ok()

    cases_file = contract.fixtures / "invalid.yaml"
    cases = load(cases_file) if cases_file.exists() else []
    if not cases:
        report.fail(f"{contract.label()}: no invalid cases in {cases_file.relative_to(ROOT)}")
    for case in cases:
        rule = case["rule"]
        if "file" in case:
            path = contract.fixtures / case["file"]
            doc = load(path)
        else:
            path = contract.fixtures / case["base"]
            doc = apply_patch(load(path), case["patch"])
        lines = FORMATS[path.suffix] == "jsonl"
        expect = case["expect"]
        errors = errors_of(validator, doc, lines, check)
        where = f"{contract.label()}: invalid case {rule!r}"
        if not errors:
            report.fail(f"{where} passed; it must fail at {expect}")
            continue
        if expect.startswith("#") or "#" in expect:
            hit = any(place == expect for place, _ in errors)
            stray = [e for e in errors if e[0] != expect]
        else:
            hit = any(related(place, expect) for place, _ in errors if "#" not in place)
            stray = [e for e in errors if "#" in e[0] or not related(e[0], expect)]
        if not hit:
            report.fail(f"{where} failed, but not at {expect}: {errors[:3]}")
        elif stray:
            report.fail(f"{where} also failed elsewhere: {stray[:3]}")
        else:
            report.ok()


# ---------------------------------------------------------------- the schemas themselves


def check_schemas(base: str, report: Report, wanted: set[str] | None) -> None:
    for path in sorted(CONTRACTS.glob("*.schema.json")):
        doc = load(path)
        if wanted and doc.get("x-contract") not in wanted:
            continue
        try:
            Draft202012Validator.check_schema(doc)
        except Exception as exc:  # noqa: BLE001 - report any schema error and go on
            report.fail(f"{path.name}: not a valid 2020-12 schema: {exc}")
            continue
        if doc.get("$id") != base + path.name:
            report.fail(f"{path.name}: $id must be {base + path.name}")
        elif not doc.get("x-contract") or not doc.get("x-version"):
            report.fail(f"{path.name}: x-contract and x-version are required")
        else:
            report.ok()
    if wanted and "C5" not in wanted:
        return
    from openapi_spec_validator import validate
    from openapi_spec_validator.readers import read_from_filename

    for path in sorted(CONTRACTS.glob("*.openapi.yaml")):
        spec, base_uri = read_from_filename(str(path))
        try:
            validate(spec, base_uri=base_uri)
        except Exception as exc:  # noqa: BLE001 - report any spec error and go on
            report.fail(f"{path.name}: not a valid OpenAPI document: {str(exc)[:300]}")
        else:
            report.ok()


# ---------------------------------------------------------------- agreement between contracts


def check_agreement(report: Report) -> None:
    """Rules that span two contracts (AGENTS.md Section 7, Identifiers)."""
    classes = load(CONTRACTS / "classes.yaml")
    by_detector = {name: {c["name"] for c in det["classes"]} for name, det in classes["detectors"].items()}
    signals = [s["name"] for s in classes["signals"]]
    obs = load(CONTRACTS / "observations.schema.json")
    sources = obs["$defs"]["source"]["enum"]
    _expect(report, sorted(sources) == sorted(signals), f"C2 reading sources {sources} must equal C9 signals {signals}")

    manifest = load(CONTRACTS / "fixtures/asset-manifest/valid/fixture-manifest.json")
    tools = {a["name"]: a for a in manifest["assets"] if a["kind"] == "tool"}
    for name, asset in tools.items():
        _expect(
            report,
            asset["detector_class"] in by_detector["tool"],
            f"C8 fixture: tool {name} maps to {asset['detector_class']}, not a C9 tool class",
        )

    for path in sorted((CONTRACTS / "fixtures/model-card/valid").glob("*.json")):
        card = load(path)
        if card["detector"] is None:
            continue
        unknown = set(card["classes"]) - by_detector[card["detector"]]
        _expect(report, not unknown, f"C7 fixture {path.name}: classes {sorted(unknown)} are not in C9")

    config = load(ROOT / "config/anchor.default.json")
    for detector, thresholds in config["ml"]["deploy_thresholds"].items():
        unknown = set(thresholds) - by_detector[detector]
        _expect(
            report, not unknown, f"C3 ml.deploy_thresholds.{detector}: {sorted(unknown)} are not C9 {detector} classes"
        )

    part_classes = by_detector["part"]
    for path in sorted((CONTRACTS / "fixtures/graph/valid").glob("*.json")):
        graph = load(path)
        for step in graph["steps"]:
            tool = step["tool"]
            _expect(
                report,
                tool is None or tool in tools,
                f"C1 fixture {path.name}: step {step['id']} names tool {tool}, not in the C8 fixture",
            )
        for fact in graph["facts"]:
            pc = fact.get("part_class")
            _expect(
                report,
                pc is None or pc in part_classes,
                f"C1 fixture {path.name}: fact {fact['id']} has part class {pc}, not in C9",
            )


def _expect(report: Report, condition: bool, message: str) -> None:
    if condition:
        report.ok()
    else:
        report.fail(message)


# ---------------------------------------------------------------- main


def read_manifest() -> tuple[str, list[Contract]]:
    manifest = load(CONTRACTS / "contracts.yaml")
    contracts = []
    for entry in manifest["contracts"]:
        contracts.append(
            Contract(
                id=entry["id"],
                name=entry["name"],
                schema=entry["schema"],
                fixtures=CONTRACTS / entry["fixtures"],
                pointer=entry.get("pointer", ""),
                check=entry.get("check"),
                also_valid=[ROOT / p for p in entry.get("also_valid", [])],
            )
        )
    return manifest["base"], contracts


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--only", action="append", help="contract id to check, such as C1; repeatable")
    args = parser.parse_args(argv)
    wanted = set(args.only) if args.only else None

    base, contracts = read_manifest()
    registry = build_registry(base)
    report = Report()
    check_schemas(base, report, wanted)
    for contract in contracts:
        if wanted is None or contract.id in wanted:
            run_contract(contract, base, registry, report)
    if wanted is None:
        check_agreement(report)

    for line in report.failures:
        print("FAIL", line)
    print(f"{report.passed} checks passed, {len(report.failures)} failed")
    return 1 if report.failures else 0


if __name__ == "__main__":
    sys.exit(main())
