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

## Register of inconsistencies, 2026-12-08

Every known inconsistency between Deliverable III and `PLAN.md`, or inside Deliverable III itself, with its answer, so that the answers are already written down when the final report is brought back in line (`PLAN.md` Section 11). The plan will keep changing, so this register grows.

- Each entry has a stable ID. Cite it as `INC-nn` in pull requests, notes, ADRs and code comments.
- Each entry gives four things. **Report:** where Deliverable III says what. **Plan:** where the plan or the repository says what. **Answer:** the team's answer, or "open" and what will decide it. **Final report:** what the final report should say.
- In this register "the report" is Deliverable III, and D1 to D20 are the decisions in `PLAN.md` Section 2.1. D3 is the no-Mac decision, not the report.
- Entries are never edited. An answer that changes later is a new dated entry that names the old ID ("Replaces INC-nn"). A new point takes the next free ID; if two open pull requests take the same ID, the one that merges second renumbers its entry.
- "Default proposed in BOOT-03 (#10), not yet confirmed" marks a working default from `BOOT-03`. The team said on 2026-12-08 that these points need no answer yet.

### Points the team answered or opened on 2026-12-08

#### INC-01: How screw slots are read

- **Report:** 5.4.2 and Table 6.2: a small classifier reads a full-resolution crop around each slot and scores three outcomes: screw head, empty hole or covered. 7.1.5.1, Table 7.3 and 9.9.2, describing the FYP-I implementation: each slot is read from the screw detector's `screw` and `screw hole` boxes instead, and the crop classifier is kept for when the detector misses screws. 9.7 favours running the 1280 px screw model once per face, not on every frame, while Table 10.1's gate G0 times "all models on changed frames". The report disagrees with itself on both points.
- **Plan:** D15 read screws by crop change from the stored reference plus a tool-contact event, with a tray count as backup. D16 runs the screw detector once per face. Gate G0 (Section 7) times the tool model plus the crop embeddings.
- **Answer:** Open, decided by experiment.
  - The detector route is being tried first. YOLO26-s and YOLO26-n trained on a large dataset still miss some screws; low-rank adaptation, knowledge distillation and other methods are under test.
  - If they do not close the gap, the fallback reads crops (D15's crop change plus contact).
  - What decides it: slot-level present/absent accuracy on held-out laptops, and the route's cost against the G0 budget.
  - D16 stands unless the detector route wins and has to run on changed frames.
  - Whichever route wins, a reading is as INC-02 defines.
  - Until this is decided, the first-revision delta "Screws are read by crop change plus tool contact" above is not in force.
- **Final report:** One method in 5.4.2, Table 6.2, 7.1.5.1 and Table 7.3: the route that won, with its slot-level accuracy on held-out laptops and its time per processed frame. Gate G0 counts the models that actually run on changed frames.

#### INC-02: What a screw reading is

- **Report:** 5.4.2: three outcomes, screw head, empty hole or covered. A missing detection is never taken as evidence; only an empty hole at the slot shows that the screw is absent. Table 5.3: the fastener's values are present, absent and loosened; loosened is for captive screws only and is set by the user's tap after a screwdriver has engaged the slot. 5.4.5: a loosened captive screw keeps its head in the hole, so the tap confirms it. 7.1.5.1: a slot with no box scores 0 for both values and reads as unknown, and its hidden share is the part of the slot's disc under the hand mask.
- **Plan:** C9 said "No screw-state classes". `AGENTS.md` invariant 15 said a screw is absent only when the signals of D15 agree.
- **Answer:** Proposed as D20, not yet confirmed. It holds whichever route INC-01 picks.
  - The fastener fact has two values the camera reads, present and absent. There are no other screw-state classes.
  - A reading per slot per frame reports the evidence for present, the evidence for absent, the visible fraction (how much a hand or tool hides the slot) and the source (detector or crop).
  - The report's "covered" becomes low visibility: no evidence either way, not a state.
  - A missing detection is never evidence of absence; only an empty hole is.
  - Captive screws never show an empty hole, so the user's tap confirms them. That is the report's `loosened`: a tap-only value, not a camera class.
  - C9 (`PLAN.md` Section 5) and `AGENTS.md` invariant 15 were reworded in the same pull request to match.
- **Final report:** 5.4.2 and Table 6.2 describe the reading as above, with "covered" as low visibility. Table 5.3 marks `loosened` as set by tap only.

#### INC-03: A light-coloured cover among the study laptops

- **Report:** 9.8: on the unseen laptops, screws were found on black covers but on no frame of the silver HP Pavilion 15 cover. 9.9.2: the study laptops will include a light cover, recorded and labelled before the detector is trusted on it. 10.2: the study laptops "must include a light-coloured cover".
- **Plan:** D1's laptop criteria did not include one.
- **Answer:** Kept as a key test point for screws. Added to D1's criteria, marked "if one can be obtained". If none is obtained, screw reading stays untested on light covers; that risk is in `docs/risks.md` (2026-12-08).
- **Final report:** Say whether a study laptop had a light-coloured cover. If none did, drop 10.2's "must" and say that screw reading is untested on light covers.

#### INC-04: Part classes (D18) and component detection

- **Report:** Table 7.2: ten component classes (battery, bottom cover, fan, heatsink, RAM, RAM slot, SSD, HDD, storage slot, Wi-Fi card), with no battery-connector class. 5.4.2: parts found by appearance, such as the battery connector, have their position stored when first found. Table 9.6 and 9.9.2: on three laptops not in training, precision 0.83 and recall about 0.42. 9.9.2 and 10.3: no public dataset shows an unplugged battery connector.
- **Plan:** D18 (proposed 2026-11-16) adds `wifi_card` and `sata_drive` and decides which face is up by a rule over detections. `ML-03` adds SSD and battery-connector classes. `BOOT-03` (#10) follows Table 7.2 in C9 and adds `battery_connector`.
- **Answer:** Open.
  - The battery connector is hard to detect, and the current component classes are detected poorly.
  - One idea under consideration: segment the laptop's interior first, then identify the segments.
  - D18 stays open, with that idea recorded. The risk is in `docs/risks.md` (2026-12-08).
- **Final report:** The part classes finally used, how the battery connector is found, and how well parts are detected on held-out laptops.

#### INC-05: Which PC ran out of memory

- **Report:** Table 7.1: training ran on a workstation with an RTX A4000 (16 GB). 10.3: the shared workstation limited training to one job at a time, and two runs failed for lack of memory. 6.2.1: the ANCHOR server is a machine with an "RTX 4070 Super class, 12 GB" GPU.
- **Plan:** 2.3 said training had run the 4070 Super PC out of memory twice. D7 lists both PCs.
- **Answer:** Fixed in `PLAN.md` 2.3. All FYP-I training ran on the RTX A4000, and both out-of-memory runs were there. The 4070 Super has not been used yet. D7 still lists both PCs as available.
- **Final report:** Name the PC behind every training run and timing. 6.2.1 names the PC that served the study.

#### INC-06: Where VLM calls go

- **Report:** 6.3 and 6.3.1: the VLM adapter is one of the app's model clients, and the server's graph builder calls the hosted VLM. Table 6.1: VLM requests go from the adapter to the hosted VLM. 6.7.3 and Table 4.10: each call is logged with its model, prompt version and latency.
- **Plan:** D10 (proposed) routed VLM calls through the server, so that API keys never ship in the app. C5 carried the VLM reply. The first entries of this file include "VLM calls are routed through the server". `BOOT-03` (#10) adds `ADR-BOOT-03-vlm-through-server.md` and VLM endpoints in C5.
- **Answer:** Decided 2026-12-08: D10 is rejected, because the server hop only adds latency.
  - The app calls the hosted VLM directly, as the report says. The server calls it only to build graphs.
  - The VLM API key never enters the repository and is never built into the `.ipa`: Actions artifacts on this public repository can be downloaded by any logged-in GitHub user.
  - The key is entered on the phone and stored in the Keychain.
  - The app writes the VLM fields of the session log (Table 4.10).
  - This closes the delta "VLM calls are routed through the server" above: on this point the build follows the report.
  - Task rows `VLM-01`, `VLM-03` and `IOS-12` still describe the server route and are listed for their own revision. `BOOT-03` (#10) is revised after this lands.
- **Final report:** 6.3 stands. Add how the app's key is kept: entered on the phone, stored in the Keychain, never in the repository or the app build.

#### INC-07: Whether development needs a Mac

- **Report:** 2.7 says development needs a Mac, and 4.7.1 lists a Mac to build and sign iOS apps with Xcode. Table 7.1, 10.3 and Table 10.1 say the team has no Mac, so the app is built by continuous integration on GitHub's macOS runners and sideloaded.
- **Plan:** D3: no Mac. CI builds on the free macOS runners, the app is sideloaded with a free Apple account, and the paid programme is the fallback (2.2). `ADR-HW-04-build-and-sideload-route.md` (proposed) names the tools.
- **Answer:** No Mac (D3, decided 2026-11-12). The report disagrees with itself; the delta "There is no Mac in the build route" above stands against 2.7 and 4.7.1.
- **Final report:** 2.7 and 4.7.1 say development needs no Mac: the app is built on GitHub's macOS runners and installed by sideloading, or by TestFlight if sideloading fails.

#### INC-08: How screws are highlighted

- **Report:** Table 5.12: W1 is "an outline or mask on the target part: a screw, clip, connector or component". 9.2: screws need no segmenter, since their outline adds nothing to a ring, and Table 7.2 lists W1 rings. 6.6.1 counts the highlights on a step's screws as one W1.
- **Plan:** Rings on screws: the delta "Screws are highlighted with rings, not masks" above, `IOS-08`, and `AGENTS.md` invariant 8.
- **Answer:** Rings on screws, as that delta says. Only Table 5.12 is out of step.
- **Final report:** Table 5.12: W1 is a ring on a screw, and an outline or mask on a clip, connector or component.

#### INC-09: How many tasks the plan has

- **Report:** 10.4: 101 tasks, about 673 hours.
- **Plan:** 102 tasks and 673 hours since 2026-11-16, when `REF-07` was added. Re-counted on 2026-12-08.
- **Answer:** The plan's count is the current one, and it will keep changing.
- **Final report:** The plan's task count and hours on a stated date, or no exact count.

### Found in BOOT-03 (#10): defaults not yet confirmed

#### INC-10: Does a step's hazard note dim the other widgets?

- **Report:** 5.9.1: a step's own hazard note is shown as W5 while that step is under way. 6.6.1 step 6: if a W5 or W6 is shown, the other widgets are dimmed. Read together, every step with a hazard note dims its own guidance.
- **Plan:** `PLAN.md` Section 5, point 1 asks `BOOT-03` to say what is dimmed and what confidence the note carries.
- **Answer:** Default proposed in BOOT-03 (#10), not yet confirmed.
  - The note is a W5 with origin `step_note`, shown while the step is under way. Its confidence is that of the contact that started the step, or 1 for a tap-started step. It passes `theta.W5`, is never a safety override, and does not set the hazard screen state.
  - Dimming is the option `core.step_note_dims_others`. The default `true` follows 6.6.1 literally; BOOT-03 recommends `false` (`ADR-BOOT-03-widget-commands.md`).
- **Final report:** 5.9.1 or 6.6.1 says whether a step's hazard note dims the other widgets.

#### INC-11: Does an unknown frame end a gate run or pause it?

- **Report:** 5.5.2 and Algorithm 2: an unknown frame ends the run. Table 5.15 lists as open whether it should end the run or only pause it.
- **Plan:** `PLAN.md` Section 5, point 2: make it a configuration option.
- **Answer:** Default proposed in BOOT-03 (#10), not yet confirmed: `core.unknown_frame` is `ends_run` (the default, Algorithm 2 as written) or `pauses_run` (the candidate and its clear time are kept, and unknown frames add no time) (`ADR-BOOT-03-configuration.md`).
- **Final report:** The value used and the bench result that chose it. Table 5.15 drops the item.

#### INC-12: Is the refit rule a graph precondition or a sequencer rule?

- **Report:** 5.2.3: when the refit is attempted, every step before it in the plan order must also be done. 5.7.1 types a step still undone at the refit as a deletion. Neither says where the rule lives.
- **Plan:** `PLAN.md` Section 5, point 3.
- **Answer:** Default proposed in BOOT-03 (#10), not yet confirmed: a sequencer rule (`CORE-04`), checked at a refit-cover attempt or change over the earlier steps still undone, and typed as a deletion. The graph keeps `pending_fixes: [none]` on `refit_cover` (`ADR-BOOT-03-refit-rule.md`).
- **Final report:** 5.2.3 says where the rule lives.

#### INC-13: What reads the laptop's orientation?

- **Report:** Table 5.3 gives the evidence for orientation: the lid's outer face or the keyboard for lid up, and rubber feet or screw slots for underside up. `BOOT-03` found no signal named for reading it.
- **Plan:** C2's six reading sources (change, contact, depth, tray, VLM, tap) do not read it. D18 proposes deciding which face is up by a rule over detections.
- **Answer:** Default proposed in BOOT-03 (#10), not yet confirmed: registration reads which face is up (`registration.face` in C2). Whether registration becomes a seventh reading source is still a question in `BOOT-03`.
- **Final report:** Name the signal that reads orientation.

#### INC-14: Table 6.3 gives "Bench" for most starting values

- **Report:** Table 6.3 gives "Bench" as the starting value of `h_touch`, `c_high`, `c_low`, `occ_share`, `touch_share`, `min_inliers`, `max_error`, θ (exact and partial matching compared) and the VLM cooldown.
- **Plan:** `AGENTS.md` Section 7: every tunable number lives in `config/anchor.default.json`, so each needs a starting value. `INT-02` freezes the final values.
- **Answer:** Default proposed in BOOT-03 (#10), not yet confirmed: `pyref/` v0's values where it has one (`h_touch` 0.015 m, `c_high` 0.6, `c_low` 0.3, `occ_share` 0.5, `touch_share` 0.3), and placeholders otherwise (`min_inliers` 4, `max_error` 6.0 px, θ 1.0, VLM cooldown 5 s), each marked by `x-origin` in `contracts/config.schema.json`.
- **Final report:** Table 6.3 gives the values frozen in `INT-02`, as recorded in `docs/measurements.md`.

#### INC-15: Are the hazard step's own widgets dimmed in the hazard state?

- **Report:** 4.8: the hazard state (S6) highlights the battery connector (W1) and shows how to unplug it (W2, W3) under the hazard banner. 6.6.1 step 6 dims every other widget while a W5 is shown, which would dim that way out.
- **Plan:** C10 in `BOOT-03` (#10) follows 6.6.1 literally.
- **Answer:** Default proposed in BOOT-03 (#10), not yet confirmed: they are dimmed, as 6.6.1 says. `BOOT-03` asks whether they should stay lit (its open question 9).
- **Final report:** 4.8 and 6.6.1 agree on whether the hazard step's own W1, W2 and W3 are dimmed.

### Standing departures and other known points

The first entries of this file and the re-check above record these already. They are listed here so that the register is complete for the final report.

#### INC-16: Mat pose

- **Report:** 5.4.1 registers with two homographies (Tmat and Tdev) estimated with RANSAC.
- **Plan:** D5: a 6-DoF pose from the printed marker mat, with the two homographies as fallback.
- **Answer:** Agreed departure (D5).
- **Final report:** If the build keeps it, 5.4.1 describes the 6-DoF mat pose, with the homographies as fallback.

#### INC-17: Movement widgets in 3D

- **Report:** 5.10.3 draws W2 flat on the face, and an arrow on the screen for a motion that leaves the face. Table 5.15 lists movement widgets drawn in three dimensions as future work.
- **Plan:** D4: in scope.
- **Answer:** Agreed departure (D4).
- **Final report:** 5.10.3 describes W2 in 3D, and Table 5.15 drops the item.

#### INC-18: Structured motion field

- **Report:** Table 5.5 and Table 4.10 keep a step's motion as free text.
- **Plan:** C1 adds a structured motion field.
- **Answer:** Agreed departure (C1).
- **Final report:** Table 4.10 and Table 5.5 show the structured field.

#### INC-19: Part-localisation service

- **Report:** 9.2 leaves larger server models untested, and 10.5 lists them as future work.
- **Plan:** `SRV-05`, built only if `ML-11` passes its gate.
- **Answer:** Open, decided by `ML-11`'s gate.
- **Final report:** Describe the service only if it was built.

#### INC-20: Tool masks or keypoints

- **Report:** 5.4.2 reports tools as boxes, and Table 5.15 leaves masks open. 7.1.5.2 accepts a tool mask for the tip, but not keypoints.
- **Plan:** D17: YOLO26n-seg or YOLO26n-pose, chosen by an ADR in `ML-09`.
- **Answer:** Open, decided in `ML-09`.
- **Final report:** 5.4.2 and 5.4.4 describe the tool output chosen.

#### INC-21: Hand masks

- **Report:** Table 6.2 names a detector for hands. Table 7.3 records ARKit or Apple Vision as a departure from it.
- **Plan:** `IOS-07` chooses between ARKit person segmentation and Apple Vision hand pose.
- **Answer:** ARKit or Apple Vision; `IOS-07` picks one.
- **Final report:** Table 6.2 names the source chosen.

#### INC-22: How component state is read

- **Report:** Table 7.3 and 9.9.2 record reading component state as a change from a stored crop, with depth for raised parts and the VLM for the battery connector, as a departure from 5.4.2.
- **Plan:** D15: crop change from the stored reference, LiDAR depth for raised or out, the VLM always confirms the battery connector.
- **Answer:** As D15 and Table 7.3.
- **Final report:** 5.4.2 describes it, so Table 7.3 no longer lists it as a departure.

#### INC-23: The cover value `released`

- **Report:** 5.2.2: `released` is an in-between value that no longer completes a step but is still applied to the state as observed. Table 5.3 gives a gap along the seam as its evidence.
- **Plan:** D15: the camera does not read `released`; pry-tool contact at the seam covers prying.
- **Answer:** Agreed departure (D15).
- **Final report:** 5.2.2 and Table 5.3 say that `released` is not read by the camera.

#### INC-24: Facts recorded as inferred

- **Report:** 5.2.1 and FR-06 define inferred values, without listing the further facts D15 records that way.
- **Plan:** D15 records more facts as inferred.
- **Answer:** Agreed departure in extent (D15).
- **Final report:** List the facts recorded as inferred.

#### INC-25: Screw-tray zone

- **Report:** No tray zone.
- **Plan:** D15 and `PLAN.md` 2.4: a screw-tray zone on the mat, whose screw count backs up the crop route.
- **Answer:** Stands while the crop route is a candidate (INC-01).
- **Final report:** Describe it only if the build uses it.

#### INC-26: Cover removal

- **Report:** Table 5.3: the cover is removed when no cover is over the device and an inside part is visible.
- **Plan:** D15 and `REF-07`: the rise of the face plane in LiDAR depth plus a large change across the face.
- **Answer:** Agreed departure (D15).
- **Final report:** Table 5.3 gives the depth and change evidence.

#### INC-27: Recording each study laptop (enrolment)

- **Report:** 3.5 says ANCHOR needs no recording per laptop. There the point is that procedures are built from existing repair resources, but read alone it also conflicts with enrolment. Table 10.1 plans component enrolment, and 9.9.2 and 10.4 leave the question to the leave-one-laptop-out test.
- **Plan:** D12: open, with enrolment as the working path.
- **Answer:** Open, decided by `ML-07`, `ML-10` and `ML-11` (D12).
- **Final report:** 3.5 and Chapter 10 agree with the outcome.

### Corrections, 2026-12-08

#### INC-28: The names of τ and θ in the configuration (replaces INC-14's naming, and corrects INC-10's)

- **Report:** Equation 5.1, Table 5.10, 6.6.1 step 2 and Table 6.3 name the per-class widget thresholds τ_c (τ_W5, τ_W6, τ for W1 to W4). 5.6.3, Algorithm 3 and Table 6.3 name the share of a step's effects that must be seen θ.
- **Plan:** The first draft of `BOOT-03` (#10) swapped them. It stored the class thresholds as `theta` and the matching share as `tau`. INC-10 quotes `theta.W5` and INC-14 quotes "θ 1.0" from that draft.
- **Answer:** Fixed in `BOOT-03` (#10), review round 1 (R1).
  - `config/anchor.default.json` stores the class thresholds as `tau.W1` to `tau.W6` and the matching share as `theta`.
  - Read INC-10's `theta.W5` as `tau.W5`. INC-14's placeholder "θ 1.0" is the key `theta`, value 1.0 (exact matching).
  - The values are unchanged, and both entries otherwise stand.
- **Final report:** No change. The report's own names are the ones used.

## Contracts v0 (BOOT-03), 2026-12-08

- The contracts add to the report's data formats.
  - **C2 readings.** Each fact reading names its source. A screw slot's reading is as D20 has it (INC-02): present and absent evidence, the hidden share, and the source `detector` or `crop`, with either route allowed while INC-01 is open. Taps and VLM answers are lines of their own.
  - **C6 session log.** The header gains the graph's origin, the configuration hash, the app version and a replay marker. The log gains the event types `step_shown` and `session_end`, and each in-session VLM call records provider, model, prompt version, latency, outcome, results and token use (report Table 4.10, INC-06).
  - **C3 configuration.** `core.unknown_frame` and `core.step_note_dims_others` cover two points the report leaves open (INC-10, INC-11). `ml.deploy_thresholds` holds report 7.1.3's per-class values.
  - **C9 class sheet.** `battery_connector` is a provisional part class (INC-04).
  - See the `ADR-BOOT-03-*` records.

### Detector lab findings, 2026-12-08

Prior evidence from the detector lab on the RTX A4000 (2026-11-19 to 2026-12-07), summarised in `PLAN.md` Section 2.5. Its numbers are not yet reproduced by committed scripts (`AGENTS.md` Section 11); `ML-02` re-scores the checkpoints the plan relies on.

#### INC-29: The tool model's size

- **Report:** 7.1.3: all three final models are YOLO26n, chosen in Section 9.3 because it matched larger models at a quarter of their compute or less. 9.3 and 9.7 base that choice on the screw and component comparisons and on CPU time. `PLAN.md` Section 1 describes a nano tool model, and D16 runs the tool model on every changed frame, inside gate G0's budget.
- **Plan:** The detector lab's best tool model is a YOLO26s trained on `tools4d`: main test 0.852 and 0.828 on two seeds, against 0.810 for the original; 0.333 on a new hand-held screwdriver test, against 0.223; no loss on ONNX export. It costs about four times the nano's compute, on every changed frame. The best nano (distilled, on the same data) reaches 0.340 hand-held but is unstable across seeds and misses screwdrivers lying flat (`PLAN.md` 2.5, L1). `ML-09` and `ML-12` now compare both sizes, and `IOS-05` times both.
- **Answer:** Open. Decided by `ML-09`'s ADR, on exported accuracy on the tools test and the hand-held test with two seeds, and by gate G0 (`IOS-05`): the tool model plus the crop embeddings within 150 ms per processed frame on the iPhone 13 Pro Max. D17 (segmentation or pose) is a separate point; the lab trained boxes only.
- **Final report:** 7.1.3 and 9.3 name the tool model's size, with its exported accuracy on held tools and its time on the phone.

#### INC-30: When a difference between two detectors is real

- **Report:** 7.1.3: two models are compared on the same bootstrap resamples of the test images, and a difference counts as real only if its interval excludes zero. 7.1.1: every training run uses the fixed seed 42, so 9.3 chose among architectures on one run each.
- **Plan:** In the detector lab, retraining the original tools recipe with only the seed changed moved the main test by −0.040 and the hand-held test by +0.032, both with intervals that exclude zero. The image bootstrap leaves out training luck, so a single-run difference under about 0.04 proves nothing (`PLAN.md` 2.5, L3). `ML-02` reports a seed repeat beside the bootstrap interval, and `ML-09` trains each tool candidate on two seeds.
- **Answer:** Open. The team decides the rule for calling a recipe better: how many seeds, and whether the seed spread is added to the interval. `ML-02` measures the seed spread on the tools recipe first.
- **Final report:** 7.1.3 states the rule used, and any comparison in Chapter 9 that rests on a single run says so.

#### INC-31: Which detector head is scored

- **Report:** Chapter 9's scores and 7.1.3's deployment thresholds come from the PyTorch models. 7.1.4 exports each model to ONNX, and 9.7 times the exports. The report does not say which of YOLO26's two heads was scored.
- **Plan:** The detector lab found that the `.pt` scores, in the lab and in FYP-I, use the one-to-many head with non-maximum suppression, while the exported model that runs on the phone uses the one-to-one head without it. Exported, the original tools model scored 0.002 AP50 above its `.pt` and the original component model 0.001 above; the original screw model was not scored exported, and the distilled nano's export run stopped without a score (`PLAN.md` 2.5, L3). `ML-02` and `ML-12` now score every exported model beside its `.pt`, and `ML-12` sets deployment thresholds on the exported model.
- **Answer:** Open, proposed in the plan revision of 2026-12-08: score the exported model and set its thresholds on it. The team confirms.
- **Final report:** Chapter 9 says which head each score comes from, and gives the exported model's score for every model that runs on the phone.

### Found in CORE-01 (#121), 2026-12-15

#### INC-32: A step's expected duration: an integer, or any number

- **Report:** Table 4.10 types `step.expected s` as an integer: the expected duration in seconds, for the stall timer. Table 5.5 gives 45 s, provisional.
- **Plan:** C1 (`contracts/graph.schema.json`, `step.expected_s`) types it as any number above 0, so it allows a fraction of a second. `CORE-01` follows C1 and reads it as a `Double`, which takes every integer too.
- **Answer:** Open. The team says whether C1 should require an integer. If it should, C1 changes in its own pull request (`AGENTS.md` Section 5), and the Swift reader then refuses a fraction.
- **Final report:** Table 4.10 gives the type C1 settles on.

### Found in CORE-03 (#120), 2026-12-15

#### INC-33: Gate cases that Algorithm 2 leaves open

- **Report:** Algorithm 2 reads only the facts in the frame's readings that are not waiting for the VLM, and leaves `since[k]` as it was for the others. 5.5.2 ends every run when registration is not trusted, and says the same change is never sent twice. Algorithm 2 compares a clear reading with S[k] by `=`, so a screw head seen in a slot recorded as `loosened` but only assumed or inferred (Table 5.7 writes the unseen effects of a labelled step as inferred) becomes a change to `present`; the prose of 5.5.2 says a head in its slot agrees with `loosened`, 5.4.5 says only a tap confirms `loosened`, and rule 3 of 5.2.1 agrees with the prose. 5.5.3 asks for the hand or tool to be below `h touch` for at least `min time`, and ends a contact only after `t_conf` of absence, but does not say whether an absence before the contact is sent restarts `min time`. It sends a tool as a known tool only if "its class confidence stayed at or above c_high throughout", but does not say what happens if the class itself changes. 5.5.2 reports an unclear part "once as ambiguous", but does not say once per what. Table 5.15 leaves open whether an unknown frame ends a run or pauses it (INC-11).
- **Plan:** `CORE-03` (#120) implements these readings, each with a test:
  - A fact with no reading in a processed frame, or a waiting fact whose run has not been sent yet, has its run interrupted, as an unknown frame would: ended or paused, as `core.unknown_frame` says. It is not added to Unk. Without this, a run could reach `t_conf` while the fact is not being read, and be sent on one frame (invariant 9). A waiting fact whose run has been sent keeps that run, so the same change is not sent again.
  - Registration that is not trusted ends every run under both values of `core.unknown_frame`, as 5.5.2 says. `pauses_run` covers only unknown readings, that is covered or unclear ones.
  - A clear reading that agrees with S[k] but is not equal to it, while S[k] is only assumed or inferred (in practice `present` read in a slot recorded as `loosened`), sends nothing and ends the run, as it would for an observed value. Option `core.unobserved_agreement`: `ends_run`, the prose reading, is the default; `sends_change` is Algorithm 2's `=`, which sends it in Δ once it has lasted `t_conf`. The prose is the default because the camera cannot confirm `loosened` (5.4.5), and a Δ to `present` would make the sequencer label a `loosened` → `present` change, an action that never happened.
  - Before a contact is sent, any absence restarts `min time`; once sent, only `t_conf` of absence ends it. Option `core.contact_onset`: `restarts_on_absence`, the literal reading, is the default; `keeps_start` is `pyref` v0 (7.1.5.4), where an absence shorter than `t_conf` keeps the contact's start. The consequence of `keeps_start`: two touching frames `min time` apart, with no touch between them, make a contact, so two frames of depth noise (5.4.4) can raise a W6 early warning. The consequence of the default: a contact broken by one dropped frame is sent one frame later than under `keeps_start`, and `pyref` v0 differs from `core/` until it follows.
  - Two frames with the same time are both read: the second adds its score to the confidence average but no time to the run. A time that goes back is an error.
  - A tool whose class changes during a contact is sent as an unknown tool.
  - A fact is reported as ambiguous once, and again only after it has read clear. A covered, unread or untrusted frame restarts the count of unclear time.
- **Answer:** Open. Defaults proposed in `CORE-03` (#120), not yet confirmed. The two options are the keys `core.unobserved_agreement` and `core.contact_onset`, added to C3 as optional keys in 0.1.1 (a compatible patch, ADR-BOOT-03) with the defaults above written into `config/anchor.default.json`. A file written against 0.1.0 lacks them, and the defaults hold. The other readings have no option.
- **Final report:** 5.5.2 and 5.5.3 state each rule, or Algorithm 2 shows it.

### Found in SRV-03 (#124), 2026-12-16

#### INC-37: What the versioned graph store does in cases the report leaves open

- **Report:** 4.9.1 and 6.7.3 say a rebuilt or corrected graph is saved as a new version with a new identifier, and earlier versions are kept. 6.4.3 says a built graph is saved for reuse. C5 lists versions "newest first" and returns "the newest validated graph". Neither says what "newest" is measured by, whether a graph that failed the check is stored at all, what happens when the same identifier is saved again, or whether identifiers that differ only in case are one graph. C5 puts `listGraphVersions` at `/v1/graphs/versions` and `getGraph` at `/v1/graphs/{graph_id}`, and C1 allows `versions` as a `graph_id`, so a graph with that id could never be fetched.
- **Plan:** `SRV-03` (#124) implements these readings, each with a test:
  - What "newest" means is the named option `version_order` (server setting `ANCHOR_SERVER_VERSION_ORDER`). `saved`, the default proposed, orders by when the store saved each version (its own sequence number). `created_at` orders by the graph's own `created_at`, with the save time for a graph that has none, and save order between equal times. Both keep every version and leave every one readable. `saved` is proposed because `created_at` is optional in C1 and is written by whoever built the graph, while the save order is the only order the server itself controls; under `created_at`, a hand graph imported late with an early `created_at` is listed as older and is not the latest. `GraphVersion.created_at` shows the graph's `created_at` (or its save time) under both values.
  - What saving a stored identifier again with the same content does is the named option `identical_resave` (server setting `ANCHOR_SERVER_IDENTICAL_RESAVE`). `refused`, the default proposed, raises `AlreadyStored` as for different content. `no_op` returns the stored version and writes nothing. Neither overwrites anything. `refused` is proposed because a builder that reuses an identifier should be told so; `no_op` makes a retried save after a lost reply succeed. Different content under a stored identifier is refused under both values.
  - A graph that breaks C1 is not stored. A graph that passes C1 is stored whatever its `validated` flag, so a failed build can still be read; it is listed with `validated: false` and is never the latest (invariant 4). The store does not run Algorithm 1 itself.
  - Identifiers that differ only in case are one identifier, on every disk.
  - The ids `versions` and `builds`, in any case, are refused, because they are C5 path segments under `/v1/graphs/`.
  - A resource's `file` must be a relative path inside the store, with no `..`.
- **Answer:** Open. Readings and defaults proposed in `SRV-03` (#124), not yet confirmed. The two options are server settings, not C3 keys: moving them into C3 as `srv.version_order` and `srv.identical_resave` needs the lane owner's approval (`AGENTS.md` Section 5). The other readings have no option: storing a graph that breaks C1, treating two cases of one identifier as two graphs on a disk that ignores case, or storing a graph as `versions` would each leave a version unreadable or let one replace another. If C1 should forbid the two reserved ids itself, that is a C1 change in its own pull request.
- **Final report:** 6.7.3 says how versions are ordered, and that a graph that fails the check is kept but never used.

### Found in CORE-08 (#125), 2026-12-16

#### INC-36: Session log points that C6 and Table 4.10 leave open

- **Report:** Table 4.10 lists the session log's header fields and event fields. Its `event.state` holds "facts that changed", each "observed or inferred". 6.7.6 says graphs reviewed or built by hand "are marked in the log", but not where the mark comes from. 4.9.1 says a log is a header line followed by one event per line, and says nothing more about the order of the events.
- **Plan:** C6 (`contracts/log.schema.json`) adds the header's `graph` (method, hand_reviewed, confidence), described as "where the graph came from". It leaves two rules to the writer: the header comes first, and `t` never decreases. Its `state_entry` takes any `known` value, `assumed` included, which `session_start` needs for the starting state (report 5.2.1). `CORE-08` (#125) writes the log as follows:
  - The header's `graph` is copied from the graph in use: `built_by.method`, `built_by.hand_reviewed` (absent is false) and `confidence` (C1). The C6 fixture `fixture-session.jsonl` names the C1 fixture graph `fixture-1000-replace_storage-v1` but marks it `hand_reviewed: true`, where that graph says false. The tests write that fixture as it stands, through the header's own fields rather than from the graph.
  - The writer refuses what C6 refuses, plus its two rules. An event at the same time as the one before is allowed. It does not require `session_start` first or `session_end` last, does not limit either to one, and does not refuse an event after `session_end`. That order is left to the sequencer (`CORE-04`) and `anchor-replay` (`CORE-09`).
  - It follows C6 on `known`, and does not restrict `assumed` to `session_start`.
- **Answer:** Open. The team says (1) whether the header's origin is always the graph's own record, and if so corrects `hand_reviewed` in the C6 fixture; (2) whether a log must start with `session_start` and end with `session_end`; (3) whether `assumed` belongs only to `session_start`. An answer that tightens C6 goes in its own contract pull request (`AGENTS.md` Section 5), and the writer then enforces it.
- **Final report:** Table 4.10 names the header's graph origin and the order of events, and says which `known` values a state entry may take.

### Found in CORE-02 (#126), 2026-12-16

#### INC-34: What the code-added reassembly and safety structure holds

- **Report:** 5.3.2 has code add, from the fixed lists, each step's engagement object, default widgets and reversal step, the reassembly phase "made of the reversal steps in reverse order", each step's expected duration "from its action type", and the standard safety rules: the hazard rule *cover removed and battery connector plugged*, with its reassembly exception, and pending fixes. 5.2.2 gives a step its type's starting value on its target as one precondition, and says the others "come from the repair resources and from the standard safety rules". It does not say which preconditions a reversal step that code builds carries, since no resource describes it; which steps reassembly undoes, since 5.2.2 also gives every step a reversal, including steps the swap itself undoes (take the old part out, put the new one in); what a reversal step is called or says; what happens to the battery rule when a graph has more than one cover; or where a per-type expected duration comes from, since the report gives only one value (45 s, Table 5.5 and Table 6.3). Algorithm 1 checks everything in one pass with seven kinds of error, and 5.3.4 sends "the list of errors" back to the model up to three times.
- **Plan:** `CORE-02` implements these readings, each with a test, in `ProcedureGraph.addingStructure()` (`core/Sources/AnchorCore/Structure/`), and the validator checks the result:
  - A reversal step's preconditions are its type's starting value on the target, the forward step's other preconditions, and the safety rules (reading `copy`, the default). The other reading, `mirror`, also mirrors dependencies: a reversal step needs the reversals of the later steps that depended on its forward step first. Under it, `refit_foot` also needs `screw_3: present`, the code-built `plug_battery` also needs `ssd_screw: present`, and each `refit_screw_n` needs `cover: attached`. The hand-written fixture follows neither reading throughout: its `refit_foot` needs `screw_3: present`, which only `mirror` gives, and its `refit_cover` leaves out `screw_1` to `screw_3` absent, which both readings copy from `pry_cover`. The plan order and Algorithm 1's result are the same under both. They differ when the user goes out of order: under `copy`, plugging the battery back in before refitting the SSD screw, or refitting the foot before screw 3, breaks only a soft precondition, which the sequencer (`CORE-04`) notes without a hard-precondition warning (5.2.3), and the recovery planner (`CORE-05`, Algorithm 5) may offer such a path. Neither is unsafe: refitting the SSD screw still needs the battery unplugged, and the battery rule's exception gives W4 only while no step inside remains (5.2.4). Both readings are implemented and tested, chosen by name: `anchor-validate --add-structure --reversal-preconditions copy|mirror`, `ProcedureGraph.addingStructure(reversalPreconditions:)` in Swift. The option is read where the structure is built, by the graph builder that calls the command (`GR-02`, `GR-04`), not during guidance, so it is not a C3 key; if the team wants it in the configuration, that key is a C3 change in its own pull request.
  - Reassembly undoes a step only if its effect still holds when the swap ends and differs from the starting value, and its reversal is of a reversal type (Table 5.4). A part taken out and put back in the swap is not taken out again, and confirm replacement has no reversal. The fixture agrees. The two swap steps name each other as reversal.
  - A reversal step is called by the name the forward step gives in `reversal`, or `undo_<forward id>` if it gives none or the name is taken. Its text, movement and completion cue come from a template per reversal type. It keeps the forward step's tool when a tool starts its type, and its expected duration. Its engagement region is the target's slot or part. Each forward group's reversals form one new group, after the swap, in reverse plan order.
  - With more than one cover fact, there is one battery hazard rule per cover, `<cover> removed and battery connector plugged`, since the inside is open once any cover is off. With no cover fact, the rule is *battery connector plugged* alone. The reassembly exception of each rule is the reassembly step that plugs the connector back in.
  - Code does not set the expected duration: there is no per-type value to take it from. It keeps what the graph gives (C1 requires one), and reversal steps copy it. The stall timer's default is `stall_timer` (45 s) in `config/anchor.default.json`.
  - The validator checks in two stages, as `contracts/validate.py` does: C1's rules first, then, only on a graph that meets them, Algorithm 1's simulation and the structure checks. A graph with an empty `hazard` text and an order error gets the order error only in the next round, which can use one of 5.3.4's three retries. The alternative is to run the simulation despite C1 errors that cannot change it (texts, URLs, the layout) and to stop only for those that can (facts, steps, the plan).
  - Three kinds of error beyond Algorithm 1's seven: `schema` for C1's own rules, `safety` for the battery and pending-fixes rules (invariant 3), and `structure` for reversals, reassembly, phases and default widgets. A fastener group with an empty bit, Algorithm 1's own example, is `missing_detail`; a `bit` field left out is `schema`, found by decoding.
- **Answer:** Open. Readings proposed in `CORE-02`, not yet confirmed; the question is on #26. The team says which preconditions a reversal step carries (`copy`, the default, or `mirror`); whether the validator keeps its two stages or simulates despite C1 errors that cannot change the simulation; whether a per-type expected duration is wanted, and if so where its values live; and whether the other readings stand. Tasks that depend on the answer: `CORE-04` (hard or soft preconditions in reassembly), `CORE-05` (recovery paths), `GR-02` and `GR-04` (which reading the builder asks for, and how many retries a graph takes).
- **Final report:** 5.3.2 states what a reversal step's preconditions are, which steps reassembly undoes, how the battery rule is applied to several covers, and where the expected duration comes from. 5.3.4 says whether the check runs in stages and names its kinds of error.

### Found in CORE-04 (#127), 2026-12-16

#### INC-35: Sequencer cases that Section 5.6 leaves open

- **Report:** Table 5.7 says a confirmed VERIFY applies "the values as observed" and a rejected one keeps S and holds "the facts until their reading changes", but not whether a confirmed value is then labelled, what is held when the rejected fact had no change, or how a confirmed tie is decided. 5.9.1 says a change that would end a hazard rule is confirmed by the VLM first, but not which changes count when several arrive together, and it states the reassembly exception with three conditions. Algorithm 3 reports WRONG EXECUTION for "a known tool that no step in Ae uses" without saying what happens when Ae is empty or a step's tool has no detector class. 5.6.5 keeps a dismissed warning away "until the contact that caused it has ended", but the gate did not report ends, and C2's `dismiss_warning` names a track. Table 5.7 writes unseen effects as inferred without a confidence, and does not say when a W6 clears.
- **Plan:** `CORE-04` (#127) implements these readings, each with a test:
  - A confirmed value that differs from S is labelled by Algorithm 4 like any observed change, with the VLM's confidence and the sources of the change it confirms plus `vlm` (the C6 fixture's `step_done` for the battery). A value equal to S is written as observed and labels nothing. A tie the answer has settled is broken by the plan order. A confirmed answer without a confidence (C2 makes it optional) is written with confidence 1.
  - A rejected fact holds only the value the gate sent for it; a fact asked about because it was unseen, or inferred, holds nothing, and the contact that raised the question is not checked again. A tap lifts a hold. Inconclusive, timed out or refused leaves the facts waiting; asking again is CORE-07's.
  - A change not confirmed by the VLM (from the gate, a tap, or a labelled step's unseen effect) that moves a rule's own part out of the rule's values, such as the battery connector to `unplugged`, always waits for a `hazard_clear` answer, whether or not the rule holds at that moment, so no tap can keep the hazard from starting or end it (5.8.1; invariants 5 and 16; review R1 on #127). A change to another fact of the rule waits when the rule holds without it and not with it, or holds without all the unconfirmed changes to its facts together. A step whose unseen effect is withheld this way is labelled at once, but marked done only when the VLM confirms that effect, which is then written without labelling the step again; rejected, the step stays undone and Next asks for it again (review R3 on #127). The reassembly exception counts once the rule's reassembly step is done as EXPECTED or RECOVERY STEP; the other two conditions are the hazard display's (CORE-06).
  - WRONG EXECUTION needs at least one step at the region. The sequencer refuses a graph with a step whose tool the asset manifest does not map, since the wrong-tool check could not tell that tool apart (review R5 on #127). The own-target exception of 5.6.2 also applies to the last VERIFY test of Algorithm 3.
  - "In Unk" means the last frame's Unk, less the facts an answer has just settled, plus every fact waiting for an answer. NO CHANGE is reported when a gate output has no change and no contact.
  - OUT OF ORDER ATTEMPT clears when its step is done, or when U holds and the missing steps are done; WRONG EXECUTION when a candidate starts or is done; OUT OF ORDER when another step is done or the step is undone. Refitting the cover with a step missing, or with `pending fixes` outstanding, is a deletion; every other broken precondition is a transposition (5.7.1).
  - Dismissing by track removes every W6 of that track. The same warning (label, step, candidates, track) is not raised again until the gate reports that contact ended: the gate now reports a sent contact once, after `t_conf` of absence. A dismissal tapped after its contact has ended holds nothing back (review R2 on #127). A W6 for a finished change has no track, so C2 cannot dismiss it.
  - An inferred effect gets the mean confidence of the changes that identified the step, with no sources. A starting value gets confidence 1 and no sources.
  - Mark done is labelled by its effects like any change, so a step that ties with another is asked about. If S already holds every effect, they are written as observed, the outcome is NO CHANGE, and the step is not marked done.
- **Answer:** Open. Defaults proposed in `CORE-04` (#127), not yet confirmed. None has a configuration option: each would need a new key in C3, which this task does not change.
- **Final report:** 5.6 states each rule, or Algorithms 3 and 4 and Table 5.7 show it.

### Found in CORE-07 (#131), 2026-12-16

#### INC-40: VLM call cases that Sections 5.7.3 and 5.8 leave open

- **Report:** 5.8.5 makes waiting calls "in order of urgency: confirming a hazard, then attempts and VERIFY questions, then user questions, then the heartbeat", but Table 5.9 has eight reasons, and a fine state, OFF GRAPH, no recovery path and the second stall are not placed. 5.8.5 and Table 6.3 ask for a cooldown "after each call" ("pause after a call") without saying whether it runs from a call's start or its end, or whether calls may overlap; Table 6.3 gives a maximum per minute, which NFR-09 and C3 call an average. 5.8.2 has the heartbeat call "40 s after the last call of any kind" without saying whether from the call's sending or its answer, or when it first runs. 5.8.2 says the stall timer calls the VLM only at the second stall, and also that a recent heartbeat answer "is reused instead of making a new call", without saying how recent. 5.7.3 gives a first and a second stall but not what follows, and checks facts confirmed only by a tap or inferred (a) before asking the VLM (b). The stall timer runs for "the current step's expected duration", but a displayed step can hold several actions (4.8). 5.8.4 asks a VERIFY once more after no answer and then asks the user, and repeats a hazard question with no limit stated; it does not say what a refused call (C2) does, what happens when a reply settles only some of a question's facts, or what the other reasons do when no answer comes. 5.8.3 lists what the VLM returns "depending on the question", with no list per reason.
- **Plan:** `CORE-07` (#131) implements these readings, each with a test, in `core/Sources/AnchorCore/VLM/` and `core/Sources/AnchorCore/Timers/`:
  - Urgency: `hazard_clear`; `verify` and `fine_state` (a fine state is a VERIFY, 5.8.4, and "attempts" are read as the VERIFY questions Algorithm 3 raises); `off_graph` and `no_recovery_path`; `user_question`; `second_stall`; `heartbeat`. Within one urgency, first asked, first sent; a question asked again joins the end of its urgency. No reason is exempt from the cooldown or the limit: a hazard question waits, first in line, so no later or less urgent call passes it. A hazard question that keeps getting no answer is asked again each time ahead of everything else, so other calls wait until it is answered.
  - The limit: no span of 60 s holds more than `vlm_call_limit` call starts. A limit L that is not a whole number, which C3 allows, allows ⌈L⌉ starts in any span of ⌈L⌉ × 60 / L seconds, so the average stays at or under L.
  - The cooldown is the named option `cooldown_from`. `call_end`, the default ("pause after a call"), runs it from when the call ends, answered, timed out or failed, so one call is out at a time. `call_start` runs it from when the call is sent, so calls may overlap. The consequence of the default: a hazard question asked while another call is out waits for that call's end plus the cooldown, and the client must end every call within its timeout (6.7.4), a value C3 does not hold yet.
  - The heartbeat falls due `heartbeat` seconds after the last call was sent, or after the session's start before any call. One that falls due while any call waits or is out is not queued. One queued because the minute's limit is used up is dropped when another call is sent, since that call restarts it.
  - The stall timer's length is the longest expected duration among the displayed step's actions (each action's, not their sum, since the timer restarts as each one is confirmed), or `stall_timer` for a step the graph does not have, such as one the VLM wrote as a fix. A new displayed step, or a confirmed change, restarts it; a change confirmed at the moment a stall falls due comes first. The first stall comes after one length, the second after two, and nothing more until progress or a new step. A second-stall call still waiting when progress comes is dropped. Which changes count as progress is the caller's (`CORE-09`, the IOS lane): the scheduler takes them as `progress`.
  - The second stall is the named option `second_stall`. `new_call`, the default, asks its own question (Table 5.9). `reuse_heartbeat` lets a heartbeat answered since the stall timer last restarted stand in, and makes no call. The default asks because the heartbeat's question (Table 5.9) does not ask what holds the step back, so its answer cannot give 5.7.3's help unless VLM-01's heartbeat prompt asks that too. 5.7.3 (a), re-checking facts confirmed only by a tap or inferred, is left to whoever shows the second stall's help; the call is queued at the second stall, as 5.8.2 says.
  - No answer is inconclusive, timed out, refused, or an answer outside the call's allowed lists (`PLAN.md` IOS-12). For a VERIFY or a fine state, the first no answer asks the user to move the camera (W4) and asks again about the facts still unsettled; the second asks the user to tap. A hazard question asks the user to move the camera and is asked again every time, never handed to a tap (invariant 5). The other reasons are not asked again; the caller is told. A reply that settles some facts of a question passes those on and asks again about the rest only.
  - The parts a reply may fill, per reason: results for `verify`, `hazard_clear` and `fine_state`; a mistake kind for `off_graph`; a fix for `off_graph` and `no_recovery_path`; widgets for the events of Table 5.13 whose widgets come from the VLM (a VERIFY, a fine state, OFF GRAPH, the second stall, the heartbeat and a user question), so not for a hazard question or a missing path; a reply text for `user_question`. Results name only the facts and values asked, never `loosened` (D20), with at most one value confirmed per fact; a fix and widgets name only the graph's steps and facts; scores are from 0 to 1. Per fact, the sequencer is given a confirmation before a rejection, and nothing for an inconclusive result.
  - A reply about a question the sequencer has closed meanwhile is not passed on: `Sequencer.answer` matches by fact, so it could settle a newer question about the same fact.
- **Answer:** Open. Readings and defaults proposed in `CORE-07` (#131), not yet confirmed. The two options are Swift settings with no C3 key, so a configuration file gives the defaults; making them configurable, as `core.cooldown_from` and `core.second_stall`, is a C3 change in its own pull request (`AGENTS.md` Section 5). The lengths, the limit and the cooldown are settled on the bench (Table 5.15).
- **Final report:** 5.8.2, 5.8.4 and 5.8.5 state each rule, and 5.8.3 lists what each reason may return.

### Found in CORE-05 (#130), 2026-12-16

#### INC-38: Recovery planner cases that Section 5.7 leaves open

- **Report:** Algorithm 5 searches from S over "steps A, including reversal steps", checks every step's preconditions and stops at L steps. 5.7.2 takes the pending entries "in plan order", each from "the state the previous one leaves, with U set to the facts the entry must restore", clears the path when its last step is done or U holds, and plans it again "if the user does something else". Table 5.8 gives each kind its fix: "do the missing step" for a deletion, "check the parts the step acted on" for a transposition already done, the right tool for a wrong execution, and for an insertion a note "at reassembly" if harmless or a fix "before closing" if risky. 5.8.3 and 5.8.4 let the VLM write a fix as graph steps or new steps (an action type and a target), simulate it, ask once more if it breaks a hard rule, and ask the user to pause if it cannot be checked. None of these says whether the search keeps the done flags and the pending list as the sequencer does, where a fix entry sits in plan order, where a deletion's path ends, which parts the step acted on, which step's tool is the right one, how a new step's preconditions are formed, or what follows a fix with a new step. Table 5.7 also puts every step of M on the pending list after SKIPPED, the cover refit included, while 5.2.3 makes the refit wait for `pending fixes: none`.
- **Plan:** `CORE-05` implements these readings, each with a test:
  - The search tries every graph step, done or not, in plan order, so of two paths of one length the one earlier in the plan is found. Besides S it keeps the done flags the refit rule needs (INC-12) and the open pending entries, and sets `pending fixes` after each step as the sequencer does, so a path never holds a refit the sequencer would refuse. Under INC-34's `mirror`, a screwdriver on a cover screw before the cover is back gets `plug_battery`, `refit_cover`, `refit_screw_1`, where S alone would give a refit before the battery.
  - A deletion, as an attempt or already done, gets the same fix and no damage check: the missing steps of the refit rule and every pending entry, in plan order. A step sits at its place in π; a fix after the first step whose effect restores one of its facts; a fix no step restores last, in the order of the pending list. A step is reached by Algorithm 5 to its preconditions and then done, so its done flag is set; a fix by Algorithm 5 to its facts. Each part is at most L steps; the whole path may be longer. The refit is never an entry.
  - Named option `RecoveryPlanner.Disturbed`: `restored`, the default proposed, ends a deletion's path by putting back each fact it changed that no entry asks for, and any entry a later one undid; `left_as_is` is 5.7.2 as written. Under `left_as_is`, refitting the SSD screw after the battery was plugged back in unplugs it again, and the cover may then go back with the battery unplugged, Table 5.8's own deletion example: `plug_battery` stays done, since Table 5.7 clears no done flag for a RECOVERY STEP that reverses a step.
  - A transposition already done: the parts to check are the step's target, then the other facts its effects name. No path; Next already follows S.
  - A wrong execution: the right tool is that of the first step at the region that could start now, else the first in Next, else the first in the plan; no tool means the hand.
  - OFF GRAPH: the VLM is told the changes, Next with whether each target still has the value the step starts from, the relevant facts, the kinds it may give (insertion or substitution) and every step id. A fix passes when each step resolves (a new step that is a graph step's type on that step's target is that step; a new step's preconditions are its type's starting value, and *battery connector unplugged* on a part inside), each step can be done when reached, and every changed fact ends at another value; for `no_recovery_path`, when U holds at the end. A failing fix asks once more, then the user pauses. An insertion, harmless or risky, becomes a pending entry, so both wait for the cover; when the reminder shows is the widgets' (`CORE-06`). A substitution's fix is shown now, and the sequencer can follow it only if every step is a graph step: a new step has no identifier (AGENTS.md Section 7), so when it is done the sequencer reports OFF GRAPH again.
  - No answer to a planner's question, `off_graph` or `no_recovery_path` (timed out, inconclusive, refused, or outside its allowed lists), counts like a failing fix, on the question's own attempt count: the question is asked once more, then the user is asked to pause and the case is logged. A no answer and a rejected fix count together. The user sees nothing new at the first no answer, since the call goes out again, and the pause at the second. This refines INC-40 for these two reasons: the scheduler still does not ask them again by itself, and the caller passes the no answer to the planner, which does. Before, nothing counted it, so the planner never reached the pause and the change stayed untyped with no help shown (review round 1 on #130).
  - The path is planned again when its next step cannot be done, or when an input is labelled EXPECTED, SKIPPED, UNDONE, OUT OF ORDER or OFF GRAPH while it is followed, in the way it was planned first: a deletion's path entry by entry from the new S, still putting back what it set out to restore; any other path by Algorithm 5 from S to its U.
  - Found, not changed here: under INC-34's `copy`, pressing the foot back before the cover is SKIPPED with `refit_cover` in M, so the refit goes on the pending list and waits for itself. Every later attempt is an OUT OF ORDER ATTEMPT typed as a deletion, the cover goes back only as OUT OF ORDER, and the planner, which never makes the refit an entry, finds no path and asks the VLM.
- **Answer:** Open. Readings proposed in `CORE-05` (#130), not yet confirmed. The team says whether `disturbed` stays `restored`, or the sequencer instead clears the done flag of a step a RECOVERY STEP reverses (`CORE-04`), and whether it becomes a C3 key under `core`, in its own pull request; whether SKIPPED leaves the refit off the pending list (`CORE-04`); whether steps the VLM adds become session-only steps, as 5.7.3 does for a hidden fastener, so the sequencer can follow and label them; whether a no answer to a planner's question counts with a rejected fix; and whether the other readings stand.
- **Final report:** 5.7.2 states what the search keeps besides S, how the pending entries are ordered and where a deletion's path ends; Table 5.8 names the parts to check and the right tool; 5.8.4 says how a new step's preconditions are formed, what happens once it is done, and what a recovery question does when no answer comes.

### Found in CORE-06 (#132), 2026-12-16

#### INC-39: Hazard display and trigger-policy cases that Sections 5.9 and 6.6.1 leave open

- **Report:** 5.9.1 replaces the battery W5 with a reminder once the battery is plugged back in during reassembly, "provided no step inside the device remains", and brings the W5 back "if a hand or tool touches a part inside", without saying when the second condition is checked, what counts as a touch inside, or whether the exception returns. 5.9.2 and Table 5.11 make a rule's p the product of its facts' confidences without saying what an assumed fact adds, and 5.9.3 makes an assumed rule an override. 6.6.1 step 5 always shows W5, keeps at most one W6 and caps part-anchored widgets, without saying whether a hazard's W1 counts, may be dropped, or which W6 stays. Table 5.13 maps events to widgets without fixing the W6's confidence, the fix shown before a recovery path exists, the step widgets' confidence, the reminder's class threshold, or the wording.
- **Plan:** `CORE-06` (#132) implements these readings, each with a test:
  - The sequencer, the one writer, keeps all three conditions, and the hazard display reads them. The exception stands while the rule's reassembly step is done as EXPECTED or RECOVERY STEP (INC-35), every step whose target is inside the device is done, and nothing has touched inside since that step was done. A touch inside is a contact the gate sent (E) on a `slot:` or `part:` region of an inside fact; `edge:` regions and the cover do not count. A touch after the reassembly step withdraws the exception until the step is done again (after an UNDONE), so the W5 it brings back never gives way to the reminder in between. A contact sent in the same gate output as the step, or before it, does not withdraw it, but while that contact is still live (until the gate reports it ended) the exception does not stand either: the hand that plugs the battery in, or one still on the SSD, keeps the W5 until it leaves (review R3 on #132).
  - While the exception does not stand, a change that would end the rule, such as the cover attached, waits for `hazard_clear` as at any other time, so the W5 ends only on VLM evidence. This extends INC-35, which counted the done label alone and left the other two conditions to the display: with the display alone, closing the cover after a touch inside ended the W5 with no question.
  - A rule's p is the product of its facts' confidences in S, an assumed fact counting 1; if any fact is assumed, the W5 and its W1 are safety overrides with no confidence. The reminder is a W4 at `tau.W4` with that product and the next step's text. The pending list is a W4 with p = 1.
  - A hazard's W1 ranks with its W5, is never dropped for the limit, and counts toward `widget_limit`. A step's W1 on the same part is shown as that hazard W1. The one W6 kept is the oldest standing sequencer warning, then a VLM one. A W3 that accompanies a wrong-tool W6 is dimmed with the rest, as C10 requires of every widget but W5 and W6.
  - A step's own hazard note shows from the step's allowed start (Algorithm 3, with the contact's confidence as p) until it is done or another step is current; a step with no engagement cue shows it with p = 1 while current. It is never an override and never sets the hazard state.
  - A W6's p is the product of the S confidences of the broken preconditions' facts (and, for OUT OF ORDER, the step's effects) and of the contact. Its fix is the recovery planner's path when given, else the sequencer's, else the steps the refit is missing, else, for an attempt, the steps not done whose effects make a broken precondition hold ("do U first"). OUT OF ORDER asks for a damage check on the step's target.
  - The expected steps are the recovery path's first step while a path stands, done before or not, since the sequencer labels that step RECOVERY STEP; otherwise Next. The current step is the step under way if it is expected, else the first expected step. Its W1, W3 and W2 take the target's confidence in S; its group's W1 marks every part of the group with the done ones ticked. Widget text is written by fixed templates and clipped to C10's 240 characters.
- **Answer:** Open. Defaults proposed in `CORE-06` (#132), not yet confirmed. None has a configuration option: each would need a new key in C3, which this task does not change.
- **Final report:** 5.9.1 states the three exception conditions as checked here, and 6.6.1 says how hazard W1s and the one W6 are chosen.

#### INC-41: What a step that reverses a later one undoes, and what SKIPPED leaves waiting (answers the two `CORE-04` points of INC-38)

- **Report:** Table 5.7 clears a done flag only for UNDONE and only marks one for RECOVERY STEP, and 5.6.3 keeps UNDONE to "a done step of the current phase". It does not say what happens to the flag of a later step that is reversed under another label, while 5.2.3 lets the cover go back only when "every step before it in π" is done. Table 5.7 also puts all of M on the pending list after SKIPPED, the cover refit included, while 5.2.3 gives the refit the hard precondition `pending fixes: none`, so the refit then waits for itself.
- **Plan:** the `CORE-04` follow-up (branch `task/CORE-04-sequencer-fixes`) changes the sequencer in two places, each with a test that failed before:
  - A step marked done, whatever its label, clears the done flag of each step after it in π that it reverses, in any phase. This goes beyond 5.6.3's "a done step of the current phase"; the labels themselves are unchanged. RECOVERY STEP: unplugging the battery on a path clears `plug_battery`, so Next asks for it again and closing the cover without it is a deletion. SKIPPED: the battery plugged in during the swap and unplugged again with no path does the same. OUT OF ORDER: the SSD screw taken out again after the battery is back in clears `refit_ssd_screw`; a step inside is then left, so the battery rule's reassembly exception ends (5.9.1) and its hazard shows again. EXPECTED follows the same rule, but a session done in order clears nothing. OFF GRAPH names no step, so it clears no flag; the VLM's fix goes on the pending list or is shown (INC-38). UNDONE is as the report has it. A step before it in π keeps its flag, or plugging the battery in would ask for `unplug_battery` again. The planner's search (INC-38) does the same, so a path never holds a refit the sequencer would refuse. The alternatives are to clear flags only for RECOVERY STEP and UNDONE, as 5.6.3 reads, which lets the cover go back as EXPECTED over an unplugged battery or without the SSD screw; or to keep the flags and give the refit a battery precondition, which changes the graph and covers only the battery.
  - SKIPPED puts on the pending list the steps of M that come before the plan's first cover refit, and leaves out the refit and what follows it in π, whether or not the refit is already done: a cover opened again is refitted again, and would otherwise wait for its own screws. Leaving out the refit alone is not enough: under INC-34's `copy`, M also holds the cover screws, and the refit would wait for them. The steps left out are not done, so Next still asks for them; only their reminder is lost. The alternative is to list all of M and let `pending fixes` ignore those steps, which keeps the reminder but departs from 5.2.2, where the fact is outstanding while the list is not empty.
  - Not changed: with `RecoveryPlanner.Disturbed` at `left_as_is`, the cover can no longer go back with the battery left unplugged by the path, so the reason INC-38 gives for `restored` no longer holds. `restored` stays the default.
- **Answer:** Open. Both readings are proposed by the `CORE-04` follow-up, not yet confirmed. The team confirms them or picks an alternative, and says whether `disturbed` is still needed. INC-38's other points stay open there.
- **Final report:** Table 5.7 says that every step marked done clears the done flags of the later steps it reverses, in any phase, and that SKIPPED adds the steps of M before the cover refit.

#### INC-42: Dismissing a W6 that no contact caused (answers INC-35's point that C2 cannot dismiss it)

- **Report:** FR-11 lets the user dismiss any corrective warning, and keeps it away "until the action that caused it ends"; 5.6.5 says "until the contact that caused it has ended". A W6 for a finished change (OUT OF ORDER from Algorithm 4) has no contact, and C2 0.1 could name a W6 only by its contact's track, so it could not be dismissed (issue #128). The report does not say what keeps such a warning away.
- **Plan:** The `CORE-04` follow-up for issue #128 implements these readings, each with a test:
  - `dismiss_warning` may name one W6 by its C10 widget `id`, in the new C2 field `warning`, with or without a `track`. With both, the id decides. By track alone it means what it did. An id that names no standing warning of the sequencer changes nothing and logs nothing.
  - For a finished change, nothing is held back after the dismissal, since the action has already ended. The warning does not come straight back, because S holds the change and the same reading is then no change. It is raised again, under a new id, if the action is undone and done again. Under partial matching with `theta` at or below 0.5 (the default is 1), it is also raised again when a further effect of the same step is confirmed later, since OUT OF ORDER writes only the effects seen (review R1 on #136). This matches INC-35's reading of a dismissal tapped after its contact has ended. The alternative is to keep the same warning away for the rest of the session, which would hide a real second mistake.
  - A dismissal by id of a W6 that has a contact holds that warning back until the contact ends, as by track, and leaves the track's other W6s standing.
  - A dismissal changes only the list of warnings: S, the done flags, the pending list and a recovery path stay as they are, and a hazard's W5 cannot be named.
  - C2 goes from 0.1.0 to 0.2.0: `track` is no longer always required, and ADR-BOOT-03-contract-conventions counts loosening a constraint as a minor change. That ADR also says a reader refuses another minor version. Here the C2 schema and `anchor-replay` still accept 0.1.x, since every 0.1 stream is valid under 0.2 with the same meaning.
- **Answer:** Open. Defaults proposed by the `CORE-04` follow-up, not yet confirmed.
- **Final report:** 5.6.5 says that a warning for a finished change can be dismissed too, and returns if the action is done again or, under partial matching, if a further effect of it is seen later.

#### INC-43: What the user sees when the VLM cannot settle a question, at the second stall, and when asked to pause

- **Report:** 5.8.4 asks the user "to move the camera for a clearer view of the part (W4)" after a first no answer, and "to confirm the value with a tap" after a second, without naming a widget for the tap or saying when either request ends. 5.7.3 offers help at the second stall for a cover the user has tried to pry: (a) facts "only confirmed by a tap or inferred are checked first", with no widget named, then (b) the VLM's hypothesis as a W6 or a W2. Table 5.13 gives the second stall's widgets as "any", from the VLM's answer. UC-02 (1-C, 2-C) and FR-09 promise further help for any step. 2-C names some of it, "including checking the usual places for hidden screws", but no widget, and not whether it waits for that answer. 5.8.4 has the user "asked to pause" when a fix cannot be checked, with no widget, no wording and no end.
- **Plan:** the `CORE-06` follow-up (branch `task/CORE-06-missing-outputs`) implements these readings, each with a test:
  - The camera request, the tap request and the check of 5.7.3 (a) are each a W4 of C10's kind `reminder`, on the face, with origin `sequencer`, since each is about the sequencer's own record; p is 1, as for the pending list (INC-39). The tap and the check take W4 because Table 5.12 gives it "short text: ... a reminder", while W5 is a hazard and W6 a detected mistake. They follow the W4 threshold, come last in priority, take no part-anchored place, and are dimmed under a W5 or a W6.
  - A camera request stands while its question is open, through each repeat for a hazard; the tap request replaces it. Both name only the facts still unsettled, and never `pending fixes`, the sequencer's own record, which cannot be seen on the device: a question about it alone shows no card. Both end when the sequencer closes the question, by an answer or a tap. A tap requested by a VERIFY about the battery connector answers that VERIFY but ends no hazard (invariant 5).
  - The check shows while the current step is prying a cover, its preconditions hold (so the fasteners it waits for are out or loosened), the user has tried it and the second stall stands. Tried starts with a contact on the step's cue that is allowed or a VERIFY. It ends when the step is done, or when it is not the current step and no question about it is open, so a pry the VLM finds to be over a screw still in does not count. A contact elsewhere, such as the screwdriver on a screw being checked, does not end it. The check lists the facts the step waits for whose value is inferred or has only a tap as its source. A tapped fact leaves the list only when the VLM confirms it: the gate sends nothing for a clear reading that agrees with an observed value (5.5.2), and a tap is observed. The check ends at progress (a new value in S) or another step. With nothing to check, or at any other step, nothing is added: the help is the VLM's answer (b).
  - A text of these three that C10's 240 characters cannot hold ends with how many facts it leaves out ("And 3 more.").
  - `RecoveryPlanner.Fix.pause` is still not shown. W4 and W6 both fit the words, and they differ in the screen state, the dimming, the priority and whether the user can dismiss it; and nothing says what ends the pause or whether the step's guidance stays on meanwhile.
- **Answer:** Open. The readings are proposed by the `CORE-06` follow-up, not yet confirmed. The team chooses the pause's widget, its text and what ends it, and says whether the second stall shows anything before the VLM's answer outside 5.7.3's cover case.
- **Final report:** 5.8.4 names the widget of the tap request and of the pause and says when each ends; Table 5.13 gets a row for each, and one for 5.7.3 (a).

### Found in CORE-10 (#138), 2026-12-22

#### INC-44: A skipped access step holds the current phase back, so reassembly is labelled as undoing

- **Report:** 5.6.1 makes the current phase that of the earliest group with a step not yet done, and Algorithm 4 returns UNDONE for a step that "reverses a done step of the current phase". 5.2.3 says that in reassembly the reversal steps are the expected steps, "so closing the device is not mistaken for undoing work", and that a break in the soft order is harmless and only reminded; 5.7.1 lets a skipped step wait until the end. The two disagree when an access step is skipped and stays undone: the phase then stays *access* for the rest of the session, and every reassembly step that reverses an access step is UNDONE.
- **Plan:** the sequencer follows Algorithm 4 as written, and `CORE-10` found the result by replay. In a graph with a charger cable, not a precondition of any step, the user leaves the cable in and does the rest in order. `plug_battery` is labelled UNDONE and clears `unplug_battery`; the battery hazard shows and the reassembly exception cannot apply (5.9.1), since the step was not done as EXPECTED or RECOVERY STEP. At the cover, the fix is `unplug_cable`, `unplug_battery`, `plug_battery`: the user is told to unplug the battery they have just plugged in correctly, and to plug it in again. Nothing unsafe is allowed, but the guidance is wrong. The scenario `testASkippedStepStillUndoneAtTheCoverIsADeletion` checks the part the report is clear on and stops before this one.
- **Answer:** Open. Proposed: once every swap step is done, a reassembly step is never UNDONE, whatever access step is still missing. `plug_battery` would then be SKIPPED, so the reassembly exception would also have to accept that label, but only if no step inside remained at the moment the battery was plugged in; otherwise the hazard still shows. Checking the inside steps later is not enough: with the battery plugged in before the SSD's screw (SKIPPED) and the screw then refitted over the live battery (OUT OF ORDER), no step inside remains, and the W5 would give way to the reminder, which 5.9.1 excludes ("not early or out of order"). Today the label alone keeps the W5 up there. Not implemented in `CORE-10`, which changes no module. The team picks a rule, and `CORE-04` implements it with a failing test first and that sequence as a guard test.
- **Final report:** 5.6.1 and Algorithm 4 say how the phase is found while a skipped step is undone.

#### INC-45: Algorithm 3 can take a step already done for the one being attempted, and its warning never shows

- **Report:** when no step at a contact's region can start, Algorithm 3 takes "the step in Ae that comes first in π" as the attempted one. A screw's removal and its refit share a region and a tool, and the removal comes first, so in reassembly the attempt is put down to a step already done, with *screw present* among its broken preconditions. The same holds in any phase for two steps that share a region, such as taking the SSD out and putting it in. UC-03 (Table 4.5) wants a W6 that names the missing step while the action starts, and 5.9.1 wants the W5 "together with the OUT OF ORDER ATTEMPT" when a part inside is touched after the battery is back in, when every step at that part may be done.
- **Plan:** the sequencer follows Algorithm 3, and ends an OUT OF ORDER ATTEMPT when its step is done (INC-35). The two together end the warning before the screen is next updated, so no W6 shows. `CORE-10` reproduced three sequences by replay. (1) With the battery plugged back in before the SSD's screw, a screwdriver on that screw's slot gives no W6 and no `warning` in the log; the W5 stays on and the recovery path (`unplug_battery` first) is shown, and the W6 comes only once the screw is in, as OUT OF ORDER. (2) On a graph built under INC-34's `copy`, the same happens at screw 3 once its foot is back on. (3) 5.9.1's own case: the SSD's screw refitted, the battery plugged in as expected, then a hand on the SSD. The W5 comes back and the path starts with `unplug_battery`, but there is no W6. With the SSD out and the battery plugged in early, a hand at its slot gives the same, put down to `remove_ssd`.
- **Answer:** Open. Proposed: among the steps at the region, take the first one in π that is not done, and the first in π only if all are done; and an attempt's warning ends because its step is done only if the step was done after the warning was raised. The first half alone leaves (3) broken, since both steps at the SSD are done. Not implemented in `CORE-10`. `CORE-04` implements the answer, with these three sequences as its failing tests.
- **Final report:** Algorithm 3 says which of two steps at one region is attempted, and 5.6 says when an attempt's warning ends.

#### INC-46: Which step an attempt is put down to, and reassembly while an access step is still skipped (answers INC-44 and INC-45)

- **Report:** as INC-44 and INC-45 quote it: Algorithm 3's "the step in Ae that comes first in π", 5.6's silence on when an attempt's warning ends, 5.6.1's current phase, Algorithm 4's UNDONE, and 5.9.1's reassembly exception.
- **Plan:** the `CORE-04` follow-up (branch `task/CORE-04-attempt-and-phase`) implements the two proposals, each with a test that failed before:
  - INC-45, as proposed. The attempted step is the first in π among the candidates (Ae, after Algorithm 3's check of the cue object) that is not done, and the first in π only if all are done. One exception, for a contact whose attempted step was chosen past a done one: if U is unseen and a question about it could hold back the change that starts a hazard, no question is opened and no attempt is reported. Without it, under INC-34's `mirror`, a hand at the battery connector that hides the SSD screw's slot opened a question about the screw, and the battery's change, with its W5, waited for the VLM (review R2 on #142). The change is still labelled when it comes. An attempt's warning ends as done only if its step is marked done after the warning was raised; the other ending, U holding and the missing steps done, is unchanged. The fix follows the attempted step: under INC-34's `mirror`, a screwdriver on a cover screw before the cover is back gets `plug_battery`, `refit_cover`, and no longer also `refit_screw_1` (INC-38's example), since the refit's own U is only the cover.
  - INC-44, all but one part. Once every swap step is done, a reassembly step that reverses an access step is not UNDONE; with an access step still skipped it is SKIPPED. A graph with no swap step keeps Algorithm 4 as written. The reassembly exception accepts `plug_battery` as SKIPPED only if, when it is marked done, every step of M is an access step and no step inside the device is left; otherwise it is withdrawn until the battery is plugged in again. A step inside done OUT OF ORDER, or an OFF GRAPH change to a part inside (such as the Wi-Fi card taken out), withdraws it in the same way, whatever label the plug had. So neither finishing the inside work over the live battery, nor undoing and redoing it there with no contact seen, brings the reminder. Before, the second did so after an EXPECTED or RECOVERY STEP plug too, and so did an OFF GRAPH change (review R1 on #142, rounds 1 and 2). INC-39's other conditions stay.
  - The part left as it was: if an effect of a skipped step is unseen (in Unk) at that moment, a step Algorithm 4 calls UNDONE is still UNDONE. "Never UNDONE" would turn the label into VERIFY, which holds the battery's change back. Failing sequence: an access step skipped, the swap done, the SSD's screw still out, and the battery plugged in while the skipped step's fact is unseen. The W5 would wait for the VLM's answer, where today it shows at once (invariant 6). So INC-44's wrong advice remains in this case. It is not the only case where an unseen fact delays the W5: with no access step skipped, the battery plugged in while the SSD's screw is out and unseen is VERIFY under Algorithm 4, before this change too. That is not changed here (`notes/CORE-04.md`, follow-ups).
  - Found, not changed: when every step at the touched part is done, as in 5.9.1's own case, the attempted step is the removal, so the path is `unplug_battery`, `remove_ssd_screw`, though the user may only have brushed the SSD. The path already stayed until followed; its W6 now stays with it, through the closing of the device, until the path is done or the user dismisses the W6. The report does not say what ends a warning for an attempt the user gave up.
- **Answer:** Open. Implemented as proposed in INC-44 and INC-45, except the part above; the team has still to confirm it. It also says what an unseen skipped step should do, and whether an abandoned attempt's W6 ends with its contact.
- **Final report:** Algorithm 3 takes the first step in π not done; 5.6 says when an attempt's warning ends; 5.6.1 and Algorithm 4 say that a reassembly step after the swap undoes nothing; 5.9.1 adds the SKIPPED case to the exception.

### Found in EV-01 (#140), 2026-12-22

#### INC-47: How NFR-01, 02, 03, 09 and 10 are computed where Table 4.2 leaves it open

- **Report:** Table 4.2 defines each requirement in one sentence, and 4.4 leaves how each is measured to the evaluation plan. It does not say how late in a hazard moment the W5 of NFR-01 may come. It does not say which percentile method p95 uses. NFR-03 counts steps "correctly recognised" without saying whether a step that only the user's tap confirmed (UC-02, 2-A) counts, or how late a recognition may come. NFR-02 covers "steps that need no VLM call" without saying when a step needed one. NFR-09 is an average for "a session", with no rule for several. NFR-02 and NFR-10 do not say what a step never recognised, or a wrong action never warned about, does to the percentile, nor whether a W6 already on screen when the action starts counts. NFR-10 leaves out actions shorter than the minimum contact time, but C4 labels only an action's start.
- **Plan:** `EV-01` (`eval/anchor_eval/metrics.py`) implements these readings, each with a test:
  - A hazard moment counts as shown if the W5 of its rule was on screen during any part of it, however late the W5 came, or if it was already up when the moment began. A W5 is taken to end with the log, and a moment the log does not reach counts as missed.
  - p95 is the nearest-rank percentile, so with fewer than 20 cases it is the largest value.
  - A labelled step is recognised if the log has a `step_done` for it, with a label that marks a step done (Table 5.7), at or after its `step_visible` label and before the next label of the same step. There is no other time limit. A `step_done` before the label does not count. A step confirmed only by a tap counts as not recognised, since the system did not recognise it; the report also prints the share with taps counted (the option `taps`).
  - A step needed the VLM if its `step_done` names `vlm` as a source, or a call about one of its facts is logged between the step being visible and the next step being shown. It also needed the VLM if an answer (confirmed or rejected) to a `verify`, `fine_state` or `hazard_clear` question about another fact released it: 5.6.4 holds its change back until then, and `anchor-replay` logs the call just before the step at the same `t`. If such a question ended while the step was waiting but did not visibly release it, the step is timed and the report counts it.
  - NFR-02 leaves out, and counts, the last step, and a step done while another step was on screen and stayed there: no new step is due after either. The screen stayed if no `step_shown` has the same `t` as the `step_done`; a later one has another cause, such as the user touching another part. If one has the same `t`, the step is timed and counted. This holds for a replay, which updates the screen once per input, at the input's `t`. Labels are taken only for replays so far; if the app (`IOS-12`) logs the new step at a later `t`, the rule needs a field that names the cause.
  - Several sessions are pooled for NFR-09: all calls over all minutes. The highest rate of one session is printed beside it.
  - A case with no time is listed and not in the percentile. The verdict is "met" only if it would hold with every such case infinitely slow, and otherwise "undecided".
  - NFR-10 times every labelled wrong action, short ones included. Only a new W6 counts: one already on screen when the action starts is listed as "no new W6", since the log does not say when a W6 leaves the screen.
  - A W6 is for a labelled action if it has the same mistake kind and the same step. A W6 raised by a contact may also name another step at the same part, which the log shows by both steps changing the same fact: a wrong tool is logged under the first step there in plan order, so under the removal during a refit, also after INC-46. If the log cannot tie the two, the case is listed with the step the W6 named.
- **Answer:** Open. Readings proposed in `EV-01`, not yet confirmed. The evaluation plan settles them before the configuration freeze (`INT-02`). Leaving short actions out needs their end in C4, in its own contract pull request (`AGENTS.md` Section 5).
- **Final report:** The evaluation plan states each rule, and Table 4.2 or its text names the percentile method and says what a tap counts as.

### Found in GR-03, 2026-12-22

#### INC-49: Three things on a real laptop that the fixed lists do not fit

- **Report:** 5.2.3 says reassembly "consists of the reversal steps in reverse order"; Table 5.4 lists the reversal types, and insert component is not one. 5.3.2 adds the hazard rule *cover removed and battery connector plugged* to every graph with a battery connector, and INC-34 (open) reads it as one rule per cover. 5.3.3 has positions on two faces, the underside and the inside. The first graph of a real laptop (Lenovo IdeaPad Gaming 3 15ARH7, from Lenovo's Hardware Maintenance Manual, pages 30 to 34) meets a case each of these does not fit.
- **Plan:** `GR-03` changes no contract and no validator rule. Each case was run through `anchor-validate` or `anchor-replay`:
  - **An outer strip that comes off before the bottom cover.** A strip along the back edge is held by four screws and hides four of the bottom cover's ten. As a `component` it could not go back in reassembly, so the draft makes it a `cover`. Two things follow. (1) `pry_cover` must name a pry tool (`missing_detail` at the step's `tool` if it is null), though the manual shows the strip pulled off and names none; the draft names the spudger. (2) INC-34's rule per cover raises the battery W5 when the strip comes off, though the bottom cover is still on and the connector cannot be reached. In a clean replay it stays on, with the step's own widgets dimmed, through the ten screws and the bottom cover, until the battery is unplugged. A warning that asks for what cannot be done yet teaches the user to ignore it.
  - **A part that goes back after a screw.** In the manual's other SSD procedure (page 33) a thermal pad comes off before the SSD's screw, so in reverse it goes back after the screw. The screw's refit is a reversal step, so it is in reassembly; putting the pad back is `insert_component`, which may not be. With the pad's return in reassembly after the screw, the graph fails with `structure` at that step's `phase` ("only reversal steps are in reassembly; insert_component is not one"). With it in the swap, and the screw step waiting for the pad to be off, it fails with `order` at the screw's refit. It passes only if the pad goes back before the screw and the screw step does not wait for the pad.
  - **Screws on the back face.** Two of the strip's four screws are in the laptop's back face. `layout` has no such face, so the draft gives them no position: the camera cannot be told where they are, and only the user's tap can confirm them.
- **Answer:** Open. Proposed: (1) the battery rule applies to a cover only if taking it off exposes the inside, which needs a mark on the cover fact, and `pry_cover` may have no tool; (2) a component taken out before a fastener may be put back in reassembly, either by letting `insert_component` undo a removal there or by a reversal type of its own; (3) the back face is added to the faces, or screws on it are declared confirmed by tap. Each changes C1 or Table 5.4, so the team decides, and `CORE-02` implements. Until then the draft keeps the early warning, which errs on the safe side. Tasks that depend on the answer: `GR-03`, `GR-04`, `GR-05`.
- **Final report:** 5.3.2 says which covers the battery rule applies to; Table 5.4 or 5.2.3 says how a part removed on the way in goes back in reassembly; 5.3.3 says what happens to a fastener on neither face.

### Found in the review of CORE-04 (#142), 2026-12-22

#### INC-50: A hazard warning that waited for a question to the VLM (answers INC-46's unseen skipped step)

- **Report:** 5.9.1 says "a warning starts without waiting", and the W5 "appears the moment the cover is seen removed, with no VLM call". Table 5.7 has a VERIFY mark "the facts waiting", and the values are applied to S only once the VLM confirms them. Algorithm 4 returns VERIFY for a tie, for an unmet precondition in Unk, and for a skipped step with an effect in Unk. 5.5.2 and 5.8.4 have the gate leave a waiting fact alone until the answer. When the change that waits is the one that starts a hazard, these conflict: the W5 waits for the VLM. Reproduced on the fixture graph and on the graphs built under INC-34's `copy` and `mirror`: with the swap done and the SSD's screw still out, the battery is plugged in while the screw's slot is unseen.
- **Plan:** the `CORE-04` follow-up (branch `task/CORE-04-w5-no-wait`) takes the reading that shows the warning sooner. One rule: **an observed change, or a tap, that makes a hazard rule hold is written to S at once; only the step's label waits for the answer.** Each part has a test:
  - It covers every way a change waits: a VERIFY from Algorithm 4, a change that joins a question already open (a VERIFY from a contact, or a fine state), and several changes in one gate output. A rule is judged over all waiting changes together, so two halves that each wait also show the W5.
  - The answer labels the change from S as it was before the change. Confirmed: the steps get the labels and done flags they would have had in order. Rejected: SKIPPED or OUT OF ORDER, and the W5 stays. No answer: the W5 stays, and the label goes on waiting.
  - Until the answer, S shows the live battery to everything else. Work inside is OUT OF ORDER (ATTEMPT) at once, and closing the cover asks for `hazard_clear`. A part inside touched or changed meanwhile withdraws the reassembly exception after the answer too, as INC-39 and INC-46 have it once the step is done.
  - An answer, by the VLM or a tap, that finds a part inside changed cannot say when: before the battery went in, or after it, over a live one with no contact seen. The warning wins, so such an answer also withdraws the reassembly exception (5.9.1; review R1 on #143). After the sequence above the W5 therefore stays, and closing the cover asks for `hazard_clear`. Unplugging the battery and plugging it in again earns the exception, and a screw seen going in before the battery is not affected. An answer about a part outside, such as a forgotten access step, leaves the exception as it is.
  - A tie over a change that starts a hazard is not asked about. The plan order breaks it at once, as it does after an answer (INC-35).
  - A question about the hazard's own fact, such as a cover asked about as a fine state while it is half lifted, kept the gate from reading that fact, so the W5 waited there too. The gate now goes on reading a fact that is asked about and has a safe value of a hazard rule in S. A clear reading that lasts `t_conf` settles that fact, with the gate's sources, and a later answer about it changes nothing. Mark done settles such a question in the same way, but only from a safe value in S to a dangerous one: Done on `pry_cover` while the cover is asked about shows the W5 at once, and if the battery is asked about too and unplugged in S, the W5 shows with Done on `plug_battery` (reviews R3 and R4 on #143). A fact at its dangerous value is still left alone, and no tap ends a hazard, so one ends only when the VLM confirms the change (invariant 5).
  - This replaces two special cases of INC-46. A reassembly step after the swap is now never UNDONE, also when an effect of a skipped access step is unseen: it is VERIFY, as Algorithm 4 has it, with the W5 on, so INC-44's wrong advice is gone in that case too. And an attempt past a done step may open its question again, as Algorithm 3 has it, since no question delays a hazard any more.
- **Consequences accepted, for the team to confirm:**
  - While the label waits, the gate leaves the battery alone, as it does any waiting change: a user who unplugs it again keeps the W5 until the open question is answered and the VLM has confirmed the battery unplugged.
  - A change that ends a hazard still waits for another open question after the VLM has confirmed it (review R2 on #143). The cover comes off while `screw_3` is unseen, so the W5 shows and a VERIFY about the screw is open; the user unplugs the battery and the VLM confirms it. `unplug_battery` is VERIFY because of the screw, so the W5 stays until that question is answered, by a tap if the VLM cannot. The gate does not read the battery meanwhile: if it is plugged in again, the late answer clears the W5 over a live battery until the gate has read the connector for `t_conf`. Applying the confirmed value at once would need the gate to go on reading the battery too, or it would hide the same replug.
  - A user who did everything in order, but whose screw was never seen going in, keeps the W5 after the VLM has confirmed the screw. It lasts until the VLM confirms the cover closed, or the battery is unplugged and plugged in again (review R1 on #143).
- **Answer:** Open. Implemented as above; the team has still to confirm it. INC-46's other open point, when an abandoned attempt's W6 ends, is not touched.
- **Final report:** Table 5.7's VERIFY row and Algorithm 4 say that a change that starts a hazard is applied at once and only its label waits; 5.5.2 and 5.8.4 say which waiting facts the gate goes on reading.

### Found in DATA-01, 2026-12-22

#### INC-51: Which bench sets are recorded, and which mistakes and hazards are staged

- **Report:** Table 3.2 plans "several takes of each deviation per laptop, plus clean runs", and names no sets and no counts. R-02 stages "the start of each mistake, not the damage"; R-08 keeps forced mistakes to a spare cover. Two situations the method must handle cannot be staged safely on a working laptop: "reaching inside before unplugging the battery" (Table 5.8, transposition as it starts), and the touch inside that brings the W5 back in reassembly (5.9.1).
- **Plan:** sets A to E and their sizes stand only in `docs/implementation-plan.md` Section 13, which counts "6 kinds in Table 5.8": the table has five kinds, with transposition in two rows. `DATA-01` (`docs/recording/protocol.md`) keeps those sets, stages one shot for each of the six rows, and leaves out both situations above, because a slip could short a live board. Early prying stands for transposition as it starts. The hazard *cover off, battery plugged* is staged with nothing near the inside. So no recording tests a warning raised by a touch inside a live laptop; only the synthetic tests in `core/` can.
- **Answer:** Open. Proposed as above; the three team members settle it when they approve the protocol. If the case must be measured, it needs a way without a live battery, such as a dead laptop, and its own entry here.
- **Final report:** The evaluation chapter names the sets and their sizes, and says that a touch inside with the battery plugged in was not staged and why.

#### INC-52: The same clips and photo sessions in training and in the test

- **Report:** 7.1.2, step 5: the data are split by device, stretch of video or near-duplicate group, "never by frame", and a leak guard removes training images close to a test image. 9.5 and 9.6 quote the part (0.929) and tool (0.810) scores on those tests; 9.6 already calls the metal pry tool score optimistic.
- **Found by `ML-01`:** the part and tool tests do hold frames of clips, and photos of sessions, that are also in training. The build scripts grouped photo sources by difference hash; images of one clip or session that differ a little, or that Roboflow had rotated and cropped, fell into different groups. Part test: at least 70 of 210 images (46 certain by file name, 24 probable). Tool test: at least 114 of 313 (91 certain, 23 probable). In the screw tests no clip or session was found on both sides, but devices were: the Dell cover and Lenovo tests show laptops that are also in training, in other stretches of the same video, as 7.1.2 allows, and 95 of the 200 WEEE test images show a PC of the same model and configuration as one in training. WEEE is split by recording, not by device. Counts: `data-manifests/*/README.md`.
- **Answer:** Open. `ML-01` keeps the splits, so the scores can be reproduced, and its tooling marks the leaked images. In a new dataset it rejects a group or an original image in two splits, near-duplicates across splits, and images named like video frames that are split as photos; it relies on the spec to group photos of one session. Proposed: `ML-02` scores each model on the full test and again without the leaked images, and the team decides which number to quote.
- **Final report:** 7.1.2 and Chapter 9 say that the part and tool tests held images from training clips and photo sessions, give both numbers, and say that the Dell cover score is for a laptop seen in training and the WEEE score is not for unseen devices.
