# ADR-BOOT-03: Every reading names its sources; taps and VLM answers are lines of their own

Status: proposed
Date: 2026-12-08
Task: BOOT-03

## Context

D15 replaces trained per-state classifiers with change signals: a crop's change from its stored reference, a tool contact (tip in the slot, then lift), LiDAR depth, and a count in the mat's screw tray. The VLM and the user's tap also confirm values. D3 (report 5.4.2, Table 6.2, 7.1.5.1, Table 7.3) still reads screws from the screw detector's `screw` and `screw_hole` boxes. The gate (CORE-03), the sequencer and the evaluation need to know where each reading came from, and REF and iOS must emit the same thing.

## Decision

- C9 (`contracts/classes.yaml`) lists six signals: `change`, `contact`, `depth`, `tray`, `vlm`, `tap`. C2's `source` enum is the same list; `validate.py` checks they agree.
- A C2 frame reading carries `sources`, a non-empty set drawn from the four perception signals. There is no `detector` source: a detection is evidence of where a part is, not of its state, and a missing detection is never evidence (invariant 15).
- A tap (`mark_done`, `confirm_value`, `dismiss_warning`) and a VLM answer are their own line types in C2, with their own time stamps. They are never folded into a frame's readings, so a replay can drop or swap them.
- C9 keeps `screw_hole` and the empty-slot classes as landmark classes (role `landmark`): registration and slot finding use them, but state does not.
- C6 state entries may carry the same `sources`, so the log says what confirmed each value.

## Consequences

- D15 wins over D3 on screws for now. The conflict is listed as open question 1 in the BOOT-03 pull request; if the team reverts to D3's detector reading, `detector` is added as a perception source with a contract bump.
- Orientation (lid up or underside up) is read by registration, which none of the six signals names. C2 reports it through `registration.face`; whether `registration` should become a seventh source is open question 4.
