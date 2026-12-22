"""Rebuild every asset and the manifest with Blender run headless: ``make assets``.

Blender comes from the ``bpy`` package, pinned in ``requirements.txt``. The first run
installs it into ``build/blender-env/`` (about 1.2 GB, ignored by git); later runs
reuse it. The steps run there, one process each:

1. ``export.py`` builds the meshes and writes the USDZ and GLB files and the manifest;
2. ``check_assets.py`` reads those files back, without Blender, and checks them.

Only files that pass replace the ones in ``assets/``. ``make ci-as`` runs step 2 on
the committed files; it never installs or starts Blender. ``--test`` does.

    make assets                                   # build, check, install into assets/
    make assets ARGS=--previews                   # also render assets/previews/
    python tools/blender/build_assets.py --test   # the tests, in the same environment
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
import venv
from pathlib import Path

import shapes

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
ENV_DIR = ROOT / "build" / "blender-env"
REQUIREMENTS = HERE / "requirements.txt"
PYTHON_FOR_BPY = (3, 11)  # the only version bpy 4.5 has wheels for


def environment() -> Path:
    """The Python of the Blender environment, made or remade when needed."""
    folder = "Scripts/python.exe" if os.name == "nt" else "bin/python"
    python = ENV_DIR / folder
    stamp = ENV_DIR / "requirements.sha256"
    wanted = hashlib.sha256(REQUIREMENTS.read_bytes()).hexdigest()
    if python.exists() and stamp.exists() and stamp.read_text() == wanted:
        return python
    if sys.version_info[:2] != PYTHON_FOR_BPY:
        need = ".".join(map(str, PYTHON_FOR_BPY))
        sys.exit(
            f"make assets: Blender's bpy package needs Python {need}, this is "
            f"{sys.version.split()[0]}. Run: make assets PYTHON=python{need}"
        )
    print(f"make assets: installing Blender into {ENV_DIR} (first run)", flush=True)
    venv.create(ENV_DIR, clear=True, with_pip=True)
    pip = [str(python), "-m", "pip", "install", "--quiet", "-r", str(REQUIREMENTS)]
    subprocess.run(pip, check=True)
    stamp.write_text(wanted)
    return python


def run(python: Path, *args: str | Path) -> None:
    done = subprocess.run([str(python), *map(str, args)], cwd=ROOT, check=False)
    if done.returncode:
        sys.exit(done.returncode)


def install(built: Path, out: Path) -> None:
    """Copy a checked build to ``out``. Models and previews that the last build wrote
    there and this one does not make are removed: those the old manifest lists, in the
    folders and of the types this command writes. Nothing else is touched."""

    def listed(folder: Path) -> tuple[set[str], set[str]]:
        path = folder / "manifest.json"
        assets = json.loads(path.read_text("utf-8"))["assets"] if path.exists() else []
        files = {f["path"] for a in assets for f in a["files"].values()}
        return files, {a["name"] for a in assets}

    (old_files, old_names), (new_files, new_names) = listed(out), listed(built)
    for folder in shapes.FOLDERS.values():
        for path in [*(out / folder).glob("*.glb"), *(out / folder).glob("*.usdz")]:
            if path.relative_to(out).as_posix() in old_files - new_files:
                path.unlink()
    for path in (out / "previews").glob("*.png"):
        if path.stem in old_names - new_names:
            path.unlink()
    shutil.copytree(built, out, dirs_exist_ok=True)


def main(argv: list[str] | None = None) -> None:
    parser = argparse.ArgumentParser(description="Build the 3D assets (AS-02).")
    parser.add_argument("--out", type=Path, default=ROOT / "assets")
    parser.add_argument("--previews", action="store_true", help="also render PNGs")
    parser.add_argument("--test", action="store_true", help="run the tests instead")
    args = parser.parse_args(argv)
    python = environment()
    if args.test:
        tests = (HERE / "tests", ROOT / "tools/mat/tests/test_blender_assets.py")
        run(python, "-m", "pytest", "-q", "-p", "no:cacheprovider", *tests)
        return
    with tempfile.TemporaryDirectory() as tmp:
        built = Path(tmp) / "assets"
        previews = ["--previews"] if args.previews else []
        run(python, HERE / "export.py", "--out", built, *previews)
        run(python, HERE / "check_assets.py", built)
        install(built, args.out)
    print(f"make assets: written to {args.out}")


if __name__ == "__main__":
    main()
