"""The working tip of a tool (report Section 5.4.4).

The tip is the end of the tool farther from the hand that holds it. From a
box, that is the box corner farthest from the hand; from a mask, it is the end
of the mask's principal axis farther from the hand, which stays on the tool
when the tool is held at an angle.
"""
import numpy as np


def tip_from_box(box, hand_point):
    x1, y1, x2, y2 = box
    corners = np.array([[x1, y1], [x2, y1], [x1, y2], [x2, y2]], float)
    d = np.linalg.norm(corners - np.asarray(hand_point, float), axis=1)
    return tuple(corners[int(np.argmax(d))])


def tip_from_mask(mask, hand_point):
    ys, xs = np.nonzero(mask)
    if xs.size < 2:
        return None
    pts = np.stack([xs, ys], axis=1).astype(float)
    centre = pts.mean(axis=0)
    # principal axis of the mask's pixels
    _, _, vt = np.linalg.svd(pts - centre, full_matrices=False)
    axis = vt[0]
    proj = (pts - centre) @ axis
    ends = np.array([pts[int(np.argmin(proj))], pts[int(np.argmax(proj))]])
    d = np.linalg.norm(ends - np.asarray(hand_point, float), axis=1)
    return tuple(ends[int(np.argmax(d))])
