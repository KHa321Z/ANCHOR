# ADR-GR-02: The server validates graphs by running `anchor-validate`

Status: proposed
Date: 2026-12-22
Task: GR-02

## Context

FR-20 and report 5.3.4 require every built graph to pass Algorithm 1 before it is saved, with its errors sent back to the VLM for a corrected graph. `CORE-02` wrote those rules, and the safety structure code adds (report 5.3.2, `AGENTS.md` invariant 3), in Swift, with the `anchor-validate` command. The server is Python. `PLAN.md` GR-02 leaves two ways open: the server calls the command, or a Python twin runs against the same fixtures.

## Options

- **The server runs `anchor-validate`.** One set of rules: the graph the server passes is checked by the same code as the app's. It costs a Swift build on the GPU PC, a process per check, and handling a program that is missing, stuck or broken.
- **A Python twin.** Nothing extra to deploy. It costs a second copy of the validator and of the code-added structure (about 1,400 lines of Swift), changed twice for every register answer. The C1 fixtures cover each rule once or not at all, so the copies could disagree on a real graph and no test would show it. The rules concerned are the safety ones.

## Decision

The server runs the `anchor-validate` program for every check. There is no Python copy of its rules.

- `server/graph_builder/anchor_graph_builder/validator.py` runs it without a shell and with a timeout. The graph goes in a temporary file, never on the command line.
- The program's path and the timeout are server settings, `ANCHOR_SERVER_VALIDATOR` and `ANCHOR_SERVER_VALIDATOR_TIMEOUT`, read from the environment, with no default.
- A graph is marked `validated` only after the program has passed it. A missing program, a crash, a timeout or output that does not make sense raises an error of its own: the graph is then neither valid nor invalid.

## Consequences

- **Deployment (`HW-05`, `SRV-04`).** The GPU PC needs the program built for the system the server runs in. On Linux, or on Windows with the server inside WSL2, that is the Linux build. Built with `--static-swift-stdlib`, it runs without a Swift installation, so it can be built on another x86-64 Linux machine with a compatible system and copied over. A server running on Windows itself would need a Windows build; the bridge has no Linux-only code, but that route is untested. The program is never committed.
- **It must match the checkout.** The program has no version to check, so an old build applies old rules without saying so. Rebuild it whenever `core/` changes, as part of updating the server.
- **No program, no builds.** If the program does not run, no graph can be built. Saved graphs are still served, since nothing here runs when a graph is read.
- **Tests.** CI's Python jobs have no Swift, so they use a stand-in program; the tests against the real one run where `ANCHOR_SERVER_VALIDATOR` is set.
- **Revisit** if the server must run where Swift cannot be built for it.
