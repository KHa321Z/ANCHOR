# Report deltas

Every place the build departs from the design report in `docs/report/` (Deliverable III) (`PLAN.md` Section 11). An entry here overrides the report on the point it names (`AGENTS.md` Section 2). Append entries at the end and never reorder: this file uses the union merge rule.

The first entries come from `PLAN.md` Section 11 and decisions D2 to D17. They were written against Deliverable II; the plan revision that makes Deliverable III the authority checks each one against it.

- The mat pose is a 6-DoF pose; the report's two homographies are the fallback (D5).
- Movement widgets (W2) are drawn in 3D (D4).
- The graph schema gains a structured motion field (contract C1).
- Slot rings have an internal target of 5 mm, under NFR-04's 2 cm.
- Screws are highlighted with rings, not masks.
- An optional part-localisation service runs on the server (`SRV-05`, if `ML-11` passes).
- VLM calls are routed through the server, so API keys never ship in the app (D10).
- The Python reference pipeline (`pyref/`) is the test oracle for the iOS port.
- Tool masks or keypoints replace the report's boxes; which one is still open (D17).
- Hand masks come from ARKit or Apple Vision; report Table 6.2 names a detector (`IOS-07`).
- Component state is read as change from a stored reference (D15).
- There is no Mac in the build route; report 2.7 and 4.7.1 say development needs one (D3).
- Screws are read by crop change plus tool contact, not by a three-way classifier (report 5.4.2, D15).
- The cover value `released` is not read by the camera (report Table 5.3, D15).
- More facts are recorded as inferred (D15).
- The mat has a screw-tray zone (D15).
- Contracts v0 (BOOT-03) add the following to the report's data formats. C2 fact readings name their sources from the D15 signals, and taps and VLM answers are separate lines. The C6 session-log header gains the graph's origin, the configuration hash, the app version and a replay marker, and the log gains the event types `step_shown` and `session_end` (report Table 4.10). The configuration has `core.unknown_frame` and `core.step_note_dims_others` for two points the report leaves open (Table 5.15, Section 6.6.1). `battery_connector` is a part class (report Table 7.2). See the `ADR-BOOT-03-*` records.
