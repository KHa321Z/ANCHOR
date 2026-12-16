# CORE-08: Session log writer (C6)

Status: done
Owner: Claude Code cloud session `session_01VcA9aQZbh2twHcDPosDsxS`, supervised by KHa321Z
Pull request: #125
Human hours spent: none recorded yet; the review is still to come (planned: 2)

## What was built
- **The log as Swift values.** `core/Sources/AnchorCore/SessionLog/` models contract C6 field for field: `SessionLog.Header`, `Event`, `StateEntry` and `VLMCall`. The closed lists are enums: event types, labels, mistake kinds, sources, VLM reasons, call outcomes, images, verdicts and session outcomes. Graph terms come from CORE-01 (`FactValue`, `WidgetClass`, `StepID`, ...), and `known` is the gate's `Gate.Known`. Report Table 4.10, 4.9.1, 6.6 ("Log event") and 6.7.3.
- **The writer.** `SessionLog.Writer(header:)` checks the header and writes its line. `line(for:)` checks each event and writes its line. It refuses any line C6 would reject, and enforces C6's two file rules: the header comes first, and `t` never decreases. A refusal is a typed `SessionLog.LineError`, with a kind, the line number and a JSON Pointer, at the place `contracts/validate.py` reports. `SessionLog.document(header:events:)` writes a whole log.
- **No I/O and no clock.** The caller appends each line to the file and gives every time. `SessionLog.timestamp(_:in:)` formats `started_at` with its UTC offset.
- **The bytes.** Keys are sorted, so the same input always gives the same bytes (CORE-09 needs this). Every line ends in a line feed. JSON escapes every control character. The writer also escapes U+0085, U+2028 and U+2029, so a reader that splits with Python's `str.splitlines`, as `validate.py` does, reads the same lines.
- **`Header(sessionID:graph:…)`** takes the model, task, graph id and graph origin from the `ProcedureGraph` in use (INC-36).

## How to run it
```
make ci-core                                     # Swift tests, then swift format lint --strict
make setup-boot                                  # pinned ruff, pytest and validator dependencies
python core/Tests/SessionLog/check_schema.py     # the writer's files against the C6 schema
```
After a deliberate change to the writer's output, rewrite the checked files, then run the schema check:
```
ANCHOR_WRITE_LOG_FILES=1 swift test --package-path core --filter SessionLogWriterTests
```

## Results
None: the task measures nothing.
- **Swift 6.1.2 (Linux x86_64, the CI image's version).** `make ci-core` passes 61 tests, 11 of them new, with 0 failures; `swift format lint --strict` is clean.
- **Python 3.11.18.** `check_schema.py` passes the three checked files (55 lines) and its self-test. `make ci-boot` passes 279 tests.
- **Mutations.** Nine mutations of the writer each failed at least one test: unsorted keys; no U+2028 escape; the time check off by one second; confidence allowed with an override; `loosened` from any source; a warning with any widget; a version bump; 1.5 allowed as a confidence; the answered-call results rule off.
- **The schema check fails a bad file.** It failed a copy of a checked file with a confidence of 1.93, at `/1/state/cover/confidence`, and a copy with an unescaped U+2028.

## Decisions
No ADR.

**How "log lines validate against the schema" is checked.** The proof has two halves, both in CI:
1. `SessionLogWriterTests` (in `make ci-core`) checks that the writer writes `core/Tests/SessionLog/*.jsonl` byte for byte. The three files are:
   - `fixture-session` and `captive-screws`, the contract's two valid fixtures, transcribed into Swift values. The test also checks that they equal the fixtures, line by line and value for value.
   - `coverage`, which uses every C6 field and every value of every closed list, except one session outcome per log.
2. `.github/workflows/core-log-schema.yml` runs `core/Tests/SessionLog/check_schema.py`. That validates every line of those files against `contracts/log.schema.json`, with the registry and validator of `contracts/validate.py`. It also checks the header-first and `t` rules, and that `str.splitlines` finds the same lines. Before that, it checks that it fails every C6 case of `invalid.yaml`, a header on line 1, and a time that goes back.

**Why not in `make ci-core`.** The Makefile is BOOT's, and `check_pr.py` treats it as a gate file (`AGENTS.md` Section 5). The `swift:6.1.2-noble` image of the `ci-core` job has neither Python nor `jsonschema`. A lane workflow is the CORE lane's own path, so the check went there.

**The other C6 rules, in Swift.** The writer checks every rule of C6, so that it never writes a line the schema rejects. The tests show this rule by rule:
- Each case of `contracts/fixtures/log/invalid.yaml` that the test names is either refused at the place the case names (14 cases), or cannot be written, because a type rules it out (12: a closed list, a required field or a closed object). Today that is every case.
- The test fails if a case it names is renamed or removed, or now fails at another place. A case added to `invalid.yaml` does not fail it: `check_schema.py`'s self-test applies every C6 case, so a contracts-only pull request can add one, and its Swift mirror follows in a core pull request. The same holds for a new valid fixture (review round 1, R2).
- The test fails if a closed list, a required field or a property of C6 changes and the Swift types do not follow.

## Departures from the report or the plan
- **INC-36 (new, open), three points.**
  - The header's graph origin is copied from the graph. The C6 fixture disagrees with the C1 fixture graph on `hand_reviewed`.
  - The writer enforces no order of `session_start` and `session_end`.
  - `assumed` is allowed in any state entry, as C6 allows.
- C6 itself is unchanged.

## What the next task needs to know
- **Using it (CORE-04, CORE-09).** Build the header with `SessionLog.Header(sessionID:graph:startedAt:framesRecorded:configHash:app:replay:)`, then `var writer = try SessionLog.Writer(header:)`. Write `writer.headerLine` first, then `try writer.line(for: event)` for each event, in order. A refused line changes nothing in the writer.
- **Names.** Every type is nested in `SessionLog`, so nothing clashes with CORE-02, CORE-04 or CORE-07. `SessionLog.Label`, `MistakeKind`, `Source` and `VLMCall.Reason` repeat vocabulary lists that those tasks also need. Whoever merges second may make one side a `typealias` of the other. `StateEntry.known` is `Gate.Known`; if CORE-04 replaces that type, this follows.
- **Mapping the gate's output.** The gate's `FactUpdate.sources` are C9 strings: map them with `SessionLog.Source(rawValue:)`.
- **Writing only.** The types are `Encodable`. There is no Swift reader, and so no version check on reading. EV reads logs in Python: `check_schema.py`'s `problems()` checks one log's text.
- **Not checked by the writer.**
  - Whether each state source maps to the fact's kind in C9. That needs the graph and `classes.yaml`. `validate.py` checks it for the contract's fixtures only, and C2's schema already ties each reading's source to the kinds C9 maps it to.
  - Whether a state's fact is in the graph, and its value one its kind allows (Table 5.3).
  - Whether a text holds a name (NFR-07).
  - The event order points of INC-36.
- **`config_hash`** is the caller's: Foundation on Linux has no SHA-256.
- **The checked files.** `core/Tests/SessionLog/.gitattributes` keeps them LF, so the byte comparison also holds on Windows checkouts.
- **`core-log-schema` is not a required check.** `main` requires `ci` and `check_pr` only. A failure shows on the pull request but does not block the merge (see Follow-ups proposed).
- **Size.** About 480 lines of source code and 580 of tests, without blank and comment lines, plus 96 of Python and 29 of workflow. That is past the rough 600 of `AGENTS.md` Section 4. No split is proposed: the writer and its schema check only prove the task together, and most of the tests are the two fixtures and the coverage log written out. The lane owner may decide otherwise.

## Human checks still needed
None: the task has no Needs tags.

## Follow-ups proposed
- **BOOT.** Make `core-log-schema` a required status check on `main`, or run `check_schema.py` from `ci.yml` after `make ci-core`, so a writer change that breaks C6 cannot merge.
- **Contract owners.** Answer INC-36. If the header's origin is the graph's own record, set `hand_reviewed` to false in `contracts/fixtures/log/valid/fixture-session.jsonl`, in its own contract pull request; the transcription in `SessionLogTestSupport.swift` then follows.
- **CORE-04 and CORE-07.** Share one type each for labels, mistake kinds, sources and VLM reasons with the log, as above.

## Record
Nothing: the task's Record column is "-". No new dependencies: the schema check uses `jsonschema`, `referencing` and `PyYAML`, already pinned in `contracts/requirements.txt` by BOOT-03.
