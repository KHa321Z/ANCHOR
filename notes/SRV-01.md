# SRV-01: FastAPI skeleton per C5: API-key check, configuration service, health, mocked tests

Status: done
Owner: Claude Code session "SRV-01: FastAPI server skeleton", supervised by KHa321Z
Pull request: #117
Human hours spent: 0 (planned: 5)

## What was built
- `server/anchor_server/app.py`: `create_app(settings)` builds the FastAPI app of C5 (`contracts/server.openapi.yaml`). It serves `GET /health` (C5 `Health`) and `GET /v1/config` (C3 document plus `X-Config-Hash`).
- **API-key check.** A middleware checks `X-API-Key` on every request, in constant time, before routing. So a wrong or missing key gets 401 even on a route that does not exist. FastAPI's `/docs`, `/redoc` and `/openapi.json` are off: C5 is the published interface.
- **Errors** are RFC 9457 problem details (`application/problem+json`, C5 `Problem`): 401, 404, 405 (with `Allow`) and 422. A trailing slash is a 404, not a redirect.
- **The key** must be printable ASCII with no space at either end, or the server refuses to start: Starlette reads headers as Latin-1 and HTTP servers strip surrounding spaces.
- **Configuration service** (`config_service.py`). It reads one C3 document at start, checks it against `contracts/config.schema.json`, and refuses to start if it fails. It serves the file's bytes unchanged; `X-Config-Hash` is their SHA-256.
- **Health** reports the code revision, the versions of C1, C3 and C5 read from the contract files (start fails if one contract's files disagree), and C3 `vlm.graph_build`.
- `python -m anchor_server` runs it under uvicorn. Tests in `server/tests/` (50) use no network, GPU or real key.

## How to run it
    python -m venv .venv && .venv/Scripts/python -m pip install -r requirements-dev.txt -e "./server[test]"
    make ci-srv          # or: ruff check/format --check server (excluding graph_builder, vlm); pytest -q server/tests
    make test-server

To serve (the key comes from the environment only, never the command line):

    ANCHOR_SERVER_API_KEY=<from the server's .env> python -m anchor_server --host 127.0.0.1 --port 8000

Settings, all from the environment:
- `ANCHOR_SERVER_API_KEY`, required.
- `ANCHOR_SERVER_CONFIG`: the C3 document to serve. The default is `config/anchor.default.json` of the checkout. `--config` overrides it.
- `ANCHOR_SERVER_CONTRACTS`: the `contracts/` folder; the default is the checkout's. `--contracts` overrides it.
- `ANCHOR_SERVER_REVISION`: the default is `git rev-parse --short HEAD` of the checkout, then the package version.

## Results
None: this task measures nothing.

## Decisions
No ADR. Choices made inside the lane, for the reviewer:
- The key check covers unknown routes too (middleware, not a per-route dependency), so 401 comes before 404.
- The configuration is read once at start, not per request. To change the bench override, edit the file and restart. That keeps one hash per server run, and an invalid file can never be served.
- Health reports C1, C3 and C5 only, the contracts the server follows, not every contract in the folder.

## Departures from the report or the plan
None.

## What the next task needs to know
- **Adding a C5 route.** Add it in `create_app`, with the `operationId` from C5. Then move that id from `PENDING` to `SERVED` in `server/tests/test_contract.py`. The contract tests fail until the app's routes, their methods and paths match C5, and every reply is checked against the schema C5 gives for its status. Pending: SRV-03 (graphs, versions, resources), SRV-02 (`segment`), GR lane (builds).
- `check_reply` in `test_contract.py` validates a reply against C5 with the relative `$ref`s into the other contract files resolved. Reuse it for new routes.
- **No tunable numbers here.** Host and port are deployment arguments with uvicorn's defaults. No `srv.*` configuration key was needed, so C3 is unchanged. A key-length rule, timeouts or upload limits would need `srv.*` keys in C3 first.
- **Run mode.** The server does not read `.env` itself. Start it with the variables loaded, for example `uvicorn --env-file` or a service unit (SRV-04).
- **Line endings.** The config hash covers the bytes on disk, so a Windows checkout with CRLF gives a different hash from a Linux one. The app logs whatever hash it received, so this is consistent per server.
- **Test warning.** Starlette 1.10 warns that its test client prefers `httpx2` over `httpx`. Tests pass; switch when Starlette drops `httpx`.

## Human checks still needed
None for this task. SRV-04 runs it on the GPU PC behind Tailscale.

## Follow-ups proposed
- **Line endings of the served configuration** (review round 1, R5). Add `config/*.json text eol=lf` to `.gitattributes`, so that `X-Config-Hash` is the same on a Windows checkout as for the committed file. `.gitattributes` belongs to BOOT-02, so this is for its owner. Until it lands, SRV-04 should serve from an LF checkout.
- **A minimum API-key length**, checked at start, as a `srv.*` key in C3. It needs the lane owner's approval for the new key.

## Record
Nothing (the Record column is empty). New dependencies, all pinned in `server/pyproject.toml`:

| Package | Version | Licence | Use |
| --- | --- | --- | --- |
| fastapi | 0.168.1 | MIT | the app (brings Starlette, BSD-3-Clause, and Pydantic, MIT) |
| uvicorn | 0.57.0 | BSD-3-Clause | the ASGI server for `python -m anchor_server` |
| jsonschema | 4.26.0 | MIT | checks the served configuration against C3 (as in `contracts/requirements.txt`) |
| referencing | 0.37.0 | MIT | resolves the contracts' `$ref`s |
| PyYAML | 6.0.3 | MIT | reads C5 for the contract versions |
| httpx (test) | 0.29.0 | BSD-3-Clause | FastAPI's `TestClient` |
| openapi-spec-validator (test) | 0.9.0 | Apache-2.0 | checks C5 itself |
