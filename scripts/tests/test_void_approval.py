"""Tests for scripts/void_approval.py (BOOT-02, review R9). No network."""

from __future__ import annotations

import io
import sys
import urllib.error
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import void_approval


class Resp:
    def __init__(self, status: int) -> None:
        self.status = status

    def getcode(self) -> int:
        return self.status


def opener_returning(status: int):
    seen = []

    def opener(req):
        seen.append(req)
        return Resp(status)

    opener.seen = seen
    return opener


def opener_raising(code: int, body: bytes = b""):
    def opener(req):
        raise urllib.error.HTTPError(req.full_url, code, "x", {}, io.BytesIO(body))

    return opener


@pytest.mark.parametrize("status", [200, 204])
def test_removed(status):
    opener = opener_returning(status)
    ok, what = void_approval.remove_label("o/r", 8, "tok", opener)
    assert ok and what == "removed scope-approved"
    req = opener.seen[0]
    assert req.get_method() == "DELETE"
    assert (
        req.full_url
        == "https://api.github.com/repos/o/r/issues/8/labels/scope-approved"
    )
    assert req.get_header("Authorization") == "Bearer tok"


def test_not_set_is_a_404():
    body = b'{"message": "Label does not exist", "status": "404"}'
    ok, what = void_approval.remove_label("o/r", 8, "t", opener_raising(404, body))
    assert ok and "was not set" in what and "Label does not exist" in what


@pytest.mark.parametrize("code", [401, 403, 410, 422, 500, 502, 503])
def test_any_other_failure_is_loud(code):
    body = b'{"message": "Resource not accessible by integration"}'
    ok, what = void_approval.remove_label("o/r", 8, "t", opener_raising(code, body))
    assert not ok and f"HTTP {code}" in what and "not set" not in what


def test_unexpected_success_status_is_a_failure():
    ok, what = void_approval.remove_label("o/r", 8, "t", opener_returning(302))
    assert not ok and "HTTP 302" in what


def test_network_error_is_loud():
    def opener(req):
        raise urllib.error.URLError("no route")

    ok, what = void_approval.remove_label("o/r", 8, "t", opener)
    assert not ok and "no route" in what


def test_main_exit_codes(monkeypatch, capsys):
    monkeypatch.setenv("GH_TOKEN", "t")
    args = ["--repo", "o/r", "--pr", "8"]
    assert void_approval.main(args, opener_returning(204)) == 0
    assert void_approval.main(args, opener_raising(404)) == 0
    assert void_approval.main(args, opener_raising(403)) == 1
    out = capsys.readouterr().out
    assert "::error::removing scope-approved failed: HTTP 403" in out
    monkeypatch.delenv("GH_TOKEN")
    assert void_approval.main(args, opener_returning(204)) == 1


def test_label_name_matches_check_pr():
    import check_pr

    assert void_approval.LABEL == check_pr.SCOPE_LABEL
