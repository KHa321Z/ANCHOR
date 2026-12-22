"""The scripts here are run as files, not installed, so tests import them by path."""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
