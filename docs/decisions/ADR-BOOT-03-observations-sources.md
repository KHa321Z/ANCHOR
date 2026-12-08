# ADR-BOOT-03: Every reading names its source; a screw reading is as D20 defines it

Status: proposed
Date: 2026-12-08 (revised after D20 and the register of inconsistencies)
Task: BOOT-03

## Context

- **How screws are read is open** (INC-01).
  - The detector route reads each slot from the screw detector's `screw` and `screw_hole` boxes (report 7.1.5.1). It is being tried first.
  - The crop route reads the slot's crop against its stored reference, plus a tool contact (D15). It is the fallback.
- **What a screw reading is** has been proposed as D20 (INC-02). The fastener fact is present or absent. Each slot gets one reading per frame, with the evidence for each value, the visible fraction and the source (`detector` or `crop`). "Covered" means low visibility. `loosened` is set only by the user's tap, for captive screws.
- **Other parts** are read by crop change, contact and depth (D15, INC-22, INC-26).

## Decision

- **Signals.** C9 (`contracts/classes.yaml`) lists eight signals: `change`, `contact`, `depth`, `tray`, `detector`, `crop`, `vlm` and `tap`. C2's `source` enum is the same list, and `validate.py` checks that the two agree.
- **Screw slot readings.** A C2 reading for a screw slot (kind `fastener`) names `detector` or `crop`. The schema accepts either, so the contracts assume neither route until INC-01 is decided.
  - Its scores are `present` and `absent` only.
  - A covered slot has both scores at 0 and a high `hidden` share. There is no `covered` value or class.
  - Detector-route evidence (`screw_box`, `hole_box`) and crop-route evidence (`change_distance`, `contact_lift`) are optional debug fields.
- **Other readings** name `change`, `contact` or `depth`.
  - The camera never scores `loosened` (D20) or the cover's `released` (D15, INC-23).
  - The tray count is a frame field (`tray`), not a reading source (INC-25).
- **One field for visibility.** D20's visible fraction is written as `hidden` = 1 − visible, for every reading. One field means `occ_share` (report 5.5.2) and pyref's gate (`gate.py`, `slots.py`) apply unchanged.
- **Taps and VLM answers.** A tap (`mark_done`, `confirm_value`, `dismiss_warning`) and a VLM answer are their own line types in C2, never folded into a frame's readings. `confirm_value` is the only way to set a captive screw's `loosened`.
- **The class sheet.**
  - C9 has no state classes. `screw` (a head) and `screw_hole` (an empty hole) are things, and the class-name rule rejects names ending in a state word, `covered` and `loosened` included.
  - Whether the screw detector runs once per face (D16) or on changed frames depends on INC-01. C9 says so and does not decide it.

## Consequences

- REF-04 and ML-15 can implement either route without a contract change. The route that wins in INC-01 is recorded by its own task. If the loser is dropped, its source name stays in C9 unused, or is removed by a contract change.
- Orientation is still read by registration (`registration.face`), which none of the eight signals names (INC-13, still open).
