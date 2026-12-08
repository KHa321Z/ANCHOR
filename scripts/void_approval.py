"""Remove the scope-approved label from a pull request (BOOT-02, review R9).

check-pr.yml runs this on every push to a pull request (``synchronize``) and on
``reopened``, so a reviewer's approval never carries over to new code. Only two
answers mean the label is gone: success (it was removed) and 404 (it was not set;
GitHub says "Label does not exist"). Anything else, a 403, a 5xx or a network
error, fails the job loudly: the label may still be on the pull request.

check_pr.py does not rely on this alone. It also ignores a label added before
GitHub's own record of the push (the head's first check suite).

    GH_TOKEN=... python scripts/void_approval.py --repo owner/name --pr 8
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import urllib.error
import urllib.request
from collections.abc import Callable, Sequence
from urllib.parse import quote

API = "https://api.github.com"
LABEL = "scope-approved"  # the same name as check_pr.SCOPE_LABEL

Opener = Callable[[urllib.request.Request], object]


def _message(body: bytes) -> str:
    try:
        value = json.loads(body.decode("utf-8", errors="replace"))
    except ValueError:
        return ""
    return str(value.get("message", "")) if isinstance(value, dict) else ""


def remove_label(
    repo: str, pr: int, token: str, opener: Opener = urllib.request.urlopen
) -> tuple[bool, str]:
    """Delete the label. Returns (the label is surely gone, what happened)."""
    url = f"{API}/repos/{repo}/issues/{pr}/labels/{quote(LABEL)}"
    req = urllib.request.Request(
        url,
        method="DELETE",
        headers={
            "Accept": "application/vnd.github+json",
            "Authorization": f"Bearer {token}",
            "X-GitHub-Api-Version": "2022-11-28",
            "User-Agent": "anchor-check-pr",
        },
    )
    try:
        resp = opener(req)
        status = int(getattr(resp, "status", 0) or resp.getcode())  # type: ignore[attr-defined]
    except urllib.error.HTTPError as e:
        body = e.read() or b""
        if e.code == 404:
            return True, f"{LABEL} was not set ({_message(body) or 'HTTP 404'})"
        return False, f"removing {LABEL} failed: HTTP {e.code} {_message(body)}".strip()
    except (urllib.error.URLError, OSError) as e:
        return False, f"removing {LABEL} failed: {e}"
    if 200 <= status < 300:
        return True, f"removed {LABEL}"
    return False, f"removing {LABEL} failed: HTTP {status}"


def main(argv: Sequence[str] | None = None, opener: Opener | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--repo", required=True, help="owner/name")
    ap.add_argument("--pr", required=True, type=int, help="pull request number")
    args = ap.parse_args(argv)
    token = os.environ.get("GH_TOKEN", "")
    if not token:
        print(f"::error::GH_TOKEN is not set; {LABEL} may still be on the pull request")
        return 1
    ok, what = remove_label(args.repo, args.pr, token, opener or urllib.request.urlopen)
    if ok:
        print(what)
        return 0
    print(f"::error::{what}; the label may still be on the pull request")
    return 1


if __name__ == "__main__":
    sys.exit(main())
