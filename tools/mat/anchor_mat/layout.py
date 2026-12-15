"""Layout of the printed mat and its marker map (AS-01).

The mat (PLAN.md Section 2.4): an A2 sheet with a laptop outline in the centre, a
ring of ArUco markers just outside it, four corner markers, a screw-tray zone
where removed screws are placed (D15, register INC-25) and a 100 mm scale bar to
check the print scale (HW-03). The markers give the 6-DoF mat pose that replaces
the report's homography Tmat (report 5.4.1; PLAN.md D5, register INC-16).

The mat frame (docs/decisions/ADR-AS-01-mat-frame-and-markers.md): origin at the centre of the
sheet, which is the centre of the laptop outline; x to the right and y towards
the top edge as the sheet lies printed side up, read the right way round; z up
out of the mat. Millimetres. Marker corners are listed in OpenCV's order (top
left, top right, bottom right, bottom left of the upright marker), the order
``cv2.aruco`` returns them and ``SOLVEPNP_IPPE_SQUARE`` expects them.
"""

from __future__ import annotations

import json
from dataclasses import dataclass, field

import numpy as np

from .aruco import id_count, marker_cells
from .config import MatConfig

FRAME = (
    "origin at the sheet centre (the laptop outline's centre); x right, y towards "
    "the top edge, z up out of the mat; millimetres"
)
CORNER_ORDER = ["top_left", "top_right", "bottom_right", "bottom_left"]


# --- Drawing primitives, in mat millimetres ---------------------------------------


@dataclass(frozen=True)
class Rect:
    """An axis-aligned rectangle: ``x``, ``y`` is its lower-left corner."""

    x: float
    y: float
    w: float
    h: float

    @property
    def x1(self) -> float:
        return self.x + self.w

    @property
    def y1(self) -> float:
        return self.y + self.h

    def grown(self, by: float) -> Rect:
        return Rect(self.x - by, self.y - by, self.w + 2 * by, self.h + 2 * by)

    def overlaps(self, other: Rect) -> bool:
        return (
            self.x < other.x1
            and other.x < self.x1
            and self.y < other.y1
            and other.y < self.y1
        )

    def contains(self, other: Rect) -> bool:
        return (
            self.x <= other.x
            and self.y <= other.y
            and other.x1 <= self.x1
            and other.y1 <= self.y1
        )


@dataclass(frozen=True)
class Fill:
    rect: Rect
    gray: float = 0.0  # 0 is black, 1 is white


@dataclass(frozen=True)
class FillAll:
    """Several rectangles filled as one path, so a renderer leaves no seams
    between neighbouring cells."""

    rects: tuple[Rect, ...]
    gray: float = 0.0


@dataclass(frozen=True)
class Stroke:
    """The outline of ``rect``, with the line centred on its edge."""

    rect: Rect
    line: float
    gray: float = 0.0
    dash: tuple[float, ...] = ()


@dataclass(frozen=True)
class Text:
    x: float  # left end of the baseline
    y: float
    size: float  # font size in millimetres
    text: str
    gray: float = 0.0


@dataclass(frozen=True)
class Marker:
    id: int
    role: str  # "ring" or "corner"
    side: str  # top, bottom, left, right, or the corner's name
    center: tuple[float, float]
    size: float
    cells: np.ndarray = field(compare=False, repr=False)

    @property
    def rect(self) -> Rect:
        h = self.size / 2
        return Rect(self.center[0] - h, self.center[1] - h, self.size, self.size)

    @property
    def cell(self) -> float:
        return self.size / self.cells.shape[0]

    def corners(self) -> list[tuple[float, float]]:
        r = self.rect
        return [(r.x, r.y1), (r.x1, r.y1), (r.x1, r.y), (r.x, r.y)]

    def fill(self) -> FillAll:
        """The black cells as one path, merging runs along each row."""
        out: list[Rect] = []
        r, c = self.rect, self.cell
        for row, line in enumerate(self.cells):
            col = 0
            while col < len(line):
                if not line[col]:
                    col += 1
                    continue
                end = col
                while end < len(line) and line[end]:
                    end += 1
                y = r.y1 - (row + 1) * c  # row 0 is the top row
                out.append(Rect(r.x + col * c, y, (end - col) * c, c))
                col = end
        return FillAll(tuple(out))


@dataclass(frozen=True)
class Layout:
    config: MatConfig
    sheet: Rect
    printable: Rect
    outline: Rect
    tray: Rect
    tray_count_region: Rect
    scale_bar: Rect
    markers: tuple[Marker, ...]
    title_lines: tuple[str, ...]

    @property
    def mat_id(self) -> str:
        """``<name>-v<version>``: the string recordings write in C4's ``mat`` field."""
        return f"{self.config.name}-v{self.config.version}"

    @property
    def scale_bar_with_ticks(self) -> Rect:
        sb = self.config.scale_bar
        b = self.scale_bar
        return Rect(
            b.x - sb.tick_line_mm / 2, b.y, b.w + sb.tick_line_mm, b.h + sb.tick_mm
        )

    def primitives(self) -> list[Fill | FillAll | Stroke | Text]:
        cfg = self.config
        items: list[Fill | FillAll | Stroke | Text] = []
        lo = cfg.laptop_outline
        items.append(Stroke(self.outline, lo.line_mm, lo.gray, lo.dash_mm))
        items.extend(m.fill() for m in self.markers)
        tr = cfg.screw_tray
        items.append(Stroke(self.tray, tr.border_mm, tr.gray))
        sep_y = self.tray_count_region.y1
        items.append(
            Fill(Rect(self.tray.x, sep_y - tr.border_mm / 2, self.tray.w, tr.border_mm))
        )
        label_w = text_width(tr.label, tr.label_mm)
        items.append(
            Text(
                self.tray.x + (self.tray.w - label_w) / 2,
                sep_y + (tr.header_mm - tr.label_mm) / 2,
                tr.label_mm,
                tr.label,
                tr.gray,
            )
        )
        items.extend(self._scale_bar_items())
        ti = cfg.title
        for i, line in enumerate(self.title_lines):
            items.append(
                Text(
                    ti.origin_mm[0],
                    ti.origin_mm[1] - i * ti.lines_gap_mm,
                    ti.text_mm,
                    line,
                )
            )
        return items

    def _scale_bar_items(self) -> list[Fill | FillAll | Stroke | Text]:
        sb = self.config.scale_bar
        bar = self.scale_bar
        items: list[Fill | FillAll | Stroke | Text] = [Fill(bar)]
        steps = round(sb.length_mm / sb.tick_every_mm)
        for i in range(steps + 1):
            x = bar.x + i * sb.tick_every_mm
            items.append(
                Fill(Rect(x - sb.tick_line_mm / 2, bar.y1, sb.tick_line_mm, sb.tick_mm))
            )
        items.append(Text(bar.x1 + sb.tick_mm, bar.y, sb.label_mm, sb.label))
        return items

    def marker_map_json(self) -> bytes:
        """The marker map as written to disk and committed under ``maps/``."""
        return (json.dumps(self.marker_map(), indent=2) + "\n").encode("utf-8")

    def marker_map(self) -> dict:
        """The marker map: every marker's id and corners in mat millimetres."""
        cfg = self.config

        def rect(r: Rect) -> dict:
            return {
                "min_mm": [_mm(r.x), _mm(r.y)],
                "max_mm": [_mm(r.x1), _mm(r.y1)],
            }

        sb = self.scale_bar
        return {
            "mat": self.mat_id,
            "name": cfg.name,
            "version": cfg.version,
            "generator": "anchor_mat (AS-01)",
            "config_sha256": cfg.sha256,
            "units": "mm",
            "frame": FRAME,
            "sheet_mm": [_mm(cfg.sheet_mm.width), _mm(cfg.sheet_mm.height)],
            "dictionary": cfg.dictionary,
            "corner_order": CORNER_ORDER,
            "markers": [
                {
                    "id": m.id,
                    "role": m.role,
                    "side": m.side,
                    "size_mm": _mm(m.size),
                    "center_mm": [_mm(m.center[0]), _mm(m.center[1])],
                    "corners_mm": [[_mm(x), _mm(y)] for x, y in m.corners()],
                }
                for m in self.markers
            ],
            "laptop_outline": rect(self.outline),
            "screw_tray": {
                **rect(self.tray),
                "count_region": rect(self.tray_count_region),
            },
            "scale_bar": {
                "length_mm": _mm(cfg.scale_bar.length_mm),
                "start_mm": [_mm(sb.x), _mm(sb.y + sb.h / 2)],
                "end_mm": [_mm(sb.x1), _mm(sb.y + sb.h / 2)],
            },
        }


def _mm(v: float) -> float:
    """Round to a micrometre, so the map does not carry float noise."""
    return round(float(v), 3) + 0.0


# Mean advance of a Helvetica character, as a share of the font size: a property
# of the font, used only to centre labels, never for marker geometry.
HELVETICA_MEAN_ADVANCE = 0.56


# Depth of Helvetica's descenders below the baseline, as a share of the size.
HELVETICA_DESCENT = 0.25


def text_width(text: str, size: float) -> float:
    """Rough width of Helvetica text; for layout only, never for geometry."""
    return HELVETICA_MEAN_ADVANCE * size * len(text)


def text_box(t: Text) -> Rect:
    """A box around a line of text, from below its descenders to its size above
    the baseline; rough in width, like :func:`text_width`."""
    below = HELVETICA_DESCENT * t.size
    return Rect(t.x, t.y - below, text_width(t.text, t.size), t.size + below)


def _side_centres(length: float, count: int) -> list[float]:
    """``count`` positions spread evenly along a side of ``length``, centred."""
    step = length / count
    return [-length / 2 + (i + 0.5) * step for i in range(count)]


def build(cfg: MatConfig) -> Layout:
    """Place every element of the mat from the settings."""
    w, h = cfg.sheet_mm.width, cfg.sheet_mm.height
    sheet = Rect(-w / 2, -h / 2, w, h)
    printable = sheet.grown(-cfg.print_margin_mm)
    lo = cfg.laptop_outline
    outline = Rect(-lo.width_mm / 2, -lo.depth_mm / 2, lo.width_mm, lo.depth_mm)

    markers: list[Marker] = []
    ring = cfg.ring
    offset = ring.gap_mm + ring.marker_mm / 2
    next_id = ring.first_id
    for side in ("top", "right", "bottom", "left"):
        n = ring.per_side[side]
        horizontal = side in ("top", "bottom")
        along = _side_centres(lo.width_mm if horizontal else lo.depth_mm, n)
        if side in ("right", "bottom"):
            along = along[::-1]  # number the ring clockwise, from the top left
        for a in along:
            if side == "top":
                c = (a, outline.y1 + offset)
            elif side == "bottom":
                c = (a, outline.y - offset)
            elif side == "right":
                c = (outline.x1 + offset, a)
            else:
                c = (outline.x - offset, a)
            markers.append(_marker(cfg, next_id, "ring", side, c, ring.marker_mm))
            next_id += 1

    co = cfg.corners
    half = co.marker_mm / 2
    corner_places = [
        ("top_left", printable.x + half, printable.y1 - half),
        ("top_right", printable.x1 - half, printable.y1 - half),
        ("bottom_right", printable.x1 - half, printable.y + half),
        ("bottom_left", printable.x + half, printable.y + half),
    ]
    for i, (name, x, y) in enumerate(corner_places):
        markers.append(
            _marker(cfg, co.first_id + i, "corner", name, (x, y), co.marker_mm)
        )

    tr = cfg.screw_tray
    tray = Rect(
        tr.center_mm[0] - tr.width_mm / 2,
        tr.center_mm[1] - tr.depth_mm / 2,
        tr.width_mm,
        tr.depth_mm,
    )
    inset = tr.border_mm / 2
    count_region = Rect(
        tray.x + inset,
        tray.y + inset,
        tray.w - 2 * inset,
        tray.h - tr.header_mm - 2 * inset,
    )
    sb = cfg.scale_bar
    bar = Rect(
        sb.center_mm[0] - sb.length_mm / 2,
        sb.center_mm[1] - sb.height_mm / 2,
        sb.length_mm,
        sb.height_mm,
    )
    title = (
        (
            f"ANCHOR mat {cfg.name} v{cfg.version}: ArUco {cfg.dictionary}, "
            f"{len(markers)} markers. Print at 100% (actual size) on matte "
            f"{_mm(w):g} x {_mm(h):g} mm stock."
        ),
        (
            f"Check that the bar below measures {sb.length_mm:g} mm. "
            "Do not move or cover the markers."
        ),
    )
    layout = Layout(
        cfg, sheet, printable, outline, tray, count_region, bar, tuple(markers), title
    )
    return layout


def _marker(
    cfg: MatConfig,
    marker_id: int,
    role: str,
    side: str,
    c: tuple[float, float],
    size: float,
) -> Marker:
    if marker_id >= id_count(cfg.dictionary):
        raise ValueError(f"marker id {marker_id} is not in {cfg.dictionary}")
    return Marker(
        marker_id, role, side, c, size, marker_cells(cfg.dictionary, marker_id)
    )


def problems(layout: Layout) -> list[str]:
    """Every way the layout breaks the mat's rules; empty if it is printable.

    Each marker keeps a white quiet zone of ``quiet_zone_cells`` cells clear of
    every other element, and text a further ``text_clearance_mm``; everything stays inside the printable area; the screw
    tray stays off the laptop outline; marker ids are unique; the tiled pages
    overlap by at least the largest marker.
    """
    cfg = layout.config
    out: list[str] = []
    ids = [m.id for m in layout.markers]
    if len(set(ids)) != len(ids):
        out.append(f"marker ids repeat: {sorted(ids)}")
    others = {
        "laptop outline": layout.outline,
        "screw tray": layout.tray,
        "scale bar": layout.scale_bar_with_ticks,
    }
    for t in layout.primitives():
        if isinstance(t, Text):
            # Text keeps text_clearance_mm from every marker's quiet zone.
            others[f"text {t.text!r}"] = text_box(t).grown(cfg.text_clearance_mm)
    for m in layout.markers:
        guard = m.rect.grown(cfg.quiet_zone_cells * m.cell)
        if not layout.printable.contains(m.rect):
            out.append(f"marker {m.id} leaves the printable area")
        for n in layout.markers:
            if n.id != m.id and guard.overlaps(n.rect):
                out.append(f"marker {n.id} is inside marker {m.id}'s quiet zone")
        for name, r in others.items():
            # The outline's line is centred on its edge; a marker inside the
            # outline would sit under the laptop, which is as bad.
            line = cfg.laptop_outline.line_mm if name == "laptop outline" else 0.0
            if guard.overlaps(r.grown(line / 2)):
                out.append(f"the {name} is inside marker {m.id}'s quiet zone")
    for name, r in others.items():
        if name.startswith("text "):
            r = r.grown(-cfg.text_clearance_mm)  # the clearance may reach the margin
        if not layout.printable.contains(r):
            out.append(f"the {name} leaves the printable area")
    biggest = max(m.size for m in layout.markers)
    if cfg.tiling.overlap_mm < biggest:
        # With pages overlapping by at least a marker's width, every marker lies
        # whole on some page of the tiled print.
        out.append(
            f"tiling.overlap_mm ({cfg.tiling.overlap_mm:g}) is less than the largest "
            f"marker ({biggest:g} mm): a marker could be split across pages"
        )
    if layout.tray.overlaps(layout.outline):
        out.append("the screw tray overlaps the laptop outline")
    if layout.tray_count_region.h <= 0 or layout.tray_count_region.w <= 0:
        out.append("the screw tray has no room below its label")
    return out
