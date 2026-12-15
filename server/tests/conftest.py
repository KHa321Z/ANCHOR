"""Shared fixtures. No network, GPU or real key: the key is made per test."""

from __future__ import annotations

import secrets
from pathlib import Path
from typing import Any

import pytest
from anchor_server.app import Settings, create_app
from anchor_server.config_service import default_config_path
from anchor_server.contracts import OPENAPI, Contracts, default_contracts_dir
from fastapi.testclient import TestClient
from jsonschema import Draft202012Validator
from referencing import Resource
from referencing.jsonschema import DRAFT202012


@pytest.fixture
def api_key() -> str:
    """A dummy key, new for every test; never a real one."""
    return "test-" + secrets.token_urlsafe(24)


@pytest.fixture
def settings(api_key: str) -> Settings:
    return Settings(
        api_key=api_key,
        config_path=default_config_path(),
        contracts_dir=default_contracts_dir(),
        revision="test-revision",
    )


@pytest.fixture
def client(settings: Settings) -> TestClient:
    return TestClient(create_app(settings))


@pytest.fixture
def auth(api_key: str) -> dict[str, str]:
    return {"X-API-Key": api_key}


@pytest.fixture(scope="session")
def contracts() -> Contracts:
    return Contracts.load(default_contracts_dir())


@pytest.fixture(scope="session")
def openapi(contracts: Contracts) -> dict[str, Any]:
    return contracts.load_openapi()


@pytest.fixture(scope="session")
def c5_schema(contracts: Contracts, openapi: dict[str, Any]):
    """A validator factory for any JSON pointer into C5, resolving its file refs."""
    uri = contracts.base + OPENAPI
    registry = contracts.registry.with_resource(
        uri, Resource(contents=openapi, specification=DRAFT202012)
    )

    def validator(pointer: str) -> Draft202012Validator:
        return Draft202012Validator({"$ref": f"{uri}#{pointer}"}, registry=registry)

    return validator


@pytest.fixture
def config_copy(tmp_path: Path) -> Path:
    """A writable copy of the default configuration."""
    path = tmp_path / "anchor.json"
    path.write_bytes(default_config_path().read_bytes())
    return path
