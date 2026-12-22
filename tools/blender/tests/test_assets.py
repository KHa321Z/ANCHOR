"""Tests for the asset build (AS-02). Run them with ``build_assets.py --test``.

They build every asset with Blender into a temporary folder, read the files back,
and then break files on purpose to show that the checks notice. Blender runs in its
own process, as in the real build: it carries its own copy of the USD library.
"""

from __future__ import annotations

import copy
import json
import shutil
import struct
import subprocess
import sys
import zipfile

import check_assets
import numpy as np
import pytest
import shapes
from check_assets import AssetError
from pxr import Gf, Usd, UsdGeom, UsdUtils

ROOT = check_assets.ROOT
CONFIG = shapes.load_config()
SPECS = {spec["name"]: spec for spec in CONFIG["assets"]}
C8_FIXTURE = ROOT / "contracts/fixtures/asset-manifest/valid/fixture-manifest.json"


def build(folder):
    command = [sys.executable, shapes.HERE / "export.py", "--out", folder]
    done = subprocess.run(command, capture_output=True, text=True, check=False)
    assert done.returncode == 0, done.stdout + done.stderr
    return folder


@pytest.fixture(scope="module")
def built(tmp_path_factory):
    return build(tmp_path_factory.mktemp("first") / "assets")


def manifest(folder):
    return json.loads((folder / "manifest.json").read_text("utf-8"))


def model(folder, name, kind):
    asset = next(a for a in manifest(folder)["assets"] if a["name"] == name)
    return folder / asset["files"][kind]["path"]


def check(got, spec, limit=None):
    limit = limit or CONFIG["triangle_limit"]
    check_assets.check_mesh("test", got, spec, CONFIG["ring_points"], limit)


# --- The build ----------------------------------------------------------------------


def test_build_passes_every_check(built):
    assert len(check_assets.check_folder(built, CONFIG)) == len(SPECS)


def test_build_is_repeatable(built, tmp_path):
    again = build(tmp_path / "assets")
    files = sorted(p.relative_to(built) for p in built.rglob("*") if p.is_file())
    assert files == sorted(
        p.relative_to(again) for p in again.rglob("*") if p.is_file()
    )
    for path in files:
        assert (built / path).read_bytes() == (again / path).read_bytes(), path


def test_committed_assets_are_up_to_date(built):
    """assets/ passes the checks, so its shapes are the settings' shapes, and its
    manifest says what a new build says. Hashes are left out: another processor or
    system may round the last bit of a normal differently."""
    check_assets.check_folder(ROOT / "assets", CONFIG)

    def comparable(folder):
        doc = manifest(folder)
        del doc["generator"]["code_revision"]
        for asset in doc["assets"]:
            for entry in asset["files"].values():
                del entry["sha256"]
        return doc

    assert comparable(ROOT / "assets") == comparable(built)


def test_a_left_over_or_changed_file_fails(built, tmp_path):
    folder = tmp_path / "assets"
    shutil.copytree(built, folder)
    (folder / "tools/old_tool.glb").touch()
    with pytest.raises(AssetError, match="old_tool"):
        check_assets.check_folder(folder, CONFIG)
    (folder / "tools/old_tool.glb").unlink()
    with model(folder, "tweezers", "usdz").open("ab") as file:
        file.write(b"x")
    with pytest.raises(AssetError, match="not the file"):
        check_assets.check_folder(folder, CONFIG)


@pytest.mark.parametrize("name", SPECS)
def test_both_formats_hold_the_same_shape(built, name):
    glb = check_assets.read_glb(model(built, name, "glb"))
    usdz = check_assets.read_usdz(model(built, name, "usdz"))
    assert glb.volume == pytest.approx(usdz.volume, rel=1e-4)
    assert np.allclose(glb.vertices.min(axis=0), usdz.vertices.min(axis=0), atol=1e-6)
    assert np.allclose(glb.vertices.max(axis=0), usdz.vertices.max(axis=0), atol=1e-6)


# --- Names --------------------------------------------------------------------------


def test_tools_are_the_ones_the_contract_names():
    """No invented name: names, classes and motions are C8's fixture's."""
    fixture = {
        a["name"]: a for a in manifest_of(C8_FIXTURE)["assets"] if a["kind"] == "tool"
    }
    tools = {n: s for n, s in SPECS.items() if s["kind"] == "tool"}
    assert tools.keys() == fixture.keys()
    for name, spec in tools.items():
        assert spec["detector_class"] == fixture[name]["detector_class"]
        assert spec["motions"] == fixture[name]["motions"]


def manifest_of(path):
    return json.loads(path.read_text("utf-8"))


def test_every_graph_can_show_its_tools_and_bits():
    paths = [
        *(ROOT / "graphs").glob("*.json"),
        *(ROOT / "contracts/fixtures/graph/valid").glob("*.json"),
    ]
    assert paths
    for path in paths:
        graph = manifest_of(path)
        for step in graph["steps"]:
            if step.get("tool"):
                kinds = {m["kind"] for m in step.get("motion_spec") or []}
                assert kinds <= set(SPECS[step["tool"]]["motions"]), step["id"]
        bits = {f.get("bit") for f in graph["fasteners"]} - {None}
        assert bits <= set(SPECS["precision_screwdriver"]["bits"]), path.name


# --- The checks notice a bad mesh ---------------------------------------------------

SPUDGER = SPECS["plastic_spudger"]


def good():
    mesh = shapes.build(SPUDGER, CONFIG["ring_points"])
    return check_assets.ReadBack(np.array(mesh.vertices), np.array(mesh.triangles))


def test_the_unchanged_mesh_passes():
    check(good(), SPUDGER)


@pytest.mark.parametrize(
    ("change", "message"),
    [
        (lambda v: v * 1000, "size"),
        (lambda v: v[:, [0, 2, 1]], "size"),  # Z along the axis
        (lambda v: v + [0, 0.001, 0], "tip"),
        (lambda v: v + [0.001, 0, 0], "tip"),
        (lambda v: v * [1, -1, -1] + [0, 0.135, 0], "vertices"),  # handle at the origin
        (lambda v: v * [-1, 1, 1], "inside out"),
    ],
)
def test_a_wrong_shape_fails(change, message):
    mesh = good()
    mesh.vertices = change(mesh.vertices)
    with pytest.raises(AssetError, match=message):
        check(mesh, SPUDGER)


def test_the_triangle_limit_is_exclusive():
    count = len(good().triangles)
    check(good(), SPUDGER, limit=count + 1)
    with pytest.raises(AssetError, match="limit"):
        check(good(), SPUDGER, limit=count)


# --- The checks notice a bad file ---------------------------------------------------


def edit_glb(source, target, change):
    data = source.read_bytes()
    size = struct.unpack_from("<I", data, 12)[0]
    doc = json.loads(data[20 : 20 + size])
    change(doc)
    text = json.dumps(doc).encode()
    text += b" " * (-len(text) % 4)
    rest = data[20 + size :]
    head = struct.pack("<4sII", b"glTF", 2, 20 + len(text) + len(rest))
    target.write_bytes(head + struct.pack("<I4s", len(text), b"JSON") + text + rest)
    return target


@pytest.mark.parametrize(
    "transform",
    [
        {"scale": [100, 100, 100]},  # centimetres
        {"rotation": [0.70710678, 0, 0, 0.70710678]},  # Z-up
        {"translation": [0, 0.01, 0]},
    ],
)
def test_glb_node_transforms_are_applied(built, tmp_path, transform):
    path = edit_glb(
        model(built, SPUDGER["name"], "glb"),
        tmp_path / "bad.glb",
        lambda doc: doc["nodes"][0].update(transform),
    )
    with pytest.raises(AssetError):
        check(check_assets.read_glb(path), SPUDGER)


def test_glb_cut_short_fails(built, tmp_path):
    path = tmp_path / "bad.glb"
    path.write_bytes(model(built, SPUDGER["name"], "glb").read_bytes()[:-4])
    with pytest.raises(AssetError, match="not a glTF 2"):
        check_assets.read_glb(path)


def edit_usdz(source, folder, change):
    stage = Usd.Stage.Open(str(source))
    change(stage)
    layer, target = folder / "bad.usdc", folder / "bad.usdz"
    stage.GetRootLayer().Export(str(layer))
    assert UsdUtils.CreateNewUsdzPackage(str(layer), str(target))
    return target


def test_usdz_repackaged_unchanged_passes(built, tmp_path):
    path = edit_usdz(model(built, SPUDGER["name"], "usdz"), tmp_path, lambda s: None)
    check(check_assets.read_usdz(path), SPUDGER)


@pytest.mark.parametrize(
    ("change", "message"),
    [
        (lambda s: UsdGeom.SetStageUpAxis(s, UsdGeom.Tokens.z), "up-axis is not Y"),
        (lambda s: UsdGeom.SetStageMetersPerUnit(s, 0.01), "not the metre"),
        (lambda s: s.ClearMetadata("metersPerUnit"), "not stated"),
        (lambda s: s.ClearMetadata("upAxis"), "not stated"),
        (lambda s: s.ClearDefaultPrim(), "default prim"),
    ],
)
def test_usdz_with_wrong_stage_settings_fails(built, tmp_path, change, message):
    path = edit_usdz(model(built, SPUDGER["name"], "usdz"), tmp_path, change)
    with pytest.raises(AssetError, match=message):
        check_assets.read_usdz(path)


def test_usdz_root_transform_is_applied(built, tmp_path):
    """Without Blender's root rotation the tool lies along Z, and that must show."""

    def unrotate(stage):
        root = UsdGeom.Xformable(stage.GetDefaultPrim())
        root.GetOrderedXformOps()[0].Set(Gf.Vec3f(0, 0, 0))

    path = edit_usdz(model(built, SPUDGER["name"], "usdz"), tmp_path, unrotate)
    with pytest.raises(AssetError, match="size"):
        check(check_assets.read_usdz(path), SPUDGER)


def test_compressed_usdz_fails(built, tmp_path):
    source, path = model(built, SPUDGER["name"], "usdz"), tmp_path / "bad.usdz"
    with (
        zipfile.ZipFile(source) as old,
        zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as new,
    ):
        for entry in old.namelist():
            new.writestr(entry, old.read(entry))
    with pytest.raises(AssetError, match="packed wrongly"):
        check_assets.read_usdz(path)


# --- The checks notice a bad manifest or bad settings -------------------------------


def test_manifest_outside_the_contracts_fails(built):
    doc = manifest(built)
    unknown = copy.deepcopy(doc)
    unknown["assets"][0]["detector_class"] = "hammer"
    with pytest.raises(AssetError, match="not in C9"):
        check_assets.check_manifest(unknown)
    del doc["assets"][0]["axis"]
    with pytest.raises(AssetError, match="C8"):
        check_assets.check_manifest(doc)


@pytest.mark.parametrize(
    "parts",
    [
        [[[1, 1, 1, "round"], [2, 1, 1, "round"]]],  # does not start at the tip
        [[[0, 1, 1, "round"], [2, 1, 1, "round"], [1, 1, 1, "round"]]],
        [[[0, 1, 1, "star"], [2, 1, 1, "round"]]],
    ],
)
def test_bad_sections_are_refused(parts):
    with pytest.raises(shapes.ConfigError):
        shapes.build({**SPUDGER, "parts": parts}, CONFIG["ring_points"])
