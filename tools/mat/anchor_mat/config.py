"""Mat settings, read by name from ``tools/mat/mat.config.json``.

Every length is in millimetres (AGENTS.md Section 7). Every key is required, so
the generator never falls back to a number written in code.
"""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass
from pathlib import Path

DEFAULT_CONFIG = Path(__file__).resolve().parent.parent / "mat.config.json"
# The committed marker map of every mat version ever printed (ADR-AS-01).
MAPS_DIR = Path(__file__).resolve().parent.parent / "maps"


class ConfigError(ValueError):
    pass


@dataclass(frozen=True)
class Size:
    width: float
    height: float


@dataclass(frozen=True)
class Outline:
    width_mm: float
    depth_mm: float
    line_mm: float
    dash_mm: tuple[float, ...]
    gray: float


@dataclass(frozen=True)
class Ring:
    marker_mm: float
    gap_mm: float
    per_side: dict[str, int]
    first_id: int


@dataclass(frozen=True)
class Corners:
    marker_mm: float
    first_id: int


@dataclass(frozen=True)
class Tray:
    center_mm: tuple[float, float]
    width_mm: float
    depth_mm: float
    border_mm: float
    header_mm: float
    label: str
    label_mm: float
    gray: float


@dataclass(frozen=True)
class ScaleBar:
    center_mm: tuple[float, float]
    length_mm: float
    height_mm: float
    tick_every_mm: float
    tick_mm: float
    tick_line_mm: float
    label: str
    label_mm: float


@dataclass(frozen=True)
class Title:
    origin_mm: tuple[float, float]
    text_mm: float
    lines_gap_mm: float


@dataclass(frozen=True)
class Tiling:
    page_mm: Size
    margin_mm: float
    overlap_mm: float
    frame_line_mm: float
    label_mm: float
    gray: float


@dataclass(frozen=True)
class MatConfig:
    name: str
    version: int
    sheet_mm: Size
    print_margin_mm: float
    dictionary: str
    quiet_zone_cells: float
    text_clearance_mm: float
    laptop_outline: Outline
    ring: Ring
    corners: Corners
    screw_tray: Tray
    scale_bar: ScaleBar
    title: Title
    tiling: Tiling
    preview_px_per_mm: float
    sha256: str


SIDES = ("top", "bottom", "left", "right")


def _get(d: dict, key: str, where: str):
    if not isinstance(d, dict) or key not in d:
        raise ConfigError(f"missing setting {where}{key}")
    return d[key]


def _pair(v: object, where: str) -> tuple[float, float]:
    if not (isinstance(v, list) and len(v) == 2):
        raise ConfigError(f"{where} must be a list of two numbers")
    return float(v[0]), float(v[1])


def _size(d: dict, where: str) -> Size:
    return Size(float(_get(d, "width", where)), float(_get(d, "height", where)))


def parse(raw: dict, sha256: str = "") -> MatConfig:
    """Build a :class:`MatConfig` from the decoded JSON; every key is required."""

    def sub(key: str) -> dict:
        v = _get(raw, key, "")
        if not isinstance(v, dict):
            raise ConfigError(f"setting {key} must be an object")
        return v

    lo, ri, co = sub("laptop_outline"), sub("ring"), sub("corners")
    tr, sb, ti, tl = sub("screw_tray"), sub("scale_bar"), sub("title"), sub("tiling")
    per_side = _get(ri, "per_side", "ring.")
    if set(per_side) != set(SIDES):
        raise ConfigError(f"ring.per_side must name exactly {', '.join(SIDES)}")
    cfg = MatConfig(
        name=str(_get(raw, "name", "")),
        version=int(_get(raw, "version", "")),
        sheet_mm=_size(sub("sheet_mm"), "sheet_mm."),
        print_margin_mm=float(_get(raw, "print_margin_mm", "")),
        dictionary=str(_get(raw, "dictionary", "")),
        quiet_zone_cells=float(_get(raw, "quiet_zone_cells", "")),
        text_clearance_mm=float(_get(raw, "text_clearance_mm", "")),
        laptop_outline=Outline(
            width_mm=float(_get(lo, "width_mm", "laptop_outline.")),
            depth_mm=float(_get(lo, "depth_mm", "laptop_outline.")),
            line_mm=float(_get(lo, "line_mm", "laptop_outline.")),
            dash_mm=tuple(float(x) for x in _get(lo, "dash_mm", "laptop_outline.")),
            gray=float(_get(lo, "gray", "laptop_outline.")),
        ),
        ring=Ring(
            marker_mm=float(_get(ri, "marker_mm", "ring.")),
            gap_mm=float(_get(ri, "gap_mm", "ring.")),
            per_side={s: int(per_side[s]) for s in SIDES},
            first_id=int(_get(ri, "first_id", "ring.")),
        ),
        corners=Corners(
            marker_mm=float(_get(co, "marker_mm", "corners.")),
            first_id=int(_get(co, "first_id", "corners.")),
        ),
        screw_tray=Tray(
            center_mm=_pair(
                _get(tr, "center_mm", "screw_tray."), "screw_tray.center_mm"
            ),
            width_mm=float(_get(tr, "width_mm", "screw_tray.")),
            depth_mm=float(_get(tr, "depth_mm", "screw_tray.")),
            border_mm=float(_get(tr, "border_mm", "screw_tray.")),
            header_mm=float(_get(tr, "header_mm", "screw_tray.")),
            label=str(_get(tr, "label", "screw_tray.")),
            label_mm=float(_get(tr, "label_mm", "screw_tray.")),
            gray=float(_get(tr, "gray", "screw_tray.")),
        ),
        scale_bar=ScaleBar(
            center_mm=_pair(_get(sb, "center_mm", "scale_bar."), "scale_bar.center_mm"),
            length_mm=float(_get(sb, "length_mm", "scale_bar.")),
            height_mm=float(_get(sb, "height_mm", "scale_bar.")),
            tick_every_mm=float(_get(sb, "tick_every_mm", "scale_bar.")),
            tick_mm=float(_get(sb, "tick_mm", "scale_bar.")),
            tick_line_mm=float(_get(sb, "tick_line_mm", "scale_bar.")),
            label=str(_get(sb, "label", "scale_bar.")),
            label_mm=float(_get(sb, "label_mm", "scale_bar.")),
        ),
        title=Title(
            origin_mm=_pair(_get(ti, "origin_mm", "title."), "title.origin_mm"),
            text_mm=float(_get(ti, "text_mm", "title.")),
            lines_gap_mm=float(_get(ti, "lines_gap_mm", "title.")),
        ),
        tiling=Tiling(
            page_mm=_size(_get(tl, "page_mm", "tiling."), "tiling.page_mm."),
            margin_mm=float(_get(tl, "margin_mm", "tiling.")),
            overlap_mm=float(_get(tl, "overlap_mm", "tiling.")),
            frame_line_mm=float(_get(tl, "frame_line_mm", "tiling.")),
            label_mm=float(_get(tl, "label_mm", "tiling.")),
            gray=float(_get(tl, "gray", "tiling.")),
        ),
        preview_px_per_mm=float(_get(raw, "preview_px_per_mm", "")),
        sha256=sha256,
    )
    for where, text in (
        ("name", cfg.name),
        ("dictionary", cfg.dictionary),
        ("screw_tray.label", cfg.screw_tray.label),
        ("scale_bar.label", cfg.scale_bar.label),
    ):
        try:
            text.encode("latin-1")  # the PDF's Helvetica uses WinAnsi encoding
        except UnicodeEncodeError:
            raise ConfigError(
                f"{where} must use Latin-1 characters only: {text!r}"
            ) from None
    t = cfg.tiling
    if t.overlap_mm >= min(t.page_mm.width, t.page_mm.height) - 2 * t.margin_mm:
        raise ConfigError("tiling.overlap_mm must be smaller than the printable page")
    return cfg


def config_hash(raw: dict) -> str:
    """SHA-256 of the settings in canonical JSON, so line endings do not change it."""
    canon = json.dumps(raw, sort_keys=True, separators=(",", ":"), ensure_ascii=True)
    return hashlib.sha256(canon.encode("ascii")).hexdigest()


def load(path: Path = DEFAULT_CONFIG) -> MatConfig:
    raw = json.loads(Path(path).read_text(encoding="utf-8"))
    return parse(raw, config_hash(raw))
