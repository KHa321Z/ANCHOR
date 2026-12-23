"""The dataset tooling (ML-01) on small synthetic images; no real data is needed."""

import hashlib
import json
import random
from pathlib import Path

import pytest
import yaml
from anchor_ml.datasets import (
    DataError,
    LeakError,
    SplitError,
    build,
    class_names,
    load,
    verify,
)
from anchor_ml.datasets.__main__ import main
from anchor_ml.datasets.convert import check_class_map, original_name, read_coco
from anchor_ml.datasets.manifest import _read_manifest
from anchor_ml.datasets.splits import GroupRule, check_groups, group_of
from PIL import Image

REPO = Path(__file__).resolve().parents[2]
VIDEO = {
    "pattern": r"/(?P<unit>v\d+)_(?P<frame>\d+)",
    "unit": "video_stretch",
    "stretch": 100,
}
PHOTO = {"pattern": "/(?P<unit>.+)", "unit": "original_image"}
# Stretches 0 and 1 train, 2 tunes, 3 tests.
BY_STRETCH = {
    "train": ["v1_000", "v1_050", "v1_150"],
    "tune": ["v1_250"],
    "test": ["v1_350"],
}


def draw(path: Path, seed: int) -> None:
    """A picture of coloured blocks; another seed gives an unlike picture."""
    rng = random.Random(seed)
    small = Image.new("RGB", (17, 16))
    small.putdata([tuple(rng.randrange(256) for _ in range(3)) for _ in range(272)])
    path.parent.mkdir(parents=True, exist_ok=True)
    small.resize((68, 64), Image.Resampling.NEAREST).save(path)


@pytest.fixture
def make(tmp_path):
    """Write a data root and a spec, and return (spec, root, out)."""

    def _make(splits, groups=(VIDEO,), label="Head", seeds=None, **spec):
        root, annotations = tmp_path / "root", []
        for split, names in splits.items():
            images, boxes = [], []
            for i, name in enumerate(names):
                file = f"data/img/{name}.png"
                draw(root / file, (seeds or {}).get(name, name))
                images.append({"id": i, "file_name": file, "width": 68, "height": 64})
                box = {"id": i, "image_id": i, "category_id": 5, "bbox": [4, 8, 10, 12]}
                boxes.append(box)
            path = f"data/{split}.json"
            coco = {"images": images, "annotations": boxes}
            coco["categories"] = [{"id": 5, "name": label}]
            (root / path).write_text(json.dumps(coco))
            annotations.append({"format": "coco", "path": path, "split": split})
        spec = {
            "name": "toy",
            "detector": "screw",
            "classes": {"Head": "screw"},
            "annotations": annotations,
            "sources": {"toy": {"paths": ["data/img/"], "groups": list(groups)}},
        } | spec
        file = tmp_path / "toy.yaml"
        file.write_text(yaml.safe_dump(spec))
        return file, root, tmp_path / "out"

    return _make


def test_a_split_by_stretch_builds_loads_and_verifies(make):
    spec, root, out = make(BY_STRETCH)
    path, _ = build(spec, root, out)
    data = load(path, root)
    assert [im.split for im in data.images] == [
        "test",
        "train",
        "train",
        "train",
        "tune",
    ]
    box = data.images[0].boxes[0]
    assert (box.name, box.x, box.y, box.w, box.h) == ("screw", 4, 8, 10, 12)
    assert data.manifest["counts"]["train"]["toy"] == {
        "images": 3,
        "boxes": {"screw": 3},
    }
    # The same video is in every split; v1_350 is 200 frames from training.
    assert data.manifest["videos_in_several_splits"] == {
        "toy:v1": {"train": 3, "tune": 1, "test": 1, "test_near_training": 0}
    }
    assert verify(path, root) == []


def test_building_twice_gives_the_same_manifest(make):
    spec, root, out = make(BY_STRETCH)
    first = build(spec, root, out)[0].read_bytes()
    assert build(spec, root, out)[0].read_bytes() == first


FRAME_LEVEL = {"train": ["v1_000", "v1_002"], "tune": ["v1_250"], "test": ["v1_001"]}


def test_a_frame_level_split_is_rejected(make):
    spec, root, out = make(FRAME_LEVEL)
    with pytest.raises(SplitError, match="1 groups lie in more than one split.*v1@0"):
        build(spec, root, out)
    assert not out.exists()


def test_a_frame_level_split_cannot_be_declared():
    with pytest.raises(SplitError, match="cannot split by 'frame'"):
        GroupRule(pattern=".*", unit="frame")
    with pytest.raises(SplitError, match="is a split by frame"):
        GroupRule(**(VIDEO | {"stretch": 1}))


def test_frames_passed_off_as_photos_are_caught_by_their_looks(make):
    same = {"v1_000": 7, "v1_001": 7}
    spec, root, out = make(FRAME_LEVEL, groups=(PHOTO,), seeds=same)
    with pytest.raises(LeakError, match="'train-test': 1"):
        build(spec, root, out)


def test_frames_need_a_reason_to_be_split_as_photos(make):
    names = {
        "train": ["clip_mp4-0000", "clip_mp4-0002"],
        "tune": ["clip_mp4-0250"],
        "test": ["clip_mp4-0001"],
    }
    for unit in ("original_image", "near_duplicate_group", "recording", "device"):
        rule = PHOTO | {"unit": unit}
        spec, root, out = make(names, groups=(rule,))
        with pytest.raises(SplitError, match="looks like a frame of video"):
            build(spec, root, out)


def test_frames_split_with_a_reason_stay_in_one_group(make):
    one_by_one = PHOTO | {"frames_because": "old set"}
    together = one_by_one | {"pattern": r"/(?P<unit>clip)_mp4-\d+"}
    names = {
        "train": ["clip_mp4-0000", "clip_mp4-0002"],
        "tune": ["v1_250"],
        "test": ["clip_mp4-0001"],
    }
    with pytest.raises(SplitError, match="in one group, not 3"):
        build(*make(names, groups=(VIDEO, one_by_one)))
    # Together they are one group, so a leak shows.
    with pytest.raises(SplitError, match="1 groups lie in more than one.*toy:clip"):
        build(*make(names, groups=(VIDEO, together)))
    build(*make(names | {"test": ["v1_350"]}, groups=(VIDEO, together)))


def test_an_original_shared_by_two_sources_in_one_scope_is_a_leak(make):
    names = {"train": ["a/r13", "a/x1"], "tune": ["a/x2"], "test": ["b/r13"]}
    rule = {"pattern": "/(?P<unit>.+)", "unit": "original_image"}
    # The groups differ, as after a wrong grouping; only the original is the same.
    sources = {
        s: {"paths": [f"data/img/{s}/"], "scope": "shared", "groups": [r]}
        for s, r in (("a", rule), ("b", rule | {"pattern": "/(?P<unit>r)13"}))
    }
    seeds = {"a/r13": 1, "b/r13": 2}  # mirrored, say: unlike to the difference hash
    with pytest.raises(SplitError, match="1 original images lie in more.*shared:r13"):
        build(*make(names, sources=sources, seeds=seeds))
    leak = {"reason": "old", "originals": ["shared:r13"]}
    spec, root, out = make(names, sources=sources, seeds=seeds, known_leaks=leak)
    data = load(build(spec, root, out)[0], root)
    assert data.manifest["leaked_originals"] == {
        "shared:r13": {"train": 1, "tune": 0, "test": 1}
    }
    assert sorted(im.path for im in data.images if im.leaked) == [
        "data/img/a/r13.png",
        "data/img/b/r13.png",
    ]
    for source in sources.values():
        del source["scope"]
    build(*make(names, sources=sources, seeds=seeds))  # unrelated sources


def test_an_image_listed_twice_is_rejected(make):
    with pytest.raises(DataError, match="1 images are listed twice"):
        build(*make(BY_STRETCH | {"test": ["v1_350", "v1_000"]}))


def test_a_known_leak_must_be_declared_with_its_exact_counts(make):
    leak = {"reason": "old", "groups": 1, "images": {"train": 2, "tune": 0, "test": 1}}
    spec, root, out = make(FRAME_LEVEL, known_leaks=leak)
    data = load(build(spec, root, out)[0], root)
    assert list(data.manifest["leaked_groups"]) == ["toy:v1@0"]
    assert data.manifest["leaks_known_because"] == "old"
    assert sum(im.leaked for im in data.images) == 3

    without = {k: v for k, v in leak.items() if k != "reason"}
    with pytest.raises(SplitError, match="needs a reason"):
        build(*make(FRAME_LEVEL, known_leaks=without))

    leak["images"]["test"] = 0
    spec, root, out = make(FRAME_LEVEL, known_leaks=leak)
    with pytest.raises(SplitError):
        build(spec, root, out)


def test_moving_one_frame_to_test_is_rejected_on_load(make):
    spec, root, out = make(BY_STRETCH)
    path, _ = build(spec, root, out)
    file, manifest = path.parent / "toy.csv", json.loads(path.read_text())
    text = file.read_bytes().replace(b"v1_050.png,train", b"v1_050.png,test")
    file.write_bytes(text)
    with pytest.raises(DataError, match="does not match its hash"):
        load(path, root)
    manifest["sources"]["toy"]["csv_sha256"] = hashlib.sha256(text).hexdigest()
    path.write_text(json.dumps(manifest))
    with pytest.raises(SplitError, match="toy:v1@0"):
        load(path, root)
    # Listing the group in the manifest is not enough: counts and a reason are due.
    manifest["leaked_groups"] = {"toy:v1@0": {}}
    path.write_text(json.dumps(manifest))
    with pytest.raises(SplitError, match="wrong counts"):
        load(path, root)
    manifest["leaked_groups"] = {"toy:v1@0": {"train": 1, "tune": 0, "test": 1}}
    path.write_text(json.dumps(manifest))
    with pytest.raises(SplitError, match="needs a reason"):
        load(path, root)


def test_a_changed_or_missing_image_is_reported(make, capsys):
    spec, root, out = make(BY_STRETCH)
    path, _ = build(spec, root, out)
    draw(root / "data/img/v1_000.png", 99)
    (root / "data/img/v1_350.png").unlink()
    problems = ["missing: data/img/v1_350.png", "changed: data/img/v1_000.png"]
    assert verify(path, root) == problems
    args = ["verify", "toy", "--root", str(root), "--manifests", str(out)]
    assert main(args) == 1
    assert "changed: data/img/v1_000.png" in capsys.readouterr().out


def test_changed_labels_are_caught_on_load(make):
    spec, root, out = make(BY_STRETCH)
    path, _ = build(spec, root, out)
    file = root / "data/train.json"
    file.write_text(file.read_text().replace("[4, 8,", "[5, 8,"))
    with pytest.raises(DataError, match="train.json has changed"):
        load(path, root)


def test_an_unknown_class_name_stops_the_converter(make):
    spec, root, out = make(BY_STRETCH, label="Scew")
    with pytest.raises(DataError, match="no mapping for class names.*Scew"):
        build(spec, root, out)


def test_a_mapping_to_a_name_outside_c9_is_rejected():
    check_class_map({"noise": None, "Head": "screw"}, "screw")
    with pytest.raises(DataError, match="not a C9 screw class"):
        check_class_map({"Head": "screw_present"}, "screw")


def test_yolo_labels_and_their_original_names(make):
    spec, root, out = make(BY_STRETCH)
    draw(root / "raw/v2_120_png.rf.0ab1.png", 5)
    copy = root / "data/img/images/new/copy1.png"
    copy.parent.mkdir(parents=True)
    copy.write_bytes((root / "raw/v2_120_png.rf.0ab1.png").read_bytes())
    label = root / "data/img/labels/new/copy1.txt"
    label.parent.mkdir(parents=True)
    label.write_text("0 0.5 0.5 0.25 0.5\n")
    content = yaml.safe_load(spec.read_text())
    yolo = {"format": "yolo", "path": "data/img/images/new", "split": "train"}
    yolo |= {"names": ["Head"], "originals": ["raw"]}
    content["annotations"].append(yolo)
    rule = {"pattern": r"/(?P<unit>v\d+)_(?P<frame>\d+)_png", "unit": "video_stretch"}
    content["sources"]["toy"]["groups"].append(rule | {"stretch": 100})
    spec.write_text(yaml.safe_dump(content))
    path, _ = build(spec, root, out)
    new = next(im for im in load(path, root).images if im.path.endswith("copy1.png"))
    box = new.boxes[0]
    assert new.group == "toy:v2@1"
    assert (box.name, box.x, box.y, box.w, box.h) == ("screw", 25.5, 16, 17, 32)
    label.write_text("0 0.5 0.5 0.5 0.5\n")
    with pytest.raises(DataError, match="copy1.txt has changed"):
        load(path, root)


def test_bad_coco_files_are_rejected(tmp_path):
    def read(image="a.jpg", box=(1, 2, 3, 4)):
        coco = {
            "images": [{"id": 1, "file_name": image, "width": 9, "height": 9}],
            "annotations": [{"id": 1, "image_id": 1, "category_id": 1, "bbox": box}],
            "categories": [{"id": 1, "name": "Head"}],
        }
        (tmp_path / "a.json").write_text(json.dumps(coco))
        return read_coco(tmp_path / "a.json", {"Head": "screw"}, "raw/x")

    assert list(read()) == ["raw/x/a.jpg"]
    with pytest.raises(DataError, match="no area"):
        read(box=(1, 2, 0, 4))
    for escape in ("../a.jpg", "D:/a.jpg", "/a.jpg"):
        with pytest.raises(DataError, match="not a path under the data root"):
            read(image=escape)


def test_copies_of_one_original_may_not_cross_splits():
    assert original_name("x/cat_jpg.rf.0ab.jpg") == original_name("y/cat_jpg.rf.9.jpg")
    rows = [("train", "a", "cat"), ("tune", "b", "dog"), ("test", "c", "cat")]
    with pytest.raises(SplitError, match="1 original images lie in more than one"):
        check_groups(rows)
    with pytest.raises(SplitError, match="exactly the splits"):
        check_groups(rows[:2])


def test_a_source_name_that_no_rule_covers_stops_the_build():
    with pytest.raises(SplitError, match="no group rule matches"):
        group_of([GroupRule(**VIDEO)], "", "holiday")


@pytest.mark.parametrize(
    "path", sorted((REPO / "ml/datasets").glob("*.yaml")), ids=lambda p: p.stem
)
def test_the_committed_specs_and_manifests_agree(path):
    spec = yaml.safe_load(path.read_text(encoding="utf-8"))
    if "sources" not in spec:  # rules.yaml
        return
    check_class_map(spec["classes"], spec["detector"])
    for source in spec["sources"].values():
        assert [GroupRule(**g) for g in source["groups"]]
    file = REPO / "data-manifests" / spec["name"] / "manifest.json"
    manifest, rows, _ = _read_manifest(file)  # checks CSV hashes and splits
    assert set(rows) == set(spec["sources"])
    assert manifest["classes"] == spec["classes"]
    names = {
        n for c in manifest["counts"].values() for s in c.values() for n in s["boxes"]
    }
    assert names <= set(class_names(spec["detector"]))
