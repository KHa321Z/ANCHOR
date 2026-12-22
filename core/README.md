# core/

AnchorCore, the guidance logic as a pure Swift package: graph model and validator, gate, sequencer, recovery planner, hazard rules and trigger policy, timers, session log, tracker, and the `anchor-replay` command. Foundation only, so it builds and is tested on Linux; the iOS app links it as a local package.

    cd core && swift test

Today it holds the procedure graph model, contract C1 (`CORE-01`): `ProcedureGraph(jsonData:)` reads a graph and `jsonData()` writes it. Fact kinds, action types and the other closed lists are enums that refuse any other term, and `FactKind` and `ActionType` carry report Tables 5.3 and 5.4. See `notes/CORE-01.md`.

The validator (`CORE-02`, report Algorithm 1) is what makes a decoded graph usable for guidance: `ValidatedGraph(jsonData:)` returns a graph only if it passes, and `GraphValidator.errors(inJSON:)` lists every error with its kind and JSON Pointer. `addingStructure()` adds the reversal steps, reassembly phase, battery rules and pending fixes that code owns (report 5.3.2). The `anchor-validate` command does both from the shell; see `notes/CORE-02.md`.

    swift run --package-path core anchor-validate contracts/fixtures/graph/valid/fixture-storage.json

`anchor-replay` (`CORE-09`, report 6.7.6) runs a whole session without a device: a graph and an observation stream (C2) in, the session log (C6) and the widget timeline (C10 snapshots) out. The same inputs always give the same bytes. See `notes/CORE-09.md`.

    swift run --package-path core anchor-replay --graph contracts/fixtures/graph/valid/fixture-storage.json \
        --observations core/Tests/Replay/session.observations.jsonl --config config/anchor.default.json \
        --assets contracts/fixtures/asset-manifest/valid/fixture-manifest.json --log log.jsonl --widgets widgets.jsonl

Lane: CORE. Owner: H-SYS. Tasks: `PLAN.md` Section 8. Rules: `AGENTS.md`.
