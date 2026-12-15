"""Tests for the mat generator (AS-01).

The strongest check reads the mat back the way the app will: it renders the
generated PDFs, finds the markers with OpenCV's ArUco detector, and compares the
corners with the marker map.
"""

from __future__ import annotations

import dataclasses
import json
import re

import cv2
import numpy as np
import pypdfium2 as pdfium
import pytest
from anchor_mat import aruco, pdf
from anchor_mat.__main__ import main
from anchor_mat.config import (
    DEFAULT_CONFIG,
    MAPS_DIR,
    ConfigError,
    config_hash,
    load,
    parse,
)
from anchor_mat.layout import Rect, build, problems
from anchor_mat.raster import mat_from_pixel, render

# Test tolerances, in millimetres, for corners read back from a rendered image.
CORNER_TOL_MM = 0.5
BAR_TOL_MM = 0.5


@pytest.fixture(scope="module")
def cfg():
    return load()


@pytest.fixture(scope="module")
def layout(cfg):
    return build(cfg)


def raw_config() -> dict:
    return json.loads(DEFAULT_CONFIG.read_text(encoding="utf-8"))


def detect(img: np.ndarray, dictionary: str) -> dict[int, np.ndarray]:
    det = cv2.aruco.ArucoDetector(
        aruco.dictionary(dictionary), cv2.aruco.DetectorParameters()
    )
    corners, ids, _ = det.detectMarkers(img)
    if ids is None:
        return {}
    return {int(i): c.reshape(4, 2) for i, c in zip(ids.ravel(), corners, strict=True)}


# --- Settings ---------------------------------------------------------------------


def test_default_settings_load(cfg):
    assert cfg.sheet_mm.width == 594 and cfg.sheet_mm.height == 420  # A2
    assert cfg.scale_bar.length_mm == 100
    assert re.fullmatch(r"[0-9a-f]{64}", cfg.sha256)


def test_a_missing_setting_is_an_error():
    raw = raw_config()
    del raw["ring"]["gap_mm"]
    with pytest.raises(ConfigError, match="ring.gap_mm"):
        parse(raw)


def test_text_settings_must_be_latin_1():
    raw = raw_config()
    raw["screw_tray"]["label"] = "SCREW TRAY \u2713"
    with pytest.raises(ConfigError, match="screw_tray.label must use Latin-1"):
        parse(raw)


def test_ring_sides_must_all_be_named():
    raw = raw_config()
    del raw["ring"]["per_side"]["left"]
    with pytest.raises(ConfigError, match="per_side"):
        parse(raw)


def test_config_hash_ignores_formatting():
    raw = raw_config()
    assert config_hash(raw) == config_hash(json.loads(json.dumps(raw, indent=7)))
    raw["version"] += 1
    assert config_hash(raw) != config_hash(raw_config())


# --- Layout -----------------------------------------------------------------------


def test_default_layout_is_printable(layout):
    assert problems(layout) == []


def test_markers_ring_and_corners(cfg, layout):
    ring = [m for m in layout.markers if m.role == "ring"]
    corners = [m for m in layout.markers if m.role == "corner"]
    assert len(ring) == sum(cfg.ring.per_side.values())
    assert len(corners) == 4
    assert all(m.size >= 30 for m in layout.markers)  # implementation plan: >= 3 cm
    # Every ring marker sits outside the laptop outline, every corner marker in a
    # corner of the printable area.
    for m in ring:
        assert not m.rect.overlaps(layout.outline)
    for m in corners:
        r, p = m.rect, layout.printable
        assert (r.x == p.x or r.x1 == p.x1) and (r.y == p.y or r.y1 == p.y1)


def test_screw_tray_is_off_the_laptop_and_clear(layout):
    assert not layout.tray.overlaps(layout.outline)
    assert layout.tray.contains(layout.tray_count_region)
    assert layout.tray_count_region.w > 0 and layout.tray_count_region.h > 0


def test_crowded_layout_is_rejected(cfg):
    tight = dataclasses.replace(cfg, ring=dataclasses.replace(cfg.ring, gap_mm=0.0))
    found = problems(build(tight))
    assert any("laptop outline is inside marker" in p for p in found)


def test_title_in_a_quiet_zone_is_rejected(cfg):
    spread = dataclasses.replace(
        cfg, title=dataclasses.replace(cfg.title, lines_gap_mm=8.0)
    )
    assert any(
        "inside marker 0's quiet zone" in p and p.startswith("the text")
        for p in problems(build(spread))
    )


def test_tray_on_the_laptop_is_rejected(cfg):
    moved = dataclasses.replace(
        cfg, screw_tray=dataclasses.replace(cfg.screw_tray, center_mm=(0.0, 0.0))
    )
    assert "the screw tray overlaps the laptop outline" in problems(build(moved))


def test_small_tile_overlap_is_rejected(cfg):
    thin = dataclasses.replace(
        cfg, tiling=dataclasses.replace(cfg.tiling, overlap_mm=10.0)
    )
    assert any("split across pages" in p for p in problems(build(thin)))


def test_marker_ids_must_fit_the_dictionary(cfg):
    big = dataclasses.replace(
        cfg, corners=dataclasses.replace(cfg.corners, first_id=48)
    )
    with pytest.raises(ValueError, match="not in DICT_4X4_50"):
        build(big)


def test_marker_cells_match_opencv():
    d = aruco.dictionary("DICT_4X4_50")
    for marker_id in (0, 7, 49):
        cells = aruco.marker_cells("DICT_4X4_50", marker_id)
        img = cv2.aruco.generateImageMarker(d, marker_id, cells.shape[0])
        assert np.array_equal(cells, img == 0)


def test_unknown_dictionary_is_an_error():
    with pytest.raises(ValueError, match="unknown ArUco dictionary"):
        aruco.dictionary("DICT_NOPE")


# --- Marker map -------------------------------------------------------------------


def test_marker_map_corners(layout):
    mm = layout.marker_map()
    assert mm["units"] == "mm" and mm["dictionary"] == "DICT_4X4_50"
    assert mm["corner_order"] == [
        "top_left",
        "top_right",
        "bottom_right",
        "bottom_left",
    ]
    for m in mm["markers"]:
        (x0, y0), (x1, y1), (x2, y2), (x3, y3) = m["corners_mm"]
        s = m["size_mm"]
        # Top edge left to right, then down the right edge: y is up in the mat frame.
        assert (x1 - x0, y1 - y0) == pytest.approx((s, 0))
        assert (x2 - x1, y2 - y1) == pytest.approx((0, -s))
        assert (x3 - x2, y3 - y2) == pytest.approx((-s, 0))
        assert np.mean([x0, x1, x2, x3]) == pytest.approx(m["center_mm"][0])
    bar = mm["scale_bar"]
    assert bar["end_mm"][0] - bar["start_mm"][0] == pytest.approx(100)


def test_committed_marker_map_matches(layout):
    """A change to the mat without a new version fails here (ADR-AS-01)."""
    committed = MAPS_DIR / f"{layout.mat_id}-marker-map.json"
    assert committed.exists(), (
        f"no committed map for {layout.mat_id}: run `make mat` and copy "
        f"build/mat/{committed.name} to tools/mat/maps/"
    )
    assert layout.marker_map_json() == committed.read_bytes(), (
        f"the settings no longer give the committed {committed.name}: a printed "
        "mat of this version would disagree with its map. Bump `version` in "
        "mat.config.json and commit the new map beside the old one."
    )


def test_moved_marker_without_a_new_version_fails(cfg):
    moved = dataclasses.replace(cfg, ring=dataclasses.replace(cfg.ring, gap_mm=10.0))
    layout = build(moved)
    committed = (MAPS_DIR / f"{layout.mat_id}-marker-map.json").read_bytes()
    assert layout.marker_map_json() != committed


def test_mat_id_is_the_c4_value(layout):
    # C4's recording metadata names the mat as "<name>-v<version>"; its fixture
    # uses "mat-a2-v1".
    fixture = (
        MAPS_DIR.parents[2]
        / "contracts/fixtures/recording-metadata/valid/fixture-clip.json"
    )
    assert json.loads(fixture.read_text(encoding="utf-8"))["mat"] == layout.mat_id
    assert layout.marker_map()["mat"] == layout.mat_id


def test_ring_is_numbered_clockwise_from_the_top_left(layout):
    ring = [m for m in layout.markers if m.role == "ring"]
    angles = np.unwrap([np.arctan2(m.center[1], m.center[0]) for m in ring])
    assert np.all(np.diff(angles) < 0)  # clockwise: the angle falls


def test_raster_detection_matches_the_map(cfg, layout):
    px = 4.0
    img = render(layout, px)
    found = detect(img, cfg.dictionary)
    assert sorted(found) == sorted(m.id for m in layout.markers)
    for m in layout.markers:
        got = [mat_from_pixel(layout, px, u, v) for u, v in found[m.id]]
        assert np.allclose(got, m.corners(), atol=CORNER_TOL_MM)


# --- PDFs -------------------------------------------------------------------------


def _xref_is_valid(data: bytes) -> None:
    start = int(re.search(rb"startxref\n(\d+)\n%%EOF\n$", data).group(1))
    assert data[start:].startswith(b"xref\n")
    lines = data[start:].split(b"\n")
    count = int(lines[1].split()[1])
    for i in range(1, count):
        offset = int(lines[2 + i].split()[0])
        assert data[offset:].startswith(f"{i} 0 obj\n".encode())


def test_pdfs_are_well_formed_and_repeatable(layout):
    for make in (pdf.full_sheet, pdf.tiled):
        data = make(layout)
        assert data.startswith(b"%PDF-1.4\n")
        _xref_is_valid(data)
        assert make(layout) == data  # no dates or other noise
        assert b"CreationDate" not in data


def test_number_format():
    assert pdf.num(2.83464566929) == "2.8346"
    assert pdf.num(-0.00001) == "0"
    assert pdf.num(12.0) == "12"


def test_tiles_cover_the_sheet(cfg):
    tiles = pdf.tiles(cfg)
    s = cfg.sheet_mm
    rows = max(t.row for t in tiles) + 1
    cols = max(t.col for t in tiles) + 1
    assert len(tiles) == rows * cols
    left = min(t.window.x for t in tiles)
    top = max(t.window.y1 for t in tiles)
    right = max(t.window.x1 for t in tiles)
    bottom = min(t.window.y for t in tiles)
    assert (left, top) == (-s.width / 2, s.height / 2)
    assert right >= s.width / 2 and bottom <= -s.height / 2
    by_place = {(t.row, t.col): t.window for t in tiles}
    for (r, c), w in by_place.items():
        if (r, c + 1) in by_place:
            assert w.x1 - by_place[(r, c + 1)].x == pytest.approx(cfg.tiling.overlap_mm)
        if (r + 1, c) in by_place:
            assert by_place[(r + 1, c)].y1 - w.y == pytest.approx(cfg.tiling.overlap_mm)


PX_PER_MM = 4.0


def _render_pages(data: bytes) -> list[np.ndarray]:
    doc = pdfium.PdfDocument(data)
    pages = []
    for page in doc:
        rgb = page.render(scale=PX_PER_MM * 25.4 / 72).to_numpy()
        pages.append(cv2.cvtColor(rgb[:, :, :3], cv2.COLOR_RGB2GRAY))
    return pages


def _same_size(img: np.ndarray, width_mm: float, height_mm: float) -> None:
    """The page renders at the expected size; pdfium may round up one pixel."""
    h, w = img.shape
    assert abs(w - width_mm * PX_PER_MM) <= 1 and abs(h - height_mm * PX_PER_MM) <= 1


def test_a2_pdf_reads_back_as_the_map(cfg, layout):
    (img,) = _render_pages(pdf.full_sheet(layout))
    s = layout.sheet
    _same_size(img, s.w, s.h)
    found = detect(img, cfg.dictionary)
    assert sorted(found) == sorted(m.id for m in layout.markers)
    for m in layout.markers:
        got = [mat_from_pixel(layout, PX_PER_MM, u, v) for u, v in found[m.id]]
        assert np.allclose(got, m.corners(), atol=CORNER_TOL_MM)


def test_a2_scale_bar_is_100_mm(layout):
    (img,) = _render_pages(pdf.full_sheet(layout))
    bar = layout.scale_bar
    row = round((layout.sheet.y1 - (bar.y + bar.h / 2)) * PX_PER_MM)
    # Only the stretch of the row around the bar: the corner markers share the
    # row, and the label starts tick_mm past the bar's end.
    sb = layout.config.scale_bar
    pad = min(bar.h, sb.tick_mm) / 2
    c0 = round((bar.x - layout.sheet.x - pad) * PX_PER_MM)
    c1 = round((bar.x1 - layout.sheet.x + pad) * PX_PER_MM)
    black = c0 + np.flatnonzero(img[row, c0:c1] < 128)
    length_mm = (black.max() - black.min() + 1) / PX_PER_MM
    assert length_mm == pytest.approx(100, abs=BAR_TOL_MM)


def test_tiled_pdf_pages_read_back_as_the_map(cfg, layout):
    tiles = pdf.tiles(cfg)
    pages = _render_pages(pdf.tiled(layout))
    assert len(pages) == len(tiles)
    t = cfg.tiling
    seen: set[int] = set()
    for tile, img in zip(tiles, pages, strict=True):
        _same_size(img, t.page_mm.width, t.page_mm.height)
        found = detect(img, cfg.dictionary)
        whole = [m for m in layout.markers if tile.window.contains(m.rect)]
        for m in whole:
            assert m.id in found, f"marker {m.id} missing on tile {tile}"
            # Page millimetres back to mat millimetres.
            got = [
                (
                    u / PX_PER_MM - t.margin_mm + tile.window.x,
                    tile.window.y1 - (v / PX_PER_MM - t.margin_mm),
                )
                for u, v in found[m.id]
            ]
            assert np.allclose(got, m.corners(), atol=CORNER_TOL_MM)
            seen.add(m.id)
    # Every marker is printed whole on at least one page.
    assert seen == {m.id for m in layout.markers}


# --- Command ----------------------------------------------------------------------


def test_command_writes_the_pdfs_and_the_map(tmp_path, cfg):
    assert main(["--out", str(tmp_path)]) == 0
    stem = f"{cfg.name}-v{cfg.version}"
    names = sorted(p.name for p in tmp_path.iterdir())
    assert names == [
        f"{stem}-a2.pdf",
        f"{stem}-a4-tiled.pdf",
        f"{stem}-marker-map.json",
    ]
    mm = json.loads((tmp_path / f"{stem}-marker-map.json").read_text(encoding="utf-8"))
    assert mm["config_sha256"] == cfg.sha256
    assert len(mm["markers"]) == 14


def test_command_preview(tmp_path, cfg):
    assert main(["--out", str(tmp_path), "--preview"]) == 0
    png = cv2.imread(str(tmp_path / f"{cfg.name}-v{cfg.version}-preview.png"))
    assert png is not None


def test_command_rejects_a_bad_layout(tmp_path, capsys):
    raw = raw_config()
    raw["ring"]["gap_mm"] = 0
    bad = tmp_path / "bad.json"
    bad.write_text(json.dumps(raw), encoding="utf-8")
    assert main(["--config", str(bad), "--out", str(tmp_path / "out")]) == 2
    assert "layout:" in capsys.readouterr().err
    assert not (tmp_path / "out").exists()


def test_command_rejects_a_missing_setting(tmp_path, capsys):
    raw = raw_config()
    del raw["dictionary"]
    bad = tmp_path / "bad.json"
    bad.write_text(json.dumps(raw), encoding="utf-8")
    assert main(["--config", str(bad), "--out", str(tmp_path / "out")]) == 2
    assert "missing setting dictionary" in capsys.readouterr().err


def test_rect_helpers():
    a = Rect(0, 0, 10, 10)
    assert a.overlaps(Rect(9, 9, 5, 5)) and not a.overlaps(Rect(10, 0, 5, 5))
    assert a.contains(Rect(1, 1, 2, 2)) and not a.contains(Rect(-1, 1, 2, 2))
