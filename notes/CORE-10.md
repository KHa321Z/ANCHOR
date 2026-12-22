# CORE-10: Scenario suite, including the demo's step-3 case

Status: done
Owner: Claude Code cloud session, supervised by KHa321Z
Pull request: #138
Human hours spent: none recorded yet; the review is still to come (planned: 6)

## What was built
- **`ScenarioTests`** (`core/Tests/AnchorReplayTests/ScenarioTests.swift`): 16 whole sessions through `ReplaySession.run`, with the repository's configuration. Each checks the labels in order, the W6s and their fixes, the hazard and how the session ends. Expected results come from the report section or register entry named above each test.
- **`ScenarioTestSupport.swift`**: a small script (`taps`, `sees`, `touches`, `vlm`, `waits`), a reader for the log and the screen, and two graphs built from the C1 fixture. No fixture files.
- They sit in the existing `AnchorReplayTests` target, so `make ci-core` and the `ci-core` job run them. No module, contract, configuration, package or workflow file changed.

| Scenario (`test...`) | Why it is there |
| --- | --- |
| `ACleanRunIsExpectedFromStartToEnd` | UC-02: all EXPECTED, no W6, one VLM call, reminder instead of hazard at the end |
| `TheDemosStep3WithTheScrewOutBeforeTheBatteryCable` | Demo step 3, hard order: attempt, then OUT OF ORDER, damage check, path planned again |
| `TheDemosStep3WithTheScrewsOutBeforeTheChargerCable` | Demo step 3, soft order: SKIPPED, reminded, no warning |
| `ASkippedStepStillUndoneAtTheCoverIsADeletion` | 5.7.1: a skipped step becomes a deletion at the cover |
| `PryingEarlyIsStoppedAndThePathLeadsBack` | Table 5.8, transposition as it starts; path followed to its end |
| `ACoverForcedOffAsksForADamageCheckAndGoesOn` | Table 5.8, transposition already done; hazard at once |
| `APartTheTaskDoesNotNeedIsOffGraph` | Table 5.8, insertion and substitution, as far as C2 can script them |
| `AMetalToolAtTheSeamIsTheWrongTool` | Table 5.8, wrong execution; the right tool named |
| `AScrewPutBackIsASelfCorrection` | 5.7.1's sixth case, UNDONE |
| `OnlyAConfirmedAnswerEndsTheBatteryHazard` | 5.9.1, UC-05: late, tapped, inconclusive and rejected, then confirmed |
| `APathThatUnplugsTheBatteryAsksForItAgain` | #135, RECOVERY STEP; Table 5.8's deletion; path left early and finished |
| `ABatteryPluggedInEarlyAndUnpluggedIsAskedForAgain` | #135, SKIPPED with no path |
| `AScrewTakenOutAgainOverALiveBatteryBringsTheHazardBack` | #135, OUT OF ORDER; the exception ends |
| `AFootPressedBackBeforeTheCoverDoesNotBlockIt` | #135, the refit that waited for itself, on a code-built graph |
| `ACoverOpenedAgainWaitsOnlyForTheBattery` | #135, review R1 |
| `WithMoreScrewsThanAPathMayHaveTheVLMIsAsked` | Algorithm 5 finds no path: the VLM is asked |

## How to run it
```
make ci-core
swift test --package-path core --filter ScenarioTests
```

## Results
None: the task measures nothing.
- Swift 6.1.2, Linux x86_64: `make ci-core` passes 305 tests, 16 of them new, and the format lint. `make ci-boot` passes 279.
- Against `core/Sources` as it was before #135 (`f125da7`), the five #135 scenarios fail and the other eleven pass.
- Every scenario's stream, log and widget timeline (17 replays) was checked once by hand with `core/Tests/Replay/check_schema.py`, and passes C2, C6 and C10. CI does not repeat this.

## Decisions
No ADR.
- **The demo's step 3.** The concept demo is not in the repository, and the plan says only "screws removed before the cable". Both readings are tested: the battery's cable, a hard precondition, and the charger's cable, a soft one.

## Departures from the report or the plan
INC-44 and INC-45 (new, open), below. No code departs from anything.

## Gaps the scenarios exposed
In the report's rules:
1. **INC-44.** An access step skipped and never done keeps the current phase at *access*, so plugging the battery back in is UNDONE, the hazard shows, and the user is told to unplug it and plug it in again.
2. **INC-45.** An attempt put down to a step already done gives no W6, also over a live battery (the W5 does show): a screwdriver on a screw that may not go back yet, or a hand on the SSD after the battery is plugged back in, the case 5.9.1 names. Algorithm 3 takes the first step in the plan at that region, and the sequencer ends the warning at once because that step is done.
3. **`L` is 6, but a cover may have twelve screws** (5.2.3's own example). Prying with more than six steps still to do finds no path, so the VLM is asked although the answer is simply the steps not done. The W6 still lists them. A larger `L` is not obviously the fix: with eight or more screws the search already takes visibly longer (not measured).
4. **A part left out can be forgotten.** Take the Wi-Fi card out and give the VLM no answer: after the second call nothing holds the cover, and the session ends `completed` with the card out, against the graph's own `goal`. 5.7.1's "a deferred fix cannot be forgotten" depends on the VLM typing the change. A check of `goal` before the refit would close this without the VLM.
5. **A path can work inside a closed device.** Close the cover over an unplugged battery: the fix shown is `plug_battery` alone, with the cover on. No inside step has *cover removed* as a precondition (seen in `notes/CORE-05.md`, now reproduced).

In a reading already in the register:
6. **INC-39, the oldest W6 stays.** Take the SSD screw out over a plugged battery, then reach for the cover: the new deletion warning is hidden behind the older OUT OF ORDER one and is not in the log. The card does show the new path, so the user is told what to do.

## What the next task needs to know
- To add a scenario: `var script = Script(graph)`, a few events, `try script.replay()`, then `story`, `warnings`, `calls`, `screen(at:)` and `assertCompleted()`, which also checks the graph's goal. `replay()` fails if a VLM answer in the script went unused.
- **Not covered, since a replay cannot script or show it:** the VLM's typed fixes (insertion as a pending fix, substitution), the second stall, the camera and tap requests, the pause, and dismissing the W6 of a finished change (#128). None is asserted as correct.
- `core/Tests/Replay/session.observations.jsonl` already covers dismissal, lost registration and the first stall; they are not repeated here.

## Human checks still needed
None: the task has no Needs tags.

## Follow-ups proposed
- `CORE-04`: settle and implement INC-45 first (a missing warning over a live battery), then INC-44.
- `CORE-02`: consider *cover removed* as a precondition code adds to every inside step (gap 5).
- `CORE-05`: for a broken precondition whose steps are simply not done, use those steps in plan order when Algorithm 5 finds no path (gap 3).
- The team: whether the refit checks the graph's `goal` (gap 4).

## Record
Scenarios that exposed a gap in the report's rules: `ASkippedStepStillUndoneAtTheCoverIsADeletion` (1), `AFootPressedBackBeforeTheCoverDoesNotBlockIt` (2), `WithMoreScrewsThanAPathMayHaveTheVLMIsAsked` (3), `APartTheTaskDoesNotNeedIsOffGraph` with the card never put back (4), `APathThatUnplugsTheBatteryAsksForItAgain` and `ACoverOpenedAgainWaitsOnlyForTheBattery` (5), `AScrewTakenOutAgainOverALiveBatteryBringsTheHazardBack` (6). No new dependencies.
