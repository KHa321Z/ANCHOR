# tools/mat/

Generator for the printed marker mat: A2 PDF, tiled A4 variant, marker map in millimetres, 100 mm scale bar, screw-tray zone (`AS-01`).

    make mat                                  # or: python -m anchor_mat
    python -m anchor_mat --out build/mat --preview

Settings: `mat.config.json`, every length in millimetres, read by name. Outputs go to `build/mat/` (ignored by git): `<name>-v<version>-a2.pdf`, `-a4-tiled.pdf` and `-marker-map.json`. Each printed version's marker map is committed in `maps/`; a test fails if the settings no longer reproduce it, so a change to the mat needs a new `version` and its map committed beside the old ones. The frame, the marker dictionary and the naming rule are in `docs/decisions/ADR-AS-01-mat-frame-and-markers.md`; `notes/AS-01.md` has the layout.

Lane: AS. Owner: H-APP. Tasks: `PLAN.md` Section 8. Rules: `AGENTS.md`.
