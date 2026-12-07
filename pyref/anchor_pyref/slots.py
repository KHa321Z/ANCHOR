"""Screw-slot readings from the screw detector (report Section 5.4.2).

The detector has two classes, ``screw`` (a head in its hole) and
``screw_hole`` (an empty hole). Each slot's position in the image comes from
registration. A slot's score for a value is the highest confidence of a box of
that class whose centre lies within ``radius`` pixels of the slot; a missing
box gives score 0, never evidence of absence. The share of the slot hidden by
the hand mask is reported beside the scores, and the gate turns it into
"unknown".
"""
import numpy as np

VALUES = {"screw": "present", "screw_hole": "absent"}


def disk(shape, centre, radius):
    yy, xx = np.ogrid[: shape[0], : shape[1]]
    return (xx - centre[0]) ** 2 + (yy - centre[1]) ** 2 <= radius ** 2


def read_slots(slots, detections, radius, hand_mask=None, thresholds=None):
    """
    slots       {slot_id: (x, y)} image positions from registration
    detections  [(class_name, confidence, (x1, y1, x2, y2)), ...]
    radius      matching radius in pixels (about one screw-head diameter)
    hand_mask   bool image, True where a hand (or tool) covers the frame
    thresholds  optional per-class deployment thresholds; boxes below are dropped
    returns     {slot_id: {"scores": {"present": s, "absent": s}, "hidden": share}}
    """
    thresholds = thresholds or {}
    out = {}
    for sid, (sx, sy) in slots.items():
        scores = {"present": 0.0, "absent": 0.0}
        for cls, conf, (x1, y1, x2, y2) in detections:
            if cls not in VALUES or conf < thresholds.get(cls, 0.0):
                continue
            cx, cy = (x1 + x2) / 2, (y1 + y2) / 2
            if (cx - sx) ** 2 + (cy - sy) ** 2 <= radius ** 2:
                v = VALUES[cls]
                scores[v] = max(scores[v], float(conf))
        hidden = 0.0
        if hand_mask is not None:
            d = disk(hand_mask.shape, (sx, sy), radius)
            hidden = float(hand_mask[d].mean()) if d.any() else 0.0
        out[sid] = {"scores": scores, "hidden": hidden}
    return out
