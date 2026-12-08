# ADR-BOOT-03: Contract conventions

Status: proposed (accepted when all three humans approve the BOOT-03 pull request)
Date: 2026-12-08
Task: BOOT-03

## Context

Ten contracts (`PLAN.md` Section 5) are read by Swift on Linux, Swift on iOS, Python and a FastAPI server. They change through separate pull requests after BOOT-03 (`AGENTS.md` Section 5). Each lane must be able to check its output against them without running the others' code.

## Decision

- **Format.** JSON Schema 2020-12 for every JSON contract. C5 is OpenAPI 3.1, whose schemas are 2020-12 and refer to the JSON schemas by relative `$ref`. C5 covers the server only; in-session VLM calls go from the app to the provider and are recorded in C6 (INC-06). C4's clip folder is prose (`recording.md`) with schemas for its two JSON files. C9 is YAML checked by `classes.schema.json`.
- **One vocabulary.** Names used by several contracts (tasks, fact kinds and values, action types, phases, faces, regions, labels, mistake kinds, VLM reasons, widget classes, motion primitives, timestamps, hashes, session ids) live once in `contracts/vocabulary.schema.json`. A closed list is an `enum` there; invariant 2 is then a schema rule, not a code rule.
- **Register IDs.** Where a contract follows an entry in the register of inconsistencies (`docs/report-deltas.md`), its description cites the `INC-nn` ID (AGENTS.md Section 2).
- **Identity and version.** Each schema's `$id` is `https://github.com/KHa321Z/ANCHOR/raw/main/contracts/<file>`; it is a name, never fetched (the validator registers every local file under its `$id`). Each schema carries `x-contract` (C1 to C10) and its own `x-version`. Contracts are versioned separately; there is no shared contract version. Each file states the version of its contract in its header or metadata: the top-level `schema_version` of a JSON or YAML document (C1, C3, C7, C8, C9, and each C10 command), the header line of a JSON Lines stream (C2, C6), or `metadata.json` of a C4 clip folder. C5 reports the version of each contract it follows in `Health.contracts`. Each schema checks `schema_version` against its own `x-version`, and validate.py checks that the two agree (corrected in review round 1: v0 had one shared pattern in the vocabulary).
- **Evolution.** A contract version is MAJOR.MINOR.PATCH, and while MAJOR is 0, MINOR plays the role of MAJOR.
  - *Compatible (patch, 0.1.x to 0.1.x+1):* a new optional field, a new optional key in `config/anchor.default.json` under the lane's namespace, or a clearer description. Every document valid under the old schema stays valid under the new one. It goes in the task's pull request with the lane owner's approval (`AGENTS.md` Section 5).
  - *Breaking (minor, 0.1 to 0.2):* everything else. That covers removing, renaming or retyping a field. It covers making an optional field required, or changing a unit, a frame or a meaning. It covers adding or removing a value of a closed list (a fact kind, a value, an action type, a widget class, a source), because each value is handled by code (invariant 2), and tightening or loosening a constraint. It also covers changing a value from report Table 6.3. A breaking change needs the separate pull request of `AGENTS.md` Section 5, approved by every lane owner who uses the contract.
  - *Readers.* A reader accepts any patch of the MAJOR.MINOR it was built for. It ignores an optional field it does not know, and it never fails on one: Swift `Codable` and Python decoding skip unknown keys. It refuses a document of another MAJOR.MINOR with an error that names both versions, and never guesses at it. The closed objects below bind writers and the validator in CI, not decoding.
  - *Writers.* A writer writes the `x-version` of the schema it was built against. It never writes a field before the schema that defines it has merged. The writer's and the readers' updates for a breaking change land together, so no writer runs ahead of its readers.
- **Closed objects.** Every object sets `additionalProperties: false`, so a misspelt field fails instead of being ignored. A lane adds a field only through the contract change process.
- **Names.** Identifiers and enum values are lower snake case. Settings keep the report's own names (`c_high`, `t_conf`, `tau.W5` for τ_W5, `theta` for θ).
- **Units.** As `AGENTS.md` Section 7: metres in 3D, millimetres on the mat and face, 0 to 1 for layout, seconds on a monotonic clock, scores 0 to 1, timestamps ISO 8601 with their UTC offset. Units are in field names where they could be mistaken (`latency_ms`, `height_m`, `face_size_mm`).
- **Fixtures.** Each contract has `fixtures/<name>/valid/` and `invalid.yaml`. An invalid case is a valid fixture with a JSON Patch, and names the place it must fail (a JSON pointer, or `#check` for a rule JSON Schema cannot state). A case counts only if an error is reported at that place or inside it. Any error elsewhere, including at an ancestor or the root, fails the case. So each case tests exactly one rule, at the place where that rule fires. A missing required field and an unknown field (`additionalProperties: false`) fire at the object, so those cases name the object. A field forbidden by `"name": false` fires at the field. The root is matched only by `expect: ""`. (Corrected in review round 1: v0 also counted an error at an ancestor of the place, so a root error could pass any case.)
- **Rules beyond JSON Schema** (comparisons between settings, uniqueness by name, references inside a document, agreement between contracts) are small named functions in `contracts/validate.py`, run on fixtures only. Lanes that produce these documents test the same rules in their own code.

## Consequences

- Swift and Python code generate types from, or test against, one file per contract.
- Closed objects make every addition a reviewed contract change; that is the intended cost.
- The `$id` URLs resolve only once the repository's `main` has the files. Nothing depends on fetching them.
