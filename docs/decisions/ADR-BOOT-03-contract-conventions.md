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
- **Identity and version.** Each schema's `$id` is `https://github.com/KHa321Z/ANCHOR/raw/main/contracts/<file>`; it is a name, never fetched (the validator registers every local file under its `$id`). Each schema carries `x-contract` (C1 to C10) and `x-version`. Each document carries `schema_version`, which must match `0.1.x`. A new optional field bumps the patch number; a changed or removed field moves to 0.2.0 and needs the separate pull request of `AGENTS.md` Section 5.
- **Closed objects.** Every object sets `additionalProperties: false`, so a misspelt field fails instead of being ignored. A lane adds a field only through the contract change process.
- **Names.** Identifiers and enum values are lower snake case. Settings keep the report's own names (`c_high`, `t_conf`, `theta.W5`).
- **Units.** As `AGENTS.md` Section 7: metres in 3D, millimetres on the mat and face, 0 to 1 for layout, seconds on a monotonic clock, scores 0 to 1, timestamps ISO 8601 with their UTC offset. Units are in field names where they could be mistaken (`latency_ms`, `height_m`, `face_size_mm`).
- **Fixtures.** Each contract has `fixtures/<name>/valid/` and `invalid.yaml`. An invalid case is a valid fixture with a JSON Patch, and names the place it must fail (a JSON pointer, or `#check` for a rule JSON Schema cannot state). The validator fails a case that passes, fails elsewhere, or fails for a second reason, so each case tests exactly one rule.
- **Rules beyond JSON Schema** (comparisons between settings, uniqueness by name, references inside a document, agreement between contracts) are small named functions in `contracts/validate.py`, run on fixtures only. Lanes that produce these documents test the same rules in their own code.

## Consequences

- Swift and Python code generate types from, or test against, one file per contract.
- Closed objects make every addition a reviewed contract change; that is the intended cost.
- The `$id` URLs resolve only once the repository's `main` has the files. Nothing depends on fetching them.
