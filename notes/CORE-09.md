# CORE-09: `anchor-replay` command

Status: done
Owner: cloud session `cse_01VcA9aQATQT8FCzD1aesDCK`, supervised by KHa321Z
Pull request: #134
Human hours spent: none recorded yet; the review is still to come (planned: 5)

## What was built
- **`anchor-replay`** (`core/Sources/AnchorReplay/`, report 6.7.6): a graph (C1), an observation stream (C2), the configuration (C3) and the asset manifest (C8) in; the session log (C6) and the widget timeline (JSON Lines, one C10 snapshot per line, each standing until the next) out. It has the shape of `anchor-validate`: `ReplayCommand` takes its arguments and file access as values.
- **`ReplaySession`** joins the merged modules as their notes say: validator, gate, sequencer, recovery planner, timers and VLM scheduler, trigger policy, log writer. Time comes only from the stream. No merged module was changed.
- **Tests** (`core/Tests/AnchorReplayTests/`): both contract streams and one scripted session, each run in this process and in five new processes of the built program, byte for byte; and the refusals.
- **Schema check** (`core/Tests/Replay/check_schema.py`, in `core-widget-schema.yml`): the committed outputs against C6 and C10, with the two existing checkers, and the scripted stream against C2.

## How to run it
```
swift run --package-path core anchor-replay --graph contracts/fixtures/graph/valid/fixture-storage.json \
    --observations core/Tests/Replay/session.observations.jsonl --config config/anchor.default.json \
    --assets contracts/fixtures/asset-manifest/valid/fixture-manifest.json --log log.jsonl --widgets widgets.jsonl
make ci-core
python core/Tests/Replay/check_schema.py                # after make setup-boot
```
Exit status: 0 replayed, 1 the graph fails or the input is refused, 2 usage or file error. Nothing is written at 1; a write error can leave the log without its widget timeline. After a deliberate change to the output, rewrite the checked files, then run the schema check:
```
ANCHOR_WRITE_REPLAY_FILES=1 swift test --package-path core --filter AnchorReplayTests
```

## Results
None: the task measures nothing.
- Swift 6.1.2, Linux x86_64: `make ci-core` passes 268 tests, 15 of them new, and the format lint. `make ci-boot` passes 279 tests.
- Mutation: with the timeline's keys left unsorted, the repeated-run test fails.

## Decisions
No ADR. Choices the inputs leave to the replay:
- **Time.** The session starts at 0, as C2's `t` does. A timer that falls due between two lines acts at the next line.
- **Header.** `started_at` is the stream's `created_at`, optional in C2. A stream without it is refused, since the replay has no clock to ask. `session_id` is `replay-` and a hash of the four inputs. The SHA-256 is a small function here: Foundation on Linux has none, and core/ takes no dependency.
- **VLM.** None is called. A call about facts waits for the next `vlm` line of the same reason about one of its facts. A call no later line answers ends at once as `timed_out`: left open, it would hold back every later call, since the default cooldown counts from the call's end. While a call waits for its line, it holds back others in the same way. A call that fell due since the line before is sent before a `vlm` line's answers are matched. An answer no call was waiting for, or that the scheduler does not accept, is not used and is named on standard error; the log still shows an unaccepted one as answered, since the VLM did answer.
- **Log fields C2 does not carry.** `model` and `prompt_version` read `not recorded`; `provider` is C3 `vlm.in_session`; an answer without a confidence is logged as 1 (INC-35).
- **What the log calls shown.** `hazard`, `warning`, `hazard_cleared` and `step_shown` follow the trigger policy's output, so a W6 below its threshold, or behind another W6, is logged only once it shows. A step's own hazard note (W5) is not logged, since C6's `hazard` needs a rule.
- **`session_end`** is `completed` when no step is left to show, a recovery path's included; otherwise `stopped`.
- **Timeline.** The policy runs once per line. A snapshot is written only when the screen changed, so `seq` can skip.
- **`revise`** is called only when a report wrote a fact or completed a step (see defect 3).

## Departures from the report or the plan
None. No entry in `docs/report-deltas.md`: the points below are gaps between modules and contracts, not conflicts with the report.

## What the next task needs to know
**Known defects, all three reproduced by the replay, none fixed:**
- **Issue #128.** Take the cover off with its screws recorded present: the W6 for the finished change has no track. A `dismiss_warning` tap leaves it standing and no `warning_disputed` is logged.
- **INC-38, the refit that waits for itself.** With a graph built under INC-34's `copy`, press the foot back before the cover. `refit_foot` is SKIPPED, `pending_fixes` becomes `outstanding`, and putting the cover back is then OUT OF ORDER, a deletion. The fixture graph has the `mirror` preconditions, so it does not show this.
- **INC-38, the done flag kept.** Plug the battery in before the SSD screw, touch the cover, then follow the path `unplug_battery`, `refit_ssd_screw`, and put the cover back without its last step, `plug_battery`. The refit is EXPECTED, with no W6, although the battery is unplugged. **The default `restored` does not prevent this**: it only puts `plug_battery` on the path. The rest of the reassembly is EXPECTED too, and `plug_battery` stays on screen to the end.

**Found between modules, worked around or left out, none fixed:**
1. **The screen misses four outputs.** `TriggerPolicy.Events` has no input for the scheduler's `secondStall`, `moveCamera` and `askTap`, or the planner's `pause`. They reach neither the timeline nor the log.
2. **C2 cannot script a recovery answer.** A `vlm` line answers about one fact. An answer to a planner's question (a mistake kind and a fix), a heartbeat or a second stall has no line, so these calls always end `timed_out`, and the planner's `.pending` and `.typed` fixes are never reached.
3. **`RecoveryPlanner.revise` asks again on every call** while no path is found, and the scheduler does not merge equal recovery questions. Called after every frame, as `notes/CORE-05.md` reads, it would queue a question per frame. The replay calls it only when the record changed; the app (`IOS-12`) needs the same guard.

**Read in the code, not reproduced:**
- `VLMScheduler.swift` documents `ask` before `retain`, so a question that the same input closed could still be sent if it was queued.
- With `theta` below 1, a step that loosens several captive screws could infer `loosened` for one of them, with no tap as its source. The log writer refuses that, so the replay would stop at that line. The default `theta` is 1.

**For `CORE-10`.** `ReplaySession.run` takes a validated graph and a stream; `ReplayCommandTests` shows how to build both. `core/Tests/Replay/session.observations.jsonl` is one session that reaches every module, not a scenario suite.

**For `REF-05`.** The stream needs `created_at`, and its `graph_id` must be the graph's. A change needs frames at least as dense as `t_conf`: the contract's own stream confirms none of its readings.

**Size.** About 630 lines of source code, 270 of tests and 80 of Python, without blank and comment lines: past the rough 600 of `AGENTS.md` Section 4. No split is proposed, since the wiring proves the task only as a whole.

## Human checks still needed
None: the task has no Needs tags.

## Follow-ups proposed
- CORE-04: the two INC-38 defects; the kept done flag first, since it lets a cover close over an unplugged battery with no warning.
- CORE-06 and CORE-07: give the trigger policy inputs for the second stall, the camera and tap requests, and the pause.
- Contract owners: C2 lines for the answers to recovery, heartbeat and second-stall calls, if replays should script them.
- BOOT: `core-widget-schema` is not a required check on `main`; fold it into `ci.yml` as `notes/CORE-06.md` proposes, with `core/Tests/Replay`.

## Record
Nothing: the task's Record column is "-". No new dependencies.
