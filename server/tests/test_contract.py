"""Contract tests: the app against C5, ``contracts/server.openapi.yaml`` (SRV-01).

Every route the app serves is a C5 operation, every C5 operation is either served
or listed as pending with the task that adds it, and every reply validates against
the schema C5 gives for its status and media type.
"""

from __future__ import annotations

import hashlib
import json
import re
from typing import Any

import pytest
from anchor_server.contracts import OPENAPI
from fastapi.routing import APIRoute
from fastapi.testclient import TestClient
from openapi_spec_validator import validate
from openapi_spec_validator.readers import read_from_filename

# C5 operations that later tasks implement. When one lands, it moves to SERVED.
PENDING = {
    "getLatestGraph": "SRV-03",
    "listGraphVersions": "SRV-03",
    "getGraph": "SRV-03",
    "listResources": "SRV-03",
    "addResource": "SRV-03",
    "startGraphBuild": "GR lane",
    "getGraphBuild": "GR lane",
    "segment": "SRV-02",
}
SERVED = {"getHealth", "getConfig"}
METHODS = {"get", "post", "put", "patch", "delete"}


def operations(openapi: dict[str, Any]) -> dict[str, tuple[str, str]]:
    """operationId -> (method, path) for every C5 operation."""
    found = {}
    for path, item in openapi["paths"].items():
        for method, op in item.items():
            if method in METHODS:
                found[op["operationId"]] = (method, path)
    return found


def escape(token: str) -> str:
    return token.replace("~", "~0").replace("/", "~1")


def reply_pointer(path: str, method: str, status: int, media: str) -> str:
    return "/" + "/".join(
        escape(t)
        for t in ("paths", path, method, "responses", str(status), "content", media)
    )


def check_reply(
    openapi: dict[str, Any], c5_schema, path: str, method: str, response
) -> None:
    """The reply's status and media type are declared, and its body validates."""
    media = response.headers["content-type"].split(";")[0]
    declared = openapi["paths"][path][method]["responses"]
    assert str(response.status_code) in declared, response.status_code
    declared_reply = declared[str(response.status_code)]
    if "$ref" in declared_reply:  # a shared component response
        name = declared_reply["$ref"].rsplit("/", 1)[1]
        pointer = "/" + "/".join(
            escape(t) for t in ("components", "responses", name, "content", media)
        )
    else:
        pointer = reply_pointer(path, method, response.status_code, media)
    validator = c5_schema(pointer + "/schema")
    errors = [e.message for e in validator.iter_errors(response.json())]
    assert errors == []


def test_openapi_file_is_valid_openapi(contracts):
    spec, base_uri = read_from_filename(str(contracts.folder / OPENAPI))
    validate(spec, base_uri=base_uri)


def test_every_c5_operation_is_served_or_pending(openapi):
    assert set(operations(openapi)) == SERVED | set(PENDING)
    assert not SERVED & set(PENDING)


def test_served_routes_match_c5(client: TestClient, openapi):
    ops = operations(openapi)
    served = {
        r.operation_id: (min(r.methods).lower(), r.path)
        for r in client.app.routes
        if isinstance(r, APIRoute)
    }
    assert set(served) == SERVED
    for op_id, where in served.items():
        assert ops[op_id] == where


def test_c5_requires_the_api_key_on_every_route(openapi):
    scheme = openapi["components"]["securitySchemes"]["apiKey"]
    assert (scheme["type"], scheme["in"], scheme["name"]) == (
        "apiKey",
        "header",
        "X-API-Key",
    )
    assert openapi["security"] == [{"apiKey": []}]
    for path, item in openapi["paths"].items():
        for method, op in item.items():
            if method in METHODS:
                assert op.get("security", openapi["security"]) == [{"apiKey": []}], path


def test_health_reply_follows_c5(client, auth, openapi, c5_schema, contracts):
    response = client.get("/health", headers=auth)
    assert response.status_code == 200
    check_reply(openapi, c5_schema, "/health", "get", response)
    body = response.json()
    assert body["version"] == "test-revision"
    assert body["contracts"] == contracts.versions(openapi)
    assert body["contracts"]["C5"] == openapi["info"]["x-version"]
    assert body["graph_build_vlm"] == "mock"


def test_config_reply_follows_c5_and_c3(client, auth, openapi, c5_schema, settings):
    response = client.get("/v1/config", headers=auth)
    assert response.status_code == 200
    check_reply(openapi, c5_schema, "/v1/config", "get", response)
    # The bytes are the file's, unchanged, and the hash is theirs (C5, C6 header).
    assert response.content == settings.config_path.read_bytes()
    header = response.headers["X-Config-Hash"]
    pattern = openapi["paths"]["/v1/config"]["get"]["responses"]["200"]["headers"][
        "X-Config-Hash"
    ]["schema"]["pattern"]
    assert re.fullmatch(pattern, header)
    assert header == hashlib.sha256(response.content).hexdigest()


def test_config_serves_an_override_file(settings, config_copy, auth):
    from dataclasses import replace

    from anchor_server.app import create_app

    doc = json.loads(config_copy.read_text(encoding="utf-8"))
    doc["vlm"]["graph_build"] = "bench-provider"
    config_copy.write_text(json.dumps(doc, indent=1), encoding="utf-8")
    client = TestClient(create_app(replace(settings, config_path=config_copy)))
    response = client.get("/v1/config", headers=auth)
    assert response.json() == doc
    assert (
        response.headers["X-Config-Hash"]
        == hashlib.sha256(config_copy.read_bytes()).hexdigest()
    )
    assert client.get("/health", headers=auth).json()["graph_build_vlm"] == (
        "bench-provider"
    )


@pytest.mark.parametrize("headers", [{}, {"X-API-Key": "wrong"}])
def test_every_c5_route_refuses_a_missing_or_wrong_key(
    client, openapi, c5_schema, headers
):
    for op_id, (method, path) in operations(openapi).items():
        url = re.sub(r"\{[^}]+\}", "x", path)
        response = client.request(method.upper(), url, headers=headers, json={})
        assert response.status_code == 401, op_id
        assert response.headers["content-type"].startswith("application/problem+json")
        check_reply(openapi, c5_schema, path, method, response)
