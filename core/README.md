# core/

AnchorCore, the guidance logic as a pure Swift package: graph model and validator, gate, sequencer, recovery planner, hazard rules and trigger policy, timers, session log, tracker, and the `anchor-replay` command. Foundation only, so it builds and is tested on Linux; the iOS app links it as a local package.

    cd core && swift test

Today it holds the procedure graph model, contract C1 (`CORE-01`): `ProcedureGraph(jsonData:)` reads a graph and `jsonData()` writes it. Fact kinds, action types and the other closed lists are enums that refuse any other term, and `FactKind` and `ActionType` carry report Tables 5.3 and 5.4. See `notes/CORE-01.md`.

Lane: CORE. Owner: H-SYS. Tasks: `PLAN.md` Section 8. Rules: `AGENTS.md`.
