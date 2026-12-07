# core/

AnchorCore, the guidance logic as a pure Swift package: graph model and validator, gate, sequencer, recovery planner, hazard rules and trigger policy, timers, session log, tracker, and the `anchor-replay` command. Foundation only, so it builds and is tested on Linux; the iOS app links it as a local package.

    cd core && swift test

Today it holds a placeholder type and one test, so the app and CI have something to link. `CORE-01` starts the real code.

Lane: CORE. Owner: H-SYS. Tasks: `PLAN.md` Section 8. Rules: `AGENTS.md`.
