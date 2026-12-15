"""Build the mat PDFs and the marker map: ``make mat`` (AS-01).

    python -m anchor_mat [--config tools/mat/mat.config.json] [--out build/mat]
                         [--preview]

Writes, into the output folder:

- ``<name>-v<version>-a2.pdf``: the mat on one A2 page, to print at 100%;
- ``<name>-v<version>-a4-tiled.pdf``: the same mat on overlapping A4 pages;
- ``<name>-v<version>-marker-map.json``: every marker's id and corners in mat
  millimetres, the screw-tray zone and the scale bar;
- with ``--preview``, ``<name>-v<version>-preview.png``: the rectangles only.

The PDFs are generated, not committed (``build/`` is ignored by git). The marker
map of every printed version is committed as ``tools/mat/maps/<name>-v<version>-
marker-map.json``, and a test fails if the settings no longer reproduce it: change
the mat, bump ``version`` and commit the new map beside the old ones.
"""

from __future__ import annotations

import argparse
import sys
from collections.abc import Sequence
from pathlib import Path

from . import pdf
from .config import DEFAULT_CONFIG, ConfigError, load
from .layout import build, problems


def main(argv: Sequence[str] | None = None) -> int:
    ap = argparse.ArgumentParser(
        prog="python -m anchor_mat", description=__doc__.split("\n")[0]
    )
    ap.add_argument("--config", type=Path, default=DEFAULT_CONFIG, help="mat settings")
    ap.add_argument("--out", type=Path, default=Path("build/mat"), help="output folder")
    ap.add_argument("--preview", action="store_true", help="also write a PNG preview")
    args = ap.parse_args(argv)

    try:
        cfg = load(args.config)
        layout = build(cfg)
    except (ConfigError, ValueError, OSError) as e:
        print(f"make mat: {e}", file=sys.stderr)
        return 2
    bad = problems(layout)
    if bad:
        for p in bad:
            print(f"make mat: layout: {p}", file=sys.stderr)
        return 2

    args.out.mkdir(parents=True, exist_ok=True)
    stem = layout.mat_id
    written = {
        args.out / f"{stem}-a2.pdf": pdf.full_sheet(layout),
        args.out / f"{stem}-a4-tiled.pdf": pdf.tiled(layout),
        args.out / f"{stem}-marker-map.json": layout.marker_map_json(),
    }
    if args.preview:
        import cv2

        from .raster import render

        ok, png = cv2.imencode(".png", render(layout, cfg.preview_px_per_mm))
        if not ok:
            print("make mat: could not encode the preview", file=sys.stderr)
            return 1
        written[args.out / f"{stem}-preview.png"] = png.tobytes()
    for path, data in written.items():
        path.write_bytes(data)
        print(path.as_posix())
    return 0


if __name__ == "__main__":
    sys.exit(main())
