"""Tests for contracts/validate.py: the patch helper, error matching, and a full run (BOOT-03)."""

from __future__ import annotations

import importlib.util
import json
import shutil
import sys
from pathlib import Path

import pytest

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent

_spec = importlib.util.spec_from_file_location("validate", HERE.parent / "validate.py")
assert _spec is not None and _spec.loader is not None
validate = importlib.util.module_from_spec(_spec)
sys.modules["validate"] = validate
_spec.loader.exec_module(validate)


def test_patch_add_replace_remove() -> None:
    doc = {"a": {"b": [1, 2, 3]}, "c": 1}
    out = validate.apply_patch(
        doc,
        [
            {"op": "add", "path": "/a/b/-", "value": 4},
            {"op": "add", "path": "/a/b/0", "value": 0},
            {"op": "replace", "path": "/c", "value": 2},
            {"op": "remove", "path": "/a/b/1"},
            {"op": "add", "path": "/d~1e", "value": True},
        ],
    )
    assert out == {"a": {"b": [0, 2, 3, 4]}, "c": 2, "d/e": True}
    assert doc == {"a": {"b": [1, 2, 3]}, "c": 1}, "the original is not changed"


def test_patch_rejects_replacing_a_missing_key_and_the_whole_document() -> None:
    with pytest.raises(KeyError):
        validate.apply_patch({"a": 1}, [{"op": "replace", "path": "/b", "value": 2}])
    with pytest.raises(ValueError):
        validate.apply_patch({"a": 1}, [{"op": "replace", "path": "", "value": 2}])


@pytest.mark.parametrize(
    ("found", "expected", "result"),
    [
        ("/a/b", "/a/b", True),
        ("/a/b/c", "/a/b", True),  # inside the expected place
        ("/a", "/a/b", False),  # an ancestor is not the place
        ("/a/bc", "/a/b", False),  # a sibling whose name starts the same
        ("/x", "/a/b", False),
        ("", "", True),
        ("/a", "", False),  # the root matches only itself
        ("", "/a", False),  # nor is the root
    ],
)
def test_related(found: str, expected: str, result: bool) -> None:
    assert validate.related(found, expected) is result


def test_false_subschema_reported_at_its_property() -> None:
    from jsonschema import Draft202012Validator

    schema = {"properties": {"x": {"properties": {"a": False}}}}
    doc = {"x": {"a": "v", "b": "w"}}
    errors = validate.errors_of(Draft202012Validator(schema), doc, False, None)
    assert [place for place, _ in errors] == ["/x/a"]


def _config_contract(tmp_path: Path, cases: list[dict]) -> validate.Contract:
    (tmp_path / "valid").mkdir()
    shutil.copy(ROOT / "config/anchor.default.json", tmp_path / "valid/default.json")
    (tmp_path / "invalid.yaml").write_text(json.dumps(cases), encoding="utf-8")
    return validate.Contract(
        id="C3",
        name="config",
        schema="config.schema.json",
        fixtures=tmp_path,
        check="config",
    )


def _run(contract: validate.Contract) -> validate.Report:
    base, _ = validate.read_manifest()
    report = validate.Report()
    validate.run_contract(contract, base, validate.build_registry(base), report)
    return report


def test_a_case_failing_at_the_named_place_passes(tmp_path: Path) -> None:
    case = {
        "rule": "r",
        "base": "valid/default.json",
        "patch": [{"op": "replace", "path": "/t_conf", "value": -1}],
        "expect": "/t_conf",
    }
    report = _run(_config_contract(tmp_path, [case]))
    assert report.failures == []
    assert report.passed == 2


def test_a_case_failing_elsewhere_is_reported(tmp_path: Path) -> None:
    case = {
        "rule": "r",
        "base": "valid/default.json",
        "patch": [{"op": "replace", "path": "/t_conf", "value": -1}],
        "expect": "/min_time",
    }
    report = _run(_config_contract(tmp_path, [case]))
    assert len(report.failures) == 1 and "not at /min_time" in report.failures[0]


def test_a_case_that_does_not_fail_is_reported(tmp_path: Path) -> None:
    case = {
        "rule": "r",
        "base": "valid/default.json",
        "patch": [{"op": "replace", "path": "/t_conf", "value": 0.6}],
        "expect": "/t_conf",
    }
    report = _run(_config_contract(tmp_path, [case]))
    assert len(report.failures) == 1 and "passed" in report.failures[0]


def test_a_semantic_check_is_matched_by_name(tmp_path: Path) -> None:
    case = {
        "rule": "r",
        "base": "valid/default.json",
        "patch": [{"op": "replace", "path": "/c_low", "value": 0.9}],
        "expect": "#c_low_below_c_high",
    }
    report = _run(_config_contract(tmp_path, [case]))
    assert report.failures == []


def test_every_contract_and_fixture_passes(capsys: pytest.CaptureFixture[str]) -> None:
    assert validate.main([]) == 0, capsys.readouterr().out
