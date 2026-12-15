# CORE-03: Gate (report Algorithm 2, Section 5.5)

Status: done
Owner: Claude Code cloud session, supervised by KHa321Z
Pull request: #120
Human hours spent: none recorded yet; the review is still to come (planned: 6)

## What was built
- `core/Sources/AnchorCore/Gate/`: the gate of report 5.5 and Algorithm 2 as a value type, `Gate`. Each call to `step` takes one frame, the state S (read only) and the facts waiting for the VLM, and returns Δ (changes), Γ (confirmations), E (contacts), Unk and the ambiguous facts.
- Readings: two thresholds (`c_high`, `c_low`), the hidden share (`occ_share`), runs measured in seconds against `t_conf`, each change or confirmation sent once, with the average score as its confidence and the C9 sources behind it (for C6 `state_entry.sources`). A screw head agrees with a recorded `loosened` (5.5.2, D20).
- `core.unknown_frame` (INC-11): `ends_run` and `pauses_run` are both implemented and tested.
- Two named options for readings where the report disagrees with itself or is silent (INC-33), each with both readings tested: `unobserved_agreement` (default `ends_run`: a head read in a slot whose `loosened` is only assumed or inferred sends nothing; `sends_change` is Algorithm 2's `=`) and `contact_onset` (default `restarts_on_absence`: an absence before a contact is sent restarts `min_time`; `keeps_start` is `pyref` v0). Both are optional keys under `core` in C3 0.1.1, with the defaults written into `config/anchor.default.json`; a 0.1.0 file without them gets the defaults.
- C3 patch 0.1.0 to 0.1.1 (review round 2, R6): the two keys in `contracts/config.schema.json`, the defaults in `config/anchor.default.json`, a valid fixture with the other values (`contracts/fixtures/config/valid/gate-options-alternatives.json`) and two invalid cases.
- Skipped frames reuse the last processed frame's registration, readings and contacts while time advances (5.5.1). Untrusted registration makes every fact in S unknown and ends every run (invariant 10). Contacts: below `h_touch`, tip in the region or hand mask over `touch_share`, for `min_time`; sent once; ended after `t_conf` of absence; a known tool only if its class stayed at or above `c_high`.
- Inputs decode from C2 frame lines, with C2's ranges checked (typed `Gate.InputError`). Settings decode from `config/anchor.default.json` by the report's names (typed `Gate.SettingsError`). No clock, randomness, I/O or threshold literal in the logic.
- 33 gate tests in `core/Tests/AnchorCoreTests/Gate*.swift`: table-driven synthetic traces for flicker, occlusion, slow change and skipped frames, plus contacts, the C2 fixtures and the settings.

## How to run it
```
make ci-core
```
or `swift test --package-path core` and `swift format lint --strict --recursive core/Sources core/Tests`, with Swift 6.1.2 (the CI image `swift:6.1.2-noble`).

## Results
None: the task produces no metrics. On Swift 6.1.2 for Linux (x86_64), after review round 2, `swift test --package-path core` passes 34 tests (33 gate, 1 existing) with 0 failures, and `swift format lint --strict` is clean. After the C3 patch, `contracts/validate.py` passes all its checks, and the BOOT tests (`scripts/tests`, `contracts/tests`) and the server tests (`server/tests`) pass; the server starts and reports C3 0.1.1 in `/health`. Six mutations of the gate (unread facts not interrupting runs, `c_high` made strict, pauses banking no time, a tool's class change ignored, and each of the two new options swapped) each made at least one test fail.

## Decisions
No ADR. The readings where Algorithm 2 is silent are in the register as INC-33 (open, defaults proposed here).

## Departures from the report or the plan
- INC-33 (new, open): a fact not read in a processed frame, or a waiting fact whose run has not been sent, has its run interrupted (ended or paused per `core.unknown_frame`) and is not added to Unk; untrusted registration ends runs under both options; a head read in a slot whose `loosened` is only assumed or inferred sends nothing by default, against Algorithm 2's `=` (`core.unobserved_agreement`); an absence before a contact is sent restarts `min_time` by default, against `pyref` v0 (`core.contact_onset`); two frames with the same time are both read, the second adding score but no time; a tool whose class changes is an unknown tool; "reported once as ambiguous" means once until the fact reads clear again.
- INC-11 (existing, open): both options, default `ends_run` from the configuration.
- C3 0.1.1: two optional keys under `core` (above). A compatible patch under ADR-BOOT-03, in this pull request with the CORE lane owner's approval (`scope-approved`), as `AGENTS.md` Section 5 allows. The config file's hash changes with it.
- `tau_ssim` is not read by the gate. The SSIM check runs in perception (tier A), which writes `processed` into each C2 frame; Algorithm 2's first lines are that check.

## What the next task needs to know
- **Using it (CORE-04).** `var gate = Gate(settings: try JSONDecoder().decode(Gate.Settings.self, from: configData))`, then `let out = try gate.step(frame, state: s, waiting: w)` once per frame, with frame times that never go back. The sequencer must apply each change (update S, or mark the fact waiting) before the next `step`. That is what keeps a change from being sent twice (5.5.2).
- **Overlap with CORE-01 (#121), for whoever merges second.** The gate keeps its own small types, nested in `Gate` so no name clashes; CORE-03's only top-level name is `Gate`. `Gate.FactID` and `Gate.Value` are C2's strings. CORE-04 maps S onto `[Gate.FactID: Gate.Recorded]` with `value.rawValue`, and maps a change's value back with `FactValue(rawValue:)`. `Gate.Known` is the state's `known` (observed, assumed, inferred; report 5.2.1). CORE-01's `Fact.Known` is a different thing: how a graph fact's starting value is known, without `inferred`. So the two are not merged. CORE-04, which owns the state, may later replace `Gate.Known` with its own type. Checked on 2026-12-15: this branch merged with #121's head builds, passes all 48 tests and lints clean.
- **Unk.** In a trusted frame it holds the waiting facts and the read facts whose reading is unknown. A fact that perception did not read at all is not in it, as in Algorithm 2. In an untrusted frame, or before any frame has been processed, it holds every fact in S. It is sorted.
- **Contacts** carry the tracker's `track`, so a W6 can be dismissed by track (C2 `dismiss_warning`). The gate does not report when a contact ends.
- **Not here.** The SSIM change check (perception) and C2's header, tap and VLM lines (`CORE-09` reads those; taps go to the sequencer directly).
- **Differences from `pyref` v0's gate** (`pyref/anchor_pyref/gate.py`, REF lane, not changed here). `pyref` behaves as `unobserved_agreement` = `sends_change` and `contact_onset` = `keeps_start`, the alternatives to `core/`'s defaults. It does not interrupt an unsent run of a waiting or unread fact. It does not restart the ambiguous count on an untrusted frame. It ignores a tool's change of class. It has no `pauses_run`. It takes its thresholds from a dataclass, not from `config/`. A parity test between the two would fail on these cases.
- **Size.** Before review round 1: 471 lines of source code (651 with doc comments) and 466 of tests. Round 1 added about 50 lines of source and 90 of tests. No split is proposed: the gate is one algorithm. If the owner wants a smaller review, the C2 decoding (the `Decodable` parts of `GateInput.swift` and `GateContractTests.swift`, about 200 lines) could move to its own pull request.

## Human checks still needed
None: the task has no Needs tags.

## Follow-ups proposed
- Confirm or change the INC-33 defaults and the INC-11 default (`ends_run`) after the bench recordings (`INT-02`).
- In CORE-04, decide whether the state's own type for `known` replaces `Gate.Known`. Do not use CORE-01's `Fact.Known`, which has no `inferred`.
- REF lane: bring `pyref`'s gate in line with INC-33 once it is answered, or record the differences above as accepted.
- Once CORE-01 (#121) is on `main`: replace the strings in `Gate.Vocabulary` with `FactValue.present.rawValue` and `FactValue.loosened.rawValue`, so that renaming a value is caught by the compiler. This pull request does not depend on #121, so it keeps the strings for now.

## Record
- (The task's Record column is empty.)
