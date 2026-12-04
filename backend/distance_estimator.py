"""Pinhole monocular distance and bearing estimation.

IMPORTANT: Monocular distance estimation from a single RGB camera is approximate
and subject to variance from object posture, camera tilt, and occlusion. It is
strictly an assistive cue and never replaces a white cane or guide dog.
"""

from __future__ import annotations

import json
import math
from pathlib import Path
from typing import Any

DEFAULT_HFOV_DEG = 62.0
DEFAULT_VFOV_DEG = 48.0
MIN_BBOX_HEIGHT_NORM = 0.015
MAX_ESTIMATED_DISTANCE_M = 40.0
MIN_ESTIMATED_DISTANCE_M = 0.25


class PinholeEstimator:
    """Computes approximate distance (m), horizontal angle (deg), and zone."""

    def __init__(self, config_path: Path | None = None) -> None:
        if config_path is None:
            config_path = Path(__file__).resolve().parent / "config" / "object_heights.json"
        data = json.loads(config_path.read_text(encoding="utf-8"))
        self.default_height_m: float = float(data.get("default_height_m", 1.0))
        self.heights: dict[str, float] = {
            k.lower().strip(): float(v) for k, v in data.get("classes", {}).items()
        }

    def real_height_m(self, label: str) -> float:
        return self.heights.get(label.lower().strip(), self.default_height_m)

    def estimate(
        self,
        label: str,
        bbox_norm: tuple[float, float, float, float],
        hfov_deg: float = DEFAULT_HFOV_DEG,
        vfov_deg: float = DEFAULT_VFOV_DEG,
    ) -> dict[str, Any]:
        x1, y1, x2, y2 = bbox_norm
        cx = max(0.0, min(1.0, (x1 + x2) * 0.5))
        box_h = max(0.0, y2 - y1)

        # Horizontal bearing angle relative to optical center (-left, +right)
        hfov_clamped = max(20.0, min(140.0, float(hfov_deg)))
        vfov_clamped = max(15.0, min(120.0, float(vfov_deg)))
        angle_deg = round((cx - 0.5) * hfov_clamped, 2)

        if cx < 0.35:
            direction = "left"
        elif cx > 0.65:
            direction = "right"
        else:
            direction = "center"

        if box_h < MIN_BBOX_HEIGHT_NORM:
            distance_m: float | None = None
        else:
            vfov_rad = math.radians(vfov_clamped)
            focal_norm = 1.0 / (2.0 * math.tan(vfov_rad / 2.0))
            real_h = self.real_height_m(label)
            raw_dist = (real_h * focal_norm) / box_h
            # If the object fills the frame vertically (cropped at top/bottom),
            # cap downward so close obstacles aren't underestimated as far.
            if (y1 <= 0.02 or y2 >= 0.98) and box_h >= 0.75:
                raw_dist = min(raw_dist, 1.0)
            distance_m = round(
                max(MIN_ESTIMATED_DISTANCE_M, min(MAX_ESTIMATED_DISTANCE_M, raw_dist)),
                2,
            )

        return {
            "distance_m": distance_m,
            "direction": direction,
            "angle_deg": angle_deg,
        }

