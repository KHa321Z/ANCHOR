"""Split enforcement: never by frame (AGENTS.md Section 10, report 7.1.2, step 5).

Each image belongs to a group: one device, one stretch of video, one set of
near-duplicates or one original image. A group lies in one split only. Similar images
in different splits are a leak even when their groups differ. An old dataset that leaks
loads only if its spec declares the leak, with the exact counts.
"""

import re
from collections import Counter, defaultdict
from collections.abc import Iterable, Mapping, Sequence
from dataclasses import dataclass
from pathlib import Path

import yaml

from anchor_ml.datasets.convert import DataError

RULES = Path(__file__).resolve().parents[2] / "datasets" / "rules.yaml"
SPLITS = ("train", "tune", "test")
# There is no "frame" here: a split by frame cannot be declared.
UNITS = ("device", "video_stretch", "near_duplicate_group", "original_image")
STRETCH_MARK = "@"  # a stretch's group is <video>@<number of the stretch>


class SplitError(DataError):
    """A split is not by source."""


class LeakError(DataError):
    """Near-identical images lie in different splits."""


def read_rules(path: Path = RULES) -> dict[str, int]:
    return yaml.safe_load(path.read_text(encoding="utf-8"))


@dataclass(frozen=True)
class GroupRule:
    """How a source's images are grouped.

    ``pattern`` must match all of ``<group in the annotation file>/<original name>``.
    Its group ``unit`` names the device, video or image, and ``frame`` the frame number.
    """

    pattern: str
    unit: str
    stretch: int = 0

    def __post_init__(self) -> None:
        if self.unit not in UNITS:
            raise SplitError(f"cannot split by {self.unit!r}; choose from {UNITS}")
        is_video = self.unit == "video_stretch"
        if is_video != ("frame" in re.compile(self.pattern).groupindex):
            raise SplitError("video_stretch, and only it, needs a (?P<frame>...) group")
        shortest = read_rules()["min_stretch_frames"]
        if is_video and self.stretch < shortest:
            raise SplitError(
                f"a stretch of {self.stretch} frames is a split by frame; "
                f"the shortest allowed is {shortest}"
            )


def group_of(
    rules: Sequence[GroupRule], labelled: str, original: str
) -> tuple[str, str]:
    """The group of one image, from the first rule that matches, and its original.

    A frame of video is one original however its file is named; two videos may both
    have a ``frame_0100``.
    """
    for rule in rules:
        m = re.fullmatch(rule.pattern, f"{labelled}/{original}")
        if m and rule.unit == "video_stretch":
            stretch = int(m["frame"]) // rule.stretch
            return f"{m['unit']}{STRETCH_MARK}{stretch}", f"{m['unit']}/{m['frame']}"
        if m:
            return m["unit"], original
    raise SplitError(f"no group rule matches {labelled}/{original}")


def _in_several(pairs: Iterable[tuple[str, str]]) -> dict[str, list[str]]:
    seen: dict[str, set[str]] = defaultdict(set)
    for key, split in pairs:
        seen[key].add(split)
    return {k: sorted(v) for k, v in seen.items() if len(v) > 1}


def check_groups(
    rows: Iterable[tuple[str, str, str]], known: Iterable[str] = ()
) -> None:
    """Reject a split by frame. ``rows`` holds (split, group, original image).

    ``known`` lists the groups that an old dataset is known to leak. They must be
    exactly the ones that do; an original image may never lie in two splits.
    """
    rows = list(rows)
    odd = {r[0] for r in rows} ^ set(SPLITS)
    if odd:
        raise SplitError(f"a dataset has exactly the splits {SPLITS}; see {odd}")
    known = set(known)
    leaked = leaked_groups((r[0], r[1]) for r in rows)
    for what, bad in (
        ("groups lie in more than one split", leaked.keys() - known),
        ("groups declared as leaked lie in one split", known - leaked.keys()),
        (
            "original images lie in more than one split",
            _in_several((r[2], r[0]) for r in rows).keys(),
        ),
    ):
        if bad:
            raise SplitError(f"{len(bad)} {what}: {', '.join(sorted(bad)[:5])}")


def leaked_groups(rows: Iterable[tuple[str, str]]) -> dict[str, dict[str, int]]:
    """Groups in more than one split, with their images per split."""
    rows = list(rows)
    counts = Counter(rows)
    bad = _in_several((group, split) for split, group in rows)
    return {g: {s: counts[s, g] for s in SPLITS} for g in sorted(bad)}


def shared_videos(
    rows: Iterable[tuple[str, str, str]], near: int
) -> dict[str, dict[str, int]]:
    """Videos with stretches in several splits. ``rows`` is (split, group, original).

    Gives the images per split, and how many test frames lie fewer than ``near`` frames
    from a training frame. Report 7.1.2 allows such a split, but its test shows a
    device from training, so it says nothing about laptops not in training.
    """
    frames: dict[str, dict[str, list[int]]] = defaultdict(lambda: defaultdict(list))
    for split, group, original in rows:
        if STRETCH_MARK in group:
            video = group.rsplit(STRETCH_MARK, 1)[0]
            frames[video][split].append(int(original.rsplit("/", 1)[1]))
    out = {}
    for video, by_split in sorted(frames.items()):
        if len(by_split) > 1:
            out[video] = {s: len(by_split.get(s, ())) for s in SPLITS}
            out[video]["test_near_training"] = sum(
                any(abs(t - f) < near for f in by_split.get("train", ()))
                for t in by_split.get("test", ())
            )
    return out


def near_duplicates(
    hashes: Mapping[str, Mapping[str, int]], max_distance: int
) -> tuple[dict[str, int], list[tuple[str, str]]]:
    """Images of an earlier split that look like one of a later split.

    ``hashes`` maps split to path to dHash. Returns the number of images for each pair
    of splits, such as ``train-test``, and one example pair of paths for each image.
    """
    counts, pairs = {}, []
    for i, a in enumerate(SPLITS):
        for b in SPLITS[i + 1 :]:
            hits = [
                (path, other)
                for path, h in hashes[a].items()
                if (other := _closest(h, hashes[b], max_distance)) is not None
            ]
            counts[f"{a}-{b}"] = len(hits)
            pairs += hits
    return counts, pairs


def _closest(h: int, others: Mapping[str, int], max_distance: int) -> str | None:
    path, best = None, max_distance + 1
    for other, o in others.items():
        distance = (h ^ o).bit_count()
        if distance < best:
            path, best = other, distance
    return path
