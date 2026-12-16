"""The resource store and the versioned graph store (SRV-03).

Report 4.9.1 and 6.7.3: a graph that is rebuilt or corrected is saved as a new
version with a new identifier, and earlier versions are kept, so the graph behind
any logged session can still be read. Report 6.4.3: a built graph is saved for
reuse. FR-21 and report 6.7.5: the resource store holds public repair resources,
each with its type, source and the model it was written for.

**Never overwritten.** Each record is one JSON file, written to a temporary file in
the same folder, flushed to disk, then hard-linked to its final name. A link
fails if the name exists, so the final file appears whole or not at all, and
never replaces another, even when two processes race (``os.replace`` and
``os.rename`` are never used: both overwrite on POSIX). A crash before the link
leaves only a temporary file, which is never read as a record.

**File names** are the SHA-256 of the identifier, case-folded. Identifiers that
differ only in case are therefore one identifier on every disk (Windows and macOS
disks ignore case), and an identifier such as ``con`` never becomes a Windows
device name.

**Order.** By default versions list newest first by save order: each record
carries a sequence number, one more than the highest in its folder, taken under
a lock, and the graph's own ``created_at`` is shown but does not order. The named
option ``version_order`` switches to ``created_at`` order (INC-37). The lock is
per store object: one server process is the design (SRV-04 runs one). Two
processes saving at once still never overwrite each other; they may take the
same number, and the save time and the identifier then break the tie.

Graphs and resources are checked against C1 (``contracts/graph.schema.json``)
before they are saved. The store does not run Algorithm 1: it keeps the graph's
``validated`` flag as the builder set it, and only a validated graph is returned
as the latest (invariant 4).
"""

from __future__ import annotations

import hashlib
import json
import os
import stat
import tempfile
import threading
from collections.abc import Callable
from datetime import UTC, datetime
from pathlib import Path, PurePosixPath, PureWindowsPath
from typing import Any

from .contracts import GRAPH_SCHEMA, Contracts

# C5 path segments under /v1/graphs/. A graph with one of these ids could never be
# read through getGraph, so the store refuses them (INC-37).
RESERVED_GRAPH_IDS = frozenset({"versions", "builds"})

GRAPHS = "graphs"
RESOURCES = "resources"
TEMP_PREFIX = ".saving-"
TEMP_SUFFIX = ".part"
RECORD_SUFFIX = ".json"

Clock = Callable[[], datetime]

# The mode an ordinary new file gets: rw for everyone, less the process umask
# (open(2)). mkstemp makes its file 0600 and the hard link keeps that mode, so on
# POSIX each record is given this mode before it is linked (review round 1, R1).
# The umask is read once, at import, when no other thread can be creating files:
# os.umask can only be read by setting it.
_DEFAULT_FILE_MODE = stat.S_IRUSR | stat.S_IWUSR | stat.S_IRGRP | stat.S_IWGRP
_DEFAULT_FILE_MODE |= stat.S_IROTH | stat.S_IWOTH
_UMASK = os.umask(0)
os.umask(_UMASK)
RECORD_MODE = _DEFAULT_FILE_MODE & ~_UMASK


class StoreError(Exception):
    """The store cannot be read or written as it should."""


class AlreadyStored(StoreError):
    """A record with this identifier is stored already; it is never replaced."""

    def __init__(self, identifier: str) -> None:
        super().__init__(f"{identifier!r} is stored already and is never overwritten")
        self.identifier = identifier


class InvalidDocument(StoreError):
    """The document breaks C1, or a rule of the store; nothing was saved."""

    def __init__(self, what: str, errors: list[str]) -> None:
        super().__init__(f"{what}: " + "; ".join(errors))
        self.errors = errors


def utc_now() -> datetime:
    return datetime.now(UTC)


def _timestamp(moment: datetime) -> str:
    """ISO 8601 with its offset, as vocabulary.schema.json ``timestamp`` asks."""
    return moment.isoformat(timespec="milliseconds")


def _file_name(identifier: str) -> str:
    return hashlib.sha256(identifier.casefold().encode("utf-8")).hexdigest()


def _write_all(handle: Any, data: bytes) -> None:
    handle.write(data)
    handle.flush()


def _sync_folder(folder: Path) -> None:
    """Make the new name itself durable. Windows cannot open a folder to sync it;
    NTFS journals the link instead."""
    if os.name == "nt":
        return
    fd = os.open(folder, os.O_RDONLY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def _create_new(folder: Path, name: str, data: bytes) -> bool:
    """Write ``data`` to ``folder/name`` only if that name does not exist.

    Returns False, writing nothing, if it exists. Raises OSError on any other
    failure, leaving no file behind.
    """
    fd, temp = tempfile.mkstemp(dir=folder, prefix=TEMP_PREFIX, suffix=TEMP_SUFFIX)
    try:
        if os.name != "nt":  # Windows has no POSIX modes; mkstemp's file is 0o666 there
            os.fchmod(fd, RECORD_MODE)
        with os.fdopen(fd, "wb") as handle:
            _write_all(handle, data)
            os.fsync(handle.fileno())
        try:
            os.link(temp, folder / name)
        except FileExistsError:
            return False
        _sync_folder(folder)
        return True
    finally:
        try:
            os.unlink(temp)
        except FileNotFoundError:
            pass


class _Records:
    """One folder of records, each ``{"seq", "saved_at", "id", <kind>: document}``."""

    def __init__(self, folder: Path, kind: str, now: Clock) -> None:
        self.folder = folder
        self.kind = kind
        self.now = now
        self.lock = threading.Lock()
        folder.mkdir(parents=True, exist_ok=True)

    def _read(self, path: Path) -> dict[str, Any]:
        try:
            record = json.loads(path.read_bytes())
            if not isinstance(record[self.kind], dict) or not isinstance(
                record["id"], str
            ):
                raise TypeError("not a record")
        except (OSError, ValueError, KeyError, TypeError) as exc:
            raise StoreError(
                f"unreadable {self.kind} record {path.name}: {exc}"
            ) from exc
        return record

    def all(self) -> list[dict[str, Any]]:
        """Every record, oldest first (sequence, then save time, then id)."""
        records = [
            self._read(path)
            for path in self.folder.iterdir()
            if path.suffix == RECORD_SUFFIX and not path.name.startswith(TEMP_PREFIX)
        ]
        records.sort(key=lambda r: (r["seq"], r["saved_at"], r["id"]))
        return records

    def get(self, identifier: str) -> dict[str, Any] | None:
        path = self.folder / (_file_name(identifier) + RECORD_SUFFIX)
        if not path.is_file():
            return None
        record = self._read(path)
        # The file name is case-folded; the id must match exactly.
        return record if record["id"] == identifier else None

    def add(self, identifier: str, document: dict[str, Any]) -> dict[str, Any]:
        name = _file_name(identifier) + RECORD_SUFFIX
        with self.lock:
            if (self.folder / name).exists():
                raise AlreadyStored(identifier)
            seq = max((r["seq"] for r in self.all()), default=0) + 1
            record = {
                "seq": seq,
                "saved_at": _timestamp(self.now()),
                "id": identifier,
                self.kind: document,
            }
            data = json.dumps(record, ensure_ascii=False, indent=1).encode("utf-8")
            if not _create_new(self.folder, name, data):
                raise AlreadyStored(identifier)
        return record


def _errors(validator: Any, document: Any) -> list[str]:
    found = sorted(validator.iter_errors(document), key=lambda e: list(e.path))
    return [f"/{'/'.join(str(p) for p in e.path)}: {e.message}" for e in found]


# Named options for the open points of INC-37 (AGENTS.md Section 14). Each value
# has a test; the first of each pair is the default proposed in SRV-03.
# version_order: what "newest" means in listGraphVersions and getLatestGraph.
ORDER_SAVED = "saved"  # saved last (the store's sequence number)
ORDER_CREATED = "created_at"  # the graph's own created_at; its save time if it has none
VERSION_ORDERS = (ORDER_SAVED, ORDER_CREATED)
# identical_resave: what saving a stored graph_id again with the same content does.
RESAVE_REFUSED = "refused"  # AlreadyStored, as for different content
RESAVE_NO_OP = "no_op"  # returns the stored version; different content is still refused
IDENTICAL_RESAVES = (RESAVE_REFUSED, RESAVE_NO_OP)


def _moment(text: str) -> datetime:
    """A C1 ``timestamp`` as an aware datetime (it always has its UTC offset)."""
    return datetime.fromisoformat(text)  # Python 3.11 reads "Z"


class GraphStore:
    """Saved C1 graphs, every version kept (report 4.9.1, 6.4.3, 6.7.3)."""

    def __init__(
        self,
        root: Path,
        contracts: Contracts,
        now: Clock = utc_now,
        version_order: str = ORDER_SAVED,
        identical_resave: str = RESAVE_REFUSED,
    ) -> None:
        if version_order not in VERSION_ORDERS:
            raise ValueError(f"version_order must be one of {VERSION_ORDERS}")
        if identical_resave not in IDENTICAL_RESAVES:
            raise ValueError(f"identical_resave must be one of {IDENTICAL_RESAVES}")
        self.root = root
        self.version_order = version_order
        self.identical_resave = identical_resave
        self._records = _Records(root / GRAPHS, "graph", now)
        self._validator = contracts.validator(GRAPH_SCHEMA)

    def save(self, graph: dict[str, Any]) -> dict[str, Any]:
        """Save a new version. Raises InvalidDocument or AlreadyStored, saving
        nothing; returns its C5 ``GraphVersion``."""
        errors = _errors(self._validator, graph)
        if errors:
            raise InvalidDocument("the graph breaks C1", errors)
        graph_id = graph["graph_id"]
        if graph_id.casefold() in RESERVED_GRAPH_IDS:
            raise InvalidDocument(
                "the graph id",
                [f"{graph_id!r} is a C5 path under /v1/graphs/ (INC-37)"],
            )
        try:
            return self._version(self._records.add(graph_id, graph))
        except AlreadyStored:
            if self.identical_resave == RESAVE_NO_OP:
                stored = self._records.get(graph_id)
                if stored is not None and stored["graph"] == graph:
                    return self._version(stored)
            raise

    def get(self, graph_id: str) -> dict[str, Any] | None:
        record = self._records.get(graph_id)
        return None if record is None else record["graph"]

    def versions(self, model_id: str, task: str) -> list[dict[str, Any]]:
        """C5 ``GraphVersion`` of every saved version, newest first."""
        records = [
            r
            for r in self._records.all()
            if r["graph"]["model_id"] == model_id and r["graph"]["task"] == task
        ]
        if self.version_order == ORDER_CREATED:
            # Stable sort: equal times keep save order.
            records.sort(key=lambda r: _moment(self._version(r)["created_at"]))
        return [self._version(r) for r in reversed(records)]

    def latest(self, model_id: str, task: str) -> dict[str, Any] | None:
        """The newest validated graph, or None (C5 ``getLatestGraph``)."""
        for version in self.versions(model_id, task):
            if version["validated"]:
                return self.get(version["graph_id"])
        return None

    @staticmethod
    def _version(record: dict[str, Any]) -> dict[str, Any]:
        graph = record["graph"]
        return {
            "graph_id": graph["graph_id"],
            "created_at": graph.get("created_at", record["saved_at"]),
            "validated": graph["validated"],
            "confidence": graph["confidence"],
            "built_by": graph["built_by"],
        }


def _file_errors(path: str) -> list[str]:
    """A resource's ``file`` must stay inside the store: relative, no ``..``."""
    posix, windows = PurePosixPath(path), PureWindowsPath(path)
    if (
        posix.is_absolute()
        or windows.is_absolute()
        or windows.drive
        or "\\" in path
        or ".." in posix.parts
        or posix == PurePosixPath(".")
    ):
        return [f"/file: {path!r} is not a relative path inside the resource store"]
    return []


class ResourceStore:
    """Public repair resources for each model (FR-21, report 6.7.5)."""

    def __init__(self, root: Path, contracts: Contracts, now: Clock = utc_now) -> None:
        self.root = root
        self._records = _Records(root / RESOURCES, "resource", now)
        self._validator = contracts.validator(GRAPH_SCHEMA, "/$defs/resource")

    def add(self, resource: dict[str, Any]) -> dict[str, Any]:
        """Store a resource. Raises InvalidDocument or AlreadyStored."""
        errors = _errors(self._validator, resource)
        if not errors and "file" in resource:
            errors = _file_errors(resource["file"])
        if errors:
            raise InvalidDocument("the resource breaks C1", errors)
        self._records.add(resource["id"], resource)
        return resource

    def list(self, model_id: str) -> list[dict[str, Any]]:
        """Resources written for exactly this model, in the order they were added."""
        return [
            r["resource"]
            for r in self._records.all()
            if r["resource"]["model_id"] == model_id
        ]
