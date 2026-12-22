"""Write the synthetic detections that the Swift tracker is checked on (CORE-11).

No real detector output exists yet, so this makes up moving objects and what a detector might
say about them: boxes with noise, scores that fall with occlusion, misses and false detections.
It says nothing about how the tracker does on real detections.

Each clip is ``<clip>.detections.jsonl``, one frame a line: ``boxes`` holds
``[x1, y1, x2, y2, score]`` in pixels, and ``objects`` the true object of each box, null for a
false detection. Only the identity-switch count reads ``objects``. Standard library only; the
same seed gives the same files. From the repository root:

    python core/Tests/Tracker/make_detections.py
"""

from __future__ import annotations

import json
import math
import random
from collections.abc import Callable
from dataclasses import dataclass
from pathlib import Path

HERE = Path(__file__).resolve().parent
SEED = 42
FPS = 30
FRAMES = 600
WIDTH, HEIGHT = 1920, 1440
# Hand, screwdriver, pry tool, tweezers, removed part: box sizes in pixels.
SIZES = [(380, 320), (300, 130), (260, 90), (150, 210), (110, 110)]

Box = tuple[float, float, float, float]


@dataclass
class Thing:
    """An object on a smooth path. A later object in a clip's list lies on top."""

    size: tuple[int, int]
    centre: tuple[float, float]
    reach: tuple[float, float]
    rate: tuple[float, float]
    phase: tuple[float, float]
    first: int = 0
    last: int = FRAMES

    def box(self, frame: int) -> Box:
        t = frame / FPS
        x, y = (
            c + a * math.sin(2 * math.pi * r * t + p)
            for c, a, r, p in zip(
                self.centre, self.reach, self.rate, self.phase, strict=True
            )
        )
        w, h = self.size
        return x - w / 2, y - h / 2, x + w / 2, y + h / 2


def things(rng: random.Random, count: int, spread: float) -> list[Thing]:
    """Objects whose paths are centred within ``spread`` of the frame's middle."""
    return [
        Thing(
            size=SIZES[i % len(SIZES)],
            centre=(
                WIDTH / 2 + rng.uniform(-spread, spread) * WIDTH / 2,
                HEIGHT / 2 + rng.uniform(-spread, spread) * HEIGHT / 2,
            ),
            reach=(rng.uniform(200, 600), rng.uniform(100, 400)),
            rate=(rng.uniform(0.08, 0.3), rng.uniform(0.08, 0.3)),
            phase=(rng.uniform(0, 2 * math.pi), rng.uniform(0, 2 * math.pi)),
        )
        for i in range(count)
    ]


def covered(box: Box, other: Box) -> float:
    """The share of ``box`` that ``other`` covers."""
    w = min(box[2], other[2]) - max(box[0], other[0])
    h = min(box[3], other[3]) - max(box[1], other[1])
    if w <= 0 or h <= 0:
        return 0.0
    return w * h / ((box[2] - box[0]) * (box[3] - box[1]))


def dips(rng: random.Random, depth: Callable[[], float], seconds: float) -> list[float]:
    """A factor for each frame: 1, with a dip of up to ``seconds`` every few seconds."""
    factor = [1.0] * FRAMES
    frame = rng.randint(30, 90)
    while frame < FRAMES:
        length, low = rng.randint(6, round(seconds * FPS)), depth()
        for f in range(frame, min(frame + length, FRAMES)):
            edge = min(f - frame + 1, frame + length - f) / 4
            factor[f] = 1 - (1 - low) * min(edge, 1)
        frame += length + rng.randint(45, 150)
    return factor


def clip(
    rng: random.Random,
    objects: list[Thing],
    factors: list[list[float]],
    false_rate: float,
) -> list[dict]:
    frames = []
    for frame in range(FRAMES):
        found = []
        boxes = [thing.box(frame) for thing in objects]
        shown = [thing.first <= frame < thing.last for thing in objects]
        for i, box in enumerate(boxes):
            if not shown[i]:
                continue
            above = [
                covered(box, boxes[j]) for j in range(i + 1, len(boxes)) if shown[j]
            ]
            score = (
                rng.gauss(0.8, 0.06) * factors[i][frame] * (1 - max(above, default=0))
            )
            if score < 0.05 or rng.random() < 0.02:
                continue
            w, h = objects[i].size
            noisy = [
                v + rng.gauss(0, 0.02 * s)
                for v, s in zip(box, (w, h, w, h), strict=True)
            ]
            found.append((noisy, min(score, 0.99), i))
        if rng.random() < false_rate:
            w, h = rng.choice(SIZES)
            x, y = rng.uniform(0, WIDTH - w), rng.uniform(0, HEIGHT - h)
            found.append(([x, y, x + w, y + h], rng.uniform(0.05, 0.6), None))
        rng.shuffle(found)
        frames.append(
            {
                "boxes": [
                    [round(v, 1) for v in b] + [round(s, 3)] for b, s, _ in found
                ],
                "objects": [i for _, _, i in found],
            }
        )
    return frames


def clips() -> dict[str, list[dict]]:
    steady = [1.0] * FRAMES
    made = {}

    # Four objects whose paths cross near the middle; the lower one is partly covered.
    rng = random.Random(f"{SEED}-crossing")
    made["crossing"] = clip(rng, things(rng, 4, 0.2), [steady] * 4, 0)

    # Three objects that vanish for up to two seconds, longer than a track is kept.
    rng = random.Random(f"{SEED}-occlusion")
    hidden = [dips(rng, lambda: 0.0, 2.0) for _ in range(3)]
    made["occlusion"] = clip(rng, things(rng, 3, 0.8), hidden, 0)

    # Three objects whose scores fall to between a tenth and a half for up to a second.
    rng = random.Random(f"{SEED}-low-confidence")
    weak = [dips(rng, lambda: rng.uniform(0.1, 0.5), 1.0) for _ in range(3)]
    made["low-confidence"] = clip(rng, things(rng, 3, 0.8), weak, 0)

    # Six objects that come and go, with all of the above and false detections.
    rng = random.Random(f"{SEED}-mixed")
    objects = things(rng, 6, 0.4)
    for thing in objects[1:]:
        thing.first = rng.randint(0, FRAMES // 2)
        thing.last = thing.first + rng.randint(FRAMES // 4, FRAMES // 2)
    both = [dips(rng, lambda: rng.choice([0.0, 0.2, 0.4]), 1.5) for _ in objects]
    made["mixed"] = clip(rng, objects, both, 0.1)
    return made


def main() -> None:
    for name, frames in clips().items():
        lines = "".join(json.dumps(f, separators=(",", ":")) + "\n" for f in frames)
        path = HERE / f"{name}.detections.jsonl"
        path.write_text(lines, encoding="utf-8", newline="\n")
        print(
            f"{path.name}: {len(frames)} frames, {sum(len(f['boxes']) for f in frames)} boxes"
        )


if __name__ == "__main__":
    main()
