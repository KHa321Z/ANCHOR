"""Write the reference identities with Ultralytics' ByteTrack (CORE-11).

Runs ``BYTETracker`` with the settings of its own ``bytetrack.yaml`` on each
``<clip>.detections.jsonl`` and writes ``<clip>.reference.jsonl``: for each frame, the
identity of each box, or null for a box in no reported track. ``reference.json`` records the
packages, the settings and the SHA-256 of each detections file. Nothing here reads the Swift
tracker or its output.

Ultralytics is AGPL-3.0. It is installed apart to run this and is no dependency of the
repository; none of its code is copied here or into the Swift tracker. From the repository
root, in a Python 3.11 environment of its own:

    pip install ultralytics==8.4.253 lap==0.5.14 numpy==2.4.6 torch==2.16.0
    python core/Tests/Tracker/make_reference.py
"""

from __future__ import annotations

import hashlib
import json
from importlib.metadata import version
from pathlib import Path

import numpy as np
from ultralytics.engine.results import Boxes
from ultralytics.trackers.byte_tracker import BYTETracker
from ultralytics.utils import YAML, IterableSimpleNamespace
from ultralytics.utils.checks import check_yaml

HERE = Path(__file__).resolve().parent
FRAME_SHAPE = (1440, 1920)


def identities(tracker: BYTETracker, boxes: list[list[float]]) -> list[int | None]:
    """One frame's identities, in the order of ``boxes``. All boxes have one class."""
    rows = np.array([[*b, 0] for b in boxes], dtype=np.float32).reshape(-1, 6)
    ids: list[int | None] = [None] * len(boxes)
    for track in tracker.update(Boxes(rows, FRAME_SHAPE)):
        ids[int(track[7])] = int(track[4])
    return ids


def main() -> None:
    settings = YAML.load(check_yaml("bytetrack.yaml"))
    hashes = {}
    for path in sorted(HERE.glob("*.detections.jsonl")):
        clip = path.name.removesuffix(".detections.jsonl")
        hashes[clip] = hashlib.sha256(path.read_bytes()).hexdigest()
        tracker = BYTETracker(IterableSimpleNamespace(**settings))
        frames = [
            json.loads(line) for line in path.read_text(encoding="utf-8").splitlines()
        ]
        lines = [
            json.dumps(identities(tracker, f["boxes"]), separators=(",", ":"))
            for f in frames
        ]
        (HERE / f"{clip}.reference.jsonl").write_text(
            "\n".join(lines) + "\n", encoding="utf-8", newline="\n"
        )
    record = {
        "tracker": "ultralytics.trackers.byte_tracker.BYTETracker",
        "packages": {p: version(p) for p in ("ultralytics", "lap", "numpy", "torch")},
        "licences": {"ultralytics": "AGPL-3.0", "lap": "BSD-2-Clause"},
        "settings": settings,
        "detections_sha256": hashes,
    }
    text = json.dumps(record, indent=2) + "\n"
    (HERE / "reference.json").write_text(text, encoding="utf-8", newline="\n")


if __name__ == "__main__":
    main()
