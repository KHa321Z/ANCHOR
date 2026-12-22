"""Build every asset in Blender and export it: step 1 of ``build_assets.py`` (AS-02).

Blender is Z-up; C8's frame is Y-up. A point (x, y, z) of C8's frame is entered in
Blender as (x, -z, y), and both exporters turn it back. In the GLB the vertices
themselves are Y-up; in the USDZ Blender writes Z-up vertices under a root that
turns them by -90 degrees about X. ``check_assets.py`` applies the transforms, as
any viewer does.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import struct
import subprocess
import zipfile
from pathlib import Path

import bpy
import shapes

ROOT = shapes.HERE.parent.parent
SCHEMA_VERSION = "0.1.0"  # C8
SHARP_EDGE = math.radians(40)
PREVIEW_PIXELS = 480


def reset() -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)


def add_object(name: str, mesh: shapes.Mesh, material: dict) -> None:
    data = bpy.data.meshes.new(name)
    data.from_pydata([(x, -z, y) for x, y, z in mesh.vertices], [], mesh.triangles)
    if data.validate():
        raise shapes.ConfigError(f"{name}: Blender had to repair the mesh")
    data.shade_smooth()
    data.set_sharp_from_angle(angle=SHARP_EDGE)
    surface = bpy.data.materials.new(material["name"])
    surface.use_nodes = True
    shader = surface.node_tree.nodes["Principled BSDF"].inputs
    shader["Base Color"].default_value = (*material["colour"], 1)
    shader["Roughness"].default_value = material["roughness"]
    data.materials.append(surface)
    bpy.context.scene.collection.objects.link(bpy.data.objects.new(name, data))


def fix_zip_date(path: Path) -> None:
    """Set the package's one time stamp to 1980-01-01, in place.

    A USDZ is an uncompressed zip whose entries start at multiples of 64 bytes, so
    it is patched rather than packed again. Without this, every build differs.
    """
    data = bytearray(path.read_bytes())
    date = struct.pack("<HH", 0, (1 << 5) | 1)
    with zipfile.ZipFile(path) as package:
        central = package.start_dir
        for entry in package.infolist():
            data[entry.header_offset + 10 : entry.header_offset + 14] = date
            data[central + 12 : central + 16] = date
            name, extra, comment = struct.unpack_from("<HHH", data, central + 28)
            central += 46 + name + extra + comment
    path.write_bytes(data)


def export(stem: Path) -> dict[str, Path]:
    stem.parent.mkdir(parents=True, exist_ok=True)
    glb, usdz = stem.with_suffix(".glb"), stem.with_suffix(".usdz")
    bpy.ops.export_scene.gltf(
        filepath=str(glb), export_format="GLB", export_yup=True, export_apply=True
    )
    bpy.ops.wm.usd_export(
        filepath=str(usdz),
        convert_orientation=True,
        export_global_forward_selection="NEGATIVE_Z",
        export_global_up_selection="Y",
        convert_scene_units="METERS",
        generate_preview_surface=True,
        export_animation=False,
        convert_world_material=False,
    )
    fix_zip_date(usdz)
    return {"usdz": usdz, "glb": glb}


def code_revision() -> str:
    """The last commit that changed this folder, so an unrelated one changes nothing."""

    def git(*args: str) -> str:
        command = ["git", "-C", str(ROOT), *args, "--", "tools/blender"]
        return subprocess.run(
            command, check=True, capture_output=True, text=True
        ).stdout.strip()

    if git("status", "--porcelain"):
        print(
            "warning: tools/blender has uncommitted changes, which code_revision "
            "cannot name; commit them and build again before committing assets/"
        )
    return git("log", "-1", "--format=%H")


def manifest_entry(spec: dict, mesh: shapes.Mesh, files: dict, out: Path) -> dict:
    entry = {k: spec[k] for k in ("name", "kind", "description")}
    if spec["kind"] == "tool":
        entry["detector_class"] = spec["detector_class"]
    entry["files"] = {
        kind: {
            "path": path.relative_to(out).as_posix(),
            "sha256": hashlib.sha256(path.read_bytes()).hexdigest(),
        }
        for kind, path in files.items()
    }
    entry["triangles"] = len(mesh.triangles)
    entry["size_m"] = shapes.size_m(mesh)
    if spec["kind"] == "tool":
        entry |= {"tip_offset_m": [0, 0, 0], "axis": "+Y"}
    for key in ("motions", "bits"):
        if key in spec:
            entry[key] = spec[key]
    return entry


# --- Previews -----------------------------------------------------------------------


def _emitter(name: str, colour: tuple[float, float, float]) -> bpy.types.Material:
    material = bpy.data.materials.new(name)
    material.use_nodes = True
    nodes, links = material.node_tree.nodes, material.node_tree.links
    light = nodes.new("ShaderNodeEmission")
    light.inputs["Color"].default_value = (*colour, 1)
    links.new(light.outputs[0], nodes["Material Output"].inputs["Surface"])
    return material


def _axes(at: float, length: float) -> None:
    """X red, Y green, Z blue, in the file's frame, at the file's origin."""
    for name, turn, colour in (
        ("x", (0, math.pi / 2, 0), (0.9, 0.1, 0.1)),
        ("y", (0, 0, 0), (0.1, 0.7, 0.1)),
        ("z", (math.pi / 2, 0, 0), (0.1, 0.3, 1)),
    ):
        end = {"x": (length, 0, 0), "y": (0, 0, length), "z": (0, -length, 0)}[name]
        bpy.ops.mesh.primitive_cylinder_add(
            radius=length / 40,
            depth=length,
            location=(at + end[0] / 2, end[1] / 2, end[2] / 2),
            rotation=turn,
        )
        bpy.context.object.data.materials.append(_emitter(name, colour))


def drop_png_text(path: Path) -> None:
    """Remove the text chunks, where Blender writes the date and render time."""
    data = path.read_bytes()
    kept, at = data[:8], 8
    while at < len(data):
        end = at + 12 + struct.unpack_from(">I", data, at)[0]
        if data[at + 4 : at + 8] != b"tEXt":
            kept += data[at:end]
        at = end
    path.write_bytes(kept)


def preview(files: dict[str, Path], mesh: shapes.Mesh, png: Path) -> None:
    """Render the exported files, imported again: the GLB left, the USDZ right."""
    reset()
    x, y, z = shapes.size_m(mesh).values()
    lo, hi = shapes.bounds(mesh.vertices)
    middle = [(a + b) / 2 for a, b in zip(lo, hi, strict=True)]
    largest = max(x, y, z)
    step = max(math.hypot(x, z) * 1.3, largest * 0.45)
    for side, kind in ((-0.5, "glb"), (0.5, "usdz")):
        before = set(bpy.data.objects)
        if kind == "glb":
            bpy.ops.import_scene.gltf(filepath=str(files[kind]))
        else:
            bpy.ops.wm.usd_import(filepath=str(files[kind]))
        for new in set(bpy.data.objects) - before:
            if new.parent is None:
                new.location.x += side * step
        _axes(side * step, largest * 0.22)
    scene = bpy.context.scene
    camera = bpy.data.objects.new("camera", bpy.data.cameras.new("camera"))
    scene.collection.objects.link(camera)
    lies_flat = y * 5 < min(x, z)
    pitch = math.radians(50 if lies_flat else 24)
    distance = 6 * largest
    camera.data.type = "ORTHO"
    camera.data.clip_start, camera.data.clip_end = largest / 100, largest * 100
    camera.data.ortho_scale = max(largest * 1.35, step + math.hypot(x, z) * 1.25)
    camera.rotation_euler = (math.pi / 2 - pitch, 0, 0)
    camera.location = (
        middle[0],
        -middle[2] - distance * math.cos(pitch),
        middle[1] + distance * math.sin(pitch),
    )
    for turn, power in (((0.7, -0.6, 0), 3.0), ((0.9, 0.9, 0), 1.2)):
        sun = bpy.data.objects.new("sun", bpy.data.lights.new("sun", "SUN"))
        sun.data.energy, sun.rotation_euler = power, turn
        scene.collection.objects.link(sun)
    scene.world = bpy.data.worlds.new("world")
    scene.world.use_nodes = True
    background = scene.world.node_tree.nodes["Background"].inputs
    background["Color"].default_value = (0.09, 0.1, 0.12, 1)
    scene.camera = camera
    scene.render.engine = "CYCLES"
    scene.cycles.samples = 24
    scene.cycles.use_denoising = False
    scene.view_settings.view_transform = "Standard"
    scene.render.resolution_x = scene.render.resolution_y = PREVIEW_PIXELS
    scene.render.image_settings.color_mode = "RGB"
    scene.render.dither_intensity = 0  # noise in the flat background, large files
    scene.render.filepath = str(png)
    bpy.ops.render.render(write_still=True)
    drop_png_text(png)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--previews", action="store_true")
    args = parser.parse_args()
    config = shapes.load_config()
    entries = []
    for spec in config["assets"]:
        mesh = shapes.build(spec, config["ring_points"])
        reset()
        add_object(spec["name"], mesh, config["material"])
        files = export(args.out / shapes.FOLDERS[spec["kind"]] / spec["name"])
        entries.append(manifest_entry(spec, mesh, files, args.out))
        if args.previews:
            png = args.out / "previews" / f"{spec['name']}.png"
            preview(files, mesh, png)
    manifest = {
        "schema_version": SCHEMA_VERSION,
        "units": "m",
        "generator": {
            "tool": "blender",
            "version": bpy.app.version_string.split()[0],
            "script": "tools/blender/build_assets.py",
            "code_revision": code_revision(),
        },
        "dimensions": config["dimensions"],
        "assets": entries,
    }
    text = json.dumps(manifest, indent=2) + "\n"
    (args.out / "manifest.json").write_text(text, encoding="utf-8", newline="\n")


if __name__ == "__main__":
    main()
