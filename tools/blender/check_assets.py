"""Read the exported files back and check them: step 2 of ``build_assets.py`` (AS-02).

    python check_assets.py <folder with manifest.json>

Nothing here uses Blender. The GLB is parsed from its bytes and the USDZ is opened
with Pixar's OpenUSD, each into metres with +Y up, with the file's own transforms
applied. The two formats state this differently, so each reader checks it its own
way: glTF is defined as metres and Y-up, while a USD file names its up-axis and unit.
"""

from __future__ import annotations

import hashlib
import json
import struct
import sys
import zipfile
from dataclasses import dataclass
from pathlib import Path

import numpy as np
import shapes
import yaml
from pxr import Usd, UsdGeom

ROOT = shapes.HERE.parent.parent
sys.path.insert(0, str(ROOT / "contracts"))
import validate

TOLERANCE_M = 1e-6


class AssetError(Exception):
    """An exported file is not what the manifest and the settings say."""


@dataclass
class ReadBack:
    vertices: np.ndarray  # (n, 3), metres, +Y up
    triangles: np.ndarray  # (m, 3), indices into vertices

    @property
    def size(self) -> np.ndarray:
        return np.ptp(self.vertices, axis=0)

    @property
    def volume(self) -> float:
        """Signed: negative when the surface is inside out."""
        a, b, c = (self.vertices[self.triangles[:, k]] for k in range(3))
        return float(np.einsum("ij,ij->i", a, np.cross(b, c)).sum() / 6)


def _merge(parts: list[tuple[np.ndarray, np.ndarray]], path: Path) -> ReadBack:
    if not parts:
        raise AssetError(f"{path.name}: no mesh")
    offsets = np.cumsum([0] + [len(v) for v, _ in parts[:-1]])
    return ReadBack(
        np.concatenate([v for v, _ in parts]),
        np.concatenate([t + n for (_, t), n in zip(parts, offsets, strict=True)]),
    )


# --- GLB ----------------------------------------------------------------------------


def _node_matrix(node: dict) -> np.ndarray:
    if "matrix" in node:
        return np.array(node["matrix"], float).reshape(4, 4).T
    x, y, z, w = node.get("rotation", (0, 0, 0, 1))
    turn = np.array(
        [
            [1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
            [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
            [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)],
        ]
    )
    matrix = np.eye(4)
    matrix[:3, :3] = turn * np.array(node.get("scale", (1, 1, 1)), float)
    matrix[:3, 3] = node.get("translation", (0, 0, 0))
    return matrix


def read_glb(path: Path) -> ReadBack:
    """glTF 2.0: always metres, always +Y up. Node transforms are applied."""
    data = path.read_bytes()
    magic, version, length = struct.unpack_from("<4sII", data)
    if magic != b"glTF" or version != 2 or length != len(data):
        raise AssetError(f"{path.name}: not a glTF 2 binary file")
    json_length, _ = struct.unpack_from("<I4s", data, 12)
    doc = json.loads(data[20 : 20 + json_length])
    if doc.get("extensionsRequired"):
        raise AssetError(f"{path.name}: needs extensions {doc['extensionsRequired']}")
    blob = data[20 + json_length + 8 :]

    def accessor(index: int) -> np.ndarray:
        a = doc["accessors"][index]
        view = doc["bufferViews"][a["bufferView"]]
        kind = {5121: "u1", 5123: "<u2", 5125: "<u4", 5126: "<f4"}[a["componentType"]]
        width = {"SCALAR": 1, "VEC3": 3}[a["type"]]
        if "byteStride" in view:
            raise AssetError(f"{path.name}: interleaved buffers are not read")
        start = view.get("byteOffset", 0) + a.get("byteOffset", 0)
        return np.frombuffer(blob, kind, a["count"] * width, start).reshape(-1, width)

    parts = []

    def visit(index: int, parent: np.ndarray) -> None:
        node = doc["nodes"][index]
        world = parent @ _node_matrix(node)
        if "mesh" in node:
            for primitive in doc["meshes"][node["mesh"]]["primitives"]:
                if primitive.get("mode", 4) != 4:
                    raise AssetError(f"{path.name}: not a triangle list")
                points = accessor(primitive["attributes"]["POSITION"]).astype(float)
                triangles = accessor(primitive["indices"]).astype(int).reshape(-1, 3)
                parts.append((points @ world[:3, :3].T + world[:3, 3], triangles))
        for child in node.get("children", ()):
            visit(child, world)

    for root in doc["scenes"][doc.get("scene", 0)]["nodes"]:
        visit(root, np.eye(4))
    return _merge(parts, path)


# --- USDZ ---------------------------------------------------------------------------


def _check_package(path: Path) -> None:
    """The USDZ rules: stored, not compressed; data at multiples of 64 bytes; the
    first file is the USD layer."""
    data = path.read_bytes()
    with zipfile.ZipFile(path) as package:
        entries = package.infolist()
    if not entries or not entries[0].filename.endswith((".usdc", ".usda", ".usd")):
        raise AssetError(f"{path.name}: the first packaged file is not USD")
    for entry in entries:
        name, extra = struct.unpack_from("<HH", data, entry.header_offset + 26)
        start = entry.header_offset + 30 + name + extra
        if entry.compress_type != zipfile.ZIP_STORED or start % 64:
            raise AssetError(f"{path.name}: {entry.filename} is packed wrongly")


def read_usdz(path: Path) -> ReadBack:
    """USD states its up-axis and unit; both must be written, not left to a default."""
    _check_package(path)
    stage = Usd.Stage.Open(str(path))
    if not UsdGeom.StageHasAuthoredMetersPerUnit(
        stage
    ) or not stage.HasAuthoredMetadata(UsdGeom.Tokens.upAxis):
        raise AssetError(f"{path.name}: up-axis or unit not stated")
    if UsdGeom.GetStageUpAxis(stage) != UsdGeom.Tokens.y:
        raise AssetError(f"{path.name}: up-axis is not Y")
    if UsdGeom.GetStageMetersPerUnit(stage) != 1:
        raise AssetError(f"{path.name}: unit is not the metre")
    if not stage.GetDefaultPrim():
        raise AssetError(f"{path.name}: no default prim, so nothing would load")
    parts = []
    for prim in Usd.PrimRange(stage.GetDefaultPrim()):
        if not prim.IsA(UsdGeom.Mesh):
            continue
        mesh = UsdGeom.Mesh(prim)
        if set(mesh.GetFaceVertexCountsAttr().Get()) != {3}:
            raise AssetError(f"{path.name}: faces are not triangles")
        # USD's matrices act on row vectors.
        world = np.array(
            UsdGeom.Imageable(prim).ComputeLocalToWorldTransform(Usd.TimeCode.Default())
        )
        points = np.array(mesh.GetPointsAttr().Get(), float)
        triangles = np.array(mesh.GetFaceVertexIndicesAttr().Get()).reshape(-1, 3)
        parts.append((points @ world[:3, :3] + world[3, :3], triangles))
    return _merge(parts, path)


READERS = {"glb": read_glb, "usdz": read_usdz}

# --- Checks -------------------------------------------------------------------------


def _nearest(a: np.ndarray, b: np.ndarray) -> tuple[np.ndarray, float]:
    """For each point of ``a``, its nearest point of ``b``; and the largest distance."""
    points, back = np.unique(a, axis=0, return_inverse=True)
    distances = [np.linalg.norm(b - p, axis=1) for p in points]
    index = np.array([d.argmin() for d in distances])
    return index[back.reshape(-1)], max(float(d.min()) for d in distances)


def _faces(triangles: np.ndarray) -> np.ndarray:
    """Triangles in a fixed order, each from its lowest corner. The direction round
    each one stays, so a reversed triangle is a different one."""
    first = triangles.argmin(axis=1)
    turned = np.stack(
        [triangles[np.arange(len(triangles)), (first + k) % 3] for k in range(3)],
        axis=1,
    )
    return turned[np.lexsort(turned.T)]


def check_mesh(where: str, got: ReadBack, spec: dict, points: int, limit: int) -> None:
    """One exported file against the settings and the acceptance rules."""
    expected = shapes.build(spec, points)
    if spec["kind"] == "tool":
        want = np.array([spec["size_mm"][k] / 1000 for k in "xyz"])
    else:
        want = np.array([shapes.size_m(expected)[k] for k in "xyz"])
    if np.abs(got.size - want).max() > TOLERANCE_M:
        raise AssetError(f"{where}: size {got.size} m, settings say {want} m")
    if len(got.triangles) >= limit:
        raise AssetError(f"{where}: {len(got.triangles)} triangles, limit {limit}")
    if got.volume <= 0:
        raise AssetError(f"{where}: the surface is inside out")
    if spec["kind"] == "tool":
        y = got.vertices[:, 1]
        tip = got.vertices[y <= y.min() + TOLERANCE_M]
        middle = (tip.min(axis=0) + tip.max(axis=0)) / 2
        if np.abs(middle).max() > TOLERANCE_M:
            raise AssetError(f"{where}: the tip is at {middle} m, not at the origin")
    # The whole shape, which also catches a tool that points the wrong way.
    # An exporter may split or merge vertices that share a place, so vertices are
    # compared by place.
    places = np.unique(np.array(expected.vertices), axis=0)
    got_places, extra = _nearest(got.vertices, places)
    off = max(extra, _nearest(places, got.vertices)[1])
    if off > TOLERANCE_M:
        raise AssetError(
            f"{where}: vertices up to {off:.6f} m from the settings' shape"
        )
    if len(got.triangles) != len(expected.triangles):
        raise AssetError(f"{where}: triangles lost or added by the export")
    want_places, _ = _nearest(np.array(expected.vertices), places)
    if not np.array_equal(
        _faces(got_places[got.triangles]),
        _faces(want_places[np.array(expected.triangles)]),
    ):
        raise AssetError(f"{where}: triangles are reversed or join other vertices")


def check_manifest(manifest: dict) -> None:
    """The manifest against C8, and its detector classes against C9."""
    base, contracts = validate.read_manifest()
    contract = next(c for c in contracts if c.id == "C8")
    validator = validate.validator_for(contract, base, validate.build_registry(base))
    errors = validate.errors_of(
        validator, manifest, False, validate.CHECKS["asset_manifest"]
    )
    if errors:
        raise AssetError(f"manifest.json does not follow C8: {errors}")
    sheet = yaml.safe_load((ROOT / "contracts/classes.yaml").read_text("utf-8"))
    classes = {c["name"] for c in sheet["detectors"]["tool"]["classes"]}
    for asset in manifest["assets"]:
        if asset["kind"] == "tool" and asset["detector_class"] not in classes:
            raise AssetError(f"{asset['name']}: {asset['detector_class']} is not in C9")


def check_folder(folder: Path, config: dict) -> list[str]:
    """Every check on a built folder; returns one line per asset."""
    manifest = json.loads((folder / "manifest.json").read_text("utf-8"))
    check_manifest(manifest)
    specs = {spec["name"]: spec for spec in config["assets"]}
    if [a["name"] for a in manifest["assets"]] != list(specs):
        raise AssetError("the manifest does not list the settings' assets")
    listed = {f["path"] for a in manifest["assets"] for f in a["files"].values()}
    found = {
        path.relative_to(folder).as_posix()
        for kind in READERS
        for path in folder.rglob(f"*.{kind}")
    }
    if found != listed:
        raise AssetError(f"manifest and folder differ: {sorted(found ^ listed)}")
    lines = []
    for asset in manifest["assets"]:
        spec = specs[asset["name"]]
        for kind, reader in READERS.items():
            path = folder / asset["files"][kind]["path"]
            where = f"{asset['name']}.{kind}"
            digest = hashlib.sha256(path.read_bytes()).hexdigest()
            if digest != asset["files"][kind]["sha256"]:
                raise AssetError(f"{where}: not the file the manifest lists")
            got = reader(path)
            check_mesh(
                where, got, spec, config["ring_points"], config["triangle_limit"]
            )
            if len(got.triangles) != asset["triangles"]:
                raise AssetError(f"{where}: triangle count differs from the manifest")
            size = np.array([asset["size_m"][k] for k in "xyz"])
            if np.abs(got.size - size).max() > TOLERANCE_M:
                raise AssetError(f"{where}: size differs from the manifest")
        size = " x ".join(f"{1000 * asset['size_m'][k]:.4g}" for k in "xyz")
        lines.append(
            f"ok  {asset['name']:<24}{size} mm, {asset['triangles']} triangles"
        )
    return lines


if __name__ == "__main__":
    try:
        print(*check_folder(Path(sys.argv[1]), shapes.load_config()), sep="\n")
    except AssetError as error:
        sys.exit(f"check_assets: {error}")
