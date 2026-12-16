"""The FastAPI app of C5 (``contracts/server.openapi.yaml``).

SRV-01 serves ``GET /health`` and ``GET /v1/config``. SRV-03 serves the graph
store (``getLatestGraph``, ``listGraphVersions``, ``getGraph``) and the resource
store (``listResources``, ``addResource``) over ``store.py``. The other C5 routes
come with their tasks: builds (GR lane) and outlines (SRV-02). Report 6.3.1: no route holds session state. Report 6.6.2:
messages are JSON.

Every request needs the server's API key in ``X-API-Key`` (PLAN.md 2.3, C5
``securitySchemes``), including requests for routes that do not exist, so an
unauthenticated caller learns nothing about the server. Errors are RFC 9457 problem
details (C5 ``Problem``). FastAPI's generated documentation routes are turned off:
C5 is the published interface, and they would be routes without the key.
"""

from __future__ import annotations

import hmac
import os
from collections.abc import Awaitable, Callable, Mapping
from dataclasses import dataclass
from http import HTTPStatus
from pathlib import Path
from typing import Annotated, Any

from fastapi import Body, FastAPI, Query, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse, Response
from starlette.exceptions import HTTPException as StarletteHTTPException

from . import __version__
from .config_service import ServedConfig, default_config_path
from .contracts import GRAPH_SCHEMA, Contracts, default_contracts_dir
from .store import (
    IDENTICAL_RESAVES,
    ORDER_SAVED,
    RESAVE_REFUSED,
    VERSION_ORDERS,
    AlreadyStored,
    GraphStore,
    InvalidDocument,
    ResourceStore,
)

API_KEY_HEADER = "X-API-Key"
CONFIG_HASH_HEADER = "X-Config-Hash"
PROBLEM_JSON = "application/problem+json"

# Environment variables the server reads at start. The key comes from the server's
# .env on the GPU PC (AGENTS.md Section 10); nothing here ever prints it.
ENV_API_KEY = "ANCHOR_SERVER_API_KEY"
ENV_CONFIG = "ANCHOR_SERVER_CONFIG"
ENV_CONTRACTS = "ANCHOR_SERVER_CONTRACTS"
ENV_REVISION = "ANCHOR_SERVER_REVISION"
# The folder of the resource and graph stores. It has no default: the store holds
# the team's graphs, so where it lives is the deployment's choice (SRV-04).
ENV_STORE = "ANCHOR_SERVER_STORE"
# The named options of INC-37 (store.py); unset means the proposed defaults.
ENV_VERSION_ORDER = "ANCHOR_SERVER_VERSION_ORDER"
ENV_IDENTICAL_RESAVE = "ANCHOR_SERVER_IDENTICAL_RESAVE"


class SettingsError(Exception):
    """The server cannot start with the settings it was given."""


@dataclass(frozen=True)
class Settings:
    """What the server needs to start. ``repr`` hides the key."""

    api_key: str
    config_path: Path
    contracts_dir: Path
    revision: str
    store_dir: Path | None = None
    version_order: str = ORDER_SAVED
    identical_resave: str = RESAVE_REFUSED

    def __post_init__(self) -> None:
        if not self.api_key:
            raise SettingsError(
                f"no API key: set {ENV_API_KEY} (C5 needs a key on every route)"
            )
        # Starlette reads header values as Latin-1, and HTTP servers strip the
        # whitespace around them, so only a printable ASCII key with no space at
        # either end can be matched as it was set (review round 1, R2).
        key = self.api_key
        if not (key.isascii() and key.isprintable()) or key != key.strip():
            raise SettingsError(
                f"{ENV_API_KEY} must be printable ASCII with no space at either end"
            )
        if self.store_dir is None or not str(self.store_dir):
            raise SettingsError(
                f"no store folder: set {ENV_STORE} (graphs and resources, SRV-03)"
            )
        if self.version_order not in VERSION_ORDERS:
            raise SettingsError(f"{ENV_VERSION_ORDER} must be one of {VERSION_ORDERS}")
        if self.identical_resave not in IDENTICAL_RESAVES:
            raise SettingsError(
                f"{ENV_IDENTICAL_RESAVE} must be one of {IDENTICAL_RESAVES}"
            )

    def __repr__(self) -> str:
        return (
            f"Settings(api_key=<hidden>, config_path={self.config_path!s}, "
            f"contracts_dir={self.contracts_dir!s}, revision={self.revision!r}, "
            f"store_dir={self.store_dir!s})"
        )

    @classmethod
    def from_env(cls, env: dict[str, str] | None = None) -> Settings:
        env = dict(os.environ) if env is None else env
        return cls(
            api_key=env.get(ENV_API_KEY, ""),
            config_path=Path(env.get(ENV_CONFIG) or default_config_path()),
            contracts_dir=Path(env.get(ENV_CONTRACTS) or default_contracts_dir()),
            revision=env.get(ENV_REVISION) or __version__,
            store_dir=Path(env[ENV_STORE]) if env.get(ENV_STORE) else None,
            version_order=env.get(ENV_VERSION_ORDER) or ORDER_SAVED,
            identical_resave=env.get(ENV_IDENTICAL_RESAVE) or RESAVE_REFUSED,
        )


def problem(
    status: int, detail: str | None = None, headers: Mapping[str, str] | None = None
) -> JSONResponse:
    """An RFC 9457 problem document (C5 ``Problem``), keeping any headers the
    status needs, such as ``Allow`` on a 405 (RFC 9110 Section 15.5.6)."""
    body: dict[str, Any] = {"title": HTTPStatus(status).phrase, "status": status}
    if detail:
        body["detail"] = detail
    return JSONResponse(
        body, status_code=status, media_type=PROBLEM_JSON, headers=headers
    )


def key_matches(given: str | None, expected: str) -> bool:
    """Constant-time comparison of the presented key with the server's.

    The server's key is printable ASCII (Settings), so its UTF-8 and Latin-1
    bytes are the same, and any other presented value simply does not match.
    """
    if given is None:
        return False
    return hmac.compare_digest(given.encode("utf-8"), expected.encode("utf-8"))


def create_app(settings: Settings) -> FastAPI:
    """Build the app. Raises ContractError or ConfigError if it cannot serve C5."""
    contracts = Contracts.load(settings.contracts_dir)
    openapi = contracts.load_openapi()
    versions = contracts.versions(openapi)
    config = ServedConfig.load(settings.config_path, contracts)
    if settings.store_dir is None:  # Settings refuses None; this is for the type
        raise SettingsError(f"no store folder: set {ENV_STORE}")
    graphs = GraphStore(
        settings.store_dir,
        contracts,
        version_order=settings.version_order,
        identical_resave=settings.identical_resave,
    )
    resources = ResourceStore(settings.store_dir, contracts)
    # C5's own schemas for the query parameters, so no limit is copied into code.
    model_id_schema = contracts.openapi_validator(
        openapi, "/components/parameters/ModelId/schema"
    )
    task_schema = contracts.openapi_validator(
        openapi, "/components/parameters/Task/schema"
    )
    graph_id_schema = contracts.validator(GRAPH_SCHEMA, "/properties/graph_id")

    def checked(model_id: str, task: str | None = None) -> None:
        """A query that breaks C5 is a 422, as for any request that breaks C5."""
        bad = not model_id_schema.is_valid(model_id)
        if task is not None:
            bad = bad or not task_schema.is_valid(task)
        if bad:
            raise RequestValidationError([{"msg": "query breaks C5"}])

    app = FastAPI(
        title=openapi["info"]["title"],
        version=settings.revision,
        docs_url=None,
        redoc_url=None,
        openapi_url=None,
        # A trailing slash is a 404 problem, not a 307 to a URL C5 does not have
        # (review round 1, R3).
        redirect_slashes=False,
    )

    @app.middleware("http")
    async def require_api_key(
        request: Request, call_next: Callable[[Request], Awaitable[Response]]
    ) -> Response:
        if not key_matches(request.headers.get(API_KEY_HEADER), settings.api_key):
            return problem(401, f"missing or wrong {API_KEY_HEADER}")
        return await call_next(request)

    @app.exception_handler(StarletteHTTPException)
    async def http_problem(request: Request, exc: StarletteHTTPException) -> Response:
        detail = str(exc.detail) if exc.detail else None
        return problem(exc.status_code, detail, exc.headers)

    @app.exception_handler(RequestValidationError)
    async def invalid_problem(
        request: Request, exc: RequestValidationError
    ) -> Response:
        return problem(422, "the request does not follow C5")

    @app.get("/health", operation_id="getHealth", tags=["health"])
    async def get_health() -> dict[str, Any]:
        """C5 ``Health``: up, with the code revision and the contract versions."""
        return {
            "status": "ok",
            "version": settings.revision,
            "contracts": versions,
            "graph_build_vlm": config.graph_build_vlm,
        }

    @app.get("/v1/config", operation_id="getConfig", tags=["config"])
    async def get_config() -> Response:
        """C5 ``getConfig``: the C3 document's bytes, unchanged, with their hash."""
        return Response(
            content=config.body,
            media_type="application/json",
            headers={CONFIG_HASH_HEADER: config.sha256},
        )

    app.state.graphs = graphs
    app.state.resources = resources

    # Plain ``def`` routes: store I/O runs in the thread pool, off the event loop.
    # /v1/graphs/versions is declared before /v1/graphs/{graph_id}, so it is never
    # read as a graph id; the store refuses that id anyway (INC-37).

    @app.get("/v1/graphs", operation_id="getLatestGraph", tags=["graphs"])
    def get_latest_graph(
        model_id: str = Query(), task: str = Query()
    ) -> dict[str, Any]:
        """C5 ``getLatestGraph``: the newest validated version (invariant 4)."""
        checked(model_id, task)
        graph = graphs.latest(model_id, task)
        if graph is None:
            raise StarletteHTTPException(
                404, f"no validated graph for {model_id} and {task}"
            )
        return graph

    @app.get("/v1/graphs/versions", operation_id="listGraphVersions", tags=["graphs"])
    def list_graph_versions(
        model_id: str = Query(), task: str = Query()
    ) -> list[dict[str, Any]]:
        """C5 ``listGraphVersions``: every saved version, newest first (6.7.3)."""
        checked(model_id, task)
        return graphs.versions(model_id, task)

    @app.get("/v1/graphs/{graph_id}", operation_id="getGraph", tags=["graphs"])
    def get_graph(graph_id: str) -> dict[str, Any]:
        """C5 ``getGraph``: one exact version, as a session log names it (4.9.1)."""
        graph = graphs.get(graph_id) if graph_id_schema.is_valid(graph_id) else None
        if graph is None:
            raise StarletteHTTPException(404, f"no graph {graph_id!r}")
        return graph

    @app.get("/v1/resources", operation_id="listResources", tags=["resources"])
    def list_resources(model_id: str = Query()) -> list[dict[str, Any]]:
        """C5 ``listResources``: resources written for this exact model (FR-21)."""
        checked(model_id)
        return resources.list(model_id)

    @app.post(
        "/v1/resources", operation_id="addResource", tags=["resources"], status_code=201
    )
    def add_resource(resource: Annotated[Any, Body()]) -> Response:
        """C5 ``addResource``: stored once, never replaced (409 if the id is taken)."""
        if not isinstance(resource, dict):
            return problem(422, "the resource breaks C1: not an object")
        try:
            stored = resources.add(resource)
        except InvalidDocument as exc:
            return problem(422, str(exc))
        except AlreadyStored as exc:
            return problem(409, str(exc))
        return JSONResponse(stored, status_code=201)

    return app
