# tools/blender/

Builds the 3D assets in `assets/` and their manifest (contract C8) with Blender, run headless (`AS-02`, `AS-03`).

    make assets                      # build, check, write into assets/
    make assets ARGS=--previews      # also render assets/previews/
    make ci-as                       # lint and tests; reads assets/ back, without Blender
    python tools/blender/build_assets.py --test      # all asset tests, with Blender

CI does not run Blender: after changing `export.py` or `requirements.txt`, run `--test` and record the result in the pull request.

`make assets` needs Python 3.11 (`make assets PYTHON=python3.11` if yours is another). No Blender installation is needed: the first run installs the pinned `bpy` package into `build/blender-env/` (about 1.2 GB, ignored by git).

| File | Holds |
| --- | --- |
| `assets.config.json` | Every name, size and shape. **To correct a tool's size, change its `size_mm`**: the shape is scaled to it |
| `shapes.py` | Settings to triangles, in C8's frame (metres, origin at the tip, +Y toward the handle) |
| `export.py` | Blender: USDZ, GLB, manifest, previews |
| `check_assets.py` | Reads both files back without Blender, and checks them |
| `build_assets.py` | The command: makes the environment, runs the two steps, replaces the old files |
| `tests/` | The tests that start Blender. The others are in `tools/mat/tests/test_blender_assets.py`, which CI runs |

In `assets.config.json` an asset is a list of parts, in millimetres:

- a list of cross-sections from the bottom up, `[y, half_x, half_z, shape]` with an optional `centre_x`;
- a flat plate with a `height`: a `strip` of point pairs, or an `arc` (a ring, or an arrow if it has a head). Its points are in the face's axes, x to the right and y away from the user.

Only tools have a real size, so only they have `size_mm`.

After a change: commit `tools/blender/` first, then run `make assets ARGS=--previews` and commit `assets/`, so that the manifest's `code_revision` names the commit that built the files.

Lane: AS. Owner: H-APP. Tasks: `PLAN.md` Section 8. Rules: `AGENTS.md`.
