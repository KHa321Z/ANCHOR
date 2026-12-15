"""Tests for .gitattributes (BOOT-01): hashed files check out with LF.

The configuration hash, data manifest hashes and asset hashes cover a file's
exact bytes (contracts C3, C5, C6, C7, C8). A checkout with core.autocrlf on
would turn those files into CRLF and change their hash, so .gitattributes pins
them to LF. These tests fail if a rule is dropped or weakened.
"""

from __future__ import annotations

import subprocess
from pathlib import Path

import pytest

REPO_ROOT = Path(__file__).resolve().parents[2]

# Folders whose files are hashed, and a sample path in each. Sample paths need
# not exist: git check-attr reads only the rules.
HASHED_DIRS = ("config", "contracts", "data-manifests", "assets")
SAMPLE_PATHS = (
    "config/anchor.default.json",
    "contracts/fixtures/config/valid/new-fixture.json",
    "contracts/fixtures/observations/valid/new-stream.jsonl",
    "data-manifests/new-dataset.json",
    "assets/manifest.json",
)
UNION_DOCS = ("docs/measurements.md", "docs/report-deltas.md", "docs/risks.md")


def git(*args: str, stdin: bytes | None = None) -> bytes:
    return subprocess.run(
        ["git", *args], cwd=REPO_ROOT, input=stdin, capture_output=True, check=True
    ).stdout


def attrs(paths: list[str] | tuple[str, ...], *names: str) -> dict[str, dict[str, str]]:
    """Map each path to its attribute values, as git check-attr reports them.

    NUL-separated input and output, so no newline translation can alter a path.
    """
    out = git(
        "check-attr",
        "-z",
        "--stdin",
        *names,
        stdin=b"\0".join(p.encode() for p in paths) + b"\0",
    ).decode()
    fields = out.split("\0")[:-1]
    result: dict[str, dict[str, str]] = {}
    for i in range(0, len(fields), 3):
        path, name, value = fields[i : i + 3]
        result.setdefault(path, {})[name] = value
    return result


@pytest.mark.parametrize("path", SAMPLE_PATHS)
def test_hashed_path_checks_out_with_lf(path: str) -> None:
    got = attrs([path], "text", "eol")[path]
    assert got["eol"] == "lf", f"{path}: eol is {got['eol']}, want lf"
    assert got["text"] in ("set", "auto"), f"{path}: text is {got['text']}"


def test_config_is_always_text() -> None:
    # The configuration hash is the one gate GF records (INT-02): no detection.
    path = "config/anchor.default.json"
    assert attrs([path], "text")[path]["text"] == "set"


def test_every_tracked_hashed_file_is_lf() -> None:
    tracked = git("ls-files", "-z", "--", *HASHED_DIRS).decode().split("\0")[:-1]
    assert "config/anchor.default.json" in tracked
    bad = {
        p: a
        for p, a in attrs(tracked, "text", "eol").items()
        if a["text"] != "unset" and a["eol"] != "lf"
    }
    assert not bad, f"tracked files without eol=lf: {sorted(bad)}"


def test_binary_assets_stay_binary() -> None:
    got = attrs(["assets/mat.png", "assets/mat.pdf"], "text")
    assert got["assets/mat.png"]["text"] == "unset"
    assert got["assets/mat.pdf"]["text"] == "unset"


def test_union_merge_rules_kept() -> None:
    got = attrs(list(UNION_DOCS), "merge")
    for doc in UNION_DOCS:
        assert got[doc]["merge"] == "union", doc


def test_committed_config_blob_is_lf() -> None:
    blob = git("cat-file", "blob", "HEAD:config/anchor.default.json")
    assert b"\r" not in blob
