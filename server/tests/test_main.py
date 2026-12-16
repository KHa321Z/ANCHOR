"""``python -m anchor_server``: start-up from the environment, uvicorn mocked."""

from __future__ import annotations

from anchor_server import __main__ as cli
from anchor_server.app import ENV_API_KEY, ENV_REVISION, ENV_STORE
from fastapi import FastAPI


class FakeRun:
    def __init__(self):
        self.calls = []

    def __call__(self, app, **options):
        self.calls.append((app, options))


def test_runs_the_app_with_host_and_port(api_key, tmp_path):
    run = FakeRun()
    env = {ENV_API_KEY: api_key, ENV_REVISION: "abc1234", ENV_STORE: str(tmp_path)}
    code = cli.main(["--host", "127.0.0.1", "--port", "8123"], env=env, run=run)
    assert code == 0
    [(app, options)] = run.calls
    assert isinstance(app, FastAPI)
    assert options == {"host": "127.0.0.1", "port": 8123}


def test_leaves_host_and_port_to_uvicorn_when_unset(api_key, tmp_path):
    run = FakeRun()
    env = {ENV_API_KEY: api_key, ENV_REVISION: "r", ENV_STORE: str(tmp_path)}
    assert cli.main([], env=env, run=run) == 0
    assert run.calls[0][1] == {}


def test_no_key_stops_before_serving(capsys):
    run = FakeRun()
    assert cli.main([], env={}, run=run) == 2
    assert run.calls == []
    assert ENV_API_KEY in capsys.readouterr().err


def test_bad_config_stops_before_serving(api_key, tmp_path, capsys):
    bad = tmp_path / "bad.json"
    bad.write_text("{}", encoding="utf-8")
    run = FakeRun()
    env = {ENV_API_KEY: api_key, ENV_STORE: str(tmp_path / "store")}
    code = cli.main(["--config", str(bad)], env=env, run=run)
    assert code == 2
    assert run.calls == []
    err = capsys.readouterr().err
    assert "breaks C3" in err
    assert api_key not in err


def test_revision_from_git_when_not_set(api_key, monkeypatch, tmp_path):
    monkeypatch.setattr(cli, "git_revision", lambda repo: "deadbee")
    run = FakeRun()
    env = {ENV_API_KEY: api_key, ENV_STORE: str(tmp_path)}
    assert cli.main([], env=env, run=run) == 0
    from fastapi.testclient import TestClient

    client = TestClient(run.calls[0][0])
    body = client.get("/health", headers={"X-API-Key": api_key}).json()
    assert body["version"] == "deadbee"


def test_git_revision_survives_a_missing_git(monkeypatch, tmp_path):
    def missing(*args, **kwargs):
        raise OSError("no git")

    monkeypatch.setattr(cli.subprocess, "run", missing)
    assert cli.git_revision(tmp_path) is None


def test_no_store_stops_before_serving(api_key, capsys):
    run = FakeRun()
    assert cli.main([], env={ENV_API_KEY: api_key}, run=run) == 2
    assert run.calls == []
    err = capsys.readouterr().err
    assert ENV_STORE in err
    assert api_key not in err


def test_store_option_overrides_the_environment(api_key, tmp_path):
    run = FakeRun()
    env = {ENV_API_KEY: api_key, ENV_STORE: str(tmp_path / "env")}
    code = cli.main(["--store", str(tmp_path / "arg")], env=env, run=run)
    assert code == 0
    assert run.calls[0][0].state.graphs.root == tmp_path / "arg"
    assert (tmp_path / "arg").is_dir()
    assert not (tmp_path / "env").exists()
