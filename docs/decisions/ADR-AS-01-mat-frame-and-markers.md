# ADR-AS-01: The mat frame, its markers, and where the mat's settings live

Status: accepted (2026-12-15, by KHa321Z as the AS lane owner)
Date: 2026-12-15
Task: AS-01

## Context

`AS-01` generates the printed mat (`PLAN.md` Section 2.4). The mat pose (D5, register INC-16) and the screw-tray count (D15, INC-25) build on it, and `REF-02`, `REF-03` and the iOS port all read the marker map it writes. They need one frame, one marker dictionary and one way to name a mat. The implementation plan ("The mat") asks for ArUco markers of at least 3 cm detected with OpenCV, with mat coordinates in millimetres, and a 100 mm scale bar.

## Decision

- **Frame.** Origin at the centre of the sheet, which is the centre of the laptop outline. The user sits at the sheet's bottom edge (the scale bar's edge) and reads the title the right way up. x runs to the right, y away from the user towards the top edge, z up out of the mat: right-handed. Millimetres; `T_world_from_mat` (C2) uses the same axes in metres. A laptop placed on the outline with its front edge towards the user has a face frame (ADR-BOOT-03, layout frame) with the same axes as the mat, only offset.
- **Markers.** OpenCV's `DICT_4X4_50`. A 4x4 code has the largest cells for a given marker size, which helps at an arm's length camera distance and with motion blur, and 50 ids are plenty. The cells are read from OpenCV itself, so any OpenCV-based detector reads exactly what is printed. Ring markers are 36 mm, ids 0 to 9, numbered clockwise from the top left; corner markers are 45 mm, ids 10 to 13 (top left, top right, bottom right, bottom left). Every marker keeps a one-cell white quiet zone.
- **Corner order.** The marker map lists each marker's corners as OpenCV returns them: top left, top right, bottom right, bottom left of the upright marker. With y up, that is `(-s/2, s/2), (s/2, s/2), (s/2, -s/2), (-s/2, -s/2)` about the centre, the order `cv2.SOLVEPNP_IPPE_SQUARE` expects.
- **Naming.** A mat is named by `name` and `version`: `mat-a2`, version 1. The string recordings write in C4's metadata `mat` field is `<name>-v<version>`, here `mat-a2-v1`, the value C4's fixture already uses. The marker map carries it as its `mat` field, and the output files are named by it.
- **Versions.** Every printed version's marker map is committed as `tools/mat/maps/<name>-v<version>-marker-map.json`, so `REF-02` and `IOS-06` can read it by name without running the generator. A test regenerates the map from the settings and compares it with the committed file byte for byte, so any change to the settings (a marker moved, resized or renumbered, or any other printed change) fails CI until `version` is bumped and the new map committed beside the old ones. Old maps stay, for recordings made on old prints. The map also carries the SHA-256 of its settings.
- **Settings.** The mat's dimensions live in `tools/mat/mat.config.json`, read by name, not in `config/anchor.default.json`. They are print geometry, fixed the moment the mat is printed, not a runtime threshold: the app and `pyref` read them back from the committed marker map, never from configuration, and changing one means printing a new mat, not tuning. If the lane owner wants them in `config/anchor.default.json` anyway, they can go under an `as.mat` namespace as a new optional key; `PLAN.md` Section 5 and D14 allow that in the task's own pull request with the lane owner's approval, with the matching addition to C3's schema.
- **Outputs.** `make mat` writes the PDFs and the marker map into `build/mat/`. The PDFs are not committed (`scripts/check_pr.py` allows PDFs only under `docs/`); the marker map is, as above. The same settings always give the same bytes.

## Consequences

- `REF-02` and the iOS port load `tools/mat/maps/mat-a2-v1-marker-map.json` and use `DICT_4X4_50`; a different dictionary needs a new mat version.
- Text on the mat (the title and labels) keeps `text_clearance_mm` (2 mm) outside every marker's quiet zone; the layout check refuses a mat that breaks this.
- A printed mat should be marked with its name and version (the title line does this), and each recording's metadata names it.
- The tiled A4 print overlaps its pages by 50 mm, more than the largest marker (45 mm), so every marker prints whole on one page; its accuracy still depends on how well the pages are taped, so it is for early tests only.
