# ADR-BOOT-03: Widget commands are a full snapshot; how a step's hazard note is shown

Status: proposed
Date: 2026-12-08 (revised: register IDs cited)
Task: BOOT-03

## Context

C10 is what the trigger policy (CORE-06) hands the renderer (IOS). Report 6.6.1 gives the policy's seven steps; Table 5.14 gives the anchors; 5.9.1 says a step's own hazard note is shown as W5 "while that step is under way", and 6.6.1 step 6 says any W5 dims the other widgets. `PLAN.md` Section 5 point 1 asks what is dimmed during such a step and what confidence the note carries. The answers below are defaults proposed in BOOT-03, not yet confirmed (INC-10, INC-15).

## Decision

- **Snapshot, not deltas.** Each policy run sends the whole set of widgets, in priority order, with the resulting `screen_state`. Each command keeps its `id` while the step and state are unchanged, so the renderer updates it in place and announces only those marked `new` (6.6.1 step 3). A lost message cannot leave a stale hazard on screen.
- **Anchors and classes.** W1 and W3 on a part; W2 on a part, or the screen for a motion that leaves the face; W4 and W6 on the face; W5 on the screen, never dimmed. Only W6 is dismissible.
- **Screen state.** `hazard` while a W5 from a hazard rule (or the VLM) is shown; otherwise `corrective` while a W6 is shown; otherwise `normal`. In the hazard state every widget but the W5s, the W6 and the hazard rule's own W1 (`for_hazard`) is dimmed; in the corrective state every widget but the W5s and the W6 is dimmed. Each dimmed widget lists why (`dim_reasons`).
- **Safety override.** Only a hazard rule's W5, and the W1 that goes with it, may be an override (shown without a threshold test, `confidence: null`), and only when the rule holds on an assumed value (5.9.3).
- **Point 1: a step's hazard note (INC-10).**
  - It is a W5 with `origin: step_note`. It is shown while the step is under way: from the first allowed-start contact on the step's target or, for a step started by a tap, from when the step is displayed, until the step is done or another step becomes current.
  - Its confidence p is the confidence of the contact that started the step, or 1 for a tap-started step. It passes the W5 threshold `tau.W5` (τ_W5) like any W5 (Table 5.11).
  - It is not a safety override, and it does not set the hazard state: the screen stays `normal`, because the device is not in a dangerous state.
  - Whether it dims the other widgets is `core.step_note_dims_others` (ADR-BOOT-03-configuration). Default `true`, the literal reading; dimmed widgets carry `step_note` in `dim_reasons`. The recommendation is `false`.
- **Limits.** At most one W6 (schema rule). At most `widget_limit` part-anchored widgets, the markers of one displayed step, such as the rings on its screws (INC-08), counting as one W1 (checked by `validate.py` against the default configuration; CORE-06 tests it in code).

## Consequences

- The renderer keeps no guidance logic, so iOS stays thin (`AGENTS.md` Section 7).
- Open (INC-15): whether the W2 and W3 of the step that clears a hazard (unplug the battery) should be dimmed in the hazard state. The literal rule dims them, and C10 follows it; 4.8's description of S6 shows them as the way out.
