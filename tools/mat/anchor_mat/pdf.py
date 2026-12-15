"""A small PDF writer for the mat: vector rectangles, lines and Helvetica text.

The mat is drawn once, in mat millimetres, as a form XObject. The A2 file places
it on one page at 1:1; the tiled file places a clipped window of it on each page.
Both are scaled only by the exact millimetre-to-point factor, so a print at 100%
reproduces the marker map. No dates are written: the same settings give the same
bytes.
"""

from __future__ import annotations

import math
from dataclasses import dataclass

from .config import MatConfig
from .layout import Fill, FillAll, Layout, Rect, Stroke, Text

PT_PER_MM = 72 / 25.4  # a point is 1/72 inch, an inch 25.4 mm


def num(v: float) -> str:
    """A PDF number: fixed point, at most four decimals, no trailing zeros."""
    s = f"{v:.4f}".rstrip("0").rstrip(".")
    return "0" if s in ("-0", "") else s


def _escape(text: str) -> str:
    return text.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")


def draw(items: list[Fill | FillAll | Stroke | Text]) -> str:
    """Content-stream operators for ``items``, in the current units."""
    ops: list[str] = []
    for it in items:
        if isinstance(it, Fill):
            r = it.rect
            ops.append(
                f"{num(it.gray)} g {num(r.x)} {num(r.y)} {num(r.w)} {num(r.h)} re f"
            )
        elif isinstance(it, FillAll):
            path = " ".join(
                f"{num(r.x)} {num(r.y)} {num(r.w)} {num(r.h)} re" for r in it.rects
            )
            ops.append(f"{num(it.gray)} g {path} f")
        elif isinstance(it, Stroke):
            r = it.rect
            dash = " ".join(num(d) for d in it.dash)
            ops.append(
                f"{num(it.gray)} G {num(it.line)} w [{dash}] 0 d "
                f"{num(r.x)} {num(r.y)} {num(r.w)} {num(r.h)} re S [] 0 d"
            )
        elif isinstance(it, Text):
            ops.append(
                f"{num(it.gray)} g BT /F1 {num(it.size)} Tf {num(it.x)} {num(it.y)} Td "
                f"({_escape(it.text)}) Tj ET"
            )
        else:  # pragma: no cover - the layout makes only these
            raise TypeError(f"cannot draw {it!r}")
    return "\n".join(ops)


@dataclass(frozen=True)
class Tile:
    row: int  # 0 is the top row
    col: int  # 0 is the left column
    window: Rect  # the part of the mat this page shows, in mat millimetres


def tiles(cfg: MatConfig) -> list[Tile]:
    """Windows of the mat, one per page, overlapping by ``tiling.overlap_mm``.

    Pages run left to right, then top to bottom. The windows start at the sheet's
    top-left corner; the last row and column may run past the sheet, onto blank
    paper.
    """
    t = cfg.tiling
    pw = t.page_mm.width - 2 * t.margin_mm
    ph = t.page_mm.height - 2 * t.margin_mm
    w, h = cfg.sheet_mm.width, cfg.sheet_mm.height
    cols = max(1, math.ceil((w - t.overlap_mm) / (pw - t.overlap_mm)))
    rows = max(1, math.ceil((h - t.overlap_mm) / (ph - t.overlap_mm)))
    out = []
    for r in range(rows):
        top = h / 2 - r * (ph - t.overlap_mm)
        for c in range(cols):
            left = -w / 2 + c * (pw - t.overlap_mm)
            out.append(Tile(r, c, Rect(left, top - ph, pw, ph)))
    return out


class _Doc:
    def __init__(self) -> None:
        self.objects: list[bytes] = []

    def add(self, body: str | bytes) -> int:
        self.objects.append(body.encode("latin-1") if isinstance(body, str) else body)
        return len(self.objects)

    def stream(self, dictionary: str, content: str) -> int:
        data = content.encode("latin-1")
        return self.add(
            f"<< {dictionary} /Length {len(data)} >>\nstream\n".encode("latin-1")
            + data
            + b"\nendstream"
        )

    def finish(self, root: int, info: int) -> bytes:
        out = bytearray(b"%PDF-1.4\n%\xe2\xe3\xcf\xd3\n")
        offsets = []
        for i, body in enumerate(self.objects, start=1):
            offsets.append(len(out))
            out += f"{i} 0 obj\n".encode("latin-1") + body + b"\nendobj\n"
        xref = len(out)
        out += f"xref\n0 {len(self.objects) + 1}\n0000000000 65535 f \n".encode(
            "latin-1"
        )
        for off in offsets:
            out += f"{off:010d} 00000 n \n".encode("latin-1")
        out += (
            f"trailer\n<< /Size {len(self.objects) + 1} /Root {root} 0 R "
            f"/Info {info} 0 R >>\nstartxref\n{xref}\n%%EOF\n"
        ).encode("latin-1")
        return bytes(out)


def _document(layout: Layout, title: str, pages: list[tuple[Rect, str]]) -> bytes:
    """A PDF whose pages are (media box in mm, content in page mm) pairs."""
    doc = _Doc()
    catalog = doc.add("")  # filled in below, once the page tree's number is known
    pages_obj = doc.add("")
    font = doc.add("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica "
                   "/Encoding /WinAnsiEncoding >>")  # fmt: skip
    s = layout.sheet
    mat = doc.stream(
        f"/Type /XObject /Subtype /Form /BBox [{num(s.x)} {num(s.y)} {num(s.x1)} "
        f"{num(s.y1)}] /Resources << /Font << /F1 {font} 0 R >> >>",
        draw(layout.primitives()),
    )
    resources = (
        f"/Resources << /Font << /F1 {font} 0 R >> /XObject << /Mat {mat} 0 R >> >>"
    )
    kids = []
    for box, content in pages:
        scaled = f"{num(PT_PER_MM)} 0 0 {num(PT_PER_MM)} 0 0 cm\n{content}"
        body = doc.stream("", f"q\n{scaled}\nQ")
        kids.append(
            doc.add(
                f"<< /Type /Page /Parent {pages_obj} 0 R /MediaBox [0 0 "
                f"{num(box.w * PT_PER_MM)} {num(box.h * PT_PER_MM)}] {resources} "
                f"/Contents {body} 0 R >>"
            )
        )
    doc.objects[pages_obj - 1] = (
        f"<< /Type /Pages /Count {len(kids)} /Kids ["
        + " ".join(f"{k} 0 R" for k in kids)
        + "] >>"
    ).encode("latin-1")
    doc.objects[catalog - 1] = f"<< /Type /Catalog /Pages {pages_obj} 0 R >>".encode(
        "latin-1"
    )
    info = doc.add(f"<< /Title ({_escape(title)}) /Producer (anchor_mat, AS-01) >>")
    return doc.finish(catalog, info)


def full_sheet(layout: Layout) -> bytes:
    """The mat on one page the size of the sheet (A2)."""
    s = layout.sheet
    content = f"1 0 0 1 {num(-s.x)} {num(-s.y)} cm /Mat Do"
    cfg = layout.config
    return _document(
        layout, f"{cfg.name} v{cfg.version}", [(Rect(0, 0, s.w, s.h), content)]
    )


def tiled(layout: Layout) -> bytes:
    """The mat in overlapping pages (A4), to tape together for early tests."""
    cfg = layout.config
    t = cfg.tiling
    page = Rect(0, 0, t.page_mm.width, t.page_mm.height)
    all_tiles = tiles(cfg)
    rows = max(x.row for x in all_tiles) + 1
    cols = max(x.col for x in all_tiles) + 1
    pages = []
    for tile in all_tiles:
        win, m = tile.window, t.margin_mm
        frame = Rect(m, m, win.w, win.h)
        label = (
            f"{cfg.name} v{cfg.version}  tile row {tile.row + 1} of {rows}, column "
            f"{tile.col + 1} of {cols}. Print at 100%. Neighbouring tiles share "
            f"{t.overlap_mm:g} mm: trim one margin and lay the copies over each other."
        )
        decor = draw(
            [
                Stroke(frame, t.frame_line_mm, t.gray),
                Text(m, (m - t.label_mm) / 2, t.label_mm, label, t.gray),
            ]
        )
        content = (
            f"q {num(m)} {num(m)} {num(win.w)} {num(win.h)} re W n "
            f"1 0 0 1 {num(m - win.x)} {num(m - win.y)} cm /Mat Do Q\n{decor}"
        )
        pages.append((page, content))
    return _document(layout, f"{cfg.name} v{cfg.version} (tiled)", pages)
