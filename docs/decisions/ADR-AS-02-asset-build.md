# ADR-AS-02: How the 3D assets are built, checked and stored

Status: proposed (for the AS lane owner)
Date: 2026-12-22
Task: AS-02

## Context

`make assets` "runs Blender headless" (`AGENTS.md` Section 6). It has to work in CI and in cloud sessions, which have no Blender installed, and `AS-04` will render with the same Blender. The exported files must be right for RealityKit (USDZ) and for other tools (GLB), and the two formats state units and the up-axis differently.

## Options

- **An installed Blender program.** Familiar, but every machine and CI would need its own installation of the same version.
- **`bpy` from PyPI.** The same Blender, pinned like any other package. It costs about 1.2 GB on disk and must be Python 3.11.
- **A small exporter in plain Python, without Blender.** Light and quick, and enough for these simple shapes. But we would own two file formats, and previews and `AS-04`'s renders would still need Blender.

## Decision

- **Blender from PyPI, in its own environment.** `make assets` runs Blender as the `bpy` package, pinned to 4.5.18 (a long-term-support release, Python 3.11 as in CI), not as an installed program. `bpy` needs NumPy 1 and the mat generator's OpenCV NumPy 2, so they cannot share an environment. `build_assets.py` makes one in `build/blender-env/` on the first run.
- **The checks do not use Blender.** `check_assets.py` parses the GLB from its bytes and opens the USDZ with Pixar's `usd-core`. The `bpy` package does not include USD's Python module, and Blender reading back its own files would hide a mistake made the same way both times.
- **CI checks the committed files and does not run Blender.** `make ci-as` reads `assets/` back with `usd-core` and three small packages, which `make setup-as` installs with the mat package's `test` extra. `AGENTS.md` Section 9 allows a unit test no network, and `bpy` is a 400 MB download. The tests that start Blender (the export, and that a second build is the same) run only with `python tools/blender/build_assets.py --test`. **Whoever changes the export or `requirements.txt` runs that command and records the result in the pull request.**
- **Licences.** `bpy` is GPL-3.0 and `usd-core` is TOST-1.0 (Apache-2.0 with a changed trademark clause). Both are build tools that `requirements.txt` names and pip downloads. Neither is copied into the repository, the app or the exported files, and Blender's licence does not extend to what is made with it. `AGENTS.md` Section 7 asks the lane owner to agree to both.
- **Settings in `tools/blender/assets.config.json`**, not in `config/anchor.default.json`, for the reason accepted in ADR-AS-01: they are build geometry, read back from the manifest, not runtime thresholds.
- **The built files are committed.** `PLAN.md` Section 4 puts the models and the manifest in `assets/`, no rule excludes them, and they are small (under 80 kB a file). The app build then needs no Blender. A test in CI fails when they no longer match the settings.
- **One neutral material, no textures.** The report colours a widget by the guidance state, not by its class (Section 4.8), so the app sets the colour.

## Consequences

- The first `make assets` or `--test` on a machine downloads about 400 MB, and needs Python 3.11. `make ci-as` needs neither.
- CI fails when the committed models no longer match the settings, but it cannot see a broken `export.py`.
- `make assets` removes the models and previews that the manifest in `assets/` lists and the new build no longer makes. It touches no other file.
- Two builds on one machine give the same bytes; the export time that Blender writes into the USDZ is set to a fixed date. Another processor or system may round differently, so the staleness test compares shapes and manifest fields, not hashes.
- The USDZ holds Z-up vertices under a root turned by -90 degrees about X, which is how Blender writes a Y-up file. Load the whole entity; a mesh taken out without its parents' transforms lies along Z.
