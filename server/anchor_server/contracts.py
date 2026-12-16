"""Read the repository's contracts (``contracts/``) for the server.

The server validates the configuration it serves against C3 and reports, on
``/health``, the version of each contract it follows. Both come from the contract
files themselves, so the server never carries its own copy of a schema.
"""

from __future__ import annotations

import json
from dataclasses import dataclass
from pathlib import Path
from typing import Any

import yaml
from jsonschema import Draft202012Validator
from referencing import Registry, Resource
from referencing.jsonschema import DRAFT202012

# The contracts the server follows (PLAN.md Section 5): it stores and serves C1
# graphs, serves the C3 configuration, and implements C5.
FOLLOWED = ("C1", "C3", "C5")
CONFIG_SCHEMA = "config.schema.json"
GRAPH_SCHEMA = "graph.schema.json"
OPENAPI = "server.openapi.yaml"


class ContractError(Exception):
    """The contracts folder is missing, unreadable or inconsistent."""


def default_contracts_dir() -> Path:
    """``contracts/`` of the checkout this package runs from (server/ is beside it)."""
    return Path(__file__).resolve().parents[2] / "contracts"


@dataclass(frozen=True)
class Contracts:
    """The JSON schemas under ``contracts/``, keyed by their ``$id``."""

    folder: Path
    schemas: dict[str, dict[str, Any]]  # file name -> schema
    registry: Registry

    @classmethod
    def load(cls, folder: Path) -> Contracts:
        if not folder.is_dir():
            raise ContractError(f"no contracts folder at {folder}")
        schemas: dict[str, dict[str, Any]] = {}
        resources = []
        for path in sorted(folder.glob("*.schema.json")):
            try:
                doc = json.loads(path.read_text(encoding="utf-8"))
            except (OSError, ValueError) as exc:
                raise ContractError(f"{path.name}: {exc}") from exc
            if "$id" not in doc:
                raise ContractError(f"{path.name} has no $id")
            schemas[path.name] = doc
            resources.append(
                (doc["$id"], Resource.from_contents(doc, DRAFT202012)),
            )
        for needed in (CONFIG_SCHEMA, GRAPH_SCHEMA):
            if needed not in schemas:
                raise ContractError(f"{needed} is missing from {folder}")
        return cls(folder, schemas, Registry().with_resources(resources))

    @property
    def base(self) -> str:
        """The URI every contract file lives under, taken from C3's ``$id``."""
        config_id: str = self.schemas[CONFIG_SCHEMA]["$id"]
        return config_id[: -len(CONFIG_SCHEMA)]

    def config_validator(self) -> Draft202012Validator:
        return Draft202012Validator(self.schemas[CONFIG_SCHEMA], registry=self.registry)

    def validator(self, schema: str, pointer: str = "") -> Draft202012Validator:
        """A validator for one contract file, or for a ``$defs`` entry in it."""
        uri = self.schemas[schema]["$id"]
        return Draft202012Validator(
            {"$ref": f"{uri}#{pointer}"}, registry=self.registry
        )

    def openapi_validator(
        self, openapi: dict[str, Any], pointer: str
    ) -> Draft202012Validator:
        """A validator for a schema inside C5, its file ``$ref``s resolved."""
        uri = self.base + OPENAPI
        registry = self.registry.with_resource(
            uri, Resource(contents=openapi, specification=DRAFT202012)
        )
        return Draft202012Validator({"$ref": f"{uri}#{pointer}"}, registry=registry)

    def versions(self, openapi: dict[str, Any]) -> dict[str, str]:
        """``x-version`` of each contract in FOLLOWED (C5 from the OpenAPI ``info``).

        A contract split over several files (C1 is the graph and the vocabulary)
        must give one version; if its files disagree, that is a ContractError.
        """
        found: dict[str, set[str]] = {cid: set() for cid in FOLLOWED}
        documents = [*self.schemas.values(), openapi.get("info", {})]
        for doc in documents:
            cid = doc.get("x-contract")
            if cid in found and "x-version" in doc:
                found[cid].add(str(doc["x-version"]))
        versions: dict[str, str] = {}
        for cid, seen in found.items():
            if len(seen) != 1:
                raise ContractError(f"{cid} has versions {sorted(seen)}, need one")
            versions[cid] = seen.pop()
        return versions

    def load_openapi(self) -> dict[str, Any]:
        """C5, parsed."""
        path = self.folder / OPENAPI
        try:
            doc = yaml.safe_load(path.read_text(encoding="utf-8"))
        except (OSError, yaml.YAMLError) as exc:
            raise ContractError(f"{OPENAPI}: {exc}") from exc
        if not isinstance(doc, dict):
            raise ContractError(f"{OPENAPI} is not a mapping")
        return doc
