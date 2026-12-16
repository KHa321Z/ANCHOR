"""The API-key check, error replies and start-up checks of the app (SRV-01)."""

from __future__ import annotations

import json
from dataclasses import replace

import pytest
from anchor_server.app import (
    ENV_API_KEY,
    ENV_CONFIG,
    ENV_CONTRACTS,
    ENV_IDENTICAL_RESAVE,
    ENV_REVISION,
    ENV_STORE,
    ENV_VERSION_ORDER,
    Settings,
    SettingsError,
    create_app,
    key_matches,
)
from anchor_server.config_service import ConfigError, default_config_path
from anchor_server.contracts import ContractError, default_contracts_dir
from fastapi.testclient import TestClient


def test_right_key_is_accepted(client, auth):
    assert client.get("/health", headers=auth).status_code == 200


@pytest.mark.parametrize(
    "transform",
    [
        str.upper,
        lambda k: k[:-1],
        lambda k: k + "x",
        lambda k: k[:4] + " " + k[4:],
        lambda k: "",
    ],
    # Spaces at either end of a header value are stripped by a real HTTP server
    # (RFC 9110 OWS), so only a space inside the value is tested here; Settings
    # refuses a key with a space at either end (review round 1, R6).
    ids=["case", "prefix", "longer", "inner-space", "empty"],
)
def test_near_miss_keys_are_refused(client, api_key, transform):
    response = client.get("/health", headers={"X-API-Key": transform(api_key)})
    assert response.status_code == 401


def test_key_in_another_header_or_query_is_refused(client, api_key):
    assert client.get("/health", headers={"Authorization": api_key}).status_code == 401
    assert client.get(f"/health?api_key={api_key}").status_code == 401


def test_unknown_route_needs_the_key_before_it_is_a_404(client, auth):
    assert client.get("/no/such/route").status_code == 401
    response = client.get("/no/such/route", headers=auth)
    assert response.status_code == 404
    assert response.headers["content-type"].startswith("application/problem+json")
    assert response.json()["status"] == 404


def test_wrong_method_is_a_problem(client, auth):
    response = client.post("/health", headers=auth)
    assert response.status_code == 405
    assert response.headers["content-type"].startswith("application/problem+json")
    assert response.headers["allow"] == "GET"


@pytest.mark.parametrize("path", ["/health/", "/v1/config/"])
def test_trailing_slash_is_a_404_problem_not_a_redirect(client, auth, path):
    assert client.get(path, follow_redirects=False).status_code == 401
    response = client.get(path, headers=auth, follow_redirects=False)
    assert response.status_code == 404
    assert "location" not in response.headers
    assert response.headers["content-type"].startswith("application/problem+json")


def test_invalid_request_is_a_c5_problem(settings, auth, c5_schema):
    """No served route takes input yet; a probe route reaches the 422 handler."""
    app = create_app(settings)

    @app.get("/probe")
    async def probe(needed: int) -> dict[str, int]:
        return {"needed": needed}

    client = TestClient(app)
    response = client.get("/probe", headers=auth)
    assert response.status_code == 422
    assert response.headers["content-type"].startswith("application/problem+json")
    validator = c5_schema(
        "/components/responses/Invalid/content/application~1problem+json/schema"
    )
    assert [e.message for e in validator.iter_errors(response.json())] == []
    assert response.json()["status"] == 422
    assert client.get("/probe?needed=3", headers=auth).json() == {"needed": 3}


@pytest.mark.parametrize("path", ["/docs", "/redoc", "/openapi.json"])
def test_generated_docs_are_off(client, auth, path):
    assert client.get(path).status_code == 401
    assert client.get(path, headers=auth).status_code == 404


def test_key_matches_is_exact():
    assert key_matches("abc", "abc")
    assert not key_matches(None, "abc")
    assert not key_matches("abd", "abc")
    assert not key_matches("ab", "abc")
    assert not key_matches("clé", "abc")


@pytest.mark.parametrize(
    "key", ["clé-dummy", "tab\tkey", " lead", "trail ", "new\nline"]
)
def test_settings_refuse_a_key_that_cannot_match_over_http(settings, key):
    """Review round 1, R2 and R6: non-ASCII, control characters or a space at
    either end could never be presented as set."""
    with pytest.raises(SettingsError, match="printable ASCII"):
        replace(settings, api_key=key)


def test_settings_need_a_key(tmp_path):
    with pytest.raises(SettingsError, match=ENV_API_KEY):
        Settings.from_env({})


def test_settings_repr_hides_the_key(settings, api_key):
    assert api_key not in repr(settings)
    assert api_key not in str(settings)


def test_settings_from_env(api_key, tmp_path):
    settings = Settings.from_env(
        {
            ENV_API_KEY: api_key,
            ENV_CONFIG: str(tmp_path / "c.json"),
            ENV_CONTRACTS: str(tmp_path),
            ENV_REVISION: "abc1234",
            ENV_STORE: str(tmp_path / "store"),
        }
    )
    assert settings.api_key == api_key
    assert settings.config_path == tmp_path / "c.json"
    assert settings.contracts_dir == tmp_path
    assert settings.revision == "abc1234"
    assert settings.store_dir == tmp_path / "store"


def test_settings_need_a_store(api_key):
    """The store has no default folder: it comes from the server's settings."""
    with pytest.raises(SettingsError, match=ENV_STORE):
        Settings.from_env({ENV_API_KEY: api_key})


def test_settings_default_to_the_checkout(api_key, tmp_path):
    settings = Settings.from_env({ENV_API_KEY: api_key, ENV_STORE: str(tmp_path)})
    assert settings.config_path == default_config_path()
    assert settings.contracts_dir == default_contracts_dir()
    assert settings.config_path.is_file()


def test_refuses_to_start_on_a_config_that_breaks_c3(settings, config_copy):
    doc = json.loads(config_copy.read_text(encoding="utf-8"))
    del doc["t_conf"]
    doc["tau"]["W5"] = 2
    config_copy.write_text(json.dumps(doc), encoding="utf-8")
    with pytest.raises(ConfigError, match="breaks C3") as raised:
        create_app(replace(settings, config_path=config_copy))
    assert "t_conf" in str(raised.value)
    assert "/tau/W5" in str(raised.value)


def test_refuses_to_start_on_an_unknown_key(settings, config_copy):
    doc = json.loads(config_copy.read_text(encoding="utf-8"))
    doc["srv"] = {"anything": 1}
    config_copy.write_text(json.dumps(doc), encoding="utf-8")
    with pytest.raises(ConfigError, match="breaks C3"):
        create_app(replace(settings, config_path=config_copy))


@pytest.mark.parametrize("content", [b"{not json", b"\xff\xfe"])
def test_refuses_to_start_on_a_config_that_is_not_json(settings, config_copy, content):
    config_copy.write_bytes(content)
    with pytest.raises(ConfigError, match="not UTF-8 JSON"):
        create_app(replace(settings, config_path=config_copy))


def test_refuses_to_start_without_a_config(settings, tmp_path):
    with pytest.raises(ConfigError, match="cannot read"):
        create_app(replace(settings, config_path=tmp_path / "missing.json"))


def test_refuses_to_start_without_contracts(settings, tmp_path):
    with pytest.raises(ContractError, match="no contracts folder"):
        create_app(replace(settings, contracts_dir=tmp_path / "none"))


def test_refuses_to_start_when_a_contract_has_two_versions(settings, tmp_path):
    for path in default_contracts_dir().iterdir():
        if path.is_file():
            (tmp_path / path.name).write_bytes(path.read_bytes())
    vocab = tmp_path / "vocabulary.schema.json"
    doc = json.loads(vocab.read_text(encoding="utf-8"))
    doc["x-version"] = "9.9.9"
    vocab.write_text(json.dumps(doc), encoding="utf-8")
    with pytest.raises(ContractError, match="C1 has versions"):
        create_app(replace(settings, contracts_dir=tmp_path))


def test_holds_no_session_state(client, auth):
    """Report 6.3.1: replies do not depend on earlier requests."""
    first = [client.get(p, headers=auth).content for p in ("/health", "/v1/config")]
    client.get("/no/such/route", headers=auth)
    client.get("/health")
    again = [client.get(p, headers=auth).content for p in ("/health", "/v1/config")]
    assert first == again


def test_app_is_built_fresh_per_settings(settings, api_key):
    other = replace(settings, api_key=api_key + "-other")
    client = TestClient(create_app(other))
    assert client.get("/health", headers={"X-API-Key": api_key}).status_code == 401


def test_store_options_default_to_the_proposed_readings(api_key, tmp_path):
    settings = Settings.from_env({ENV_API_KEY: api_key, ENV_STORE: str(tmp_path)})
    graphs = create_app(settings).state.graphs
    assert (graphs.version_order, graphs.identical_resave) == ("saved", "refused")


def test_store_options_come_from_the_environment(api_key, tmp_path):
    settings = Settings.from_env(
        {
            ENV_API_KEY: api_key,
            ENV_STORE: str(tmp_path),
            ENV_VERSION_ORDER: "created_at",
            ENV_IDENTICAL_RESAVE: "no_op",
        }
    )
    graphs = create_app(settings).state.graphs
    assert (graphs.version_order, graphs.identical_resave) == ("created_at", "no_op")


@pytest.mark.parametrize("env_name", [ENV_VERSION_ORDER, ENV_IDENTICAL_RESAVE])
def test_settings_refuse_an_unknown_store_option(api_key, tmp_path, env_name):
    with pytest.raises(SettingsError, match=env_name):
        Settings.from_env(
            {ENV_API_KEY: api_key, ENV_STORE: str(tmp_path), env_name: "other"}
        )
