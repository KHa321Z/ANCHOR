"""The bridge against the real ``anchor-validate`` on the C1 fixtures.

Skipped unless ANCHOR_SERVER_VALIDATOR names the program (notes/GR-02.md says how to
build it). If it is set and the program does not run, these tests fail.
"""

from __future__ import annotations

import json
import os
from pathlib import Path
from typing import Any

import pytest
import yaml
from anchor_graph_builder.validator import ENV_VALIDATOR, GraphValidator

# contracts/validate.py, on the path through pyproject.toml.
from validate import apply_patch, related

pytestmark = pytest.mark.skipif(
    not os.environ.get(ENV_VALIDATOR),
    reason=f"{ENV_VALIDATOR} is not set: no anchor-validate program to run",
)

FIXTURES = Path(__file__).resolve().parents[3] / "contracts" / "fixtures" / "graph"
VALID = sorted((FIXTURES / "valid").glob("*.json"))
INVALID = yaml.safe_load((FIXTURES / "invalid.yaml").read_text(encoding="utf-8"))
# invalid.yaml names three cases by a check of contracts/validate.py, not by a place.
# These are the places CORE-02's tests expect for them (GraphValidatorTests.swift).
CHECK_PLACES = {
    "#one_battery_connector": "/facts",
    "#battery_hazard_rule_on_marked_fact": "/hazard_rules",
    "#inside_steps_need_battery_unplugged": "/steps/9/pre",
}


def read(path: Path) -> dict[str, Any]:
    return json.loads(path.read_text(encoding="utf-8"))


@pytest.fixture
def validator() -> GraphValidator:
    return GraphValidator(Path(os.environ[ENV_VALIDATOR]), timeout=60)


@pytest.mark.parametrize("path", VALID, ids=lambda p: p.stem)
def test_valid_fixtures_pass(validator, path):
    graph = {**read(path), "validated": False}
    result = validator.validate(graph)
    assert result.errors == ()
    assert result.graph == {**graph, "validated": True}


@pytest.mark.parametrize("case", INVALID, ids=lambda c: c["rule"])
def test_invalid_fixtures_fail_at_the_expected_place(validator, case):
    result = validator.validate(
        apply_patch(read(FIXTURES / case["base"]), case["patch"])
    )
    assert result.graph is None
    assert result.errors
    expected = CHECK_PLACES.get(case["expect"], case["expect"])
    assert all(related(e.pointer, expected) for e in result.errors), result.errors


@pytest.mark.parametrize("path", VALID, ids=lambda p: p.stem)
def test_structure_is_added_to_a_graph_without_it(validator, path):
    graph = read(path)
    forward = {s["id"] for s in graph["steps"] if s["phase"] != "reassembly"}
    graph["steps"] = [s for s in graph["steps"] if s["id"] in forward]
    graph["plan"] = sorted({s["group"] for s in graph["steps"]})
    graph["validated"] = False
    assert validator.validate(graph).errors  # incomplete as it stands
    result = validator.validate(graph, add_structure=True)
    assert result.errors == ()
    assert result.graph is not None
    assert result.graph["validated"] is True
    assert len(result.graph["steps"]) > len(forward)


def test_a_graph_json_cannot_hold_is_invalid_not_a_failed_run(validator):
    graph = {**read(VALID[0]), "confidence": float("nan")}
    [error] = validator.validate(graph).errors
    assert (error.kind, error.pointer) == ("schema", "")
