"""The bridge against a stand-in program: no Swift needed. See test_real_program.py."""

from __future__ import annotations

import json
import os
import sys
from pathlib import Path
from typing import Any

import pytest
from anchor_graph_builder.validator import (
    ENV_VALIDATOR,
    ENV_VALIDATOR_TIMEOUT,
    GraphError,
    GraphValidator,
    ValidatorError,
)

pytestmark = pytest.mark.skipif(
    os.name == "nt", reason="the stand-in program is a script with a #! line"
)

GRAPH: dict[str, Any] = {"graph_id": "g", "validated": False}
VALID = {"file": "f", "valid": True, "errors": []}
ERROR = {"kind": "order", "pointer": "/steps/3", "message": "a cannot start"}
INVALID = {"file": "f", "valid": False, "errors": [ERROR]}


@pytest.fixture
def stand_in(tmp_path: Path):
    """Makes a validator whose program is the given Python code."""

    def make(code: str, timeout: float = 30) -> GraphValidator:
        program = tmp_path / "stand-in"
        program.write_text(f"#!{sys.executable}\nimport json, os, sys, time\n{code}\n")
        program.chmod(0o755)
        return GraphValidator(program, timeout)

    return make


def says(report: Any, status: int) -> str:
    return f"print({json.dumps(report)!r}); sys.exit({status})"


def test_a_graph_that_passes_is_marked_validated(stand_in):
    result = stand_in(says(VALID, 0)).validate(GRAPH)
    assert result.graph == {"graph_id": "g", "validated": True}
    assert result.errors == ()
    assert GRAPH["validated"] is False  # the caller's graph is left alone


def test_a_graph_that_fails_gives_the_errors_and_no_graph(stand_in):
    # Its own claim to be validated counts for nothing.
    result = stand_in(says(INVALID, 1)).validate({**GRAPH, "validated": True})
    assert result.graph is None
    assert result.errors == (GraphError("order", "/steps/3", "a cannot start"),)
    assert str(result.errors[0]) == 'order at "/steps/3": a cannot start'


def test_the_graph_is_passed_as_a_file_never_on_the_command_line(stand_in, tmp_path):
    seen = tmp_path / "seen.json"
    code = (
        f"json.dump([sys.argv[1:], json.load(open(sys.argv[-1]))], "
        f"open({str(seen)!r}, 'w'))\n{says(VALID, 0)}"
    )
    graph = {"graph_id": "--help; $(touch x) `id`\n", "text": "Schraube lösen \ud800"}
    stand_in(code).validate(graph)
    arguments, received = json.loads(seen.read_text())
    assert received == graph
    assert arguments[0] == "--json" and len(arguments) == 2
    assert "touch" not in arguments[1]
    assert not Path(arguments[1]).exists()  # nothing is left behind


def test_add_structure_returns_the_graph_the_program_built(stand_in):
    built = {"graph_id": "g", "steps": ["added"], "validated": True}
    code = (
        "assert sys.argv[1:4] == ['--json', '--add-structure', '--output']\n"
        f"open(sys.argv[4], 'w').write({json.dumps(built)!r})\n{says(VALID, 0)}"
    )
    assert stand_in(code).validate(GRAPH, add_structure=True).graph == built


@pytest.mark.parametrize(
    ("written", "message"),
    [
        (None, "cannot run"),
        ("{", "unreadable output"),
        ("{}", "not marked validated"),
    ],
)
def test_add_structure_without_a_built_graph_is_an_error(stand_in, written, message):
    write = "" if written is None else f"open(sys.argv[4], 'w').write({written!r})\n"
    with pytest.raises(ValidatorError, match=message):
        stand_in(write + says(VALID, 0)).validate(GRAPH, add_structure=True)


@pytest.mark.parametrize(
    ("code", "message"),
    [
        ("sys.exit('graph.json: cannot read')", "disagrees|unreadable"),
        ("print('usage', file=sys.stderr); sys.exit(2)", "status 2: usage"),
        (says({**VALID, "file_error": "cannot write"}, 2), "status 2"),
        ("os.abort()", "status -"),
        # Claims to pass, then crashes.
        (f"print({json.dumps(VALID)!r}, flush=True); os.abort()", "status -"),
        ("", "unreadable output"),
        ("print('valid')", "unreadable output"),
        ("sys.stdout.buffer.write(b'\\xff')", "unreadable output"),
        ("print('[]')", "not a JSON object"),
        ("print('{}')", "unexpected output"),
        (says({"valid": True, "errors": None}, 0), "unexpected output"),
        (says({"valid": False, "errors": [{"kind": "order"}]}, 1), "unexpected output"),
        # The status and the report must agree.
        (says(VALID, 1), "disagrees"),
        (says(INVALID, 0), "disagrees"),
        (says({**VALID, "errors": [ERROR]}, 0), "disagrees"),
        (says({**INVALID, "errors": []}, 1), "disagrees"),
        (says({**VALID, "valid": "yes"}, 0), "disagrees"),
        (says({**VALID, "file_error": "cannot read"}, 0), "disagrees"),
    ],
)
def test_a_failed_run_is_neither_valid_nor_invalid(stand_in, code, message):
    with pytest.raises(ValidatorError, match=message):
        stand_in(code).validate(GRAPH)


def test_a_timeout_is_an_error(stand_in):
    code = f"print({json.dumps(VALID)!r}, flush=True); time.sleep(60)"
    with pytest.raises(ValidatorError, match="no answer within"):
        stand_in(code, timeout=0.5).validate(GRAPH)


def test_a_missing_program_is_an_error(tmp_path):
    with pytest.raises(ValidatorError, match="cannot run"):
        GraphValidator(tmp_path / "none", 30).validate(GRAPH)


def test_a_file_that_is_not_a_program_is_an_error(tmp_path):
    program = tmp_path / "notes.txt"
    program.write_text("not a program")
    with pytest.raises(ValidatorError, match="cannot run"):
        GraphValidator(program, 30).validate(GRAPH)


def test_settings_come_from_the_environment(tmp_path):
    env = {ENV_VALIDATOR: str(tmp_path / "v"), ENV_VALIDATOR_TIMEOUT: "2.5"}
    assert GraphValidator.from_env(env) == GraphValidator(tmp_path / "v", 2.5)


@pytest.mark.parametrize(
    ("change", "named"),
    [
        ({ENV_VALIDATOR: ""}, ENV_VALIDATOR),
        ({ENV_VALIDATOR: "anchor-validate"}, "absolute"),
        ({ENV_VALIDATOR_TIMEOUT: ""}, ENV_VALIDATOR_TIMEOUT),
        ({ENV_VALIDATOR_TIMEOUT: "soon"}, "not a number"),
        ({ENV_VALIDATOR_TIMEOUT: "0"}, "positive"),
        ({ENV_VALIDATOR_TIMEOUT: "nan"}, "positive"),
        ({ENV_VALIDATOR_TIMEOUT: "inf"}, "positive"),
    ],
)
def test_bad_settings_are_refused(change, named):
    env = {ENV_VALIDATOR: "/opt/v", ENV_VALIDATOR_TIMEOUT: "5", **change}
    with pytest.raises(ValidatorError, match=named):
        GraphValidator.from_env(env)
