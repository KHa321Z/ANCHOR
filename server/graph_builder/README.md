# server/graph_builder/

Builds procedure graphs from repair resources through the hosted VLM; every graph passes the validator before use.

- `anchor_graph_builder/validator.py` (GR-02): checks a graph by running `anchor-validate` from `core/`. How to build the program and point the server at it: `notes/GR-02.md`. Why: `docs/decisions/ADR-GR-02-validator-bridge.md`.

Lane: GR. Owner: H-SYS. Tasks: `PLAN.md` Section 8. Rules: `AGENTS.md`.
