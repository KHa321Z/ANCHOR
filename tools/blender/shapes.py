"""Meshes from ``assets.config.json``, in the frame of the exported files (AS-02).

The frame is C8's: metres, the origin at a tool's tip, +Y along its axis toward the
handle (x and z across). An arrow or a marker lies on a device face whose normal is
+Y, with +X toward the face's right edge and -Z toward its back edge, so +Y takes
both a tool and a marker to the face normal (AS-03).

An asset is made of parts. A part is a loft, a list of cross-sections from the bottom
up, or a flat plate, a band between pairs of points with a height. Both are closed
surfaces. Pure Python, so it is tested without Blender.
"""

from __future__ import annotations

import json
import math
from dataclasses import dataclass
from pathlib import Path

HERE = Path(__file__).resolve().parent
DEFAULT_CONFIG = HERE / "assets.config.json"
# Where each kind of asset goes, beside the manifest.
FOLDERS = {"tool": "tools", "motion": "motions", "marker": "markers"}

Point = tuple[float, float, float]
Triangle = tuple[int, int, int]

# A triangle whose doubled area, squared, is below this (mm^4) has none: rounding in
# cos and sin leaves about 1e-29, and the smallest real triangle has over 1e-6.
NO_AREA = 1e-12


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


def _area2(a: Point, b: Point, c: Point) -> float:
    """Squared length of the cross product: 0 for a triangle with no area."""
    u = [b[k] - a[k] for k in range(3)]
    v = [c[k] - a[k] for k in range(3)]
    return sum((u[k] * v[k - 2] - u[k - 2] * v[k]) ** 2 for k in range(3))


def _volume(mesh: Mesh) -> float:
    total = 0.0
    for i, j, k in mesh.triangles:
        a, b, c = mesh.vertices[i], mesh.vertices[j], mesh.vertices[k]
        total += (
            a[0] * (b[1] * c[2] - b[2] * c[1])
            + a[1] * (b[2] * c[0] - b[0] * c[2])
            + a[2] * (b[0] * c[1] - b[1] * c[0])
        )
    return total / 6


def _plate(pairs: list, height: float, closed: bool) -> Mesh:
    """A flat band on the face. Each pair is its left and right edge, in the face's
    own axes: x to the right, y away from the user (so -z here)."""
    vertices: list[Point] = []
    for left, right in pairs:
        for x, back in (left, right):
            vertices += [(x, 0.0, -back), (x, float(height), -back)]
    quads = []
    count = len(pairs)
    for i in range(count if closed else count - 1):
        a, b = 4 * i, 4 * ((i + 1) % count)
        quads += [
            (a + 1, a + 3, b + 3, b + 1),  # top
            (a, b, b + 2, a + 2),  # bottom
            (a, a + 1, b + 1, b),  # left side
            (a + 2, b + 2, b + 3, a + 3),  # right side
        ]
    if not closed:
        e = 4 * (count - 1)
        quads += [(0, 2, 3, 1), (e, e + 1, e + 3, e + 2)]
    # A pair may be one point (an arrow's end) or share its line with the next (the
    # step from shaft to head). That leaves triangles without area: drop them.
    triangles = [
        t
        for a, b, c, d in quads
        for t in ((a, b, c), (a, c, d))
        if _area2(*(vertices[i] for i in t)) > NO_AREA
    ]
    mesh = Mesh(vertices, triangles)
    if _volume(mesh) < 0:
        mesh = Mesh(vertices, [(a, c, b) for a, b, c in triangles])
    return mesh


def _arc(arc: dict, points: int) -> tuple[list, bool]:
    """A circular band as pairs of points; with ``head_length``, an arrow head at its
    end. Angles run counterclockwise as the user sees the face, from +x."""

    def at(degrees: float, width: float) -> list:
        c, s = math.cos(math.radians(degrees)), math.sin(math.radians(degrees))
        inner, outer = arc["radius"] - width / 2, arc["radius"] + width / 2
        return [[inner * c, inner * s], [outer * c, outer * s]]

    if "from_deg" not in arc:
        return [at(360 * i / points, arc["width"]) for i in range(points)], True
    start, end = arc["from_deg"], arc["to_deg"]
    steps = math.ceil(points * (end - start) / 360)
    pairs = [
        at(start + (end - start) * i / steps, arc["width"]) for i in range(steps + 1)
    ]
    (x, y), _ = at(end, 0)
    c, s = math.cos(math.radians(end)), math.sin(math.radians(end))
    tip = [x - arc["head_length"] * s, y + arc["head_length"] * c]
    return [*pairs, at(end, arc["head_width"]), [tip, tip]], False


def _part(part: list | dict, name: str, points: int) -> Mesh:
    if isinstance(part, dict):
        if "arc" in part:
            pairs, closed = _arc(part["arc"], points)
        else:
            pairs, closed = part["strip"], part.get("closed", False)
        return _plate(pairs, part["height"], closed)
    ys = [section[0] for section in part]
    if len(ys) < 2 or ys != sorted(ys):
        raise ConfigError(f"{name}: sections must run upward in y")
    return _loft(part, points)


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
    """One asset. A tool's parts give its proportions and ``size_mm`` its real size;
    an arrow or a marker has no real size, so its parts are in millimetres as given."""
    parts = [_part(part, spec["name"], points) for part in spec["parts"]]
    if spec.get("mirror_x"):
        parts += [_mirror_x(p) for p in parts]
    mesh = _join(parts)
    lo, hi = bounds(mesh.vertices)
    if lo[1] != 0:
        raise ConfigError(f"{spec['name']}: the lowest point must be at y = 0")
    size = spec.get("size_mm")
    if (size is None) == (spec["kind"] == "tool"):
        raise ConfigError(f"{spec['name']}: a tool, and only a tool, has size_mm")
    scale = [1.0] * 3
    if size:
        scale = [size[k] / (hi[i] - lo[i]) for i, k in enumerate("xyz")]
    vertices = [
        tuple(c * s for c, s in zip(v, scale, strict=True)) for v in mesh.vertices
    ]
    if spec.get("point_along_x"):  # built upward, laid down to point along +x
        vertices = [(-y, x, z) for x, y, z in vertices]
    # Rounded to 0.1 micrometre, so small differences between maths libraries do
    # not reach the files.
    return Mesh(
        [tuple(round(c / 1000, 7) for c in v) for v in vertices],  # type: ignore[misc]
        mesh.triangles,
    )


def size_m(mesh: Mesh) -> dict[str, float]:
    lo, hi = bounds(mesh.vertices)
    return {k: round(hi[i] - lo[i], 7) for i, k in enumerate("xyz")}
