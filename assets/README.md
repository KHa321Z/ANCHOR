# assets/

USDZ and GLB models of tools and arrows, and the asset manifest `manifest.json` (contract C8). Everything but this file is written by `make assets`; do not edit it by hand. Sizes and shapes are in `tools/blender/assets.config.json`.

Metres, +Y up. A tool's origin is at its working tip and +Y runs toward the handle. One neutral material and no textures: the app colours an asset by the guidance state.

## Tools

Each preview is rendered from the exported files: the GLB on the left, the USDZ on the right. The lines start at the file's origin (x red, y green, z blue).

| | | |
| --- | --- | --- |
| ![](previews/precision_screwdriver.png) `precision_screwdriver` | ![](previews/plastic_spudger.png) `plastic_spudger` | ![](previews/opening_pick.png) `opening_pick` |
| ![](previews/plastic_pry_bar.png) `plastic_pry_bar` | ![](previews/metal_spudger.png) `metal_spudger` | ![](previews/tweezers.png) `tweezers` |

## Motions (W2) and markers (W1, W5)

These lie on a device face: +Y is off the face, +X toward its right edge, -Z toward its back edge. `notes/AS-03.md` says where each one's origin is and which way it points.

| | | |
| --- | --- | --- |
| ![](previews/straight_arrow.png) `straight_arrow` | ![](previews/curved_arrow.png) `curved_arrow` | ![](previews/lift_arrow.png) `lift_arrow` |
| ![](previews/pry_wedge.png) `pry_wedge` | ![](previews/ring.png) `ring` | ![](previews/tick.png) `tick` |
| ![](previews/badge.png) `badge` | ![](previews/hazard_glyph.png) `hazard_glyph` | |

Lane: AS. Owner: H-APP. Tasks: `PLAN.md` Section 8. Rules: `AGENTS.md`.
