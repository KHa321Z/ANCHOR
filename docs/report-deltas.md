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

## Re-check against Deliverable III, 2026-12-08 (D19)

Each entry above, checked against Deliverable III (`docs/report/F26-151-D3.pdf`). Section, table and requirement numbers are the same in both reports. "In D3" means Deliverable III now describes what the build does, so the entry only points to it. "Partly in D3" means one part of the report describes it and another still says otherwise; the entry still overrides that other part. "Still a delta" means Deliverable III does not describe it.

- 6-DoF mat pose: still a delta. D3 5.4.1 registers with two homographies (Tmat and Tdev) estimated with RANSAC.
- Movement widgets in 3D: still a delta. D3 Table 5.15 lists them as future work, and 5.10.3 draws W2 flat on the face.
- Structured motion field: still a delta. D3 Table 5.5 and Table 4.10 keep a step's motion as free text.
- 5 mm internal target for slot rings: in D3. Table 10.1 makes "rings within 5 mm of the screws" part of gate G1; NFR-04 stays at 2 cm.
- Rings, not masks, on screws: partly in D3. Section 9.2 says screws, "whose outline adds nothing to a ring", need no segmenter, and Table 7.2 lists W1 rings; Table 5.12 still describes W1 on a screw as an outline or mask.
- Optional part-localisation service: still a delta. D3 9.2 leaves larger server models untested, and 10.5 lists them as future work.
- VLM calls routed through the server (D10): still a delta. D3 6.3 and Table 6.1 put the VLM adapter in the app, which calls the hosted VLM itself.
- `pyref/` as the test oracle for the iOS port: in D3. Section 7.1.5 describes a Python reference pipeline proven on recordings, with the Swift version accepted when it gives the same output on the same clip.
- Tool masks or keypoints: still a delta. D3 5.4.2 reports tools as boxes and Table 5.15 leaves masks open; 7.1.5.2 accepts a tool mask for the tip, but not keypoints.
- Hand masks from ARKit or Apple Vision: in D3. Table 7.3 records it as a departure from Table 6.2.
- Component state read as change from a stored reference: in D3. Table 7.3 and 9.9.2 record it as a departure from 5.4.2, with depth for raised parts and the VLM for the battery connector.
- No Mac in the build route: partly in D3. Table 7.1, 10.3 and Table 10.1 describe the CI build on GitHub's macOS runners and sideloading; 2.7 and 4.7.1 still say development needs a Mac.
- Screws read by crop change plus tool contact: still a delta against D3 5.4.2 and Table 6.2, which keep the three-way slot classifier. D3 also describes a third reading, used in FYP-I: 7.1.5.1 and Table 7.3 read each slot from the screw detector's `screw` and `screw hole` boxes and keep the crop classifier as a fallback. Which reading the build follows is a question for the team, raised in the D19 pull request; this re-check does not settle it.
- The cover value `released` not read by the camera: still a delta. D3 5.2.2 no longer lets `released` complete a step, but still applies it to the state as observed, and Table 5.3 still gives "a gap along the seam" as its evidence.
- More facts recorded as inferred: still a delta in extent. D3 5.2.1 and FR-06 define inferred values; D3 does not list the further facts D15 records that way.
- Screw-tray zone on the mat: still a delta. D3 does not mention one.

Not an entry yet: recording each study laptop (D12). D3 3.5 still says ANCHOR needs no recording per laptop, while D3 Table 10.1 plans component enrolment and 9.9.2 and 10.4 leave the question open. If D12 keeps enrolment, the delta is against 3.5 only.

New entry found in this check:

- The cover's removal is read from the rise of the face plane in LiDAR depth plus a large change across the face (D15, `REF-07`); report Table 5.3 gives "no cover over the device, and an inside part visible" as its evidence.
