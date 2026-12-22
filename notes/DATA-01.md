# DATA-01: Recording protocol: shot lists for sets A to E, consent form, clip naming

Status: in progress (drafted; done only when all three team members approve the protocol)
Owner: Claude Code cloud session, supervised by KHa321Z
Pull request: #PRNUM
Human hours spent: none yet (planned: 3)

## What was built
- `docs/recording/protocol.md`: safety, setup, shot lists for sets A to E, a first-day minimum set, splits, clip names, what to do after each take, labels, and the open choices.
- `docs/recording/consent.md`: a one-page consent form with blanks for contacts, storage, access and the retention period. It is not the user study's form (`ST-01`).
- INC-51 in `docs/report-deltas.md`.

## How to run it
Nothing to run. Print both files and follow the protocol's Section 2.

## Results
None. Every length and total in the protocol is an estimate; nothing has been recorded.

The example `clip_id`s, metadata and event lines were checked against the C4 schemas with `jsonschema`, by a script that is not committed. The step and rule names in the examples are in the draft graph of `GR-03`.

## Decisions
No ADR. Proposals the team approves or changes with the protocol (its Section 8):
- **Two recording days per laptop**, the second held out of training, and one operator (`op3`) only in test clips. This follows `AGENTS.md` Section 10 and the held-out day in `ML-07`, `ML-08` and `ML-15`.
- **Steps only a tap can confirm get no `step_visible`** (INC-47, still open). In the draft graph they are 7 of 45, so labelling them caps a clean run at 38 of 45 (84%), below gate GA's 90%.
- **The live battery is staged with nothing near the inside**, and early prying without force. Reaching inside with the battery plugged in is left out (INC-51).

## Departures from the report or the plan
- INC-51 (new, open).
- The implementation plan (Section 13) guessed about 60 clips for set D; the protocol has 101, because most states are recorded again on the held-out day.
- That section labels events with a button during the take. The protocol labels from the video afterwards, as `DATA-07` does.

## What the next task needs to know
- **`DATA-02`:** needs `HW-01`, `HW-03`, `HW-07` and `HW-08`. The hover and touch shots (D15, D16) also need the tools of `HW-02`.
- **`REF-01`:** the converter gets `metadata.json` values from the session sheet. The folders `data/recordings/raw/` and `data/recordings/clips/` are proposals.
- **`REF-05`:** label only once `GR-03`'s graph is corrected, because step names may change with it. Its clean runs are tuning data.
- **First day only:** it gives `REF-01` to `REF-05` their clips of laptop 1. `ML-07`, `ML-08` and `ML-15` still need the held-out day to be accepted, and `REF-06` also waits for `ML-09`.
- **Not known yet:** whether Stray Scanner records sound, offers a frame rate, copes with a 15-minute take, or keeps a steady pose while mounted. The `HW-07` test clip should answer these.

## Human checks still needed
- [ ] All three team members read the protocol, settle its Section 8 and approve.
- [ ] Fill in the blanks in the consent form before the first take, and check whether the university has rules of its own.
- [ ] Correct the lengths, camera height and lighting after the first day.

## Follow-ups proposed
- `HW-07`: also record one 15-minute clip on the mount, and note its size and whether the phone overheats.
- `EV-01` or `REF-05`: print how many steps were left out as tap-only, if the team accepts that answer.

## Record
Nothing: the task's Record column is "-". No new dependencies.
