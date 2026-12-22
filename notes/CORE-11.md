# CORE-11: Tracker in pure Swift, in the style of ByteTrack

Status: done
Owner: agent session "CORE-11: tracker", supervised by KHa321Z
Pull request: #133
Human hours spent: none recorded yet; the review is still to come (planned: 5 for the task)

## What was built
- **The tracker**, `core/Sources/AnchorCore/Tracker/`: the track list of report 5.4.3. `Tracker.update(_:)` takes one frame's boxes and scores and returns the tracks, each with an identity, a state, a box, a velocity and the index of its detection.
- **The method** is ByteTrack's: high scores are matched to all tracks first, then low scores to the active tracks still unmatched. A constant-velocity Kalman filter predicts each box, and a Hungarian assignment picks the pairs.
- **States** are the report's: active, hidden, lost. ByteTrack calls them tracked, lost and removed. A lost track is reported once, in the update that ends it.
- **The check**, `core/Tests/Tracker/`: a seeded generator of synthetic detections, four clips of 600 frames, and the identities Ultralytics' ByteTrack gave them.

## How to run it
```
make ci-core                                       # includes the comparison with the reference
swift test --package-path core --filter TrackerReferenceTests   # prints the numbers below
python core/Tests/Tracker/make_detections.py       # writes the clips again, the same bytes
python core/Tests/Tracker/make_reference.py        # writes the reference again; its docstring has the install line
```

## Results
**These clips are synthetic. They show that the Swift tracker does what ByteTrack does. They do not show how either performs on real detections of tools and hands.** No real detector output exists yet.

From `TrackerReferenceTests`, at 30 frames a second (80 s in all):

| Clip | Frames that match | Identity switches, Swift | Identity switches, reference |
| --- | --- | --- | --- |
| crossing | 600 of 600 | 0 | 0 |
| low-confidence | 600 of 600 | 0 | 0 |
| mixed | 600 of 600 | 6 | 6 |
| occlusion | 600 of 600 | 11 | 11 |
| **All** | **2400 of 2400 (100%)** | **12.75 a minute** | **12.75 a minute** |

- A frame matches when every box has the same identity in both runs, or none in both. Identities are paired one to one for the whole clip. 32 of the 2400 frames have no boxes and match trivially.
- A switch is a true object getting another identity than its last. The switch rate says more about the clips than about the tracker: objects vanish for up to 2 s, and a track is kept for 30 updates (1 s).
- **Settings.** The reference's own `bytetrack.yaml` defaults, not tuned: high score 0.25, low score 0.1, new track 0.25, first-pass cost 0.8, kept for 30 updates. The second-pass (0.5), tentative (0.7) and duplicate (0.15) costs are constants in its code.
- **Hashes (SHA-256).** Settings and record, `reference.json`: `e57c01163779cdbca7afe6c936c0bb216440938d1310f1e29f58182292a1efbc`. It lists the hash of each detections file. `config/anchor.default.json` is not read.
- **The check can fail.** Four mutations each fell below 95% on at least one clip. Overall rates: no second pass 70.5%, no velocity 79.5%, score left out of the cost 87.8%, tentative tracks reported 90.7%. These rates came from temporary local edits to the tracker, not from a committed script.
- **What the clips do not test.** Keeping a track one update less, no duplicate removal, and a hidden track's height still changing left the match at 100%. `TrackerTests` covers all three. The crossing clip matched under every mutation, though boxes overlap in 495 of its frames.

## Decisions
- **How the reference was made.** `ultralytics` 8.4.253 (AGPL-3.0) with `lap` 0.5.14 (BSD-2-Clause), as `docs/implementation-plan.md` Section 8 names. Commit order shows the independence: the Swift tracker and the detections were committed before the first reference run, and matched it unchanged. Since then only the height guard of review R1 (#133) was added; the match is the same.
- **Licence.** Ultralytics was installed outside the repository to write the reference. It is no dependency, and none of its code is copied. The Swift code was written from the published method before its source was read.
- **No new dependency.** The generator uses Python's standard library, the tracker Foundation.

## Departures from the report or the plan
- None from the report. `docs/implementation-plan.md` asks for this check on ten bench clips. There are none yet, so the clips are synthetic.
- `AGENTS.md` Section 7 wants every tunable number in `config/anchor.default.json`. It has no tracker keys, and this task may not change it. So `Tracker.Settings` has no defaults: the caller must give every value. The filter's noise shares are fixed in `MotionModel.swift` as part of the published method.

## What the next task needs to know
- **Nothing uses the tracker yet.** C2's `track` in a contact is `Track.id`. Identities start at 1 and are never used again by the same tracker.
- **Call it once per processed frame**, also when nothing was detected. It counts updates, not seconds: at a lower rate, a hidden track is kept longer and objects move further between updates.
- **It knows no classes**, as in ByteTrack. A hand can take over the identity of a tool it overlaps. With one tracker for hands and one for tools, the caller must keep their identities apart.
- **It does not correct for a moving phone.** Boxes are in frame pixels, so camera motion looks like object motion.
- A new track is reported from its second detection, except in the first update.

## Human checks still needed
None for this task. The real check needs detector output on bench clips.

## Follow-ups proposed
- A contract pull request that adds the settings to C3, for example `core.tracker.high_score`, before the tracker is wired in.
- Run `make_reference.py` and the same comparison on detections from the ten bench clips once a tool model exists, and report switches per minute for tools there.

## Record
Identity switches per minute on the fixtures: 12.75 (17 in 80 s), the same as the reference. Synthetic clips only.
