"""Meshes from ``assets.config.json``, in the frame of the exported files (AS-02).

The frame is C8's: metres, the origin at a tool's tip, +Y along its axis toward the
handle (x and z across). Every shape is one or more lofts: a list of cross-sections
from the bottom up, joined by triangles and closed at both ends. Pure Python, so it
is tested without Blender.
"""

from __future__ import annotations

import json
import math
from dataclasses import dataclass
from pathlib import Path

HERE = Path(__file__).resolve().parent
DEFAULT_CONFIG = HERE / "assets.config.json"
FOLDERS = {"tool": "tools"}  # where each kind of asset goes, beside the manifest

Point = tuple[float, float, float]
Triangle = tuple[int, int, int]


class ConfigError(ValueError):
    """The settings file asks for something that cannot be built."""


@dataclass(frozen=True)
class Mesh:
    vertices: list[Point]
    triangles: list[Triangle]


def load_config(path: Path = DEFAULT_CONFIG) -> dict:
    config = json.loads(path.read_text(encoding="utf-8"))
    names = [spec["name"] for spec in config["assets"]]
    if len(names) != len(set(names)):
        raise ConfigError("asset names repeat")
    if config["ring_points"] % 24:
        # The shapes below need points on the axes and on a hexagon's corners.
        raise ConfigError("ring_points must be a multiple of 24")
    return config


def _power(value: float, exponent: float) -> float:
    return math.copysign(abs(value) ** exponent, value)


def _outline(shape: str, angle: float) -> tuple[float, float]:
    """A point of the unit cross-section, which spans -1 to 1 on both axes."""
    c, s = math.cos(angle), math.sin(angle)
    if shape == "round":
        return c, s
    if shape == "box":  # a rectangle with rounded corners
        return _power(c, 0.25), _power(s, 0.25)
    if shape == "hex":
        sixth = math.pi / 3
        r = math.cos(sixth / 2) / math.cos(angle % sixth - sixth / 2)
    elif shape == "cross":  # the four flanks of a cross-head tip
        r = 0.5 + 0.5 * abs(math.cos(2 * angle)) ** 3
    elif shape == "fluted":  # a grip with eight shallow grooves
        r = 1 - 0.06 * (1 - math.cos(8 * angle))
    else:
        raise ConfigError(f"unknown cross-section shape {shape!r}")
    return r * c, r * s


def _loft(sections: list[list], points: int) -> Mesh:
    vertices: list[Point] = []
    for y, half_x, half_z, shape, *centre in sections:
        cx = centre[0] if centre else 0.0
        for i in range(points):
            u, v = _outline(shape, 2 * math.pi * i / points)
            vertices.append((cx + half_x * u, float(y), half_z * v))
    triangles: list[Triangle] = []
    for ring in range(len(sections) - 1):
        for i in range(points):
            a, b = ring * points + i, ring * points + (i + 1) % points
            triangles += [(a, a + points, b + points), (a, b + points, b)]
    for ring, bottom in ((0, True), (len(sections) - 1, False)):
        y, *_ = sections[ring]
        cx = sections[ring][4] if len(sections[ring]) > 4 else 0.0
        centre_index = len(vertices)
        vertices.append((cx, float(y), 0.0))
        for i in range(points):
            a, b = ring * points + i, ring * points + (i + 1) % points
            triangles.append((centre_index, a, b) if bottom else (centre_index, b, a))
    return Mesh(vertices, triangles)


def _mirror_x(mesh: Mesh) -> Mesh:
    return Mesh(
        [(-x, y, z) for x, y, z in mesh.vertices],
        [(a, c, b) for a, b, c in mesh.triangles],
    )


def _join(meshes: list[Mesh]) -> Mesh:
    vertices: list[Point] = []
    triangles: list[Triangle] = []
    for mesh in meshes:
        n = len(vertices)
        vertices += mesh.vertices
        triangles += [(a + n, b + n, c + n) for a, b, c in mesh.triangles]
    return Mesh(vertices, triangles)


def bounds(vertices: list[Point]) -> tuple[Point, Point]:
    lo = tuple(min(v[k] for v in vertices) for k in range(3))
    hi = tuple(max(v[k] for v in vertices) for k in range(3))
    return lo, hi  # type: ignore[return-value]


def build(spec: dict, points: int) -> Mesh:
    """One asset. The sections give the proportions; ``size_mm`` sets the size."""
    for sections in spec["parts"]:
        ys = [s[0] for s in sections]
        if len(ys) < 2 or ys != sorted(ys):
            raise ConfigError(f"{spec['name']}: sections must run upward in y")
    parts = [_loft(sections, points) for sections in spec["parts"]]
    if spec.get("mirror_x"):
        parts += [_mirror_x(p) for p in parts]
    mesh = _join(parts)
    lo, hi = bounds(mesh.vertices)
    if lo[1] != 0:
        raise ConfigError(f"{spec['name']}: the first section must be at y = 0")
    scale = [spec["size_mm"][k] / (hi[i] - lo[i]) / 1000 for i, k in enumerate("xyz")]
    # Rounded to 0.1 micrometre, so small differences between maths libraries do
    # not reach the files.
    return Mesh(
        [
            tuple(round(c * s, 7) for c, s in zip(v, scale, strict=True))  # type: ignore[misc]
            for v in mesh.vertices
        ],
        mesh.triangles,
    )
