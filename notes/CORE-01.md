# CORE-01: Graph model with Codable structs; fact kinds and action types as enums (report Tables 5.3, 5.4)

Status: done, waiting for review
Owner: Claude Code cloud session (session_01VcA9aQJd2ySKyQQXaJHHTi), supervised by KHa321Z
Pull request: #121
Human hours spent: none yet; review time to come (planned: 4)

## What was built
- **The model.** C1, the procedure graph, as `Codable` value types in `core/Sources/AnchorCore/`: `ProcedureGraph`, `BuiltBy`, `RepairResource`, `Fact`, `FastenerGroup`, `Step`, `EngagementCue`, `Motion`, `HazardRule` and `LayoutEntry`. Field names follow C1 one for one.
- **The closed lists.** Each is an enum: fact kinds, fact values, action types, phases, widget classes, faces, edges, motions, fastener heads, and the rest. Decoding refuses any other term (invariant 2).
- **The report's tables.** `FactKind.values` is report Table 5.3. `ActionType` carries Table 5.4, row by row: `change`, `heldComponentChange` (release clip), `startedBy`, `defaultWidgets`, `reversal` and `isReversalType`.
- **Typed identifiers.** `FactID`, `StepID`, `ToolName` and the other identifiers are distinct types, so a step id cannot stand in for a fact id. Code never creates one; they are read from the graph.
- **Reading and writing.** `ProcedureGraph(jsonData:)` throws a typed `GraphDecodingError`. It carries a kind and a JSON Pointer to the place. `jsonData()` writes sorted keys, so the same graph always gives the same bytes.

## How to run it
    swift test --package-path core     # or: make test-core
    make ci-core                        # tests, then swift format lint --strict

Swift 6.1.2 on Linux, as in CI.

## Results
None: this task measures nothing. `make ci-core` passes, with 17 tests and 0 failures (Swift 6.1.2, Ubuntu 24.04).

## Decisions
No ADR. One choice, written here and in the code: what decoding checks and what it leaves to the validator.

**Decoding checks four things.**
- The JSON types.
- Required fields. A required field may be null but not absent: `tool`, `hazard`, `engagement_cue`, `reversal` and `reassembly_exception`. Any other field may be absent but not null.
- The closed lists. A fact's starting value must also be one its kind allows (Table 5.3; Algorithm 1's "vocabulary error").
- The C1 version. It reads any `0.1.x` and refuses any other version, naming both.

**Decoding skips unknown fields.** `ADR-BOOT-03-contract-conventions` says readers skip unknown fields. Closed objects bind writers and the CI validator, not decoding.

**Everything else in C1 is CORE-02's validator.** That is patterns, ranges, list sizes and uniqueness, and the conditional rules: the fastener group, the session facts, the hazard role, the battery connector's starting value, tap steps, fastener-step tools, reversal nulls, motion fields, `built_by`, layout `x`/`y` against `relative_to`, and the reserved source names. The three `#check` rules of `validate.py` and Algorithm 1 are the validator's too.

**Why the split.** Algorithm 1 returns every error at once, for the VLM to correct. Decoding stops at the first. Only what decoding must refuse to build the typed model is checked there.

## Departures from the report or the plan
None. One open question went into the register as **INC-32**.
- Report Table 4.10 types a step's expected duration as an integer. C1 allows any number above 0.
- The model follows C1 and uses `Double`, which reads every integer. If the team wants integers, C1 changes first.
- The question is also on issue #25.

## What the next task needs to know
- **CORE-02, the validator.** Port `contracts/fixtures/graph/invalid.yaml`. A run of all 27 cases through this reader, done once and not committed, gave:
  - 8 fail at decoding, each at its named place: 7 as `.vocabulary` and the missing `reassembly_exception` as `.missingField`.
  - 19 decode, and the validator must catch them: 15 C1 rules (see Decisions), the misspelt field, which readers skip, and the 3 `#check` rules.
  - Algorithm 1's vocabulary errors arrive as `GraphDecodingError` with kind `.vocabulary`.
  - Eight cases are copied by hand into the tests: the 7 vocabulary cases, and the misspelt field, which decoding skips. Each names the rule it mirrors, and the tests check that `invalid.yaml` still has that rule with the same patch and expected place. If CORE-02 changes a rule's wording, these tests say which one.
- **A decoded graph is a claim, not a validated graph.**
  - Properties are `public internal(set)`: code inside AnchorCore can add structure (CORE-02, invariant 3), and code outside it cannot edit a field by accident.
  - That does not protect a graph. Anyone can write JSON with `"validated": true` and decode it. As decoded, `validated` and everything else is what the document claims. Only the validator's own run may let a graph guide (invariant 4). See Follow-ups proposed.
  - The memberwise initialisers are internal, because `Fact`'s custom `init(from:)` is written by hand.
- **Unknown and misspelt keys.** Decoding skips them (ADR-BOOT-03), so they are gone from a `ProcedureGraph`. C1's closed objects (`"additionalProperties": false`, for example `invalid.yaml`'s `tools` for `tool` at `/steps/3`) can only be checked by a pass over the raw JSON, before or beside decoding. CORE-02 needs that pass.
- **Null in an optional field.** Refused at decoding as `.wrongType`, at the field's place. An optional field is left out when it has no value, never written as null. Only the five required-nullable fields above take null.
- **The tests read `contracts/` at run time.** They compare:
  - every closed list with `vocabulary.schema.json` and `graph.schema.json`;
  - every field, and whether it is required, with the schema;
  - the readable version with `x-version`.

  So a C1 change fails `ci-core` until the Swift model follows. That is intended: a contract change needs every user lane's approval (`AGENTS.md` Section 5).
- **Names that are not the JSON words.** `FactValue.noFixes` is `"none"` and `HazardRole.otherConnector` is `"none"`, so neither is confused with `Optional.none`. `Fact.Known` has `observed` and `assumed` only; the state's `inferred` belongs to CORE-04.
- **Foundation quirk.** A fraction in an integer field (`"group": 1.5`) is reported by Foundation with no place. The error is `.wrongType` at the root.
- **Fixture against Table 5.4.**
  - `plug_battery`'s cue lists `hand` and `tool`, but Table 5.4 starts plug connector with a hand, and 5.2.2 takes the cue's objects from the action type. Raised as issue #122 for the contract owners.
  - `flip_device` and `flip_back` have no cue, though Table 5.4 starts them with hands. C1 allows a null cue, and orientation has no target region, so this is consistent.
  - The tests check widgets, changes, preconditions on the target, reversals and phases against Table 5.4, not cue objects.
- **CORE-03 runs in parallel in the same module.** Its session has the list of public names this task adds, to avoid a duplicate type.

## Human checks still needed
None: the task has no hardware tag.

## Follow-ups proposed
- **For CORE-02 or CORE-04: make "validated" something only the validator can produce.** Today a graph's `validated` is whatever its JSON says (review round 1 of #121, R1). Either of these would let the type system keep invariant 4:
  - a type such as `ValidatedGraph` with an internal initialiser that only the validator calls, and which the sequencer requires; or
  - re-validation on every load, so a stored `validated` is never trusted.

  Not built here: it is the validator's and the sequencer's design, not the model's.
- A `Package.swift` resources entry is not needed: the tests find the contract files from their own path (`#filePath`).
- Size: about 612 lines of code in `Sources` and 548 in `Tests`, without blank and comment lines. That is past the rough 600 of `AGENTS.md` Section 4, `Sources` alone since review round 1 (the null checks). No split is proposed: the closed lists, the model and their tests only make sense together. The lane owner may decide otherwise.

## Record
Nothing: the task's Record column is "-". No new dependencies.
