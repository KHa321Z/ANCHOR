# ADR-BOOT-03: "Every step before the cover refit is done" is a sequencer rule

Status: proposed
Date: 2026-12-08 (revised: register ID cited)
Task: BOOT-03

## Context

Report 5.2.3 requires every step before the cover refit to be done before the cover goes back on. `PLAN.md` Section 5 point 3 asks whether that is a precondition in the graph or a rule in the sequencer. The answer below is a default proposed in BOOT-03, not yet confirmed (INC-12).

## Decision

It is a sequencer rule (CORE-04), not a graph precondition.

- "Done" is a property of the session's record of steps, not of the device. Facts describe the device and are read or inferred from it; adding a fact per step would double the graph and could not be read by the camera.
- The sequencer checks it when a refit-cover attempt starts or a cover change is confirmed: U is the set of steps before `refit_cover` in the plan that are not done. If U is not empty the attempt is an OUT OF ORDER ATTEMPT (or the change is OUT OF ORDER), typed as a deletion (report 5.7.1), and the W6 says "Stop: do U first" with the recovery path (Table 5.13).
- The graph keeps its own fact precondition on `refit_cover`, `pending_fixes: [none]`, which code adds (invariant 3). C1 needs no new field.

## Consequences

- CORE-04 owns the rule and its tests; graph builders cannot remove or weaken it.
- A step deferred to reassembly stays in `pending_fixes`, so both checks agree.
