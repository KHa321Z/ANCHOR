"""The configuration service: C5 ``GET /v1/config`` serves one C3 document.

The app loads ``config/anchor.default.json`` at launch and replaces it with the
document the server returns (implementation plan Section 11). The server reads its
document once, at start, checks it against C3 and refuses to start if it does not
pass, so the app is never sent a configuration that breaks the contract. The bytes
are served unchanged, and ``X-Config-Hash`` is their SHA-256, which the app writes
into the session log header (C6).
"""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from .contracts import Contracts


class ConfigError(Exception):
    """The configuration file is missing, not JSON, or breaks C3."""


def default_config_path() -> Path:
    """``config/anchor.default.json`` of the checkout this package runs from."""
    return Path(__file__).resolve().parents[2] / "config" / "anchor.default.json"


@dataclass(frozen=True)
class ServedConfig:
    """A configuration document that passed C3, with its exact bytes and hash."""

    path: Path
    body: bytes
    sha256: str
    document: dict[str, Any]

    @classmethod
    def load(cls, path: Path, contracts: Contracts) -> ServedConfig:
        try:
            body = path.read_bytes()
        except OSError as exc:
            raise ConfigError(f"cannot read the configuration {path}: {exc}") from exc
        try:
            document = json.loads(body.decode("utf-8"))
        except (UnicodeDecodeError, ValueError) as exc:
            raise ConfigError(f"{path} is not UTF-8 JSON: {exc}") from exc
        errors = sorted(
            contracts.config_validator().iter_errors(document),
            key=lambda e: list(e.absolute_path),
        )
        if errors:
            listed = "; ".join(
                f"/{'/'.join(map(str, e.absolute_path))}: {e.message}" for e in errors
            )
            raise ConfigError(f"{path} breaks C3 ({len(errors)} errors): {listed}")
        return cls(path, body, hashlib.sha256(body).hexdigest(), document)

    @property
    def graph_build_vlm(self) -> str:
        """C3 ``vlm.graph_build``: the provider the graph builder calls."""
        return str(self.document["vlm"]["graph_build"])
