"""Tests that start Blender (AS-02). CI does not run them: they need ``bpy``.

    python tools/blender/build_assets.py --test

Blender runs in its own process, as in the real build: it carries its own copy of the
USD library. The tests that need no Blender are in
``tools/mat/tests/test_blender_assets.py``; ``--test`` runs both.
"""

from __future__ import annotations

import importlib.util
import json
import subprocess
import sys

import pytest

if importlib.util.find_spec("bpy") is None:
    pytest.skip(
        "needs Blender: run build_assets.py --test instead", allow_module_level=True
    )

import check_assets
import shapes

CONFIG = shapes.load_config()


def build(folder):
    command = [sys.executable, shapes.HERE / "export.py", "--out", folder]
    done = subprocess.run(command, capture_output=True, text=True, check=False)
    assert done.returncode == 0, done.stdout + done.stderr
    return folder


@pytest.fixture(scope="module")
def built(tmp_path_factory):
    return build(tmp_path_factory.mktemp("first") / "assets")


def test_build_passes_every_check(built):
    assert len(check_assets.check_folder(built, CONFIG)) == len(CONFIG["assets"])


def test_build_is_repeatable(built, tmp_path):
    again = build(tmp_path / "assets")
    files = sorted(p.relative_to(built) for p in built.rglob("*") if p.is_file())
    assert files == sorted(
        p.relative_to(again) for p in again.rglob("*") if p.is_file()
    )
    for path in files:
        assert (built / path).read_bytes() == (again / path).read_bytes(), path


def test_committed_manifest_is_what_a_build_writes(built):
    """Hashes are left out: another processor or system may round the last bit of a
    normal differently."""

    def comparable(folder):
        doc = json.loads((folder / "manifest.json").read_text("utf-8"))
        del doc["generator"]["code_revision"]
        for asset in doc["assets"]:
            for entry in asset["files"].values():
                del entry["sha256"]
        return doc

    assert comparable(check_assets.ROOT / "assets") == comparable(built)
