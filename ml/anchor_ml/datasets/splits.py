"""Split enforcement: never by frame (AGENTS.md Section 10, report 7.1.2, step 5).

Each image belongs to a group: one device, one recording, one stretch of video, one set
of near-duplicates or one original image. A group lies in one split only, and so does an
original image. Similar images in different splits are a leak even when their groups
differ. An old dataset that leaks loads only if its spec declares exactly that leak.

What this cannot see: a wrong group. Frames named like photos, or photos of one session
declared as separate originals, pass unless they look alike to the difference hash.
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
# A recording is one whole video or one session of photos.
UNITS = (
    "device",
    "recording",
    "video_stretch",
    "near_duplicate_group",
    "original_image",
)
# Names such as clip_mp4-0009, frame_0100 and g14_frame_12.
FRAME_NAME = re.compile(
    r"(^|[_-])(frames?|mp4|mov|avi|mkv|webm|m4v)[_-]?\d+", re.IGNORECASE
)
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
    Images named like video frames need the unit ``video_stretch``, or a reason in
    ``frames_because``; all images of a rule with that reason must be in one group.
    """

    pattern: str
    unit: str
    stretch: int = 0
    frames_because: str = ""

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
) -> tuple[str, str, GroupRule]:
    """The group of one image, its original, and the first rule that matches.

    A frame of video is one original however its file is named; two videos may both
    have a ``frame_0100``.
    """
    for rule in rules:
        m = re.fullmatch(rule.pattern, f"{labelled}/{original}")
        if m and rule.unit == "video_stretch":
            stretch = int(m["frame"]) // rule.stretch
            group = f"{m['unit']}{STRETCH_MARK}{stretch}"
            return group, f"{m['unit']}/{m['frame']}", rule
        if m:
            if FRAME_NAME.search(original) and not rule.frames_because:
                raise SplitError(
                    f"{original} looks like a frame of video: split it by "
                    f"video_stretch, not by {rule.unit}, or give frames_because"
                )
            return m["unit"], original, rule
    raise SplitError(f"no group rule matches {labelled}/{original}")


def check_exceptions(used: Iterable[tuple[GroupRule, str]]) -> None:
    """Frames that no video_stretch splits must stay together, or they could leak.

    ``used`` holds the rule and the group of each image of one source.
    """
    groups: dict[GroupRule, set[str]] = defaultdict(set)
    for rule, group in used:
        if rule.frames_because:
            groups[rule].add(group)
    for rule, found in groups.items():
        if len(found) > 1:
            raise SplitError(
                f"frames_because needs all images of its rule in one group, "
                f"not {len(found)}: {rule.pattern}"
            )


def _in_several(pairs: Iterable[tuple[str, str]]) -> dict[str, list[str]]:
    seen: dict[str, set[str]] = defaultdict(set)
    for key, split in pairs:
        seen[key].add(split)
    return {k: sorted(v) for k, v in seen.items() if len(v) > 1}


def check_groups(
    rows: Iterable[tuple[str, str, str]],
    known: Iterable[str] = (),
    known_originals: Iterable[str] = (),
) -> None:
    """Reject a split by frame. ``rows`` holds (split, group, original image).

    ``known`` and ``known_originals`` list the groups and the original images that an
    old dataset is known to leak. They must be exactly the ones that do.
    """
    rows = list(rows)
    odd = {r[0] for r in rows} ^ set(SPLITS)
    if odd:
        raise SplitError(f"a dataset has exactly the splits {SPLITS}; see {odd}")
    for what, column, declared in (
        ("groups", 1, set(known)),
        ("original images", 2, set(known_originals)),
    ):
        leaked = leaked_groups((r[0], r[column]) for r in rows).keys()
        for problem, bad in (
            ("lie in more than one split", leaked - declared),
            ("declared as leaked lie in one split", declared - leaked),
        ):
            if bad:
                some = ", ".join(sorted(bad)[:5])
                raise SplitError(f"{len(bad)} {what} {problem}: {some}")


def leaked_groups(rows: Iterable[tuple[str, str]]) -> dict[str, dict[str, int]]:
    """Groups in more than one split, with their images per split.

    ``rows`` holds (split, group). It serves for original images in the same way.
    """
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
