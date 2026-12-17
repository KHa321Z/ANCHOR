# CORE-07: Timers, VLM request and answer types, cooldown, rate limiter and urgency order (report 5.8.5) (logic only)

Status: done
Owner: Claude Code cloud session, supervised by KHa321Z
Pull request: #131
Human hours spent: none recorded yet; the review is still to come (planned: 4)

## What was built
- `core/Sources/AnchorCore/VLM/`: `VLM.Scheduler`, a value type that decides when the VLM is called during a session (report 5.8). It queues calls in 5.8.5's urgency order, holds them to the cooldown and the per-minute limit (`VLM.CallLimiter`), runs the heartbeat and the stall timer (5.8.2, 5.7.3), checks each reply against its call's allowed lists (invariant 11), and handles no answer as 5.8.4 says: asked once more after a move-camera prompt, then a tap for a VERIFY or a fine state; asked again every time, never a tap, for a hazard.
- The request and reply types fit the sequencer's questions rather than copying them: `VLM.Subject.facts` carries a `Sequencer.Question` as it is, a reply's results are `Sequencer.Answer`s (C2 `vlm`), and `Delivery.answers` go straight to `Sequencer.answer(_:)`. The reasons and call outcomes are C6's (`SessionLog.VLMCall.Reason`, `.Outcome`). The other reasons of Table 5.9 are `offGraph`, `noRecoveryPath`, `secondStall`, `heartbeat` and `user`, with a mistake kind, a fix (graph steps or new steps), widget proposals and a reply text (5.8.3). An OFF GRAPH reply may name only an insertion or a substitution (Table 5.8, `Reply.offGraphMistakes`); any other kind is refused as no answer (review round 1, R1).
- `core/Sources/AnchorCore/Timers/`: `StallTimer` and `HeartbeatTimer`.
- Settings read by the report's names from the configuration (C3): `heartbeat`, `stall_timer`, `vlm_call_limit`, `vlm_cooldown`. No timing or limit is written in the code. Two named options for readings the report leaves open (INC-40), each with both values tested: `cooldown_from` (`call_end`, the default, or `call_start`) and `second_stall` (`new_call`, the default, or `reuse_heartbeat`). They have no C3 key.
- No change to the sequencer: the scheduler uses its public `questions` and `answer(_:)` only. Nothing under `contracts/` or `config/` changes.
- 36 new tests on a simulated clock (`core/Tests/AnchorCoreTests/VLM*.swift`): the done-when cases, the options, the allowed lists, and two runs end to end through the real sequencer on the C1 fixture graph.
- Also: the docstring of `core/Tests/SessionLog/check_schema.py` now says the check runs as `make check-log-schema` in the `ci-boot` job of `ci.yml` (BOOT-02, #129).

## How to run it
```
make ci-core
```
or `swift test --package-path core` and `swift format lint --strict --recursive core/Sources core/Tests`, with Swift 6.1.2 (the CI image `swift:6.1.2-noble`).

Using it (the app, IOS-12, or `anchor-replay`, CORE-09):
```
var vlm = VLM.Scheduler(settings: try JSONDecoder().decode(VLM.Settings.self, from: configData), graph: g, start: t0)
let report = try seq.receive(gateOutput)
events += try vlm.ask(report.questions.map(VLM.Subject.facts), at: t)   // all of one moment together
events += try vlm.retain(seq.questions, at: t)                          // after every input to the sequencer
events += try vlm.show(seq.next, at: t)                                 // the displayed step
events += try vlm.progress(at: t)                                       // when a change is confirmed
events += try vlm.tick(at: t)                                           // as time passes
let delivery = try vlm.end(request.id, reply, at: t)                    // every call, answered or not
for answer in delivery.answers { _ = try seq.answer(answer) }
```
Each `.send(request)` event is a call to make now; `.firstStall`, `.secondStall`, `.moveCamera`, `.askTap` and `.unanswered` are for the screen and the log.

## Results
None: the task produces no metrics. On Swift 6.1.2 for Linux (x86_64), `swift test --package-path core` executes 175 tests with 0 failures (139 before, 36 new), and `swift format lint --strict` is clean. Done-when, on the simulated clock with the default configuration: the first stall comes at 45 s and the second at 90 s, and only the second calls the VLM; the heartbeat calls at 40, 80 and 120 s with no other call; over ten minutes of questions arriving every second, no 60 s span holds more than 3 call starts, and 30 calls are made; seven calls asked in reverse order leave in urgency order; a hazard question asked when the minute's calls are used up is the next call made, at 60 s, ahead of VERIFY questions asked before and after it. Each of 22 mutations of the rules (the urgency of a hazard, the heartbeat skip and drop, the limit, the cooldown and one call out at a time, the tap for a hazard or a VERIFY, the allowed parts, the OFF GRAPH mistake kinds, `loosened`, the closed-question guard, re-asking only unsettled facts, confirmation before rejection, the stall restart, length and second stall, the heartbeat restart, the reuse window, dropping a waiting stall call, and first in first out) made at least one test fail.

## Decisions
No ADR. The readings where Sections 5.7.3 and 5.8 are open are in the register as INC-40 (open, defaults proposed here).

## Departures from the report or the plan
- INC-40 (new, open): the urgency of the four reasons 5.8.5 does not place; the limit as a sliding window, and for a limit that is not whole; the cooldown from a call's end by default, so one call is out at a time (`cooldown_from`); the heartbeat measured from a call's sending and from the session's start; the stall timer's length for a group of actions and for a step the graph lacks, and nothing after the second stall; the second stall making its own call by default (`second_stall`); 5.7.3 (a) left to the screen; what no answer does for each reason, including refused, an out-of-list answer and a partial answer; the parts each reason's reply may fill; and a reply to a closed question not passed on.

## What the next task needs to know
- **IOS-12.** Make every call through `VLM.Scheduler`: send on `.send`, and call `end` for every call, answered or not, within the client's timeout. Under `call_end` a call that never ends blocks every later call. The timeout itself has no C3 key; IOS-12 should propose one (`ios.*`). Log each call (C6 `vlm_call`) from the request and the reply; an `outsideAllowedList` verdict is no answer. The fine-state question asks every value of its kind, `loosened` included for a fastener; the prompt should not offer `loosened`, since the reply is refused if it names it.
- **CORE-09.** In replay, a C2 `vlm` line answers the call that is out about its fact; build the `VLM.Reply` from the lines of one call. `progress` is the replay's to call: a sequencer report with a step completed or a fact of S written with a new value.
- **CORE-05.** `VLM.Subject.offGraph(facts:next:)` and `.noRecoveryPath(unmet:)` queue the planner's calls; an accepted reply carries `mistake` and `fix` (`VLM.FixStep`: a graph step, or a new step as an action type on a target). Checking the fix against the preconditions (5.8.4) is the planner's. CORE-05 (#130) models the same questions as `RecoveryPlanner.Question`, `ProposedFix` and `FixStep { .graph, .new }`. Review round 1 of #131 put two items on whichever of #130 and #131 merges second: `VLM.Subject` carries `RecoveryPlanner.Question` as it is, with one `FixStep` and a conversion from `VLM.Reply` to `ProposedFix`; and an OFF GRAPH call with no answer, which INC-40 does not ask again so the planner never reaches `.pause`, gets a defined outcome for the user, recorded in the register.
- **CORE-06 and IOS-10.** `.firstStall` shows the step again (W1, W3, W4); `.secondStall` offers help, with 5.7.3 (a) checked first; `.moveCamera` is a W4; `.askTap` asks for `Sequencer.tap(.confirmValue(_:_:))`. A hazard question never produces `.askTap`. Widget proposals in an accepted reply go through the trigger policy's thresholds.
- **Weak spots.** A hazard question that keeps getting no answer is asked again ahead of every other call, so the others wait. The scheduler trusts the caller to `retain` after every sequencer input; without it, a reply to a question closed by a tap is passed on. A user's own tap on a fact while a question about it is still out is not seen until `retain`.

## Human checks still needed
None: the task has no Needs tags.

## Follow-ups proposed
- Confirm or change the INC-40 defaults after the bench recordings (`INT-02`). Either option that should become configurable needs a C3 patch first (`core.cooldown_from`, `core.second_stall`).
- A C3 key for the VLM call's timeout (6.7.4), for IOS-12.
- VLM-01: say whether the heartbeat prompt also asks what holds a stalled step back; if it does, `second_stall = reuse_heartbeat` saves a call per stall.

## Record
- (The task's Record column is empty.)
