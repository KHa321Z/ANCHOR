# assets/

USDZ and GLB models of tools and arrows, and the asset manifest `manifest.json` (contract C8). Everything but this file is written by `make assets`; do not edit it by hand. Sizes and shapes are in `tools/blender/assets.config.json`.

Metres, +Y up. A tool's origin is at its working tip and +Y runs toward the handle. One neutral material and no textures: the app colours an asset by the guidance state.

## Tools

Each preview is rendered from the exported files: the GLB on the left, the USDZ on the right. The lines start at the file's origin (x red, y green, z blue).

| | | |
| --- | --- | --- |
| ![](previews/precision_screwdriver.png) `precision_screwdriver` | ![](previews/plastic_spudger.png) `plastic_spudger` | ![](previews/opening_pick.png) `opening_pick` |
| ![](previews/plastic_pry_bar.png) `plastic_pry_bar` | ![](previews/metal_spudger.png) `metal_spudger` | ![](previews/tweezers.png) `tweezers` |

Lane: AS. Owner: H-APP. Tasks: `PLAN.md` Section 8. Rules: `AGENTS.md`.
