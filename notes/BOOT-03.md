# BOOT-03: Contracts v0 (C1 to C10) with fixtures

Status: done, waiting for review (an agentic review under REVIEW.md, then all three humans approve)
Owner: Claude Code session started from the coordinating session, supervised by KHa321Z
Pull request: #10 (no GitHub issue existed to link)
Human hours spent: not recorded (planned: 12)

## What was built
- **Contracts.** The ten contracts of `PLAN.md` Section 5, as JSON Schema 2020-12 (C5 as OpenAPI 3.1), plus `contracts/vocabulary.schema.json` for the closed lists they share.
  - D3 (`docs/report/F26-151-D3.pdf`) is the authority (D19). Where D20 or the register of inconsistencies in `docs/report-deltas.md` answers a point, the contracts follow it and cite its `INC-nn`.
- **Configuration.** `config/anchor.default.json` (C3) holds every Table 6.3 setting under the report's name.
  - Every gate setting hard-coded in `pyref/anchor_pyref/config.py` is there at pyref's value. `pyref/` is unchanged.
  - `ml.deploy_thresholds` holds report 7.1.3's per-class values.
- **Fixtures.** Every contract has valid documents and a list of invalid cases. Each invalid case is one JSON Patch on a valid fixture and names the place it must fail.
- **Validator.** `contracts/validate.py` checks the schemas, the fixtures and the invalid cases. It also runs the rules JSON Schema cannot state, and checks that contracts agree:
  - C2 sources, and C2's source-to-kind rules, with C9 signals;
  - C6 fixture sources with C9's map, through the C1 fixture's fact kinds;
  - C8 tools with C9 tool classes;
  - C7 classes and C3 thresholds with C9 (the screw and tool thresholds cover every class);
  - C1 tools and part classes with C8 and C9;
  - C10 fixtures with the C1 fixture graph (steps, groups, widgets, tools, hazard texts);
  - C9's class-name rule with every fact value;
  - each schema's `schema_version` with its own `x-version`.
- **Tests and CI.** pytest tests in `contracts/tests`, one of which runs the whole validator. They run in `make ci-boot`, inside the required `ci` job. The Makefile change: `LINT_boot` and `TESTS_boot` include `contracts`, and a new `REQS_boot` makes `setup-boot` install `contracts/requirements.txt`. Lane activity uses the first tests folder.

## How to run it
    make setup-boot
    python contracts/validate.py             # all contracts; --only C5 for one
    make ci-boot                             # ruff, then pytest for scripts/ and contracts/

## Results
None: this task measures nothing. The validator and test results are in the pull request.

## Decisions
- `docs/decisions/ADR-BOOT-03-contract-conventions.md`
- `docs/decisions/ADR-BOOT-03-observations-sources.md`: sources, and the screw reading of D20
- `docs/decisions/ADR-BOOT-03-configuration.md`: INC-10, INC-11, INC-14 as corrected by INC-28, `ml.*`
- `docs/decisions/ADR-BOOT-03-layout-frame.md`
- `docs/decisions/ADR-BOOT-03-widget-commands.md`: INC-10, INC-15
- `docs/decisions/ADR-BOOT-03-refit-rule.md`: INC-12

A first draft had an ADR routing VLM calls through the server (D10). D10 was rejected on 2026-12-08 (INC-06), so that ADR and C5's VLM route were removed.

## How the 8 December decisions are applied
- **INC-06 (D10 rejected).** C5 covers the server only: graphs, builds, resources, outlines, configuration and health.
  - The app calls the hosted VLM directly, and the server calls it only to build graphs.
  - C6's `vlm` object records each in-session call: reason, provider, model, prompt version, latency, outcome, what was sent, results per value, the mistake kind and token use. It never holds the key.
  - C3 `vlm.in_session` names the provider, never a key. The app's VLM key, and its copy of the server key, are entered on the phone and kept in the Keychain (AGENTS.md Section 10).
- **D20 and INC-02, screws.**
  - A screw slot's C2 reading scores `present` and `absent` only, and names `detector` or `crop` as its source.
  - A covered slot is scores of 0 with a high `hidden` share. There is no `covered` value or class.
  - `loosened` is never scored by the camera. Only the user's tap sets it, and only on a captive screw. That is a `confirm_value` tap with `kind: fastener` and `captive: true`, or the `mark_done` of a `loosen_captive_fastener` step (report 5.6.4). A C2 VLM line, a C6 VLM result and a C6 state with any source but `tap` cannot carry it.
  - C9 has no screw-state classes. Its class-name rule rejects state words, `covered` and `loosened` included.
  - D20's visible fraction is written as `hidden` = 1 − visible, one field for every reading, so `occ_share` and pyref's gate apply unchanged.
- **INC-01, the screw route.** The schema allows either source, and C9 describes both routes. C9 does not fix whether the screw detector runs once per face or on changed frames.
- **INC-04, part classes.** C9 follows D3 Table 7.2. `battery_connector` is marked `provisional: true`, and nothing depends on it. In C1, every connector fact carries a required `hazard_role` (`battery_connector` or `none`). The validator checks the graph has exactly one battery connector, that the standard hazard rule is on it, and that every inside step except its unplug and plug requires it unplugged. `part_class` is only a detection hint.
- **INC-23.** The camera no longer scores the cover's `released`, matching that agreed departure.
- **INC-10 to INC-15.** The defaults are kept, and each ADR cites its ID. INC-14 named τ and θ the wrong way round. INC-28, a new dated entry, corrects the naming: `tau` holds the class thresholds τ_c and `theta` the matching share θ. INC-13: the `change` signal no longer reads orientation; registration does.

## Review round 1
The answers to R1 to R17 are in the author response on #10. In short:
- the τ and θ names are swapped back to the report's, with INC-28;
- the battery connector is marked in the graph, not by a detector class;
- each contract has its own version, under a written evolution rule;
- an invalid case passes only for an error at or inside its named place.

## The four points of PLAN.md Section 5
1. **A step's hazard note (INC-10).** It is a W5 with `origin: step_note`.
   - Its confidence is that of the contact that started the step, or 1 for a tap-started step. It passes `tau.W5`, is never an override, and does not set the hazard screen state.
   - Whether it dims the other widgets is `core.step_note_dims_others`: the default `true` follows 6.6.1 literally, and we recommend `false`.
2. **Unknown frames (INC-11).** `core.unknown_frame` is `ends_run` (the default) or `pauses_run`.
3. **The refit rule (INC-12).** It is a sequencer rule (CORE-04), typed as a deletion. The graph keeps `pending_fixes: [none]` on `refit_cover`.
4. **Layout to millimetres.** The face frame runs left to right and front to back, scaled by `face_size_mm` from C2 registration, then `T_mat_from_face` and `T_world_from_mat`. Measured positions replace the layout once registration matches.

## Open questions
- **INC-01**, the screw route, decided by experiment. Whichever route wins, its task records which source names stay in use.
- **INC-13**, orientation. Registration reads it (`registration.face`), and no C9 signal reads it. Should `registration` become a source?
- **INC-15.** Should the W2 and W3 of the step that clears a hazard stay lit in S6?
- **Stray Scanner pose convention.** `contracts/recording.md` assumes `T_world_from_camera` in ARKit axes. REF-01 must confirm this on the HW-07 clip.
- **Where the in-app VLM request format lives.** C5's VlmRequest and VlmAnswer (allowed lists, crops or frame per reason, conditional fields) were removed with the server route. The format now belongs to the VLM-01 and IOS-12 revisions that INC-06 lists. Use C6's `vlm` object and C2's `vlm` line as the record of what a call returns.

## Departures from the report or the plan
Appended to `docs/report-deltas.md` as one section:
- the C2 sources and the D20 screw reading;
- the C6 header fields and event types beyond Table 4.10, and the VLM call record;
- the `core.*` options;
- `ml.deploy_thresholds`;
- the provisional `battery_connector`.

## What the next task needs to know
- **Edit `vocabulary.schema.json` first** when adding a fact value, action type or label, and update `value_for_kind` with it. Every contract follows.
- **Fixtures are test inputs for other lanes.**
  - The C1 graph passes an Algorithm 1 simulation.
  - The C2 stream has screw readings from both routes, including a covered slot.
  - The C6 log suits CORE-08, and the C10 snapshots suit CORE-06.
- **The C10 part-widget limit** is checked by `validate.py` against `widget_limit` in the default configuration. CORE-06 must apply the limit from whatever configuration is in use.
- **`ml.deploy_thresholds.part` is empty.** Report 7.1.3 does not list the part detector's values. ML-03 or ML-07 must fill it before the part detector runs.
- **Weak spots.** C4 is prose with two schemas, and REF-01 may refine it. C7's `output.format` names YOLO output layouts that ML-12 must confirm against the real exports.

## Human checks still needed
- The agentic review under REVIEW.md, then approval by all three humans.

## Follow-ups proposed
- **`ref.*` configuration keys** for pyref's change-check settings: `mat_size_mm` (594, 420) and `px_per_mm` 1.0 in `pyref/anchor_pyref/change_check.py`, and slot region sizes.
- **SRV-05**, the part-localisation endpoint, goes into C5 if ML-11 passes (INC-19).

## Record
- **ADRs:** six, listed above.
- **The four points:** answered above.
- **Open questions:** listed above.
- **Dependencies,** pinned in `contracts/requirements.txt`: jsonschema 4.26.0 (MIT), referencing 0.37.0 (MIT), PyYAML 6.0.3 (MIT) and openapi-spec-validator 0.9.0 (Apache-2.0). pytest and ruff come from `requirements-dev.txt` (BOOT-02).
