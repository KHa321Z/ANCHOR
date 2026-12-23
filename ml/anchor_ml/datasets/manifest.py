"""Manifests: which files a dataset holds, their SHA-256, split and group.

``build`` reads a spec (``ml/datasets/<name>.yaml``) and the files under the data root
and writes ``data-manifests/<name>/``: ``manifest.json`` and one CSV of files per
source. The CSVs' hashes are in ``manifest.json``, so its own hash (C7,
``data_manifest_hash``) covers every file. ``load`` gives the images with C9 labels.
Nothing here holds or writes an image or a label.
"""

import csv
import hashlib
import io
import json
from collections import Counter
from collections.abc import Iterable, Mapping
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from pathlib import Path
from typing import Any

import yaml

from anchor_ml.datasets.convert import (
    Box,
    DataError,
    Labels,
    check_class_map,
    original_name,
    read_coco,
    read_yolo,
    yolo_label_path,
)
from anchor_ml.datasets.splits import (
    SPLITS,
    GroupRule,
    LeakError,
    SplitError,
    check_exceptions,
    check_groups,
    group_of,
    leaked_groups,
    near_duplicates,
    read_rules,
    shared_videos,
)

COLUMNS = (
    "path",
    "split",
    "group",
    "original",
    "width",
    "height",
    "sha256",
    "label_sha256",
)
IMAGE_SUFFIXES = {".jpg", ".jpeg", ".png"}


@dataclass(frozen=True)
class Image:
    """One image of a dataset. ``path`` is under the data root."""

    path: str
    split: str
    source: str
    group: str
    leaked: bool  # its group or its original image is also in another split
    width: int
    height: int
    boxes: tuple[Box, ...]


@dataclass(frozen=True)
class Dataset:
    name: str
    detector: str
    images: tuple[Image, ...]
    manifest: Mapping[str, Any]
    manifest_hash: str  # data_manifest_hash in C7


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def _read(root: Path, path: str) -> bytes:
    try:
        return (root / path).read_bytes()
    except FileNotFoundError:
        raise DataError(f"{path} is not under the data root") from None


def dhash(data: bytes, side: int) -> tuple[int, int, int]:
    """The difference hash of an image, its width and its height.

    The same hash as the FYP-I build scripts, so distances compare with theirs.
    """
    from PIL import Image as Pillow  # only building a manifest needs Pillow

    with Pillow.open(io.BytesIO(data)) as im:
        width, height = im.size
        small = im.convert("L").resize((side + 1, side), Pillow.Resampling.BILINEAR)
    px, bits = small.tobytes(), 0
    for i in range(len(px)):
        if i % (side + 1) < side:
            bits = bits << 1 | (px[i] > px[i + 1])
    return bits, width, height


def _images_under(root: Path, folder: str) -> list[str]:
    return sorted(
        p.relative_to(root).as_posix()
        for p in (root / folder).rglob("*")
        if p.suffix.lower() in IMAGE_SUFFIXES
    )


def _source_of(sources: Mapping[str, Any], path: str) -> str:
    hits = [s for s, spec in sources.items() if path.startswith(tuple(spec["paths"]))]
    if len(hits) != 1:
        raise DataError(f"{path} belongs to {len(hits)} sources, not one: {hits}")
    return hits[0]


def _tally(images: Iterable[Image]) -> dict[str, dict[str, Any]]:
    """Images and boxes per class, for each split and source."""
    out: dict[str, dict[str, Any]] = {}
    for im in images:
        cell = out.setdefault(im.split, {}).setdefault(
            im.source, {"images": 0, "boxes": Counter()}
        )
        cell["images"] += 1
        cell["boxes"].update(b.name for b in im.boxes)
    return {
        split: {
            source: {"images": c["images"], "boxes": dict(sorted(c["boxes"].items()))}
            for source, c in sorted(cells.items())
        }
        for split, cells in sorted(out.items())
    }


def build(
    spec_path: Path, root: Path, out: Path, workers: int = 4
) -> tuple[Path, list[tuple[str, str]]]:
    """Write the manifest of one dataset.

    Returns its path and the near-duplicate pairs found. Raises if a group is in two
    splits, or if near-duplicates cross splits, unless the spec declares exactly that.
    """
    spec = yaml.safe_load(spec_path.read_text(encoding="utf-8"))
    classes, sources = spec["classes"], spec["sources"]
    check_class_map(classes, spec["detector"])
    rules = {s: [GroupRule(**rule) for rule in v["groups"]] for s, v in sources.items()}
    limits = read_rules()

    # What to read: (path, split, labels or None for YOLO).
    todo: list[tuple[str, str, Labels | None]] = []
    annotations, originals = [], {}
    for a in spec["annotations"]:
        if a["format"] == "coco":
            data = _read(root, a["path"])
            labels = read_coco(root / a["path"], classes, a.get("folder", ""))
            todo += [(p, a["split"], v) for p, v in labels.items()]
            annotations.append({**a, "sha256": sha256(data)})
        elif a["format"] == "yolo":
            todo += [(p, a["split"], None) for p in _images_under(root, a["path"])]
            annotations.append(dict(a))
            # Files copied under new names get their original names back by hash.
            for folder in a.get("originals", ()):
                for p in _images_under(root, folder):
                    originals.setdefault(sha256(_read(root, p)), original_name(p))
        else:
            raise DataError(f"unknown label format {a['format']!r}")
    twice = [p for p, n in Counter(t[0] for t in todo).items() if n > 1]
    if twice:
        raise DataError(f"{len(twice)} images are listed twice, such as {twice[0]}")

    def one(item: tuple[str, str, Labels | None]) -> tuple[str, dict, int, GroupRule]:
        path, split, labels = item
        data = _read(root, path)
        bits, width, height = dhash(data, limits["dhash_side"])
        if labels and (labels.width, labels.height) != (width, height):
            raise DataError(f"{path} is {width} x {height}, not the size in its labels")
        digest, source = sha256(data), _source_of(sources, path)
        group, original, rule = group_of(
            rules[source],
            labels.group if labels else "",
            originals.get(digest, original_name(path)),
        )
        # Sources that share videos or near-duplicate groups share a scope.
        group = f"{sources[source].get('scope', source)}:{group}"
        label = "" if labels else sha256(_read(root, yolo_label_path(path)))
        values = (path, split, group, original, width, height, digest, label)
        return source, dict(zip(COLUMNS, values, strict=True)), bits, rule

    with ThreadPoolExecutor(workers) as pool:
        done = list(pool.map(one, todo))
    rows: dict[str, list[dict]] = {s: [] for s in sources}
    hashes: dict[str, dict[str, int]] = {}
    used: dict[str, list[tuple[GroupRule, str]]] = {s: [] for s in sources}
    for source, row, bits, rule in done:
        rows[source].append(row)
        hashes.setdefault(row["split"], {})[row["path"]] = bits
        used[source].append((rule, row["group"]))
    for items in used.values():
        check_exceptions(items)

    # Leaks must be exactly those the spec declares; none by default.
    declared = spec.get("known_leaks", {})
    groups = leaked_groups((r["split"], r["group"]) for v in rows.values() for r in v)
    images = {s: sum(g[s] for g in groups.values()) for s in SPLITS} if groups else {}
    if (len(groups), images) != (declared.get("groups", 0), declared.get("images", {})):
        some = ", ".join(list(groups)[:3])
        raise SplitError(
            f"{len(groups)} groups lie in more than one split, with images {images}, "
            f"such as {some}"
        )
    same = _leaks(rows)[1]
    _check_rows(rows, groups, declared.get("originals", ()))
    similar, pairs = near_duplicates(hashes, limits["dhash_max_distance"])
    if {k: n for k, n in similar.items() if n} != declared.get("near_duplicates", {}):
        some = "; ".join(f"{a} and {b}" for a, b in pairs[:3])
        raise LeakError(f"near-duplicates cross splits: {similar}, such as {some}")
    _check_reason(groups, same, similar, declared.get("reason"))

    folder = out / spec["name"]
    folder.mkdir(parents=True, exist_ok=True)
    listed = {}
    for source, items in rows.items():
        text = io.StringIO()
        writer = csv.DictWriter(text, COLUMNS, lineterminator="\n")
        writer.writeheader()
        writer.writerows(sorted(items, key=lambda r: (r["split"], r["path"])))
        data = text.getvalue().encode()
        (folder / f"{source}.csv").write_bytes(data)
        copies = len(items) - len({r["original"] for r in items})
        listed[source] = {
            "units": sorted({rule.unit for rule in rules[source]}),
            "images": len(items),
            "copies_of_an_original": copies,
            "csv_sha256": sha256(data),
        }
    manifest = {
        "schema_version": 1,
        "name": spec["name"],
        "detector": spec["detector"],
        "classes": classes,
        "annotations": annotations,
        "sources": listed,
        "rules": limits,
        "near_duplicates": similar,
        "leaked_groups": groups,
        "leaked_originals": same,
        "leaks_known_because": declared.get("reason"),
        "videos_in_several_splits": shared_videos(
            ((r["split"], r["group"], r["original"]) for v in rows.values() for r in v),
            limits["min_stretch_frames"],
        ),
    }
    manifest["counts"] = _tally(_labelled(manifest, rows, root))
    path = folder / "manifest.json"
    path.write_bytes((json.dumps(manifest, indent=1) + "\n").encode())
    return path, pairs


def _original(row: Mapping[str, str]) -> str:
    """The original image, named within the scope that its group is in."""
    return f"{row['group'].split(':', 1)[0]}:{row['original']}"


def _leaks(rows: Mapping[str, list[dict]]) -> tuple[dict, dict]:
    """The groups and the original images in several splits, with counts."""
    items = [r for v in rows.values() for r in v]
    return (
        leaked_groups((r["split"], r["group"]) for r in items),
        leaked_groups((r["split"], _original(r)) for r in items),
    )


def _check_rows(
    rows: Mapping[str, list[dict]], known: Iterable[str], originals: Iterable[str]
) -> None:
    items = [r for v in rows.values() for r in v]
    check_groups(
        ((r["split"], r["group"], _original(r)) for r in items), known, originals
    )


def _check_reason(
    groups: Mapping, originals: Mapping, similar: Mapping[str, int], reason: str | None
) -> None:
    if (groups or originals or any(similar.values())) and not reason:
        raise SplitError("a known leak needs a reason")


def _read_manifest(path: Path) -> tuple[dict, dict[str, list[dict]], str]:
    data = path.read_bytes()
    manifest = json.loads(data)
    rows = {}
    for source, entry in manifest["sources"].items():
        text = (path.parent / f"{source}.csv").read_bytes()
        if sha256(text) != entry["csv_sha256"]:
            raise DataError(f"{source}.csv does not match its hash in {path.name}")
        rows[source] = list(csv.DictReader(io.StringIO(text.decode())))
    groups, originals = manifest["leaked_groups"], manifest["leaked_originals"]
    _check_rows(rows, groups, originals)
    if _leaks(rows) != (groups, originals):
        raise SplitError(f"{path.name} gives wrong counts for its leaked groups")
    _check_reason(
        groups, originals, manifest["near_duplicates"], manifest["leaks_known_because"]
    )
    return manifest, rows, sha256(data)


def _labelled(
    manifest: Mapping[str, Any], rows: Mapping[str, list[dict]], root: Path
) -> list[Image]:
    """The images with their labels, read from annotation files whose hashes match."""
    classes = manifest["classes"]
    coco: dict[tuple[str, str], Labels] = {}
    yolo: dict[str, list[str]] = {}
    for a in manifest["annotations"]:
        if a["format"] == "yolo":
            yolo[a["path"].rstrip("/") + "/"] = a["names"]
            continue
        if sha256(_read(root, a["path"])) != a["sha256"]:
            raise DataError(f"{a['path']} has changed since the manifest was built")
        found = read_coco(root / a["path"], classes, a.get("folder", ""))
        coco |= {(a["split"], p): v for p, v in found.items()}
    out = []
    for source, items in rows.items():
        for r in items:
            path, size = r["path"], (int(r["width"]), int(r["height"]))
            if r["label_sha256"]:
                label = yolo_label_path(path)
                if sha256(_read(root, label)) != r["label_sha256"]:
                    raise DataError(f"{label} has changed since the manifest was built")
                names = next(n for f, n in yolo.items() if path.startswith(f))
                boxes = read_yolo(root / label, classes, names, *size).boxes
            elif (r["split"], path) in coco:
                boxes = coco.pop((r["split"], path)).boxes
            else:
                raise DataError(f"{path} has no labels for the split {r['split']}")
            leaked = (
                r["group"] in manifest["leaked_groups"]
                or _original(r) in manifest["leaked_originals"]
            )
            out.append(
                Image(path, r["split"], source, r["group"], leaked, *size, boxes)
            )
    if coco:
        raise DataError(f"{len(coco)} labelled images are not in the manifest")
    return out


def load(path: Path, root: Path) -> Dataset:
    """Load a dataset through its ``manifest.json``.

    Checks the splits, the classes and the hashes of the file lists and labels.
    ``verify`` also checks every image, which takes longer.
    """
    manifest, rows, digest = _read_manifest(path)
    check_class_map(manifest["classes"], manifest["detector"])
    images = tuple(_labelled(manifest, rows, root))
    return Dataset(manifest["name"], manifest["detector"], images, manifest, digest)


def verify(path: Path, root: Path, workers: int = 4) -> list[str]:
    """Compare every image with its hash. Returns one line for each problem.

    Labels and splits are checked first, as in ``load``, and raise.
    """
    load(path, root)
    _, rows, _ = _read_manifest(path)

    def problem(row: dict) -> str | None:
        file = root / row["path"]
        if not file.is_file():
            return f"missing: {row['path']}"
        if sha256(file.read_bytes()) != row["sha256"]:
            return f"changed: {row['path']}"
        return None

    with ThreadPoolExecutor(workers) as pool:
        items = [r for v in rows.values() for r in v]
        return [p for p in pool.map(problem, items) if p]
