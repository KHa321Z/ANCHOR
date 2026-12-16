# CORE-02: Validator, code-added structure and `anchor-validate`

Status: done
Owner: Claude Code cloud session (`session_01VcA9aNXCmSzQYcDubDPVWY`), supervised by KHa321Z
Pull request: #126
Human hours spent: none recorded yet; the review is still to come (planned: 9)

## What was built
- `core/Sources/AnchorCore/Validator/`: report Algorithm 1 over a C1 graph. `GraphValidator.errors(inJSON:)` and `errors(in:)` return every error of the first stage that fails (below) as `GraphValidationError` (kind, JSON Pointer, message). Kinds: Algorithm 1's seven (`vocabulary`, `missing_detail`, `reference`, `order`, `interference`, `conflict`, `goal`), plus `schema` (C1 rules), `safety` (the battery and pending-fixes rules, invariant 3) and `structure` (reversals, reassembly, phases, default widgets).
- `ValidatedGraph` is the connection to `CORE-01`'s decoder: its two initialisers (`jsonData:` and a decoded `ProcedureGraph`) are the only way to get one, they throw `GraphValidationFailure` with every error, and they set `validated` on the graph. A `validated: true` written in the JSON counts for nothing. Code that guides should take a `ValidatedGraph`, not a `ProcedureGraph` (invariant 4).
- Two stages, as `contracts/validate.py`: the C1 rules the decoder does not check (patterns, ranges, closed objects, conditional fields, the battery connector fact, the fastener-step tool and bit, the confirm step's reversal), then, only if those pass, the plan simulation of Algorithm 1 and the structure checks. Every one of the 27 cases in `contracts/fixtures/graph/invalid.yaml` fails at exactly the place it expects, including the three `#check` rules.
- `core/Sources/AnchorCore/Structure/`: `ProcedureGraph.addingStructure()` adds what report 5.3.2 gives to code: each step's default widgets and engagement objects (Table 5.4), the reversal steps and the reassembly phase in reverse order, the pending fixes fact and its precondition on refitting the cover, the battery hazard rule with its reassembly exception, and *battery connector unplugged* on every step inside the device except the unplug step and its reversal. It first removes the model's versions of what it rebuilds (reversal-type steps in reassembly, `system` hazard rules on the battery connector), so the model can neither remove nor weaken them. Anything else the model wrote stays: a step of another type in reassembly, for the validator to report, and a hazard rule of its own, even one it marked `system`, for the user to see. The names it gives (reversal steps, hazard rules, the pending fixes fact) never take a name the graph already uses and stay within C1's 64 characters. The result is not marked validated. Applying it twice, with the same option, changes nothing more. The validator checks its output like any other graph.
- INC-34's two readings of a reversal step's preconditions, by name: `ReversalPreconditions.copy` (the default) and `.mirror`, as `addingStructure(reversalPreconditions:)`, each tested.
- `anchor-validate` (`core/Sources/AnchorValidate/`, executable product in `core/Package.swift`): validates one or more files, prints one line per error or `--json`, and with `--add-structure --output <file> [--reversal-preconditions copy|mirror]` adds the structure and writes the graph only if it passes. Exit status 0 pass, 1 a graph fails, 2 usage or file error.
- Tests (32 new, 82 in `core/` in all): the valid fixture passes; a broken fixture per error kind, 15 in a table covering all ten kinds, each failing with that kind at the expected place and nothing else; each safety and structure rule broken on its own, 16 rows, with every error each must give, by kind, place and message (`SafetyStructureRuleTests`); every `invalid.yaml` case, parsed and patched in Swift; the structure rebuilt from the fixture with the model's part stripped, under both readings of reversal preconditions; the command's output, exit codes and file writing.

## How to run it
```
make ci-core
swift run --package-path core anchor-validate contracts/fixtures/graph/valid/fixture-storage.json
swift run --package-path core anchor-validate --json <graph.json>
swift run --package-path core anchor-validate --add-structure --output <out.json> <model-output.json>
```
With Swift 6.1.2 (the CI image `swift:6.1.2-noble`).

## Results
None: the task produces no metrics. On Swift 6.1.2 for Linux (x86_64), after review round 1, `swift test --package-path core` passes 82 tests (32 new) with 0 failures, and `swift format lint --strict --recursive core/Sources core/Tests` is clean. `make ci-boot` passes with Python 3.11. Run against the 27 `invalid.yaml` cases, patched by `validate.py`'s own `apply_patch` and written to files, the built `anchor-validate --json` exits 1 on each, with every error at the place the case expects. Mutations: each of the validator's safety and structure rules deleted or inverted (12), and each round 1 fix undone (11), made at least one test fail. One mutation survives: the mirror reading also looking at earlier steps. On a graph that passes the order check it changes nothing, since an earlier step cannot need a value its target only gets later.

## Decisions
No ADR. The readings where report 5.3.2 is silent are in the register as INC-34 (open, readings proposed here).

## Departures from the report or the plan
- INC-34 (new, open): a reversal step's preconditions are its type's starting value, the forward step's other preconditions and the safety rules by default (`copy`; `mirror` adds the later dependencies); reassembly undoes only effects still in place when the swap ends; reversal names and wording; one battery rule per cover; code keeps the graph's expected duration, since the report has no per-type value; the two stages; the three extra kinds.
- Three error kinds beyond Algorithm 1's seven (`schema`, `safety`, `structure`), so that a C1 break, a weakened safety rule and a broken reassembly each have their own name. Algorithm 1 runs all its checks in one pass; here the plan checks wait until the C1 rules pass, as in `validate.py`, because a graph that breaks C1 cannot be simulated reliably. A failing graph is fixed in rounds: C1 first, then the plan. Both are in INC-34.
- Engagement objects come from the action type (report 5.2.2), so the structure gives `plug_battery` `[hand]` where the fixture has `[hand, tool]` (issue #122, open). The validator does not yet flag the fixture's value: it checks the objects only through C1. Once #122 is answered, the check is a line in `StructureCheck.phases()`.

## What the next task needs to know
- **CORE-04, the sequencer.** Take a `ValidatedGraph`. `GraphValidator.errors(in:)` is pure and cheap (one pass over the plan), so it can run again after any change to the graph, such as a VLM fix.
- **GR-02, the validator bridge.** `anchor-validate --json` gives one JSON object per file named, `{"file", "valid", "errors": [{"kind", "pointer", "message"}]}`, with the C1 kinds' raw values (`missing_detail` with an underscore), and `"file_error"` when the file could not be read (`valid` false) or the built graph could not be written (exit 2 in both cases). The pointers are the ones `invalid.yaml` uses. For a model's output, `--add-structure --output` adds the structure, validates and writes; `--reversal-preconditions copy|mirror` chooses INC-34's reading (`copy` if left out). The model writes the full C1 shape with its access and swap steps, `widgets: []`, and no reassembly steps, system hazard rules, pending fixes fact or battery preconditions. A forward step may give its reversal's name in `reversal`, or `null`.
- **GR-02 and GR-04, what the model must write.** Only reversal types (Table 5.4) are undone in reassembly. `insert_component` is not one, so code never puts back a component the model removed in access, such as a Wi-Fi card or a bracket: the model must put it back itself, in the swap, or the graph fails with a reversal error at the removal step. The prompt needs to say so.
- **GR-04, the retry loop.** The messages name the step, fact or group at fault and are written to be passed back to the model. After `--add-structure`, the pointers point into the built graph, not the model's document. They match the model's document only where the model wrote no reassembly steps and no `system` rules on the battery connector before its own, since code removes those first and appends its own after the model's; a pointer into a code-built step, rule or fact names something the model did not write.
- **Not checked here.** Tool names against the C8 asset manifest, `part_class` against `contracts/classes.yaml`, the layout against registration, and the lower-confidence marking for a related model's sources (report 5.3.5). A graph that does not decode at all reports only the decoder's first error, since `CORE-01`'s decoder stops there.
- **Size.** After review round 1: 1,399 lines of source (about 1,130 without blank lines and comments) and 1,075 of tests: above the 600 lines of `AGENTS.md` Section 4, step 5. If the owner wants a split, three parts stand alone: the validator (`Validator/`), the structure (`Structure/` and `StructureCheck.swift`), and the command (`AnchorValidate/`).
- **Edits to earlier tasks' files.** Only `core/Package.swift` (the executable product, its target and its test target). No `CORE-01` or `CORE-03` source file changed.

## Human checks still needed
None: the task has no Needs tags.

## Follow-ups proposed
- A root Makefile target, `make validate GRAPH=<file>`, calling `swift run --package-path core anchor-validate` (for `BOOT-02`, which owns the Makefile).
- Answer INC-34 (asked on #26). If the team wants the reading of reversal preconditions in the configuration rather than as the command's option, it is a C3 key under `core`, in its own pull request.
- Once #122 is answered, check each step's engagement objects against its action type.
- A check of tool names against the C8 manifest and part classes against `classes.yaml`, once both are fixed (`GR-02` or `GR-04`).
- Decode a graph field by field, so that a graph that does not decode reports all its decoding errors at once (a change to `CORE-01`'s decoder).

## Record
- Rules in the report that proved ambiguous: INC-34 in `docs/report-deltas.md`. In short: which preconditions a code-built reversal step carries; which steps reassembly undoes; what a reversal step is called and says; the battery rule with several covers or none; where a step's expected duration "from its action type" comes from.
