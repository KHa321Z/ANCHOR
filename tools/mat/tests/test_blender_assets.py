"""Tests for the 3D assets (AS-02, AS-03), without Blender and without the network.

They read the committed files in ``assets/`` back, and then break copies on purpose to
show that the checks notice. The scripts are in ``tools/blender/``; the tests are here
because ``make ci-as`` runs this folder. The tests that start Blender are in
``tools/blender/tests/`` and run with ``build_assets.py --test``.
"""

from __future__ import annotations

import copy
import json
import shutil
import struct
import sys
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "blender"))
import build_assets
import check_assets
import numpy as np
import pytest
import shapes
from check_assets import AssetError
from pxr import Gf, Usd, UsdGeom, UsdUtils

ROOT = check_assets.ROOT
ASSETS = ROOT / "assets"
CONFIG = shapes.load_config()
SPECS = {spec["name"]: spec for spec in CONFIG["assets"]}
C8_FIXTURE = ROOT / "contracts/fixtures/asset-manifest/valid/fixture-manifest.json"


def manifest(folder):
    return json.loads((folder / "manifest.json").read_text("utf-8"))


def model(folder, name, kind):
    asset = next(a for a in manifest(folder)["assets"] if a["name"] == name)
    return folder / asset["files"][kind]["path"]


def check(got, spec, limit=None):
    limit = limit or CONFIG["triangle_limit"]
    check_assets.check_mesh("test", got, spec, CONFIG["ring_points"], limit)


# --- The committed files ------------------------------------------------------------


def test_committed_assets_pass_every_check():
    """Their shapes are the settings' shapes, in both formats, and hashes match."""
    assert len(check_assets.check_folder(ASSETS, CONFIG)) == len(SPECS)


def test_committed_manifest_says_what_the_settings_say():
    doc = manifest(ASSETS)
    assert doc["dimensions"] == CONFIG["dimensions"]
    for asset in doc["assets"]:
        for key in ("kind", "description", "detector_class", "motions", "bits"):
            assert asset.get(key) == SPECS[asset["name"]].get(key), asset["name"]


def test_committed_assets_come_from_the_pinned_blender():
    pins = (shapes.HERE / "requirements.txt").read_text("utf-8").split()
    assert f"bpy=={manifest(ASSETS)['generator']['version']}" in pins


def test_a_left_over_or_changed_file_fails(tmp_path):
    folder = tmp_path / "assets"
    shutil.copytree(ASSETS, folder)
    (folder / "tools/old_tool.glb").touch()
    with pytest.raises(AssetError, match="old_tool"):
        check_assets.check_folder(folder, CONFIG)
    (folder / "tools/old_tool.glb").unlink()
    with model(folder, "tweezers", "usdz").open("ab") as file:
        file.write(b"x")
    with pytest.raises(AssetError, match="not the file"):
        check_assets.check_folder(folder, CONFIG)


@pytest.mark.parametrize("name", SPECS)
def test_both_formats_hold_the_same_shape(name):
    glb = check_assets.read_glb(model(ASSETS, name, "glb"))
    usdz = check_assets.read_usdz(model(ASSETS, name, "usdz"))
    assert glb.volume == pytest.approx(usdz.volume, rel=1e-4)
    assert np.allclose(glb.vertices.min(axis=0), usdz.vertices.min(axis=0), atol=1e-6)
    assert np.allclose(glb.vertices.max(axis=0), usdz.vertices.max(axis=0), atol=1e-6)


# --- Names --------------------------------------------------------------------------


def test_assets_are_the_ones_the_contract_names():
    """No invented name: names, classes and motions are C8's fixture's."""
    fixture = {a["name"]: a for a in manifest_of(C8_FIXTURE)["assets"]}
    assert SPECS.keys() == fixture.keys()
    for name, spec in SPECS.items():
        for key in ("kind", "detector_class", "motions"):
            assert spec.get(key) == fixture[name].get(key), (name, key)


def test_every_motion_kind_has_one_asset():
    """C10's W2 names one motion asset for a step's motion (report 5.10.3)."""
    vocabulary = manifest_of(ROOT / "contracts/vocabulary.schema.json")
    kinds = vocabulary["$defs"]["motion"]["properties"]["kind"]["enum"]
    drawn = [m for s in SPECS.values() if s["kind"] == "motion" for m in s["motions"]]
    assert sorted(drawn) == sorted(kinds)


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


def reverse_caps(triangles):
    """Both ends inside out: too little volume to change the sign of the whole."""
    ends = 2 * CONFIG["ring_points"]
    return np.concatenate([triangles[:-ends], triangles[-ends:, ::-1]])


def repeat_one(triangles):
    """Most of the surface gone, the triangle count unchanged."""
    return np.concatenate([triangles[:-600], np.repeat(triangles[:1], 600, axis=0)])


@pytest.mark.parametrize("change", [reverse_caps, repeat_one])
def test_wrong_triangles_fail(change):
    mesh = good()
    mesh.triangles = change(mesh.triangles)
    assert mesh.volume > 0
    with pytest.raises(AssetError, match="reversed or join"):
        check(mesh, SPUDGER)


def test_the_order_of_triangles_and_corners_does_not_matter():
    mesh = good()
    mesh.triangles = np.roll(mesh.triangles[::-1], 1, axis=1)
    check(mesh, SPUDGER)


def test_the_triangle_limit_is_exclusive():
    count = len(good().triangles)
    check(good(), SPUDGER, limit=count + 1)
    with pytest.raises(AssetError, match="limit"):
        check(good(), SPUDGER, limit=count)


# --- Arrows and markers -------------------------------------------------------------


def points_of(name):
    mesh = shapes.build(SPECS[name], CONFIG["ring_points"])
    return np.array(mesh.vertices) * 1000, np.array(mesh.triangles)


@pytest.mark.parametrize(
    "name", [n for n, s in SPECS.items() if s["kind"] != "tool" and n != "pry_wedge"]
)
def test_arrows_and_markers_stand_on_the_face(name):
    vertices, _ = points_of(name)
    assert vertices[:, 1].min() == 0


def test_arrows_point_where_the_app_expects():
    straight, _ = points_of("straight_arrow")
    assert straight[:, 0].min() == 0  # the tail is at the origin
    assert (straight[straight[:, 0] == straight[:, 0].max()][:, 2] == 0).all()
    lift, _ = points_of("lift_arrow")
    top = lift[lift[:, 1] == lift[:, 1].max()]
    assert np.abs(top[:, [0, 2]]).max() < 0.2


def test_curved_arrow_turns_counterclockwise_seen_from_above():
    """From the middle of the tail to the point, about +Y. The user looks down -Y and
    sees +X to the right and -Z up, so counterclockwise is a positive turn there."""
    vertices, _ = points_of("curved_arrow")
    arc = SPECS["curved_arrow"]["parts"][0]["arc"]
    # The last pair of the band is one point, the arrow's; the pair before it is the
    # base of the head.
    tip, base = vertices[-1], vertices[-8:-4].mean(axis=0)
    turn = base[0] * -(tip[2] - base[2]) - -base[2] * (tip[0] - base[0])
    assert turn > 0
    assert np.hypot(base[0], base[2]) == pytest.approx(arc["radius"], abs=0.01)


def test_pry_wedge_is_thin_at_the_origin():
    vertices, _ = points_of("pry_wedge")
    assert vertices[:, 0].max() == 0
    thin = np.ptp(vertices[vertices[:, 0] == 0][:, 1])
    thick = np.ptp(vertices[vertices[:, 0] == vertices[:, 0].min()][:, 1])
    assert thin < thick / 10


def test_markers_are_centred_and_the_right_way_up():
    """For a user at the face's front edge: +X is right and -Z is up."""
    for name in (n for n, s in SPECS.items() if s["kind"] == "marker"):
        vertices, _ = points_of(name)
        low, high = vertices.min(axis=0), vertices.max(axis=0)
        off = np.abs((low + high) / 2)[[0, 2]] / (high - low)[[0, 2]]
        assert off[0] < 0.001, name
        assert off[1] < 0.2, name  # the glyph's origin is its triangle's centroid

    glyph, _ = points_of("hazard_glyph")
    apex = glyph[glyph[:, 2] == glyph[:, 2].min()]
    assert (apex[:, 0] == 0).all()
    tick, _ = points_of("tick")
    assert tick[tick[:, 2].argmax(), 0] < 0 < tick[tick[:, 2].argmin(), 0]


def test_no_triangle_is_a_needle():
    """The smallest intended triangle has 6.5e-4 mm^2; a needle left by rounding had
    5.6e-5 (AS-03 review R2)."""
    for name in SPECS:
        vertices, triangles = points_of(name)
        a, b, c = (vertices[triangles[:, k]] for k in range(3))
        areas = np.linalg.norm(np.cross(b - a, c - a), axis=1) / 2
        assert areas.min() > 1e-4, name


def test_only_a_tool_has_a_real_size():
    with pytest.raises(shapes.ConfigError, match="size_mm"):
        shapes.build({**SPECS["ring"], "size_mm": SPUDGER["size_mm"]}, 48)
    with pytest.raises(shapes.ConfigError, match="size_mm"):
        shapes.build({k: v for k, v in SPUDGER.items() if k != "size_mm"}, 48)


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
def test_glb_node_transforms_are_applied(tmp_path, transform):
    path = edit_glb(
        model(ASSETS, SPUDGER["name"], "glb"),
        tmp_path / "bad.glb",
        lambda doc: doc["nodes"][0].update(transform),
    )
    with pytest.raises(AssetError):
        check(check_assets.read_glb(path), SPUDGER)


def test_glb_cut_short_fails(tmp_path):
    path = tmp_path / "bad.glb"
    path.write_bytes(model(ASSETS, SPUDGER["name"], "glb").read_bytes()[:-4])
    with pytest.raises(AssetError, match="not a glTF 2"):
        check_assets.read_glb(path)


def edit_usdz(source, folder, change):
    stage = Usd.Stage.Open(str(source))
    change(stage)
    layer, target = folder / "bad.usdc", folder / "bad.usdz"
    stage.GetRootLayer().Export(str(layer))
    assert UsdUtils.CreateNewUsdzPackage(str(layer), str(target))
    return target


def test_usdz_repackaged_unchanged_passes(tmp_path):
    path = edit_usdz(model(ASSETS, SPUDGER["name"], "usdz"), tmp_path, lambda s: None)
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
def test_usdz_with_wrong_stage_settings_fails(tmp_path, change, message):
    path = edit_usdz(model(ASSETS, SPUDGER["name"], "usdz"), tmp_path, change)
    with pytest.raises(AssetError, match=message):
        check_assets.read_usdz(path)


def test_usdz_root_transform_is_applied(tmp_path):
    """Without Blender's root rotation the tool lies along Z, and that must show."""

    def unrotate(stage):
        root = UsdGeom.Xformable(stage.GetDefaultPrim())
        root.GetOrderedXformOps()[0].Set(Gf.Vec3f(0, 0, 0))

    path = edit_usdz(model(ASSETS, SPUDGER["name"], "usdz"), tmp_path, unrotate)
    with pytest.raises(AssetError, match="size"):
        check(check_assets.read_usdz(path), SPUDGER)


def test_compressed_usdz_fails(tmp_path):
    source, path = model(ASSETS, SPUDGER["name"], "usdz"), tmp_path / "bad.usdz"
    with (
        zipfile.ZipFile(source) as old,
        zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as new,
    ):
        for entry in old.namelist():
            new.writestr(entry, old.read(entry))
    with pytest.raises(AssetError, match="packed wrongly"):
        check_assets.read_usdz(path)


# --- The checks notice a bad manifest or bad settings -------------------------------


def test_manifest_outside_the_contracts_fails():
    doc = manifest(ASSETS)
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


# --- Installing a build -------------------------------------------------------------


def test_install_removes_only_what_the_last_build_wrote(tmp_path):
    """A tool renamed in the settings: its old models and preview go."""
    out, new = tmp_path / "out", tmp_path / "new"
    shutil.copytree(ASSETS, out)
    kept = ["README.md", "tools/mine.glb", "tools/tweezers.txt", "previews/mine.png"]
    for name in [*kept, "tweezers.glb"]:
        (out / name).write_text("not from the build")
    shutil.copytree(ASSETS, new)
    (new / "README.md").unlink()
    for path in (*new.glob("tools/tweezers.*"), *new.glob("previews/*")):
        path.unlink()
    doc = manifest(new)
    doc["assets"] = [a for a in doc["assets"] if a["name"] != "tweezers"]
    (new / "manifest.json").write_text(json.dumps(doc))

    before = {p.relative_to(out).as_posix() for p in out.rglob("*") if p.is_file()}
    build_assets.install(new, out)
    after = {p.relative_to(out).as_posix() for p in out.rglob("*") if p.is_file()}
    assert before - after == {
        "tools/tweezers.glb",
        "tools/tweezers.usdz",
        "previews/tweezers.png",
    }
    assert after <= before
    assert all((out / n).read_text() == "not from the build" for n in kept)
    assert manifest(out) == doc


def test_install_into_a_new_folder(tmp_path):
    build_assets.install(ASSETS, tmp_path / "out")
    assert manifest(tmp_path / "out") == manifest(ASSETS)
