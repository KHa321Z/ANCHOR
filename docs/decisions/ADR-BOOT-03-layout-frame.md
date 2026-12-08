# ADR-BOOT-03: The face frame, and how the graph's 0-to-1 layout becomes millimetres

Status: proposed
Date: 2026-12-08
Task: BOOT-03

## Context

The graph's `layout` gives each fact's position as 0 to 1 across a face's width and depth (report 4.9, 5.3.3), only approximate until registration replaces it. Registration (report 5.4.1, D5) works in millimetres on the mat. `PLAN.md` Section 5 point 4 asks how one becomes the other.

## Decision

- **Face frame.** Looking down at the face being worked on, with the device's front edge (the edge opposite the hinge) nearest the viewer: x runs from the left edge (0) to the right edge (1), y from the front edge (0) to the back edge (1), and up is off the face. The same frame orients `edge` values (front, back, left, right) and motion directions (`+x`, `-y`) in C1. When the device is flipped, the underside's left and right are as seen from below, so they swap relative to the lid-up view.
- **To millimetres.** `x_mm = x * width_mm`, `y_mm = y * depth_mm`, where `face_size_mm` {width, depth} is the face's measured size, reported by registration in C2 (from the device outline on the mat). `T_mat_from_face` {x_mm, y_mm, theta_rad, z_mm} then places the face's origin (front-left corner) on the mat: a rotation by `theta_rad` about the mat's up axis, a translation, and the face's height above the mat. `T_world_from_mat` is a rigid 4x4 in metres, row-major, from the mat pose.
- **Replacement.** Once registration matches a fact's landmark (a screw, a hole, a part box) the measured position replaces the layout value for the rest of the session; the layout only seeds the search. A layout entry given `relative_to` another fact is placed from that fact's measured position when there is one.

## Consequences

- REF-03 and the iOS port share one convention, tested on the C2 fixture.
- Graphs built from images seen lid-up must swap left and right for the underside; GR's prompt must say so.
