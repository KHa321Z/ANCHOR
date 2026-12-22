# CORE-06: Hazard rules, trigger policy and widget commands (report Sections 5.9 and 6.6.1, contract C10)

Status: done
Owner: Claude Code cloud session, supervised by KHa321Z
Pull request: #132; follow-up on the missing outputs: #137
Human hours spent: none recorded yet; the review is still to come (planned: 6)

## What was built
- `core/Sources/AnchorCore/Widgets/WidgetCommands.swift`: contract C10 as Swift types. `WidgetCommands` is one snapshot (t, seq, step, group, screen state, widgets); `WidgetCommand` carries id, class, origin, anchor, targets, face, confidence, override, `for_hazard`, dim reasons, `new` and one content per class. `dimmed` and `dismissible` are derived (only a W6 is dismissible, FR-11). `encoded()` writes sorted, pretty JSON. Reading refuses any word outside a closed list, any version but 0.1.x, and an `override` that disagrees with `confidence`.
- `core/Sources/AnchorCore/Hazards/HazardDisplay.swift`: the hazard rules as shown (5.9.1, 5.9.3). A rule is read from S every run with no VLM call; its status is clear, a warning (p = product of its facts' confidences, or an override when a fact is assumed), or the reassembly exception's reminder. It writes nothing, so a warning still ends only when the sequencer, on VLM evidence, ends the rule.
- The reassembly exception's two conditions that CORE-04 left (no inside step left; a touch inside withdraws it) are in the sequencer, the one writer, as a small hook: `Sequencer.withdrawnExceptions`, set by a gate contact on an inside slot or part and cleared when the rule's reassembly step is done, and three more tests in its private `excepted(_:)` (no withdrawal, no inside step left, no contact inside still live), now internal so the display can read it. So while the exception does not stand, closing the cover waits for `hazard_clear`. Kept first in the display alone, that let the W5 end with no question after a touch inside; a test now covers it.
- `core/Sources/AnchorCore/Widgets/TriggerPolicy.swift` and `TriggerProposals.swift`: the trigger policy of 6.6.1. Each `run(_:_:)` collects proposals (hazard rules, the step's own hazard note, sequencer W6s, the VLM answer, the current step's widgets, the pending list), keeps those at or above τ of their class from C3 (W5 0.10, W6 0.30, W1–W4 0.50; overrides pass), sorts them W5, W6, W3, W1, W2, W4, applies the limit (every W5 and hazard W1, one W6, at most `widget_limit` part-anchored widgets with one group's markers as one W1), sets the screen state and dim reasons, and marks what is new. Thresholds and the limit are read from `config/anchor.default.json` by name; the only literal is C10's 240-character text limit, marked `allow-literal`.
- Files of earlier tasks changed: `Sequencer/Sequencer.swift` (the stored set, its update on a contact and on completion: 11 lines), `Sequencer/SequencerRules.swift` (`excepted(_:)`: 7 lines), and `SequencerWriterTests.swift` (the new property's refused write: 1 line). Nothing else.
- 47 new tests in five files (and a shared support file): thresholds at, just below and just above each τ for every source of widgets; the priority order from four arrival orders; the part limit below, at and above it for three limits; the hazard display (only VLM evidence ends the warning; the exception, its withdrawal, a contact still live inside, and its return); the screens (step, stall, a recovery path starting with a done step, corrective, wrong tool, out of order, pending, step note with `core.step_note_dims_others` both ways, dimming); refused input; and C10 coding (fixtures round trip, closed lists equal the schema's, ten written snapshots byte for byte).
- `core/Tests/WidgetCommands/check_schema.py` and the lane workflow `.github/workflows/core-widget-schema.yml`: the ten snapshots the policy writes are validated against C10 with `contracts/validate.py`'s validator and cross-field checks, and against the C3 thresholds, after a self-test that each `invalid.yaml` case and each widget below its τ fails. Same pattern as CORE-08's C6 check.

## How to run it
```
make ci-core
python core/Tests/WidgetCommands/check_schema.py
```
`make ci-core` needs Swift 6.1.2 (the CI image `swift:6.1.2-noble`); the script needs `make setup-boot`. After a deliberate change to the policy's output, `ANCHOR_WRITE_WIDGET_FILES=1 swift test --package-path core` rewrites the snapshots; review the diff.

## Results
None: the task produces no metrics. On Swift 6.1.2 for Linux (x86_64), `swift test --package-path core` executes 222 tests with 0 failures on the branch rebased onto `main` after CORE-07 (#131) (175 on `main`, 47 new), and `swift format lint --strict` is clean. `check_schema.py` passes all ten snapshots and its self-test, and fails a snapshot with a W1 below τ, with widgets out of priority order, or with a malformed id. Making the sequencer ignore a withdrawn exception made three hazard tests fail. Each review round 1 fix (R1, R3, R4) has a test that failed before it. Merged with #130 (CORE-05) and #131 (CORE-07) at their heads of 2026-12-17, the core tests build and pass (250 tests, at the round 1 fixes before the rebase). `make ci-boot` passes 279 tests. `scripts/check_pr.py` on the branch: no errors once this note is added.

## Decisions
No ADR. The readings where Sections 5.9 and 6.6.1 are open are in the register as INC-39 (open, defaults proposed here).

## Departures from the report or the plan
- INC-39 (new, open): the reassembly exception's three conditions kept by the sequencer (extending INC-35, which counted the done label alone), when they are checked and what a touch inside is; a rule's p with an assumed fact; hazard W1s past the limit; which W6 stays; the step note's p and lifetime; a W6's p and its fix before a recovery path exists; the current step and its widgets' p; the reminder and pending W4s; fixed wording. None has a configuration option, since each would need a C3 key.
- INC-10 (existing): `core.step_note_dims_others` is honoured, and tested with both values. INC-15's hazard-state dimming is literal: the step's own widgets dim too.
- Size: about 820 lines of source without comments, past the 600 of AGENTS Section 4. Kept as one pull request because the done-when needs the policy's output checked against C10; a split would have been C10 types and the hazard display first, the policy second.

## What the next task needs to know
- **Using it.** `var policy = try TriggerPolicy(graph: g, settings: try JSONDecoder().decode(TriggerPolicy.Settings.self, from: configData), motionAssets: manifestMotionAssets)`; then each frame, after the sequencer has taken the frame's input, `let commands = try policy.run(sequencer, events)`. `Events` holds t (non-decreasing), the sequencer's `Report`s since the last run (all of them, in order: the hazard display and the step note follow them), the standing VLM answer's widgets (pass them every run while they stand; the policy keeps none), the recovery planner's fixes by warning id, the first stall, registration trust and the facts not visible. Every motion kind a W2 step uses needs a C8 asset, or the initializer throws `unmappedMotion`.
- **Ids.** Stable across runs, so the renderer updates in place: `hazard.<rule>`, `hazard.<rule>.W1`, `hazard.<rule>.reminder`, `<step>.note`, `<step>.W3`, `<step>.W2`, `group<g>.W1`, `group<g>.W4`, `warning.<sequencer warning id>` (and `.W3` for a wrong tool), `vlm.<answer>.<index>`, `pending.W4`. `new` is true for an id not in the last run, and for the stall's repeats.
- **CORE-05.** Pass the planned path for a W6 in `Events.fixes[warning.id]`. Without it, the card shows the sequencer's recovery path, the refit's missing steps, or the steps that would make U hold.
- **CORE-07.** Pass `firstStall` on the run after the first stall of a step; VLM answers come in as `Proposal`s already checked against the allowed lists.
- **CORE-09.** `WidgetCommands` is what the renderer receives; `encoded()` is for logs and files. The byte-for-byte snapshot test uses swift-corelibs-foundation's JSON formatting, which CI runs; Darwin's Foundation may space or wrap differently.
- **The sequencer's exception (INC-39).** CORE-05 and CORE-07 edit the sequencer too: the hook is the stored `withdrawnExceptions`, three lines in `receive(_:)` after the live contacts are updated, three in `complete(_:_:)`, and `excepted(_:)` in `SequencerRules.swift`. A conflict there should keep all three.
- **Issue #128.** The W6 ids in C10 output (`warning.<id>`) are stable and unique and exist for a W6 with no track (a finished change), so a C2 `dismiss_warning` naming a W6 by id maps straight onto the sequencer's warning id. That makes #128 easier. A VLM W6 (`vlm.<answer>.<index>`) has no sequencer warning behind it, so dismissing one by id would need the caller to stop passing that answer.

## Human checks still needed
None: the task needs no hardware.

## Follow-ups proposed
- BOOT: fold `core-widget-schema.yml` into `ci.yml` as `make check-widget-schema`, beside `check-log-schema` (ruff check, ruff format --check and the script on `core/Tests/WidgetCommands`).
- Wording: the W6 and pending templates in `WidgetText` are placeholders in English; a review of the texts with the people who write the step texts.

## Record
-

## Follow-up: the outputs that never reached the screen
`notes/CORE-09.md`, defect 1. Branch `task/CORE-06-missing-outputs`; that note's defect 1 is now open for the pause only.

- **Added:** `TriggerPolicy.Events.moveCamera`, `.askTap` (the scheduler's questions) and `.secondStall`, each passed once, on the run after the event; the policy keeps them until they are over (INC-43). `ReplaySession` passes all three.
- **Shown:** W4 reminders with the ids `question.<question id>.camera`, `question.<question id>.tap` and `<step>.check`. No contract or configuration change.
- **For IOS-12.** Pass `secondStall` only if no progress came between the stall and the run: `ReplaySession.apply` drops it at progress. The tap card gives text only; the fact and values for `Sequencer.tap(.confirmValue(_:_:))` come from the scheduler's `awaitingTap`.
- **Not shown:** `RecoveryPlanner.Fix.pause`. The report names no widget, text or end for it: a decision for the team (INC-43).
- **Seen, not fixed (read in the code, not reproduced):** `checkDamage` and `rightTool` share the pause's branch in the replay. The policy builds both from the warning itself, but not quite as the planner does. The W6 names only the step's target to check, where the planner adds the other facts the step changes, such as the part a released clip holds. The W3 picks its step by another rule, and none is shown when the right tool is the hand.
- **Known limit.** Showing the camera a screw a tap marked out does not shorten the second stall's list: the gate confirms no value that is already observed. Only the VLM's answer does.
- **For CORE-04 (not fixed).** With registration lost, every fact is unseen, so a hand on the cover at the refit raises a VERIFY about `pending_fixes` alone, a record no camera can read. The policy shows no request for it, but the question still goes to the VLM and stays open.
- **Results:** `make ci-core` on Swift 6.1.2, Linux x86_64: 304 tests, 15 new, 0 failures. Each code fix of review round 1 (R1 A and B, R3, R4) has a test that failed before it. With the old `ReplaySession`, the three new replay tests fail; with the policy's new proposals taken out, the tests of each output fail too. The committed replay outputs are unchanged: none of those sessions reaches these events. Three new snapshots in `core/Tests/WidgetCommands` put the new widgets through the C10 check.
