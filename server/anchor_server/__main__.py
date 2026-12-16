"""Run the server: ``python -m anchor_server [--host H] [--port P] [--config FILE]``.

The API key is read from ``ANCHOR_SERVER_API_KEY`` only, never from the command
line, where other users of the machine could read it. Put it in the server's .env
and start with it loaded (SRV-04 sets up the GPU PC; AGENTS.md Section 10). Host
and port are deployment settings, not tuning values; with none given, uvicorn's
own defaults apply.
"""

from __future__ import annotations

import argparse
import os
import subprocess
import sys
from collections.abc import Callable, Sequence
from dataclasses import replace
from pathlib import Path
from typing import Any

from .app import ENV_REVISION, ENV_STORE, Settings, SettingsError, create_app
from .config_service import ConfigError
from .contracts import ContractError


def git_revision(repo: Path) -> str | None:
    """The checkout's commit, if git can tell; the server runs from a checkout."""
    try:
        out = subprocess.run(
            ["git", "-C", str(repo), "rev-parse", "--short", "HEAD"],
            capture_output=True,
            text=True,
            check=True,
        )
    except (OSError, subprocess.CalledProcessError):
        return None
    return out.stdout.strip() or None


def parse_args(argv: Sequence[str] | None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(prog="anchor_server", description=__doc__)
    parser.add_argument("--host", help="address to bind (uvicorn's default if unset)")
    parser.add_argument("--port", type=int, help="port (uvicorn's default if unset)")
    parser.add_argument("--config", type=Path, help="C3 document to serve")
    parser.add_argument("--contracts", type=Path, help="the contracts/ folder")
    parser.add_argument(
        "--store", type=Path, help="folder of the graph and resource stores"
    )
    return parser.parse_args(argv)


def main(
    argv: Sequence[str] | None = None,
    env: dict[str, str] | None = None,
    run: Callable[..., Any] | None = None,
) -> int:
    args = parse_args(argv)
    env = dict(os.environ) if env is None else env
    try:
        if args.store:
            env = {**env, ENV_STORE: str(args.store)}
        settings = Settings.from_env(env)
        if args.config:
            settings = replace(settings, config_path=args.config)
        if args.contracts:
            settings = replace(settings, contracts_dir=args.contracts)
        if not env.get(ENV_REVISION):
            revision = git_revision(settings.contracts_dir.parent)
            if revision:
                settings = replace(settings, revision=revision)
        app = create_app(settings)
    except (SettingsError, ContractError, ConfigError) as exc:
        print(f"anchor_server: cannot start: {exc}", file=sys.stderr)
        return 2
    if run is None:
        import uvicorn

        run = uvicorn.run
    options = {k: v for k, v in (("host", args.host), ("port", args.port)) if v}
    run(app, **options)
    return 0


if __name__ == "__main__":
    sys.exit(main())
