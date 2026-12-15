import tomllib
from pathlib import Path

import anchor_server


def test_package_is_importable():
    pyproject = Path(__file__).resolve().parents[1] / "pyproject.toml"
    project = tomllib.loads(pyproject.read_text(encoding="utf-8"))["project"]
    assert anchor_server.__version__ == project["version"]
