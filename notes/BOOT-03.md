# BOOT-03: Contracts v0 (C1 to C10) with fixtures

Status: done, waiting for review (all three humans must approve the pull request)
Owner: Claude Code session started from the coordinating session, supervised by KHa321Z
Pull request: draft "BOOT-03: contracts v0" (no GitHub issue existed to link)
Human hours spent: not recorded (planned: 12)

## What was built
- The ten contracts of `PLAN.md` Section 5 as JSON Schema 2020-12 (C5 as OpenAPI 3.1), plus `contracts/vocabulary.schema.json` for the closed lists they share. D3 (`docs/report/F26-151-D3.pdf`) is the authority, with D15 to D17 and `docs/report-deltas.md` winning where they name a departure.
- `config/anchor.default.json` (C3): every Table 6.3 setting under the report's name, with every gate setting hard-coded in `pyref/anchor_pyref/config.py` at pyref's value. `pyref/` is unchanged.
- Fixtures for every contract: valid documents, and 174 invalid cases. Each case is one JSON Patch on a valid fixture and names the place it must fail.
- `contracts/validate.py`: checks the schemas, the fixtures and the invalid cases, runs the rules JSON Schema cannot state, and checks that contracts agree with each other (C2 sources with C9 signals, C8 tools with C9 tool classes, C7 classes with C9, C1 tools and part classes with C8 and C9). It has pytest tests and runs in `.github/workflows/boot-contracts.yml`.

## How to run it
    pip install -r contracts/requirements.txt
    python contracts/validate.py             # all contracts; --only C5 for one
    pytest contracts/tests

## Results
None (no measurements). Validator: 258 checks pass, 0 fail; `pytest contracts/tests`: 15 pass (Python 3.12 locally; CI uses 3.11).

## Decisions
- `docs/decisions/ADR-BOOT-03-contract-conventions.md`
- `docs/decisions/ADR-BOOT-03-observations-sources.md`
- `docs/decisions/ADR-BOOT-03-configuration.md`
- `docs/decisions/ADR-BOOT-03-vlm-through-server.md` (confirms D10)
- `docs/decisions/ADR-BOOT-03-layout-frame.md`
- `docs/decisions/ADR-BOOT-03-widget-commands.md`
- `docs/decisions/ADR-BOOT-03-refit-rule.md`

## The four points of PLAN.md Section 5
1. **A step's hazard note.**
   - It is a W5 with `origin: step_note`. It is shown while the step is under way: from an allowed-start contact on the step's target, or from when the step is displayed for a tap-started step.
   - Its confidence is that contact's confidence, or 1 for a tap-started step. It passes `theta.W5` and is never a safety override.
   - It does not set the hazard screen state.
   - Whether it dims the other widgets is `core.step_note_dims_others`: the default `true` follows 6.6.1 literally, and we recommend `false`. See ADR-BOOT-03-widget-commands.
2. **Unknown frames.** `core.unknown_frame` is `ends_run` (the default; Algorithm 2 as written) or `pauses_run` (the candidate and its clear time are kept, and unknown frames add no time). See ADR-BOOT-03-configuration.
3. **"Every step before the cover refit is done".** This is a sequencer rule (CORE-04), not a graph precondition.
   - It is checked at a refit-cover attempt or change, over U, the undone earlier steps, and is typed as a deletion.
   - The graph keeps `pending_fixes: [none]` on `refit_cover`. See ADR-BOOT-03-refit-rule.
4. **Layout to millimetres.** Take x and y from 0 to 1 in the face frame (left to right, front to back), then multiply by `face_size_mm` from C2 registration.
   - `T_mat_from_face` places the face on the mat, and `T_world_from_mat` places the mat in the world.
   - Measured positions replace the layout once registration matches. See ADR-BOOT-03-layout-frame.

## Open questions
1. **Screw reading, D3 against D15.**
   - D3 reads screws from the detector's `screw` and `screw_hole` boxes (7.1.5.1, Table 7.3), while D15 reads crop change plus tool contact.
   - The contracts follow D15: no `detector` source, and `screw_hole` and the empty slots are landmark classes in C9.
   - The team needs to confirm D15 over D3. If not, add a `detector` source with a contract bump.
2. **A light-coloured cover.** D3 10.2 says the study laptops must include one, because the screw detector fails on light covers. D1 does not list this criterion yet.
3. **Part classes.**
   - C9 follows D3 Table 7.2, including `hdd` and `wifi_card`, and adds `battery_connector` (ML-03) for the hazard rule.
   - D18 proposes `sata_drive` in place of, or beside, `hdd`, and is still unconfirmed.
4. **Orientation.** Registration reads it (`registration.face` in C2), but none of the six signals does. Should `registration` be a seventh source?
5. **D10.** ADR-BOOT-03-vlm-through-server confirms it, but the confirmation stands only once all three humans approve the PR.
6. **Stray Scanner pose convention.** `contracts/recording.md` assumes `T_world_from_camera` in ARKit axes. REF-01 must confirm this on the HW-07 clip.
7. **Placeholder values chosen here**, to be set on the bench: `min_inliers` 4, `max_error` 6.0 px, `tau` 1.0, `vlm_cooldown` 5 s.
8. **pyref v0 values kept as starting values:** `h_touch` 0.015 m, `c_high` 0.6, `c_low` 0.3, `occ_share` 0.5, `touch_share` 0.3. Report Table 6.3 says "Bench" for all of them.
9. **Hazard-step dimming.** Should the W2 and W3 of the step that clears a hazard (unplugging the battery) be dimmed in the hazard state? The literal 6.6.1 rule dims them, and C10 follows it, but the S6 description in 4.8 shows them as the way out.

## Ambiguities found in D3
- **Screw state.** 5.4.2 and Table 6.2 still describe a three-way screw classifier, while 7.1.5.1 and Table 7.3 read slots from detector boxes. Table 5.12 still says outline or mask for screws, while the report deltas say rings.
- **VLM adapter.** 6.3 puts it in the app, against D10.
- **Step notes.** 5.9.1 and 6.6.1 step 6 together make a step's hazard note dim everything (point 1).
- **Unknown frames.** Table 5.15 leaves open whether an unknown frame ends or pauses a run (point 2).
- **The refit rule.** 5.2.3 does not say whether it is a precondition or a sequencer rule (point 3).
- **Orientation.** No signal is named for reading it.
- **Table 6.3** gives "Bench" for most values, so the starting values are pyref's or placeholders, each marked by `x-origin` in `config.schema.json`.

## Departures from the report or the plan
Added to `docs/report-deltas.md` as one entry:
- the C2 reading sources and the separate tap and VLM lines;
- the C6 header fields beyond Table 4.10 (`graph`, `config_hash`, `app`, `replay`) and the event types `step_shown` and `session_end`;
- the `core.*` options;
- `battery_connector` as a part class (from ML-03, beyond D3 Table 7.2).

## What the next task needs to know
- **Edit `vocabulary.schema.json` first** when adding a fact value, action type or label, and update `value_for_kind` with it. Every contract follows.
- **Fixtures are test inputs for other lanes.**
  - The C1 graph passes an Algorithm 1 simulation and suits CORE-02 and CORE-04.
  - The C2 stream suits CORE-03, the C6 log suits CORE-08, and the C10 snapshots suit CORE-06.
- **The C10 part-widget limit** is checked by `validate.py` against `widget_limit` in the default configuration. CORE-06 must apply the limit from whatever configuration is in use.
- **C5 `$ref`s** point to the JSON schemas by relative path. `validate.py` registers each local file under its `$id`, so nothing is fetched.
- **Weak spots.** C4 is prose with two schemas; REF-01 may refine it. C7's `output.format` names YOLO output layouts that ML-12 must confirm against the real exports.

## Human checks still needed
- All three humans review and approve the pull request (the PLAN acceptance).

## Follow-ups proposed
- **`ref.*` configuration keys** for pyref's change-check settings (`mat_size_mm` (594, 420) and `px_per_mm` 1.0 in `pyref/anchor_pyref/change_check.py`) and for slot region sizes. These are in code, not config. A REF task should move them.
- **SRV-05**, the part-localisation endpoint, goes into C5 when ML-11 passes. It is not in v0.
- **`make ci-boot`.** BOOT-02 should fold `boot-contracts.yml` into it and add `contracts/requirements.txt` to `make setup`.

## Record
- One ADR per non-obvious choice: seven, listed above.
- The four points answered: above.
- Open questions: above.
- Dependencies, all pinned in `contracts/requirements.txt`: jsonschema 4.26.0 (MIT), referencing 0.37.0 (MIT), PyYAML 6.0.3 (MIT), openapi-spec-validator 0.9.0 (Apache-2.0), pytest 8.4.2 (MIT).
