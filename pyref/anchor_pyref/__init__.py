"""ANCHOR reference pipeline, version 0.

Small, dependency-light implementations of the per-frame algorithms of the
Deliverable II report (Chapter 5), written so they can be checked on
recordings before they are ported to Swift:

- config.py       tunable values (report Table 6.3), provisional
- change_check.py frame skipping by SSIM on the mat-aligned frame (Section 5.5.1)
- slots.py        screw-slot readings from the screw detector's two classes (Section 5.4.2)
- tooltip.py      the tool tip, from a box or a mask (Section 5.4.4)
- gate.py         the gate, Algorithm 2 (Section 5.5)
"""
