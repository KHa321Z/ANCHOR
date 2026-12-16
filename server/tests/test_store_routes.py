"""The C5 graph and resource routes over the stores (SRV-03).

Graphs are saved through ``GraphStore.save`` (the builder's path, GR lane): C5 has
no route that uploads a graph. Every reply is checked against C5 with
``check_reply`` from the contract tests.
"""

from __future__ import annotations

import copy
from typing import Any

import pytest
from anchor_server.store import GraphStore
from fastapi.testclient import TestClient
from test_contract import check_reply

STORAGE = ("FIXTURE-1000", "replace_storage")


@pytest.fixture
def graphs(client: TestClient) -> GraphStore:
    return client.app.state.graphs


def graph(base: dict[str, Any], graph_id: str, **changes: Any) -> dict[str, Any]:
    doc = copy.deepcopy(base)
    doc["graph_id"] = graph_id
    doc.update(changes)
    return doc


def query(model_id: str = STORAGE[0], task: str = STORAGE[1]) -> dict[str, str]:
    return {"model_id": model_id, "task": task}


def is_problem(response, status: int) -> None:
    assert response.status_code == status
    assert response.headers["content-type"].startswith("application/problem+json")
    assert response.json()["status"] == status


# --- getGraph ------------------------------------------------------------------------


def test_get_graph_returns_the_exact_version(
    client, auth, graphs, c1_graph, openapi, c5_schema
):
    graphs.save(graph(c1_graph, "v1"))
    graphs.save(graph(c1_graph, "v2", confidence="lower"))
    response = client.get("/v1/graphs/v1", headers=auth)
    assert response.status_code == 200
    check_reply(openapi, c5_schema, "/v1/graphs/{graph_id}", "get", response)
    assert response.json() == graph(c1_graph, "v1")


def test_get_graph_unknown_is_a_404(client, auth, openapi, c5_schema):
    response = client.get("/v1/graphs/nothing-here", headers=auth)
    is_problem(response, 404)
    check_reply(openapi, c5_schema, "/v1/graphs/{graph_id}", "get", response)


def test_get_graph_with_an_id_c1_does_not_allow_is_a_404(client, auth):
    is_problem(client.get("/v1/graphs/-bad", headers=auth), 404)


def test_get_graph_is_case_exact(client, auth, graphs, c1_graph):
    graphs.save(graph(c1_graph, "Graph-A"))
    assert client.get("/v1/graphs/Graph-A", headers=auth).status_code == 200
    is_problem(client.get("/v1/graphs/graph-a", headers=auth), 404)


def test_get_graph_returns_an_unvalidated_version_too(client, auth, graphs, c1_graph):
    """A session log may name any saved version; it must stay readable (4.9.1)."""
    graphs.save(graph(c1_graph, "failed", validated=False))
    assert client.get("/v1/graphs/failed", headers=auth).json()["validated"] is False


# --- listGraphVersions ---------------------------------------------------------------


def test_versions_list_newest_first(client, auth, graphs, c1_graph, openapi, c5_schema):
    for gid in ("v1", "v2", "v3"):
        graphs.save(graph(c1_graph, gid, validated=gid != "v2"))
    response = client.get("/v1/graphs/versions", params=query(), headers=auth)
    assert response.status_code == 200
    check_reply(openapi, c5_schema, "/v1/graphs/versions", "get", response)
    body = response.json()
    assert [v["graph_id"] for v in body] == ["v3", "v2", "v1"]
    assert [v["validated"] for v in body] == [True, False, True]


def test_versions_for_nothing_saved_is_an_empty_list(client, auth, openapi, c5_schema):
    response = client.get("/v1/graphs/versions", params=query("NONE"), headers=auth)
    assert response.status_code == 200
    check_reply(openapi, c5_schema, "/v1/graphs/versions", "get", response)
    assert response.json() == []


def test_versions_route_is_not_read_as_a_graph_id(client, auth):
    """Without model_id and task it is a bad request, not getGraph("versions")."""
    is_problem(client.get("/v1/graphs/versions", headers=auth), 422)


# --- getLatestGraph ------------------------------------------------------------------


def test_latest_is_the_newest_validated(
    client, auth, graphs, c1_graph, openapi, c5_schema
):
    graphs.save(graph(c1_graph, "old"))
    graphs.save(graph(c1_graph, "new"))
    graphs.save(graph(c1_graph, "newest-failed", validated=False))
    response = client.get("/v1/graphs", params=query(), headers=auth)
    assert response.status_code == 200
    check_reply(openapi, c5_schema, "/v1/graphs", "get", response)
    assert response.json()["graph_id"] == "new"


def test_latest_with_none_validated_is_a_404(
    client, auth, graphs, c1_graph, openapi, c5_schema
):
    graphs.save(graph(c1_graph, "failed", validated=False))
    response = client.get("/v1/graphs", params=query(), headers=auth)
    is_problem(response, 404)
    check_reply(openapi, c5_schema, "/v1/graphs", "get", response)


@pytest.mark.parametrize(
    "params",
    [
        {},
        {"model_id": "FIXTURE-1000"},
        {"task": "replace_storage"},
        query(task="replace_screen"),
        query(model_id=""),
        query(model_id="M" * 65),
    ],
)
@pytest.mark.parametrize("path", ["/v1/graphs", "/v1/graphs/versions"])
def test_query_that_breaks_c5_is_a_422(client, auth, path, params, c5_schema):
    response = client.get(path, params=params, headers=auth)
    is_problem(response, 422)
    validator = c5_schema(
        "/components/responses/Invalid/content/application~1problem+json/schema"
    )
    assert [e.message for e in validator.iter_errors(response.json())] == []


def test_the_longest_model_id_c5_allows_is_accepted(client, auth):
    response = client.get(
        "/v1/graphs/versions", params=query(model_id="M" * 64), headers=auth
    )
    assert response.status_code == 200


# --- Resources -----------------------------------------------------------------------


def resource(rid: str, model_id: str = "FIXTURE-1000", **more: Any) -> dict[str, Any]:
    doc: dict[str, Any] = {"id": rid, "type": "manual", "model_id": model_id}
    if "file" not in more:
        doc["url"] = f"https://example.com/{rid}.pdf"
    doc.update(more)
    return doc


def test_add_then_list_resources(client, auth, openapi, c5_schema):
    first = resource("manual_1", title="Service manual")
    response = client.post("/v1/resources", json=first, headers=auth)
    assert response.status_code == 201
    check_reply(openapi, c5_schema, "/v1/resources", "post", response)
    assert response.json() == first
    client.post("/v1/resources", json=resource("manual_2", "OTHER"), headers=auth)
    response = client.get(
        "/v1/resources", params={"model_id": "FIXTURE-1000"}, headers=auth
    )
    assert response.status_code == 200
    check_reply(openapi, c5_schema, "/v1/resources", "get", response)
    assert response.json() == [first]


def test_list_resources_for_an_unknown_model_is_empty(client, auth):
    response = client.get("/v1/resources", params={"model_id": "NONE"}, headers=auth)
    assert response.json() == []


def test_list_resources_needs_a_model_id(client, auth):
    is_problem(client.get("/v1/resources", headers=auth), 422)


def test_adding_a_stored_resource_id_is_a_409(client, auth, openapi, c5_schema):
    client.post("/v1/resources", json=resource("manual_1"), headers=auth)
    response = client.post(
        "/v1/resources", json=resource("manual_1", title="other"), headers=auth
    )
    is_problem(response, 409)
    check_reply(openapi, c5_schema, "/v1/resources", "post", response)
    listed = client.get(
        "/v1/resources", params={"model_id": "FIXTURE-1000"}, headers=auth
    ).json()
    assert listed == [resource("manual_1")]


@pytest.mark.parametrize(
    "body",
    [
        {"id": "m", "type": "manual", "model_id": "X"},
        {"id": "m", "type": "forum", "model_id": "X", "url": "https://e.com"},
        {"id": "m", "type": "manual", "model_id": "X", "file": "../up.pdf"},
        [],
        "text",
    ],
)
def test_adding_a_resource_that_breaks_c1_is_a_422(
    client, auth, body, openapi, c5_schema
):
    response = client.post("/v1/resources", json=body, headers=auth)
    is_problem(response, 422)
    check_reply(openapi, c5_schema, "/v1/resources", "post", response)


def test_adding_a_body_that_is_not_json_is_a_422(client, auth):
    response = client.post(
        "/v1/resources",
        content=b"{not json",
        headers={**auth, "content-type": "application/json"},
    )
    is_problem(response, 422)


def test_the_store_is_per_settings_not_per_process(settings, tmp_path, auth, c1_graph):
    """Two apps on two store folders share nothing (no module-level state)."""
    from dataclasses import replace

    from anchor_server.app import create_app

    a = TestClient(create_app(replace(settings, store_dir=tmp_path / "a")))
    b = TestClient(create_app(replace(settings, store_dir=tmp_path / "b")))
    a.app.state.graphs.save(graph(c1_graph, "only-in-a"))
    assert a.get("/v1/graphs/only-in-a", headers=auth).status_code == 200
    assert b.get("/v1/graphs/only-in-a", headers=auth).status_code == 404
