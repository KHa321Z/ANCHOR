import numpy as np

from anchor_pyref.change_check import ChangeCheck
from anchor_pyref.slots import read_slots
from anchor_pyref.tooltip import tip_from_box, tip_from_mask


def test_slot_reading_head_hole_and_hidden():
    slots = {"s1": (100, 100), "s2": (300, 100)}
    dets = [("screw", 0.8, (95, 95, 105, 105)), ("screw_hole", 0.7, (296, 94, 306, 104)),
            ("screw", 0.2, (298, 98, 304, 104))]
    mask = np.zeros((200, 400), bool)
    mask[:, 290:] = True
    r = read_slots(slots, dets, radius=10, hand_mask=mask, thresholds={"screw": 0.30})
    assert r["s1"]["scores"] == {"present": 0.8, "absent": 0.0} and r["s1"]["hidden"] == 0.0
    assert r["s2"]["scores"]["absent"] == 0.7 and r["s2"]["scores"]["present"] == 0.0
    assert r["s2"]["hidden"] > 0.5


def test_missing_box_is_not_absence():
    r = read_slots({"s1": (50, 50)}, [], radius=8)
    assert r["s1"]["scores"] == {"present": 0.0, "absent": 0.0}


def test_tip_from_box_and_mask():
    assert tip_from_box((10, 10, 110, 30), hand_point=(0, 0)) == (110.0, 30.0)
    mask = np.zeros((100, 100), bool)
    for i in range(10, 90):           # a diagonal tool
        mask[i, i - 2:i + 2] = True
    tip = tip_from_mask(mask, hand_point=(5, 5))
    assert tip[0] > 80 and tip[1] > 80


def test_change_check_skips_camera_motion_but_not_slow_change():
    rng = np.random.default_rng(42)
    mat = (rng.random((420, 594)) * 255).astype(np.uint8)
    cc = ChangeCheck(0.9)
    I = np.eye(3)
    assert cc.changed(mat, I)                         # first frame is processed
    shift = np.array([[1, 0, 7], [0, 1, 4], [0, 0, 1]], float)
    moved = np.zeros_like(mat)
    moved[4:, 7:] = mat[:-4, :-7]                     # camera moved: same mat, new pixels
    assert not cc.changed(moved, shift)
    frame, n_processed = mat.copy(), 0
    for _ in range(12):                               # a slow change, 1% of pixels per frame
        idx = rng.integers(0, mat.size, mat.size // 100)
        frame.flat[idx] = 255 - frame.flat[idx]
        n_processed += cc.changed(frame, I)
    assert n_processed >= 1                           # it builds up until it is seen
