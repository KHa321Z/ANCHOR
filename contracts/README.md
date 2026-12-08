# contracts/

The interfaces between lanes, C1 to C10 (`PLAN.md` Section 5): JSON schemas, the OpenAPI file and their fixtures. Written by `BOOT-03`; after that, changed only as `AGENTS.md` Section 5 says.

Lane: BOOT. Owner: all three. Tasks: `PLAN.md` Section 8. Rules: `AGENTS.md`.

## Files

| Contract | File | Fixtures |
| --- | --- | --- |
| Shared names and enums | `vocabulary.schema.json` | (used by all) |
| C1 Procedure graph | `graph.schema.json` | `fixtures/graph/` |
| C2 Observations | `observations.schema.json` | `fixtures/observations/` |
| C3 Configuration | `config.schema.json`, values in `../config/anchor.default.json` | `fixtures/config/` |
| C4 Recording | `recording.md`, `recording-metadata.schema.json`, `recording-events.schema.json` | `fixtures/recording-*/` |
| C5 Server API | `server.openapi.yaml` (OpenAPI 3.1) | `fixtures/server/` |
| C6 Session log | `log.schema.json` | `fixtures/log/` |
| C7 Model card | `model-card.schema.json` | `fixtures/model-card/` |
| C8 Asset manifest | `asset-manifest.schema.json` | `fixtures/asset-manifest/` |
| C9 Class sheet | `classes.yaml`, checked by `classes.schema.json` | `fixtures/classes/` |
| C10 Widget commands | `widget-commands.schema.json` | `fixtures/widget-commands/` |

`contracts.yaml` lists them for the validator. Each fixture folder holds `valid/`, whose files must pass, and `invalid.yaml`, whose cases must fail at the place each names. A case is a valid fixture with one JSON Patch applied, so it breaks one rule only.

## Checking

```
make setup-boot                         # requirements-dev.txt and contracts/requirements.txt
python contracts/validate.py            # every contract, plus the checks across contracts
python contracts/validate.py --only C1  # one contract
make ci-boot                            # what CI runs: ruff, then pytest (which runs validate.py)
```

CI runs `make ci-boot` in the `ci` workflow. Conventions (versions, `$id`s, closed objects, units) are in `docs/decisions/ADR-BOOT-03-contract-conventions.md`.
