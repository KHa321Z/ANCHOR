"""Skip unchanged frames (report Section 5.5.1).

Each frame is warped onto the mat's plane with the mat transform, so that
camera motion is not mistaken for change, and compared with the last
*processed* warped frame, so that a slow change builds up until it is seen.
"""
import cv2
import numpy as np
from skimage.metrics import structural_similarity


class ChangeCheck:
    def __init__(self, tau_ssim=0.9, mat_size_mm=(594, 420), px_per_mm=1.0):
        self.tau = tau_ssim
        self.w = int(round(mat_size_mm[0] * px_per_mm))
        self.h = int(round(mat_size_mm[1] * px_per_mm))
        # mat millimetres -> mat-aligned pixels
        self.S = np.diag([px_per_mm, px_per_mm, 1.0])
        self.last = None
        self.last_ssim = None

    def warp(self, frame, T_mat):
        """T_mat maps mat millimetres to image pixels (3x3 homography)."""
        gray = frame if frame.ndim == 2 else cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY)
        img_to_mat = self.S @ np.linalg.inv(T_mat)
        return cv2.warpPerspective(gray, img_to_mat, (self.w, self.h))

    def changed(self, frame, T_mat):
        """True if the frame must be processed; it then becomes the reference."""
        warped = self.warp(frame, T_mat)
        if self.last is None:
            self.last, self.last_ssim = warped, None
            return True
        self.last_ssim = structural_similarity(self.last, warped, data_range=255)
        if self.last_ssim >= self.tau:
            return False
        self.last = warped
        return True
