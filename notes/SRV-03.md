# SRV-03: Resource store and versioned graph store

Status: done
Owner: Claude Code session "SRV-03: resource and graph store", supervised by KHa321Z
Pull request: #124
Human hours spent: 0 (planned: 4)

## What was built
- `server/anchor_server/store.py`: `GraphStore` (save, get, versions, latest) and `ResourceStore` (add, list), one JSON file per record under the store folder (`graphs/`, `resources/`). Graphs and resources are checked against C1 before they are saved.
- **Never overwritten.** A record is written to a temporary file in the same folder, synced to disk, then hard-linked to its name. The link fails if the name exists, so a version appears whole or not at all and never replaces another, even when two processes race. `os.replace` and `os.rename` are never called. A crash before the link leaves only a temporary file, which is never read.
- File names are the SHA-256 of the case-folded id: ids that differ only in case are one id on every disk, and `con` or `nul` never reach Windows as device names.
- C5 routes in `app.py`: `getLatestGraph`, `listGraphVersions`, `getGraph`, `listResources`, `addResource` (201; 409 for a stored id; 422 for a body that breaks C1). Query parameters are checked against C5's own parameter schemas.
- Tests: 153 in `server/tests/` (103 new), no network, GPU or real key; every store uses a temporary folder. One checks POSIX file modes and is skipped on Windows.

## How to run it
    python -m venv .venv && .venv/Scripts/python -m pip install -r requirements-dev.txt -e "./server[test]"
    make ci-srv

To serve, as in `notes/SRV-01.md`, plus the store folder, which has no default:

    ANCHOR_SERVER_API_KEY=<from the server's .env> ANCHOR_SERVER_STORE=<folder> python -m anchor_server

`--store FOLDER` overrides `ANCHOR_SERVER_STORE`. The server refuses to start without one.

Two optional settings choose between the readings of INC-37; unset means the proposed defaults:
- `ANCHOR_SERVER_VERSION_ORDER`: `saved` (default) or `created_at`.
- `ANCHOR_SERVER_IDENTICAL_RESAVE`: `refused` (default) or `no_op`.

## Results
None: this task measures nothing.

## Decisions
No ADR. Choices inside the lane, for the reviewer:
- C5 has no route that uploads a graph. Graphs are saved in-process through `GraphStore.save`, which the builder (GR lane) calls; the app exposes its store as `app.state.graphs`. Not a contract gap: C5 makes building the only way in (`startGraphBuild`).
- One record per file, read from disk on every request, no index and no cache. The stores hold tens of graphs, so listing is cheap, and two server processes see each other's saves.
- The order lock is per store object. One server process is the design (SRV-04). Two processes saving at once still cannot overwrite each other; they may take the same sequence number, and the save time, then the id, break the tie.

## Departures from the report or the plan
None. The cases the report leaves open are register entry INC-37 in `docs/report-deltas.md`: versions ordered by save (option `version_order`, or by `created_at`); an identical re-save refused (option `identical_resave`, or a no-op); a graph that passes C1 but failed the check is kept and listed, never the latest; ids that differ only in case are one; `versions` and `builds` are refused as ids; a resource `file` must stay inside the store.

## What the next task needs to know
- **GR lane (builds, GR-03 hand graphs):** call `app.state.graphs.save(graph)`. It raises `InvalidDocument` (breaks C1, or a reserved id) or `AlreadyStored`; a rebuild needs a new `graph_id`. It does not run Algorithm 1: set `validated` only after GR-02's validator has passed the graph.
- **GR-01 (seeding resources):** `POST /v1/resources` stores the metadata only. C5 has no route for the resource's bytes; put files under the store folder yourself and give their relative path as `file`.
- **C5 has no 422 on its GET routes.** A query that breaks C5 (no `model_id`, an unknown `task`, a `model_id` over 64 characters) gets a 422 problem, as every request that breaks C5 does since SRV-01. A `graph_id` C1 does not allow is a 404. Adding 422 to the GET routes in C5 would make this declared; it is a contract change for its own pull request.
- **Records** are `{"seq", "saved_at", "id", "graph" | "resource"}` JSON. Do not edit them by hand: a new version is a new record. On POSIX they get the mode of an ordinary new file (0666 less the umask, so 0644 under the usual umask), not `mkstemp`'s 0600, so a backup or `data/` sync under another account can read them.
- Back up the store folder with the rest of `data/` on the GPU PC (SRV-04).

## Human checks still needed
None for this task. SRV-04 sets `ANCHOR_SERVER_STORE` on the GPU PC.

## Follow-ups proposed
- **The INC-37 options as C3 keys** (`srv.version_order`, `srv.identical_resave`), if the lane owner wants them in the configuration rather than the server's environment.
- **422 on C5's GET routes** (above), and whether C1 should forbid `versions` and `builds` as a `graph_id` (INC-37). Both are contract changes for the lane owners.
- **SRV-04:** choose the store folder, inside `data/` so it is synced at a PC handover (AGENTS.md Section 13).

## Record
Nothing (the Record column is empty). No new dependencies.
