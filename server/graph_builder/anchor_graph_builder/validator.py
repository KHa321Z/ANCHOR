"""The validator bridge (GR-02): the server checks a graph by running ``anchor-validate``.

Report 5.3.4, Algorithm 1; FR-20. The rules live in ``core/`` only (CORE-02): this module
holds none of them, and there is no Python copy (ADR-GR-02-validator-bridge).

A check ends in one of three ways, never mixed:

- the graph passed: ``ValidationResult.graph`` is the graph, marked ``validated``;
- the graph failed: ``ValidationResult.errors`` says why, for the model that wrote it;
- the check itself failed: ``ValidatorError``. That says nothing about the graph.
"""

from __future__ import annotations

import json
import math
import os
import subprocess
import tempfile
from collections.abc import Mapping
from dataclasses import dataclass
from pathlib import Path
from typing import Any

# Server settings, read from the environment like the others (notes/SRV-03.md). Neither
# has a default: where the program is, and how long it may take, depend on the machine.
ENV_VALIDATOR = "ANCHOR_SERVER_VALIDATOR"
ENV_VALIDATOR_TIMEOUT = "ANCHOR_SERVER_VALIDATOR_TIMEOUT"

# anchor-validate's exit statuses that are about the graph; any other is a failed run.
PASSED = 0
FAILED = 1


class ValidatorError(Exception):
    """The check could not be made: the graph is neither valid nor invalid."""


@dataclass(frozen=True)
class GraphError:
    """One error of ``anchor-validate``, as it reports it."""

    kind: str
    pointer: str  # JSON Pointer into the graph; "" is the root
    message: str

    def __str__(self) -> str:
        return f'{self.kind} at "{self.pointer}": {self.message}'


@dataclass(frozen=True)
class ValidationResult:
    """The validated graph, or the errors: always exactly one of the two."""

    graph: dict[str, Any] | None = None
    errors: tuple[GraphError, ...] = ()


@dataclass(frozen=True)
class GraphValidator:
    """Runs one ``anchor-validate`` program."""

    program: Path  # absolute, so it is never looked up on PATH
    timeout: float  # seconds

    def __post_init__(self) -> None:
        if not self.program.is_absolute():
            raise ValidatorError(f"{ENV_VALIDATOR} must be an absolute path")
        if not (math.isfinite(self.timeout) and self.timeout > 0):
            raise ValidatorError(f"{ENV_VALIDATOR_TIMEOUT} must be a positive number")

    @classmethod
    def from_env(cls, env: Mapping[str, str] | None = None) -> GraphValidator:
        env = os.environ if env is None else env
        for name in (ENV_VALIDATOR, ENV_VALIDATOR_TIMEOUT):
            if not env.get(name):
                raise ValidatorError(f"{name} is not set")
        try:
            timeout = float(env[ENV_VALIDATOR_TIMEOUT])
        except ValueError as exc:
            raise ValidatorError(f"{ENV_VALIDATOR_TIMEOUT} is not a number") from exc
        return cls(Path(env[ENV_VALIDATOR]), timeout)

    def validate(
        self, graph: dict[str, Any], *, add_structure: bool = False
    ) -> ValidationResult:
        """Check a C1 graph. Raises ValidatorError if the check could not be made.

        With ``add_structure``, for a graph as a model wrote it, the program first adds
        the structure that code adds (report 5.3.2, invariant 3). The graph returned is
        then the one it built, and the errors point into that one.
        """
        try:
            # The graph travels in a file. The command line holds only fixed options and
            # paths this function makes, and there is no shell.
            with tempfile.TemporaryDirectory(prefix="anchor-validate-") as folder:
                source = Path(folder, "graph.json")
                built = Path(folder, "built.json")
                data = json.dumps(graph).encode("ascii")
                source.write_bytes(data)
                options = ["--json"]
                if add_structure:
                    options += ["--add-structure", "--output", str(built)]
                errors = self._run([*options, str(source)])
                if errors:
                    return ValidationResult(errors=errors)
                passed = _object(built.read_bytes() if add_structure else data)
        except OSError as exc:
            raise ValidatorError(f"cannot run {self.program}: {exc}") from exc
        if add_structure and passed.get("validated") is not True:
            raise ValidatorError("the built graph is not marked validated")
        # The only place that marks a graph: after the program has passed these bytes.
        return ValidationResult(graph={**passed, "validated": True})

    def _run(self, arguments: list[str]) -> tuple[GraphError, ...]:
        """The errors of one graph; empty only if the program says that it passed."""
        try:
            done = subprocess.run(
                [str(self.program), *arguments],
                stdin=subprocess.DEVNULL,
                capture_output=True,
                timeout=self.timeout,
                check=False,
            )
        except subprocess.TimeoutExpired as exc:
            raise ValidatorError(f"no answer within {self.timeout} s") from exc
        if done.returncode not in (PASSED, FAILED):
            said = done.stderr.decode("utf-8", "replace").strip().partition("\n")[0]
            raise ValidatorError(f"stopped with status {done.returncode}: {said}")
        report = _object(done.stdout)
        try:
            errors = tuple(
                GraphError(e["kind"], e["pointer"], e["message"])
                for e in report["errors"]
            )
            valid = report["valid"]
        except (KeyError, TypeError) as exc:
            raise ValidatorError(f"unexpected output: {exc!r}") from exc
        # The status, "valid" and the list must tell the same story.
        passed = done.returncode == PASSED
        if valid is not passed or bool(errors) is passed or "file_error" in report:
            raise ValidatorError(
                f"status {done.returncode} disagrees with the output: valid {valid!r}, "
                f"{len(errors)} errors"
            )
        return errors


def _object(data: bytes) -> dict[str, Any]:
    """One JSON object that the program wrote."""
    try:
        value = json.loads(data)
    except ValueError as exc:  # not JSON, or not UTF-8
        raise ValidatorError(f"unreadable output: {exc}") from exc
    if not isinstance(value, dict):
        raise ValidatorError("unreadable output: not a JSON object")
    return value
