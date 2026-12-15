"""Draw the mat's rectangles into a greyscale image, for a preview and the tests.

Text is left out. The image is the sheet seen from above, upright: pixel row 0 is
the sheet's top edge.
"""

from __future__ import annotations

import numpy as np

from .layout import Fill, FillAll, Layout, Rect, Stroke


def render(layout: Layout, px_per_mm: float) -> np.ndarray:
    s = layout.sheet
    width, height = round(s.w * px_per_mm), round(s.h * px_per_mm)
    img = np.full((height, width), 255, dtype=np.uint8)

    def paint(r: Rect, gray: float) -> None:
        c0 = max(0, round((r.x - s.x) * px_per_mm))
        c1 = min(width, round((r.x1 - s.x) * px_per_mm))
        r0 = max(0, round((s.y1 - r.y1) * px_per_mm))
        r1 = min(height, round((s.y1 - r.y) * px_per_mm))
        if c1 > c0 and r1 > r0:
            img[r0:r1, c0:c1] = round(gray * 255)

    for it in layout.primitives():
        if isinstance(it, Fill):
            paint(it.rect, it.gray)
        elif isinstance(it, FillAll):
            for r in it.rects:
                paint(r, it.gray)
        elif isinstance(it, Stroke):
            r, h = it.rect, it.line / 2
            paint(Rect(r.x - h, r.y - h, r.w + it.line, it.line), it.gray)
            paint(Rect(r.x - h, r.y1 - h, r.w + it.line, it.line), it.gray)
            paint(Rect(r.x - h, r.y - h, it.line, r.h + it.line), it.gray)
            paint(Rect(r.x1 - h, r.y - h, it.line, r.h + it.line), it.gray)
    return img


def mat_from_pixel(layout: Layout, px_per_mm: float, u: float, v: float):
    """Mat millimetres of a pixel position (pixel edges at integers)."""
    s = layout.sheet
    return s.x + u / px_per_mm, s.y1 - v / px_per_mm
