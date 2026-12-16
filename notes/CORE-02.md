# CORE-02: Validator, code-added structure and `anchor-validate`

Status: done
Owner: Claude Code cloud session (`session_01VcA9aNXCmSzQYcDubDPVWY`), supervised by KHa321Z
Pull request: #PR-CORE-02
Human hours spent: none recorded yet; the review is still to come (planned: 9)

## What was built
- `core/Sources/AnchorCore/Validator/`: report Algorithm 1 over a C1 graph. `GraphValidator.errors(inJSON:)` and `errors(in:)` return every error at once as `GraphValidationError` (kind, JSON Pointer, message). Kinds: Algorithm 1's seven (`vocabulary`, `missing_detail`, `reference`, `order`, `interference`, `conflict`, `goal`), plus `schema` (C1 rules), `safety` (the battery and pending-fixes rules, invariant 3) and `structure` (reversals, reassembly, phases, default widgets).
- `ValidatedGraph` is the connection to `CORE-01`'s decoder: its two initialisers (`jsonData:` and a decoded `ProcedureGraph`) are the only way to get one, they throw `GraphValidationFailure` with every error, and they set `validated` on the graph. A `validated: true` written in the JSON counts for nothing. Code that guides should take a `ValidatedGraph`, not a `ProcedureGraph` (invariant 4).
- Two stages, as `contracts/validate.py`: the C1 rules the decoder does not check (patterns, ranges, closed objects, conditional fields, the battery connector fact, the fastener-step tool, the confirm step's reversal), then, only if those pass, the plan simulation of Algorithm 1 and the structure checks. Every one of the 27 cases in `contracts/fixtures/graph/invalid.yaml` fails at exactly the place it expects, including the three `#check` rules.
- `core/Sources/AnchorCore/Structure/`: `ProcedureGraph.addingStructure()` adds what report 5.3.2 gives to code: each step's default widgets and engagement objects (Table 5.4), the reversal steps and the reassembly phase in reverse order, the pending fixes fact and its precondition on refitting the cover, the battery hazard rule with its reassembly exception, and *battery connector unplugged* on every step inside the device except the unplug step and its reversal. It first removes whatever the model wrote of this, so the model can neither remove nor weaken it. Applying it twice changes nothing more. The validator checks its output like any other graph.
- `anchor-validate` (`core/Sources/AnchorValidate/`, executable product in `core/Package.swift`): validates one or more files, prints one line per error or `--json`, and with `--add-structure --output <file>` adds the structure and writes the graph only if it passes. Exit status 0 pass, 1 a graph fails, 2 usage or file error.
- Tests (25 new, 75 in `core/` in all): the valid fixture passes; a broken fixture per error kind, 14 in a table covering all ten kinds, each failing with that kind at the expected place and nothing else; every `invalid.yaml` case, parsed and patched in Swift; the structure rebuilt from the fixture with the model's part stripped; the command's output, exit codes and file writing.

## How to run it
```
make ci-core
swift run --package-path core anchor-validate contracts/fixtures/graph/valid/fixture-storage.json
swift run --package-path core anchor-validate --json <graph.json>
swift run --package-path core anchor-validate --add-structure --output <out.json> <model-output.json>
```
With Swift 6.1.2 (the CI image `swift:6.1.2-noble`).

## Results
None: the task produces no metrics. On Swift 6.1.2 for Linux (x86_64), `swift test --package-path core` passes 75 tests (25 new) with 0 failures, and `swift format lint --strict --recursive core/Sources core/Tests` is clean. `make ci-boot` passes (279 tests) with Python 3.11. Run against the 27 `invalid.yaml` cases, patched by `validate.py`'s own `apply_patch` and written to files, the built `anchor-validate --json` exits 1 on each, with every error at the place the case expects.

## Decisions
No ADR. The readings where report 5.3.2 is silent are in the register as INC-34 (open, readings proposed here).

## Departures from the report or the plan
- INC-34 (new, open): a reversal step's preconditions are its type's starting value, the forward step's other preconditions and the safety rules (not the mirror of later dependencies); reassembly undoes only effects still in place when the swap ends; reversal names and wording; one battery rule per cover; code keeps the graph's expected duration, since the report has no per-type value.
- Three error kinds beyond Algorithm 1's seven (`schema`, `safety`, `structure`), so that a C1 break, a weakened safety rule and a broken reassembly each have their own name. Algorithm 1 runs all its checks in one pass; here the plan checks wait until the C1 rules pass, as in `validate.py`, because a graph that breaks C1 cannot be simulated reliably. A failing graph is fixed in rounds: C1 first, then the plan.
- Engagement objects come from the action type (report 5.2.2), so the structure gives `plug_battery` `[hand]` where the fixture has `[hand, tool]` (issue #122, open). The validator does not yet flag the fixture's value: it checks the objects only through C1. Once #122 is answered, the check is a line in `StructureCheck.phases()`.

## What the next task needs to know
- **CORE-04, the sequencer.** Take a `ValidatedGraph`. `GraphValidator.errors(in:)` is pure and cheap (one pass over the plan), so it can run again after any change to the graph, such as a VLM fix.
- **GR-02, the validator bridge.** `anchor-validate --json` gives one JSON object per file, `{"file", "valid", "errors": [{"kind", "pointer", "message"}]}`, with the C1 kinds' raw values (`missing_detail` with an underscore). The pointers are the ones `invalid.yaml` uses. For a model's output, `--add-structure --output` adds the structure, validates and writes; the model writes the full C1 shape with its access and swap steps, `widgets: []`, and no reassembly steps, system hazard rules, pending fixes fact or battery preconditions. A forward step may give its reversal's name in `reversal`, or `null`.
- **GR-04, the retry loop.** The messages name the step, fact or group at fault and are written to be passed back to the model as they are, with the pointer.
- **Not checked here.** Tool names against the C8 asset manifest, `part_class` against `contracts/classes.yaml`, the layout against registration, and the lower-confidence marking for a related model's sources (report 5.3.5). A graph that does not decode at all reports only the decoder's first error, since `CORE-01`'s decoder stops there.
- **Size.** 1,275 lines of source (about 1,040 without blank lines and comments) and 774 of tests: above the 600 lines of `AGENTS.md` Section 4, step 5. If the owner wants a split, three parts stand alone: the validator (`Validator/`), the structure (`Structure/` and `StructureCheck.swift`), and the command (`AnchorValidate/`).
- **Edits to earlier tasks' files.** Only `core/Package.swift` (the executable product, its target and its test target). No `CORE-01` or `CORE-03` source file changed.

## Human checks still needed
None: the task has no Needs tags.

## Follow-ups proposed
- A root Makefile target, `make validate GRAPH=<file>`, calling `swift run --package-path core anchor-validate` (for `BOOT-02`, which owns the Makefile).
- Answer INC-34. If the mirror reading of reversal preconditions is wanted, as an option, it needs a C3 key under `core`.
- Once #122 is answered, check each step's engagement objects against its action type.
- A check of tool names against the C8 manifest and part classes against `classes.yaml`, once both are fixed (`GR-02` or `GR-04`).
- Decode a graph field by field, so that a graph that does not decode reports all its decoding errors at once (a change to `CORE-01`'s decoder).

## Record
- Rules in the report that proved ambiguous: INC-34 in `docs/report-deltas.md`. In short: which preconditions a code-built reversal step carries; which steps reassembly undoes; what a reversal step is called and says; the battery rule with several covers or none; where a step's expected duration "from its action type" comes from.
