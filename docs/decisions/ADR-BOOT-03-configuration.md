# ADR-BOOT-03: Configuration layout, starting values, and two options for report ambiguities

Status: proposed
Date: 2026-12-08
Task: BOOT-03

## Context

Invariant 7 and `AGENTS.md` Section 7 put every tunable number in `config/anchor.default.json` under the report's name. Report Table 6.3 gives "Bench" for many values. `pyref` v0 hard-codes eight gate settings (`pyref/anchor_pyref/config.py`). Report 7.1.3 gives per-class deployment thresholds for each detector. Two behaviours are ambiguous in the report (`PLAN.md` Section 5, points 1 and 2).

## Decision

- **Names.** Table 6.3 settings sit at the top level under the report's names (`tau_ssim`, `t_conf`, `min_time`, `h_touch`, `c_high`, `c_low`, `occ_share`, `touch_share`, `min_inliers`, `max_error`, `heartbeat`, `stall_timer`, `theta.W1` to `theta.W6`, `tau`, `L`, `graph_correction_attempts`, `vlm_call_limit`, `vlm_cooldown`, `widget_limit`). Settings the report does not name go under a lane namespace: `core.*`, `models.*`, `vlm.*`. Every key is required, so code never falls back to a literal.
- **Provenance.** Each key's schema entry has `x-origin`: `report` (value from the report), `pyref-v0` (pyref's untuned value, kept identical so REF parity holds), or `placeholder` (chosen here, to be set on the bench). Placeholders: `min_inliers` 4 (the fewest points for a homography), `max_error` 6.0 px, `tau` 1.0 (exact matching, the report's first option), `vlm_cooldown` 5 s. All eight pyref gate settings are present with pyref's values.
- **Deployment thresholds live in model cards (C7), not here.** They belong to one trained model and change when it is retrained; the gate's `c_high` and `c_low` are what the configuration holds (report 7.1.3).
- **Model and provider selection.** `models.*` names the C7 card of each on-device model and `vlm.*` the provider behind each server slot, so swapping either needs no code change (invariant 12, NFR-06). `null` and `mock` mean not chosen yet.
- **Point 2: unknown frames.** `core.unknown_frame` is `ends_run` (default; Algorithm 2 as written: an unknown frame resets the run) or `pauses_run` (the candidate and its accumulated clear time are kept; unknown frames add no time). CORE-03 implements both and tests each.
- **Point 1, the dimming half.** `core.step_note_dims_others` (default `true`, the literal reading of 6.6.1 step 6) says whether a step's own hazard note dims the other widgets. The recommendation is to set it to `false` after the pilot, since the dimmed widgets are the ones the user needs for that step. The rest of point 1 is in ADR-BOOT-03-widget-commands.

## Consequences

- A tuning run changes values only in this file; a change to a Table 6.3 default needs an ADR and a row in `docs/measurements.md` (`AGENTS.md` Section 11).
- `validate.py` checks `c_low < c_high` and that `theta.W5` is the lowest threshold.
- Not covered yet: `pyref`'s change-check mat size and `px_per_mm` (`change_check.py`), and slot region sizes. They are proposed as `ref.*` keys in the BOOT-03 note.
