# pyref/

The Python reference pipeline. It runs on recordings, writes observations (contract C2), and is the oracle the iOS port is tested against. Lane: REF. Owner: H-ML.

    python -m pip install -e "./pyref[test]"
    python -m pytest -q pyref/tests

## Version 0

`anchor_pyref` v0 was written for Deliverable III (report Section 7.1.5), before `PLAN.md` decisions D15 to D17. It is imported unchanged, with its 15 tests, so the REF tasks start from it.

| Module | What it does | Status against `PLAN.md` |
| --- | --- | --- |
| `change_check.py` | Skips unchanged frames by SSIM on the mat-aligned frame (report 5.5.1) | Current. It is the tier A change check that `REF-04` needs. It takes a mat-to-image homography; under D5 that comes from the 6-DoF mat pose (`REF-02`) |
| `gate.py` | The gate, Algorithm 2 (report 5.5) | Reference only. The gate itself is `CORE-03`, in Swift in `core/`. Its 11 tests (flicker, occlusion, slow change, skipped frames, contacts) are ready-made traces for `CORE-03`. Its input will follow C2, with a source for each reading (D15) |
| `tooltip.py` | Tool tip from a box or a mask (report 5.4.4) | Current if D17 picks segmentation. If it picks pose, the tip is a keypoint and this becomes the fallback. Feeds `REF-06` |
| `slots.py` | Reads a screw as present or absent from the screw detector's boxes near each slot (report 5.4.2) | Replaced as a state reader by D15 and D16: a screw is read by crop change from its stored reference plus a tool-contact event, and the screw detector runs once per face. The slot-matching code is still useful for registration (`REF-03`) and the tray count (`REF-07`) |
| `config.py` | Gate settings as a frozen dataclass | Replace once `BOOT-03` writes `config/anchor.default.json` (C3): code must read every setting from it by name (`AGENTS.md` Section 7) |

Also still to do, in the first REF task that touches each file: type hints throughout, `ruff`, and Python 3.11 as the target (`AGENTS.md` Section 7).
