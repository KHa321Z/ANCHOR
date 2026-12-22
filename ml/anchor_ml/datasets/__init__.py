"""Dataset tooling (ML-01): converters, manifests with hashes, split enforcement.

Report 7.1.2. ``load`` is what training and evaluation call; the command line in
``__main__.py`` builds and verifies manifests.
"""

from anchor_ml.datasets.convert import Box, DataError, class_names
from anchor_ml.datasets.manifest import Dataset, Image, build, load, verify
from anchor_ml.datasets.splits import LeakError, SplitError

__all__ = [
    "Box",
    "DataError",
    "Dataset",
    "Image",
    "LeakError",
    "SplitError",
    "build",
    "class_names",
    "load",
    "verify",
]
