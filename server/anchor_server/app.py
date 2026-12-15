"""The FastAPI app of C5 (``contracts/server.openapi.yaml``).

SRV-01 serves ``GET /health`` and ``GET /v1/config``. The other C5 routes come
with their tasks: the graph and resource stores (SRV-03), builds (GR lane) and
outlines (SRV-02). Report 6.3.1: no route holds session state. Report 6.6.2:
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
from typing import Any

from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse, Response
from starlette.exceptions import HTTPException as StarletteHTTPException

from . import __version__
from .config_service import ServedConfig, default_config_path
from .contracts import Contracts, default_contracts_dir

API_KEY_HEADER = "X-API-Key"
CONFIG_HASH_HEADER = "X-Config-Hash"
PROBLEM_JSON = "application/problem+json"

# Environment variables the server reads at start. The key comes from the server's
# .env on the GPU PC (AGENTS.md Section 10); nothing here ever prints it.
ENV_API_KEY = "ANCHOR_SERVER_API_KEY"
ENV_CONFIG = "ANCHOR_SERVER_CONFIG"
ENV_CONTRACTS = "ANCHOR_SERVER_CONTRACTS"
ENV_REVISION = "ANCHOR_SERVER_REVISION"


class SettingsError(Exception):
    """The server cannot start with the settings it was given."""


@dataclass(frozen=True)
class Settings:
    """What the server needs to start. ``repr`` hides the key."""

    api_key: str
    config_path: Path
    contracts_dir: Path
    revision: str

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

    def __repr__(self) -> str:
        return (
            f"Settings(api_key=<hidden>, config_path={self.config_path!s}, "
            f"contracts_dir={self.contracts_dir!s}, revision={self.revision!r})"
        )

    @classmethod
    def from_env(cls, env: dict[str, str] | None = None) -> Settings:
        env = dict(os.environ) if env is None else env
        return cls(
            api_key=env.get(ENV_API_KEY, ""),
            config_path=Path(env.get(ENV_CONFIG) or default_config_path()),
            contracts_dir=Path(env.get(ENV_CONTRACTS) or default_contracts_dir()),
            revision=env.get(ENV_REVISION) or __version__,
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

    return app
