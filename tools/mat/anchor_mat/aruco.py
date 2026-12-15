"""ArUco marker cells, taken from OpenCV's predefined dictionaries.

The mat's markers come from OpenCV itself, so a detector built on OpenCV (pyref,
and the iOS port of it) reads exactly the codes printed here
(docs/implementation-plan.md, "The mat"; PLAN.md D5).
"""

from __future__ import annotations

import numpy as np


def dictionary(name: str):
    """The OpenCV dictionary called ``name``, for example ``DICT_4X4_50``."""
    import cv2

    code = getattr(cv2.aruco, name, None)
    if not name.startswith("DICT_") or not isinstance(code, int):
        raise ValueError(f"unknown ArUco dictionary {name!r}")
    return cv2.aruco.getPredefinedDictionary(code)


def marker_cells(name: str, marker_id: int) -> np.ndarray:
    """The marker as a square of cells, row 0 at the top: True is black.

    The grid includes the one-cell black border, so it is ``markerSize + 2`` cells
    on a side, and matches ``cv2.aruco.generateImageMarker`` cell for cell.
    """
    import cv2

    d = dictionary(name)
    count = d.bytesList.shape[0]
    if not 0 <= marker_id < count:
        raise ValueError(f"{name} has ids 0 to {count - 1}, not {marker_id}")
    n = d.markerSize
    bits = cv2.aruco.Dictionary.getBitsFromByteList(
        d.bytesList[marker_id : marker_id + 1], n
    )
    cells = np.ones((n + 2, n + 2), dtype=bool)  # the black border
    cells[1:-1, 1:-1] = bits == 0  # OpenCV: bit 1 is white
    return cells


def id_count(name: str) -> int:
    return int(dictionary(name).bytesList.shape[0])
