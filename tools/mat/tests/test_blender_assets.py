"""Runs the asset tests (AS-02) as part of ``make ci-as``.

The tests are in ``tools/blender/tests``. They need Blender's own environment, which
``build_assets.py`` makes, because ``bpy`` needs NumPy 1 and this package's OpenCV
needs NumPy 2. ``make ci-as`` runs only this folder, and the Makefile belongs to
BOOT; notes/AS-02.md proposes the change that would replace this file.
"""

import subprocess
import sys
from pathlib import Path

BUILD = Path(__file__).resolve().parents[2] / "blender" / "build_assets.py"


def test_blender_assets():
    done = subprocess.run(
        [sys.executable, str(BUILD), "--test"],
        capture_output=True,
        text=True,
        check=False,
    )
    assert done.returncode == 0, done.stdout + done.stderr
