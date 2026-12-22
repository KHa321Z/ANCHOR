# CORE-04: Sequencer, state and labels, including dismissal of a W6 (report Section 5.6, FR-11)

Status: done
Owner: Claude Code cloud session, supervised by KHa321Z
Pull request: #127; follow-up fixes in #135; dismissal by ID in #136; attempts and the phase (INC-46) in #142
Human hours spent: none recorded yet; the review is still to come (planned: 10)

## What was built
- `core/Sources/AnchorCore/Sequencer/`: the sequencer of report 5.6 as a value type, `Sequencer`. It keeps S (value, `known`, confidence, sources per fact), the done flags with their labels, Next and the phase, the pending list and `pending fixes`, the recovery path, held facts, open questions, W6 warnings and dismissals.
- Inputs: `receive(_: Gate.Output)` runs Γ, then Algorithm 3 on E, then Algorithm 4 on Δ; `tap(_:)` (Mark done, a tapped value, dismiss by track); `answer(_:)` (a VLM answer about one fact); `follow(_:)` (a recovery path from CORE-05); `deferFix(restoring:)`. Each returns a `Report`: outcomes in order, new questions, the steps marked done, warnings raised, cleared and disputed, and the facts of S written.
- All ten labels with Table 5.7's actions; questions with Table 5.9's `verify`, `hazard_clear` and `fine_state`; hazard clearance only on VLM evidence, never on a tap or an inferred value (5.9.1, invariant 5): a change not confirmed by the VLM that moves a rule's own part out of its values, such as the battery connector to `unplugged`, always waits for a `hazard_clear` answer, whether or not the rule holds yet; the refit rule typed as a deletion (INC-12); the cover's in-between value (5.2.2); dismissal of a W6 until its contact ends, and only while it lasts (5.6.5, FR-11).
- One writer by access control: every part of the record is `private(set)` in `Sequencer.swift`, S's entries are `fileprivate(set)`, and the decision code in `SequencerRules.swift` only reads. `SequencerWriterTests` type-checks 22 writes against the built module with `@testable import` and requires each to be refused as inaccessible or as a constant. A `Mirror` check fails when a stored property has no refused write listed, and a source check keeps every mutating member of `Sequencer.swift` one of the five inputs or private.
- The gate (CORE-03) now reports a sent contact once when it ends (`Gate.Output.endedContacts`), which dismissal needs. `Gate.Known` gains `CaseIterable`.
- 46 new tests: one scripted scenario per label (`SequencerLabelTests`, with a table that fails if a label has none), questions and hazards, dismissal (one test drives the real gate end to end), the record and inputs, the writer test, and one gate test.

- Follow-up (INC-41): a step marked done (EXPECTED, RECOVERY STEP, SKIPPED or OUT OF ORDER) clears the done flag of each later step it reverses, in any phase, and the planner's search does the same; SKIPPED leaves the cover refit, and the steps after it, off the pending list. The two defects were found in CORE-05 and reproduced in CORE-09.
- Follow-up (issue #128, INC-42): a tap can dismiss one W6 by its C10 widget `id` (`Tap.dismissWidget`), which reaches a W6 for a finished change. C2 0.2.0 gives `dismiss_warning` the field `warning`; `anchor-replay` reads it. C6 needed no change: a `warning_disputed` line has no track.
- Follow-up (INC-46, answering INC-45 and INC-44): an attempt is put down to the first step at the region not done yet, and its W6 ends as done only if the step is done after the warning. Once the swap is over, a reassembly step is not UNDONE while an access step is still skipped, and the battery rule's reassembly exception accepts `plug_battery` as SKIPPED if only access steps were left at that moment. A step inside done OUT OF ORDER, or an OFF GRAPH change inside, withdraws the exception, whatever the plug's label (review R1 on #142), and an attempt past a done step opens no question that could delay a hazard (R2).

## How to run it
```
make ci-core
```
or `swift test --package-path core` and `swift format lint --strict --recursive core/Sources core/Tests`, with Swift 6.1.2 (the CI image `swift:6.1.2-noble`).

## Results
None: the task produces no metrics. On Swift 6.1.2 for Linux (x86_64), `swift test --package-path core` executes 96 tests with 0 failures (50 before, 46 new), and `swift format lint --strict` is clean. `make ci-boot` passes 279 tests. Six mutations of the sequencer (no hazard parking, no dismissal suppression, no refit rule, no inferred or unseen check in Algorithm 3, no tie VERIFY, a tap allowed to answer `hazard_clear`) each made tests fail, and opening the setter of `warnings` or of S's entries made the writer test fail. In review round 1, a stored property added without a listed write, and a mutating member made internal, each made the writer tests fail, and the tests for R1 to R3 and R5 failed before their fixes.

Follow-up: `make ci-core` executes 289 tests with 0 failures (280 before, 9 new), and `make ci-boot` passes 279. Eight of the new tests failed before their fixes, one of them for R1 of review round 1 on #135 (the refit already done when a later step is skipped); the ninth guards normal progress, where no flag may be cleared. One existing test changed: `testADeletionPathPutsBackWhatItChangedUnderEachReading` asserted that, under `left_as_is`, the cover may go back over an unplugged battery, which is the first defect.

Dismissal by ID: Swift was not available where it was written, so its test results are those of the `ci-core` job on #136. The first commit holds only the contract and the replay test, which fails there. `make ci-boot` passes 279 tests.

Attempts and phase (INC-46), Swift 6.1.2 on Linux x86_64: `make ci-core` executes 338 tests with 0 failures (325 before, 13 new) and the format lint is clean; `make ci-boot` passes 279. On main's sources, six of the first ten new tests and the two extended scenarios fail; the other four guard what must not change. The two tests for review round 1 on #142 and the one for round 2 failed before their fixes; R1's also failed for a plug done as EXPECTED or RECOVERY STEP. Three mutations each made a test fail: the exception given to any SKIPPED plug, the exception given with a swap step left, and VERIFY kept for an unseen skipped step. One existing test changed: `testAScrewBeforeTheCoverUnderEachReading` expected the path of the screw's removal, `plug_battery`, `refit_cover`, `refit_screw_1`; the attempt is now the refit, so the path ends at `refit_cover`.

## Decisions
No ADR. The readings where Section 5.6 is open are in the register as INC-35 (open, defaults proposed here).

## Departures from the report or the plan
- INC-35 (new, open): confirmed answers are labelled like observed changes, a settled tie goes by plan order, rejections hold only a value the gate sent, the hazard check over changes that arrive together and over inferred effects, the reassembly exception counted from the done label, WRONG EXECUTION needing a step at the region, W6 lifetimes and dismissal by track, the inferred confidence, and Mark done. None has a configuration option, since each would need a C3 key. Review round 1 fixed three of its readings: no tap can keep the battery hazard from starting or end it (R1); a dismissal tapped after its contact has ended holds nothing back (R2); a step whose hazard-ending effect waits for the VLM is done only when the VLM confirms it (R3). The unmapped-tool reading was replaced: the sequencer now refuses such a graph (R5).
- INC-41 (new, open): what a step that reverses a later one undoes, beyond 5.6.3's current phase, and what SKIPPED leaves waiting. It answers the two `CORE-04` points of INC-38.
- INC-42 (new, open): dismissal by ID, what keeps a finished change's W6 away, and C2 0.2. It answers INC-35's point that C2 cannot dismiss such a W6.
- INC-12 (existing): implemented as ADR-BOOT-03-refit-rule says. The attempt names the missing steps; once the cover is closed anyway, the attempt's warning gives way to the OUT OF ORDER one, which still names them.

## What the next task needs to know
- **Using it.** `var seq = try Sequencer(graph: g, settings: try JSONDecoder().decode(Sequencer.Settings.self, from: configData), toolClasses: manifestToolClasses)`. The tool map has no default: every tool a step names must map to a detector class, or the initializer throws `InputError.unmappedTool`. Each frame: `let out = try gate.step(frame, state: seq.gateState, waiting: seq.gateWaiting)`, then `try seq.receive(out)`. Taps and answers go to `tap(_:)` and `answer(_:)` as they come. Input naming a fact, value or step the graph lacks is refused whole (`Sequencer.InputError`) before anything is written.
- **CORE-02.** The sequencer refuses a graph whose `validated` is false, but on `main` that is the document's claim. When the validator lands, the initializer should take its validated graph type instead.
- **CORE-05.** OUT OF ORDER ATTEMPT outcomes and warnings carry U (`unmet`) and the refit rule's `missing`; pass the planned path back with `follow(Recovery(path:restores:))`, and its next step is labelled RECOVERY STEP. OFF GRAPH outcomes carry the facts; asking the VLM to type them (Table 5.9 `off_graph`) is CORE-05's. A fix that can wait goes on the pending list with `deferFix(restoring:)`.
- **CORE-06.** The sequencer keeps W6 warnings only. W5 comes from the hazard rules over `state`; a dismissal never touches S, so a rule that holds keeps holding. The reassembly exception's other two conditions (no inside step left; a touch inside brings the W5 back) are CORE-06's.
- **CORE-07.** `questions` lists the open questions, with `asked` (fact to values) and `reason`. Unsettled answers leave the facts waiting: asking again, the cooldown and the escalation to a tap (5.8.4) are CORE-07's. A tapped value answers a `verify` or `fine_state` question; it is ignored for `hazard_clear`.
- **CORE-08 and CORE-09.** `Report` has what C6 needs (labels, mistakes, warnings raised and disputed, the facts written; `state[fact]` gives each entry). C2's tap and `vlm` lines are not decoded here.
- **Known type.** S uses `Gate.Known` (observed, assumed, inferred), not CORE-01's `Fact.Known`, which has no `inferred`.
- **Done flags.** A step is labelled at once, but marked done only when its effects are written. When an unseen effect would end a hazard it waits for a `hazard_clear` answer, and the step stays undone until the VLM confirms; rejected, Next asks for it again. `Report.completed` lists the steps marked done by each input.
- **Weak spots.** Mark done goes through Algorithm 4 like any change, so with two identical steps it asks the VLM. A rejected answer to a question about an inferred precondition keeps S, as Table 5.7 says, so the inferred value stays.
- **Reversed later steps (INC-41).** The labels are the report's; only the flags change. Taking the SSD screw out again after the battery is plugged in (OUT OF ORDER) leaves a step inside, so the reassembly exception ends, the battery hazard shows again, and closing the cover then waits for a `hazard_clear` answer. OFF GRAPH names no step, so it clears no flag.
- **Dismissal by ID (INC-42).** The app sends back the W6's C10 `id` unchanged, as C2 `warning`. `Warning.widgetID` must stay equal to the id the trigger policy writes (`warning.<id>`); `SequencerDismissalTests` takes the id from the policy's output, so a difference fails there. An id that names no standing warning is ignored and logs nothing. IDs are numbered as a session runs, so a recorded tap may name another warning, or none, if the stream is replayed with another graph or configuration. A W6 from a VLM answer (`vlm.<answer>.<index>`) is not the sequencer's: dismissing it is still up to the caller (`notes/CORE-06.md`), and nothing logs it as disputed yet.
- **After a touch inside with every step there done (INC-46).** The W6 names the first step in the plan at that part (`remove_ssd`), so its path is `unplug_battery`, `remove_ssd_screw`. The path already stayed on main; now its W6 stays with it, also when the user leaves and closes the device, until the path is done or the user dismisses the W6. A session closed that way ends `stopped`, as before.
- **Where INC-44 is left as it was (INC-46).** If the skipped access step's fact is unseen in the frame that reports the battery plugged in, the label is still UNDONE.
- **Size.** 829 lines of source code without comments or blank lines (`Sequencer.swift` 467, `SequencerRules.swift` 199, `SequencerTypes.swift` 163) and 917 in the sequencer's test files, over the ~600 guide. If the owner wants a smaller review, the questions and answers (`ask`, `settle`, `answer` and their types, about 120 lines of source, with the 227 of `SequencerQuestionTests`) could move to a follow-up pull request; the labels would then stop at VERIFY.

## Human checks still needed
None: the task has no Needs tags.

## Follow-ups proposed
- Confirm or change the INC-35 defaults after the bench recordings (`INT-02`). Any that should become an option needs a C3 patch first.
- CORE-02: hand the sequencer the validator's graph type, so a graph that only claims `validated` cannot reach it.
- IOS: send the W6's `id` as C2 `warning` on dismissal, and drop a VLM's W6 when its id is dismissed.
- The team settles INC-42, and confirms or changes INC-46, with its two open points.
- The team settles INC-41. `CORE-10` should cover its sequences, with and without a recovery path.
- **A W5 that waits for the VLM, on main before INC-46 too (found in the review of #142, reproduced on the fixture and on `copy` and `mirror` graphs).** Every access step done, the battery unplugged, the swap done, the SSD's screw still out. The gate reports the battery plugged in while `ssd_screw` is in Unk. `plug_battery` is VERIFY, asking whether `ssd_screw` is present; S keeps the battery unplugged, and no W5 shows until the answer (against invariant 6). It needs its own issue.
- `notes/CORE-10.md` is now out of date on INC-44 and INC-45 (gaps 1 and 2, and its first follow-up): both are fixed as INC-46 says, and its scenarios for the skipped cable and the foot now run past them. `check_pr.py` lets a CORE-04 branch change only its own note, so the correction needs a CORE-10 branch or a `scope-approved` label.
- CORE-03's note says the gate does not report contact ends; that is now out of date.

## Record
- (The task's Record column is empty.)
