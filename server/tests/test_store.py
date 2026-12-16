"""The resource store and the versioned graph store (SRV-03), without HTTP.

Done when (PLAN.md SRV-03): a saved graph is never overwritten, and versions list
correctly. "Never overwritten" is tested under its real failure cases: the same
version saved twice, two saves racing, and a crash part-way through a write.
"""

from __future__ import annotations

import copy
import json
import os
import threading
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any

import pytest
from anchor_server import store as store_mod
from anchor_server.store import (
    ORDER_CREATED,
    RESAVE_NO_OP,
    RESERVED_GRAPH_IDS,
    AlreadyStored,
    GraphStore,
    InvalidDocument,
    ResourceStore,
    StoreError,
)


class Clock:
    """A test clock: each call is one second after the last."""

    def __init__(self) -> None:
        self.t = datetime(2026, 12, 16, 9, 0, 0, tzinfo=UTC)

    def __call__(self) -> datetime:
        self.t += timedelta(seconds=1)
        return self.t


@pytest.fixture
def graphs(tmp_path: Path, contracts) -> GraphStore:
    return GraphStore(tmp_path / "store", contracts, now=Clock())


@pytest.fixture
def resources(tmp_path: Path, contracts) -> ResourceStore:
    return ResourceStore(tmp_path / "store", contracts, now=Clock())


def graph(base: dict[str, Any], graph_id: str, **changes: Any) -> dict[str, Any]:
    doc = copy.deepcopy(base)
    doc["graph_id"] = graph_id
    doc.update(changes)
    return doc


def stored_files(folder: Path) -> dict[str, bytes]:
    return {p.name: p.read_bytes() for p in sorted(folder.rglob("*")) if p.is_file()}


# --- Saving and reading ------------------------------------------------------------


def test_a_saved_graph_reads_back_unchanged(graphs, c1_graph):
    version = graphs.save(c1_graph)
    assert graphs.get(c1_graph["graph_id"]) == c1_graph
    assert version["graph_id"] == c1_graph["graph_id"]


def test_an_unknown_graph_is_none(graphs, c1_graph):
    graphs.save(c1_graph)
    assert graphs.get("no-such-graph") is None


def test_the_store_survives_a_restart(tmp_path, contracts, c1_graph):
    root = tmp_path / "store"
    GraphStore(root, contracts, now=Clock()).save(c1_graph)
    again = GraphStore(root, contracts, now=Clock())
    assert again.get(c1_graph["graph_id"]) == c1_graph
    assert [
        v["graph_id"] for v in again.versions("FIXTURE-1000", "replace_storage")
    ] == [c1_graph["graph_id"]]


def test_the_store_folder_is_created(tmp_path, contracts):
    root = tmp_path / "a" / "b"
    GraphStore(root, contracts)
    assert root.is_dir()


# --- Never overwritten -------------------------------------------------------------


def test_saving_the_same_version_twice_is_refused(graphs, c1_graph, tmp_path):
    graphs.save(c1_graph)
    before = stored_files(tmp_path / "store")
    changed = graph(c1_graph, c1_graph["graph_id"], confidence="lower")
    with pytest.raises(AlreadyStored):
        graphs.save(changed)
    with pytest.raises(AlreadyStored):
        graphs.save(c1_graph)  # identical content is refused too
    assert stored_files(tmp_path / "store") == before
    assert graphs.get(c1_graph["graph_id"]) == c1_graph


def test_ids_that_differ_only_in_case_are_one_id(graphs, c1_graph):
    """The same on Linux as on a case-insensitive Windows or macOS disk."""
    graphs.save(graph(c1_graph, "Graph-A"))
    with pytest.raises(AlreadyStored):
        graphs.save(graph(c1_graph, "graph-a"))
    assert graphs.get("graph-a") is None
    assert graphs.get("Graph-A")["graph_id"] == "Graph-A"


@pytest.mark.parametrize("graph_id", ["con", "NUL", "aux.json", "com1", "a..b", "-x"])
def test_ids_that_are_awkward_file_names_are_stored(graphs, c1_graph, graph_id):
    """Windows device names and dots in an id do not reach the file system."""
    if graph_id == "-x":  # not a C1 id: must be refused, not stored
        with pytest.raises(InvalidDocument):
            graphs.save(graph(c1_graph, graph_id))
        return
    graphs.save(graph(c1_graph, graph_id))
    assert graphs.get(graph_id)["graph_id"] == graph_id


def test_two_saves_racing_on_one_version_store_exactly_one(
    tmp_path, contracts, c1_graph
):
    """Two stores on one folder stand for two processes: no shared lock."""
    root = tmp_path / "store"
    stores = [GraphStore(root, contracts) for _ in range(8)]
    candidates = [
        graph(c1_graph, "race", built_by={"method": "hand", "model": f"writer-{i}"})
        for i in range(8)
    ]
    barrier = threading.Barrier(len(stores))
    outcomes: list[str] = [""] * len(stores)

    def save(i: int) -> None:
        barrier.wait()
        try:
            stores[i].save(candidates[i])
            outcomes[i] = "saved"
        except AlreadyStored:
            outcomes[i] = "refused"

    threads = [threading.Thread(target=save, args=(i,)) for i in range(len(stores))]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    assert outcomes.count("saved") == 1
    winner = candidates[outcomes.index("saved")]
    assert stores[0].get("race") == winner
    assert len(stores[0].versions("FIXTURE-1000", "replace_storage")) == 1


def test_concurrent_saves_of_different_versions_all_list(graphs, c1_graph):
    ids = [f"v{i}" for i in range(16)]
    threads = [
        threading.Thread(target=graphs.save, args=(graph(c1_graph, i),)) for i in ids
    ]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    listed = graphs.versions("FIXTURE-1000", "replace_storage")
    assert sorted(v["graph_id"] for v in listed) == sorted(ids)
    # One store in one process gives every save its own place in the order.
    assert len({v["graph_id"] for v in listed}) == len(ids)


@pytest.mark.parametrize("fail_in", ["write", "fsync", "link"])
def test_a_crash_part_way_through_a_write_stores_nothing(
    graphs, c1_graph, tmp_path, monkeypatch, fail_in
):
    graphs.save(graph(c1_graph, "kept"))
    before = stored_files(tmp_path / "store")

    def crash(*args, **kwargs):
        raise OSError("disk gone")

    if fail_in == "write":
        monkeypatch.setattr(store_mod, "_write_all", crash)
    else:
        monkeypatch.setattr(store_mod.os, fail_in, crash)
    with pytest.raises(OSError, match="disk gone"):
        graphs.save(graph(c1_graph, "new"))
    monkeypatch.undo()
    # Nothing half-written, no temporary file left, the earlier version intact.
    assert stored_files(tmp_path / "store") == before
    assert graphs.get("new") is None
    assert graphs.get("kept")["graph_id"] == "kept"
    # The id was not used up: the save can be retried.
    graphs.save(graph(c1_graph, "new"))
    assert graphs.get("new")["graph_id"] == "new"


def test_a_crash_while_resaving_an_existing_version_leaves_it_intact(
    graphs, c1_graph, tmp_path, monkeypatch
):
    graphs.save(c1_graph)
    before = stored_files(tmp_path / "store")

    def crash(*args, **kwargs):
        raise OSError("disk gone")

    # Skip the early "already stored" check, as a racing writer would, so the
    # save reaches the write and crashes there.
    monkeypatch.setattr(store_mod.Path, "exists", lambda self: False)
    monkeypatch.setattr(store_mod, "_write_all", crash)
    with pytest.raises(OSError, match="disk gone"):
        graphs.save(graph(c1_graph, c1_graph["graph_id"], confidence="lower"))
    monkeypatch.undo()
    assert stored_files(tmp_path / "store") == before
    assert graphs.get(c1_graph["graph_id"]) == c1_graph


def test_a_temporary_file_left_by_a_killed_process_is_ignored(
    graphs, c1_graph, tmp_path
):
    """A kill -9 between write and link leaves a temporary file; it is no version."""
    graphs.save(graph(c1_graph, "kept"))
    folder = tmp_path / "store" / "graphs"
    (folder / f"{store_mod.TEMP_PREFIX}abc{store_mod.TEMP_SUFFIX}").write_bytes(
        b'{"half": '
    )
    assert [
        v["graph_id"] for v in graphs.versions("FIXTURE-1000", "replace_storage")
    ] == ["kept"]


def test_a_corrupt_record_fails_loudly(graphs, c1_graph, tmp_path):
    graphs.save(c1_graph)
    [record] = (tmp_path / "store" / "graphs").glob("*.json")
    record.write_bytes(b"not json")
    with pytest.raises(StoreError):
        graphs.versions("FIXTURE-1000", "replace_storage")


def test_saving_never_uses_os_replace_or_rename(graphs, c1_graph, monkeypatch):
    """Both overwrite an existing file on POSIX; the store must not call them."""

    def forbidden(*args, **kwargs):
        raise AssertionError("an overwriting call was made")

    monkeypatch.setattr(store_mod.os, "replace", forbidden)
    monkeypatch.setattr(store_mod.os, "rename", forbidden)
    graphs.save(c1_graph)
    with pytest.raises(AlreadyStored):
        graphs.save(c1_graph)


# --- Checked against C1 before saving ----------------------------------------------


def test_a_graph_that_breaks_c1_is_not_saved(graphs, c1_graph, tmp_path):
    bad = graph(c1_graph, "bad")
    bad["facts"][0]["kind"] = "not_a_kind"
    with pytest.raises(InvalidDocument) as caught:
        graphs.save(bad)
    assert any("not_a_kind" in e for e in caught.value.errors)
    assert graphs.get("bad") is None
    assert stored_files(tmp_path / "store") == {}


@pytest.mark.parametrize("missing", ["graph_id", "model_id", "task", "validated"])
def test_a_graph_missing_a_required_field_is_not_saved(graphs, c1_graph, missing):
    bad = copy.deepcopy(c1_graph)
    del bad[missing]
    with pytest.raises(InvalidDocument):
        graphs.save(bad)


def test_a_graph_that_is_not_an_object_is_not_saved(graphs):
    with pytest.raises(InvalidDocument):
        graphs.save([])  # type: ignore[arg-type]


@pytest.mark.parametrize("graph_id", sorted(RESERVED_GRAPH_IDS))
def test_ids_that_are_c5_path_segments_are_refused(graphs, c1_graph, graph_id):
    """GET /v1/graphs/versions is listGraphVersions, never a graph (INC-37)."""
    for spelling in (graph_id, graph_id.upper()):
        with pytest.raises(InvalidDocument, match="INC-37"):
            graphs.save(graph(c1_graph, spelling))


def test_an_unvalidated_graph_is_kept_but_never_latest(graphs, c1_graph):
    graphs.save(graph(c1_graph, "checked", validated=True))
    graphs.save(graph(c1_graph, "failed", validated=False))
    listed = graphs.versions("FIXTURE-1000", "replace_storage")
    assert [(v["graph_id"], v["validated"]) for v in listed] == [
        ("failed", False),
        ("checked", True),
    ]
    assert graphs.latest("FIXTURE-1000", "replace_storage")["graph_id"] == "checked"


def test_no_validated_graph_means_no_latest(graphs, c1_graph):
    graphs.save(graph(c1_graph, "failed", validated=False))
    assert graphs.latest("FIXTURE-1000", "replace_storage") is None
    assert graphs.latest("OTHER", "replace_storage") is None


# --- Versions list correctly -------------------------------------------------------


def test_versions_list_newest_first_by_save_order(graphs, c1_graph):
    for gid in ("v1", "v2", "v3"):
        graphs.save(graph(c1_graph, gid))
    listed = graphs.versions("FIXTURE-1000", "replace_storage")
    assert [v["graph_id"] for v in listed] == ["v3", "v2", "v1"]
    assert graphs.latest("FIXTURE-1000", "replace_storage")["graph_id"] == "v3"


def test_save_order_wins_over_the_graphs_own_created_at(graphs, c1_graph):
    """A graph saved later is newer, whatever its created_at says (INC-37)."""
    graphs.save(graph(c1_graph, "later-built", created_at="2026-12-10T10:00:00Z"))
    graphs.save(graph(c1_graph, "saved-last", created_at="2026-12-01T10:00:00Z"))
    listed = graphs.versions("FIXTURE-1000", "replace_storage")
    assert [v["graph_id"] for v in listed] == ["saved-last", "later-built"]
    assert listed[0]["created_at"] == "2026-12-01T10:00:00Z"


def test_a_version_without_created_at_gives_its_save_time(graphs, c1_graph):
    doc = graph(c1_graph, "no-time")
    doc.pop("created_at", None)
    graphs.save(doc)
    [version] = graphs.versions("FIXTURE-1000", "replace_storage")
    assert version["created_at"] == "2026-12-16T09:00:01.000+00:00"


def test_versions_carry_the_c5_fields(graphs, c1_graph, c5_schema):
    graphs.save(graph(c1_graph, "lower-one", confidence="lower"))
    [version] = graphs.versions("FIXTURE-1000", "replace_storage")
    assert version == {
        "graph_id": "lower-one",
        "created_at": c1_graph["created_at"],
        "validated": True,
        "confidence": "lower",
        "built_by": c1_graph["built_by"],
    }
    validator = c5_schema("/components/schemas/GraphVersion")
    assert [e.message for e in validator.iter_errors(version)] == []


def test_versions_are_kept_apart_by_model_and_task(graphs, c1_graph):
    graphs.save(graph(c1_graph, "a-storage"))
    graphs.save(graph(c1_graph, "a-memory", task="replace_memory"))
    graphs.save(graph(c1_graph, "b-storage", model_id="OTHER-2000"))
    assert [
        v["graph_id"] for v in graphs.versions("FIXTURE-1000", "replace_storage")
    ] == ["a-storage"]
    assert [
        v["graph_id"] for v in graphs.versions("FIXTURE-1000", "replace_memory")
    ] == ["a-memory"]
    assert [
        v["graph_id"] for v in graphs.versions("OTHER-2000", "replace_storage")
    ] == ["b-storage"]
    assert graphs.versions("fixture-1000", "replace_storage") == []  # exact model


def test_order_holds_across_a_restart(tmp_path, contracts, c1_graph):
    root = tmp_path / "store"
    GraphStore(root, contracts, now=Clock()).save(graph(c1_graph, "first"))
    GraphStore(root, contracts, now=Clock()).save(graph(c1_graph, "second"))
    listed = GraphStore(root, contracts).versions("FIXTURE-1000", "replace_storage")
    assert [v["graph_id"] for v in listed] == ["second", "first"]


def test_the_clock_going_back_does_not_reorder(tmp_path, contracts, c1_graph):
    root = tmp_path / "store"
    late = datetime(2027, 1, 1, tzinfo=UTC)
    early = datetime(2026, 1, 1, tzinfo=UTC)
    GraphStore(root, contracts, now=lambda: late).save(graph(c1_graph, "first"))
    GraphStore(root, contracts, now=lambda: early).save(graph(c1_graph, "second"))
    listed = GraphStore(root, contracts).versions("FIXTURE-1000", "replace_storage")
    assert [v["graph_id"] for v in listed] == ["second", "first"]


# --- Resources -----------------------------------------------------------------------


def resource(rid: str, model_id: str = "FIXTURE-1000", **more: Any) -> dict[str, Any]:
    doc: dict[str, Any] = {"id": rid, "type": "manual", "model_id": model_id}
    if "file" not in more:
        doc["url"] = f"https://example.com/{rid}.pdf"
    doc.update(more)
    return doc


def test_a_resource_is_stored_and_listed_for_its_model(resources):
    added = resources.add(resource("manual_1", title="Service manual"))
    assert added == resource("manual_1", title="Service manual")
    resources.add(resource("guide_1", type="guide", file="resources/x/guide.html"))
    resources.add(resource("manual_2", model_id="OTHER-2000"))
    listed = resources.list("FIXTURE-1000")
    assert [r["id"] for r in listed] == ["manual_1", "guide_1"]
    assert resources.list("OTHER-2000") == [resource("manual_2", model_id="OTHER-2000")]
    assert resources.list("NOTHING") == []


def test_a_resource_id_is_stored_once(resources, tmp_path):
    resources.add(resource("manual_1"))
    before = stored_files(tmp_path / "store")
    with pytest.raises(AlreadyStored):
        resources.add(resource("manual_1", model_id="OTHER-2000"))
    assert stored_files(tmp_path / "store") == before


@pytest.mark.parametrize(
    "bad",
    [
        {"id": "manual_1", "type": "manual", "model_id": "X"},  # no url or file
        {"id": "vlm", "type": "manual", "model_id": "X", "url": "https://e.com"},
        {"id": "Manual", "type": "manual", "model_id": "X", "url": "https://e.com"},
        {"id": "m", "type": "forum", "model_id": "X", "url": "https://e.com"},
        {"id": "m", "type": "manual", "model_id": "X", "url": "ftp://e.com"},
        {"id": "m", "type": "manual", "model_id": "X", "url": "https://e", "x": 1},
    ],
)
def test_a_resource_that_breaks_c1_is_not_stored(resources, bad, tmp_path):
    with pytest.raises(InvalidDocument):
        resources.add(bad)
    assert stored_files(tmp_path / "store") == {}


@pytest.mark.parametrize(
    "path",
    ["/etc/passwd", "../outside.pdf", "a/../../b.pdf", "C:/x.pdf", "a\\b.pdf", "./"],
)
def test_a_resource_file_outside_the_store_is_refused(resources, path):
    with pytest.raises(InvalidDocument, match="file"):
        resources.add(resource("manual_1", file=path))


def test_resources_and_graphs_share_a_root_without_clashing(
    tmp_path, contracts, c1_graph
):
    root = tmp_path / "store"
    GraphStore(root, contracts).save(graph(c1_graph, "manual_1"))
    ResourceStore(root, contracts).add(resource("manual_1"))
    assert GraphStore(root, contracts).get("manual_1")["graph_id"] == "manual_1"
    assert ResourceStore(root, contracts).list("FIXTURE-1000") == [resource("manual_1")]


def test_records_are_json_on_disk(graphs, c1_graph, tmp_path):
    """A person can read the store with any JSON tool (no pickles, no database)."""
    graphs.save(c1_graph)
    [record] = (tmp_path / "store" / "graphs").glob("*.json")
    doc = json.loads(record.read_text(encoding="utf-8"))
    assert doc["graph"] == c1_graph
    assert not any(
        p.name.startswith(store_mod.TEMP_PREFIX) for p in record.parent.iterdir()
    )
    assert os.path.getsize(record) > 0


def test_a_racing_writer_past_the_early_check_still_cannot_overwrite(
    graphs, c1_graph, tmp_path, monkeypatch
):
    """The link, not the early check, is what keeps a version from being replaced."""
    graphs.save(c1_graph)
    before = stored_files(tmp_path / "store")
    monkeypatch.setattr(store_mod.Path, "exists", lambda self: False)
    with pytest.raises(AlreadyStored):
        graphs.save(graph(c1_graph, c1_graph["graph_id"], confidence="lower"))
    monkeypatch.undo()
    assert stored_files(tmp_path / "store") == before


@pytest.mark.skipif(os.name == "nt", reason="POSIX file modes only")
def test_records_get_the_mode_of_an_ordinary_new_file(
    graphs, resources, c1_graph, tmp_path
):
    """Not mkstemp's 0600: a backup or data/ sync under another account can read
    them (review round 1, R1)."""
    import stat

    umask = os.umask(0)
    os.umask(umask)
    graphs.save(c1_graph)
    resources.add(resource("manual_1"))
    records = [p for p in (tmp_path / "store").rglob("*") if p.is_file()]
    assert len(records) == 2
    for record in records:
        assert stat.S_IMODE(record.stat().st_mode) == 0o666 & ~umask


# --- INC-37 named options: each reading has a test ---------------------------------


def test_version_order_created_at_orders_by_the_graphs_own_time(
    tmp_path, contracts, c1_graph
):
    graphs = GraphStore(
        tmp_path / "store", contracts, now=Clock(), version_order=ORDER_CREATED
    )
    graphs.save(graph(c1_graph, "built-late", created_at="2026-12-10T10:00:00Z"))
    graphs.save(graph(c1_graph, "built-early", created_at="2026-12-01T10:00:00Z"))
    # +05:00 makes this 2026-12-05T05:00Z: between the two, though it reads later.
    graphs.save(graph(c1_graph, "built-mid", created_at="2026-12-05T10:00:00+05:00"))
    listed = graphs.versions("FIXTURE-1000", "replace_storage")
    assert [v["graph_id"] for v in listed] == ["built-late", "built-mid", "built-early"]
    assert graphs.latest("FIXTURE-1000", "replace_storage")["graph_id"] == "built-late"


def test_version_order_created_at_uses_save_time_and_save_order_when_missing(
    tmp_path, contracts, c1_graph
):
    graphs = GraphStore(
        tmp_path / "store", contracts, now=Clock(), version_order=ORDER_CREATED
    )
    no_time = graph(c1_graph, "no-time")
    no_time.pop("created_at", None)
    graphs.save(graph(c1_graph, "same-a", created_at="2026-12-20T00:00:00Z"))
    graphs.save(graph(c1_graph, "same-b", created_at="2026-12-20T00:00:00Z"))
    graphs.save(no_time)  # saved 2026-12-16T09:00:03, before both created_at
    listed = graphs.versions("FIXTURE-1000", "replace_storage")
    assert [v["graph_id"] for v in listed] == ["same-b", "same-a", "no-time"]


def test_identical_resave_no_op_returns_the_stored_version(
    tmp_path, contracts, c1_graph
):
    graphs = GraphStore(
        tmp_path / "store", contracts, now=Clock(), identical_resave=RESAVE_NO_OP
    )
    first = graphs.save(c1_graph)
    before = stored_files(tmp_path / "store")
    assert graphs.save(copy.deepcopy(c1_graph)) == first
    assert stored_files(tmp_path / "store") == before
    assert len(graphs.versions("FIXTURE-1000", "replace_storage")) == 1


def test_identical_resave_no_op_still_refuses_different_content(
    tmp_path, contracts, c1_graph
):
    graphs = GraphStore(tmp_path / "store", contracts, identical_resave=RESAVE_NO_OP)
    graphs.save(graph(c1_graph, "Graph-A"))
    before = stored_files(tmp_path / "store")
    with pytest.raises(AlreadyStored):
        graphs.save(graph(c1_graph, "Graph-A", confidence="lower"))
    with pytest.raises(AlreadyStored):  # same content, other case: another id
        graphs.save(graph(c1_graph, "graph-a"))
    assert stored_files(tmp_path / "store") == before


@pytest.mark.parametrize(
    "option", [{"version_order": "newest"}, {"identical_resave": "maybe"}]
)
def test_an_unknown_option_value_is_refused(tmp_path, contracts, option):
    with pytest.raises(ValueError):
        GraphStore(tmp_path / "store", contracts, **option)
