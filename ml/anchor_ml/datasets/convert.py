"""Converters: COCO and YOLO labels to one form, with C9 class names.

Report 7.1.2, step 3: every source name is mapped explicitly, and the converter
stops on an unknown one, so no label is dropped silently.
"""

import json
import re
from collections.abc import Mapping, Sequence
from dataclasses import dataclass
from pathlib import Path, PurePosixPath

import yaml

CLASSES = Path(__file__).resolve().parents[3] / "contracts" / "classes.yaml"


class DataError(Exception):
    """The data on disk, the spec or the manifest is wrong or inconsistent."""


@dataclass(frozen=True)
class Box:
    """One label: a C9 class name and a box in pixels, from its top-left corner."""

    name: str
    x: float
    y: float
    w: float
    h: float


@dataclass(frozen=True)
class Labels:
    """The labels of one image, and what its annotation file says about it."""

    width: int
    height: int
    boxes: tuple[Box, ...]
    group: str = ""


def class_names(detector: str, path: Path = CLASSES) -> tuple[str, ...]:
    """The class names of one detector in the class sheet (C9)."""
    sheet = yaml.safe_load(path.read_text(encoding="utf-8"))
    if detector not in sheet["detectors"]:
        raise DataError(f"C9 has no detector {detector!r}")
    return tuple(c["name"] for c in sheet["detectors"][detector]["classes"])


def check_class_map(class_map: Mapping[str, str | None], detector: str) -> None:
    """Every target is a C9 class of ``detector``, or None: dropped on purpose."""
    known = class_names(detector)
    for name, target in class_map.items():
        if target is not None and target not in known:
            raise DataError(f"{name!r} maps to {target!r}, not a C9 {detector} class")


def _targets(
    names: Mapping[int, str], class_map: Mapping[str, str | None], where: str
) -> dict[int, str | None]:
    unknown = sorted({n for n in names.values() if n not in class_map})
    if unknown:
        raise DataError(f"{where}: no mapping for class names {unknown}")
    return {i: class_map[n] for i, n in names.items()}


def _box(name: str, x: float, y: float, w: float, h: float, where: str) -> Box:
    if not (w > 0 and h > 0):  # also catches NaN
        raise DataError(f"{where}: a {name} box has no area ({w} x {h})")
    return Box(name, x, y, w, h)


def original_name(path: str) -> str:
    """The image a file was exported from: Roboflow names copies ``x.rf.<hash>``."""
    name = PurePosixPath(path).name
    return name.split(".rf.")[0] if ".rf." in name else PurePosixPath(path).stem


def read_coco(
    path: Path, class_map: Mapping[str, str | None], folder: str = ""
) -> dict[str, Labels]:
    """Read a COCO file. Keys are image paths under the data root.

    ``folder`` goes in front of each file name; Roboflow writes bare names.
    """
    data = json.loads(path.read_text(encoding="utf-8"))
    names = {c["id"]: c["name"] for c in data["categories"]}
    targets = _targets(names, class_map, path.name)
    boxes: dict[int, list[Box]] = {im["id"]: [] for im in data["images"]}
    for a in data["annotations"]:
        if a["image_id"] not in boxes or a["category_id"] not in targets:
            raise DataError(f"{path.name}: annotation {a['id']} points nowhere")
        name = targets[a["category_id"]]
        if name is not None:
            boxes[a["image_id"]].append(_box(name, *a["bbox"], where=path.name))
    out: dict[str, Labels] = {}
    for im in data["images"]:
        file = im["file_name"].replace("\\", "/")
        key = str(PurePosixPath(folder) / file)
        if re.match(r"[A-Za-z]:|/", file) or ".." in PurePosixPath(key).parts:
            raise DataError(f"{path.name}: {key} is not a path under the data root")
        if key in out:
            raise DataError(f"{path.name}: {key} is listed twice")
        out[key] = Labels(
            im["width"], im["height"], tuple(boxes[im["id"]]), im.get("group") or ""
        )
    return out


def yolo_label_path(image: str) -> str:
    """``.../images/x/a.jpg`` to ``.../labels/x/a.txt``, as Ultralytics does."""
    head, sep, tail = image.rpartition("/images/")
    if not sep:
        raise DataError(f"{image}: a YOLO image lies under a folder named images")
    return str(PurePosixPath(f"{head}/labels/{tail}").with_suffix(".txt"))


def read_yolo(
    path: Path,
    class_map: Mapping[str, str | None],
    names: Sequence[str],
    width: int,
    height: int,
) -> Labels:
    """Read one YOLO label file (class, centre and size, as fractions)."""
    targets = _targets(dict(enumerate(names)), class_map, path.name)
    boxes = []
    for line in path.read_text(encoding="utf-8").splitlines():
        fields = line.split()
        if not fields:
            continue
        if len(fields) != 5 or not fields[0].isdigit() or int(fields[0]) >= len(names):
            raise DataError(f"{path.name}: not a YOLO box: {line!r}")
        name = targets[int(fields[0])]
        cx, cy, w, h = (float(v) for v in fields[1:])
        if name is not None:
            x, y = (cx - w / 2) * width, (cy - h / 2) * height
            boxes.append(_box(name, x, y, w * width, h * height, path.name))
    return Labels(width, height, tuple(boxes))
