# CORE-05: Recovery planner, with paths of at most `L` steps (report Section 5.7)

Status: done
Owner: Claude Code cloud session, supervised by KHa321Z
Pull request: #130
Human hours spent: none recorded yet; the review is still to come (planned: 6)

## What was built
- `core/Sources/AnchorCore/Recovery/`: `RecoveryPlanner`, a read-only value type that turns a sequencer warning or outcome into a `Fix`. It never writes state (invariant 1): a path goes back through `Sequencer.follow(_:)`, a pending entry through `deferFix(restoring:)`.
- Algorithm 5 (`RecoverySearch.swift`): a breadth-first search from S over every graph step, reversals included, in plan order, with a limit of `L` read from C3. It keeps the done flags the refit rule needs (INC-12) and the open pending entries, and it sets `pending fixes` as the sequencer does, so a path never holds a refit the sequencer would refuse.
- Table 5.8, one fix per kind of mistake. A transposition caught as it starts gets a searched path. A transposition already done gets a damage check of the step's target and the other facts it changes. A deletion, caught as it starts or already done, gets the missing steps and the pending entries in plan order, each reached in at most `L` steps. An insertion or a substitution (OFF GRAPH) gets a question for the VLM, and the checked answer becomes a pending entry for an insertion or a typed fix for a substitution. A wrong execution gets the right tool.
- `FixCheck.swift` (5.8.3, 5.8.4): an answer from the mocked VLM is simulated step by step. A new step's preconditions come from its action type, plus *battery connector unplugged* on any part inside. An answer that fails the check, or no answer, is asked once more; after that the user is asked to pause. The scheduler's tap after a VERIFY asked twice uses the same constant, `VLM.asksBeforeUser`.
- `revise(_:after:startedBy:)` (5.7.2): plans the path again when its next step cannot be done, or when the user does something else. A deletion's path is planned again as a deletion's, entry by entry (review R1 on #130).
- 31 new tests: one per kind of mistake in Table 5.8, with a table that fails if a kind has none (`RecoveryMistakeTests`); the search, with `L` from config, a chain of exactly `L` and of `L + 1`, the shortest path, determinism, both INC-34 readings, the pending order, both `Disturbed` values and replanning, a deletion's path included (`RecoverySearchTests`); and the check of VLM fixes, with the reasons a question may have, a question through the VLM scheduler and a question with no answer (`RecoveryFixCheckTests`).

## How to run it
```
make ci-core
```
or `swift test --package-path core` and `swift format lint --strict --recursive core/Sources core/Tests`, with Swift 6.1.2 (the CI image `swift:6.1.2-noble`).

## Results
None: the task produces no metrics. On Swift 6.1.2 for Linux (x86_64), `swift test --package-path core` executes 206 tests with 0 failures (175 on `main` with #131, 31 new), and `swift format lint --strict` is clean. Fourteen mutations of the planner each made at least one test fail: no refit rule in the search, no pending update, the limit off by one, no restoring under `restored`, the pending order kept as listed, `revise` ignoring other inputs, no damage parts, no battery precondition on a new step, no simulation of a VLM fix, any kind allowed, no change-back check, an insertion shown at once instead of deferred, a deletion's path planned again without what it set out to restore, and an answer taken for a question with another reason. In review round 1, the tests for R1 and for cross-PR item 2 failed before their fixes.

## Decisions
No ADR. Where Section 5.7 is open, the readings are in the register as INC-38 (open, readings proposed here).

## Departures from the report or the plan
- INC-38 (new, open): what the search keeps besides S; where a fix entry sits in plan order; where a deletion's path ends, behind the named option `RecoveryPlanner.Disturbed` (`restored` proposed as the default, `left_as_is` as 5.7.2 is written, with a test for each); which parts the damage check names; which step's tool is the right one; how a VLM fix is checked; and when the path is planned again. `Disturbed` is a Swift option, not a C3 key: `core` in `contracts/config.schema.json` allows no new key, and this task changes nothing under `contracts/` or `config/`.
- INC-34 (existing): both readings are handled and tested. Under `mirror`, a screwdriver on a cover screw before the cover is back gets `plug_battery`, `refit_cover`, `refit_screw_1`.
- Table 5.8 notes where a harmless insertion's screw came from "at reassembly", and has a risky one put back "before closing". Both become a pending entry here, so both wait for the cover. When the reminder appears is a widget question (`CORE-06`).

## What the next task needs to know
- **Using it.** `let planner = RecoveryPlanner(settings: try JSONDecoder().decode(RecoveryPlanner.Settings.self, from: coreConfigData))` reads `L` only (it must be at least 1). For each warning the sequencer raises, `planner.fix(for: warning, in: seq)`; for an OFF GRAPH outcome, `planner.fix(for: outcome, in: seq)`. Apply a `.path(recovery)` with `seq.follow(recovery)` and a `.pending(condition)` with `seq.deferFix(restoring: condition)`. After each later report, `planner.revise(seq, after: report, startedBy: warning)`, with the warning whose fix is being followed (nil for a path from the VLM), returns a new fix when the path must be planned again, or nil when it stands. The caller keeps that warning: an OUT OF ORDER warning ends when another step is newly done, so the sequencer may no longer hold it while the path is followed.
- **The VLM (`CORE-07`).** `.ask(question)` goes to the scheduler as it is: `scheduler.ask([.recovery(question)], at: t)`. The question carries everything the call needs: the reason (C6's `SessionLog.VLMCall.Reason`, `off_graph` or `no_recovery_path` only), the changes, Next with whether each target is untouched, the facts, the kinds allowed (`VLM.Reply.offGraphMistakes`) and every step id. An accepted reply goes to `planner.fix(answering: question, with: ProposedFix(reply), in: seq)`; an `.unanswered` event to `planner.fix(unanswered: question)`. Each returns the next `Fix`: a pending entry, a path, a typed fix, `.ask(question.again())` to queue again, or `.pause`. The question owns its attempt count, and `Request.attempt` copies it. The VLM's fix steps are `RecoveryPlanner.FixStep` (`.graph`, `.new`), the only type for them.
- **Widgets (`CORE-06`).** `.checkDamage(facts)` maps to C10's `check_damage`; `.rightTool(step:tool:)` is W3 or W6 (a nil tool means the hand); `.typed` and `.path` hold graph step ids for C10's `fix`, except a typed fix's new steps, which have no id.
- **The session (`CORE-09`).** Call the planner after each `receive`, `tap` or `answer`, then feed its fix back into the sequencer. The planner holds no state between calls.
- **Weak spots.** A new step from the VLM has no graph id, so when the user does it the sequencer reports OFF GRAPH again. Under INC-34's `copy`, pressing the foot back before the cover is SKIPPED with `refit_cover` in M, so the refit then waits for itself; the planner, which never makes the refit an entry, asks the VLM (in INC-38, not changed here). A RECOVERY STEP that reverses a done step does not clear its done flag, which is why `restored` is proposed as the default. A step inside the device needs the battery unplugged in the graph, but not the cover off; the search follows the graph as it is.
- **Earlier tasks' files.** The sequencer's are unchanged: the planner uses its existing read-only members. CORE-07's VLM files changed for the cross-PR items of review round 1, as the reviewer asked: `VLMRequest.swift` (`Subject.recovery`, `VLM.asksBeforeUser`), `VLMReply.swift` (one `FixStep`), `VLMScheduler.swift` (the shared constant, a recovery question's attempt), and their tests `VLMReplyTests.swift`, `VLMUrgencyTests.swift` and `VLMTestSupport.swift`.
- **Size.** 428 lines of source code without comments or blank lines (`RecoveryPlanner.swift` 179, `RecoverySearch.swift` 100, `RecoveryTypes.swift` 78, `FixCheck.swift` 71) and 641 in the test files, plus 58 lines added and 40 removed in CORE-07's files.

## Human checks still needed
None: the task has no Needs tags.

## Follow-ups proposed
- Settle INC-38. If `Disturbed` should be configurable, add it as a C3 key under `core` in its own pull request, approved by every lane that uses `core`.
- CORE-04: clear the done flag of a step that a RECOVERY STEP reverses; `restored` could then become `left_as_is`.
- CORE-04: leave the refit off the pending list after SKIPPED, so a cover refit cannot wait for itself.
- Let steps the VLM adds become session-only steps, as 5.7.3 does for a hidden fastener, so the sequencer can follow and label them.
- `notes/CORE-07.md` still describes `VLM.Subject.offGraph(facts:next:)`, `.noRecoveryPath(unmet:)` and `VLM.FixStep`, which this pull request replaced; whoever next touches that note should bring it up to date.

## Record
- (The task's Record column is empty.)
