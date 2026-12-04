"""GuideSight Obstacle Detection Backend (Flask + ONNX/OpenVINO/Ultralytics).

Backward-compatible with the original endpoints:
  - GET /
  - GET /health
  - POST /detect (multipart form field "image", preserves legacy "objects" field)

Additive v1.1 contract:
  - Structured JSON logging
  - Optional API key enforcement via GUIDESIGHT_API_KEY env var & X-API-Key header
  - Request size limit via MAX_IMAGE_BYTES (default 5 MB)
  - Normalized detections[] with approximate pinhole distance_m, direction, angle_deg
  - Echoed frame_id, inference_ms, image_w, image_h
"""

from __future__ import annotations

import hmac
import io
import json
import logging
import os
import sys
import time
from pathlib import Path
from typing import Any

import numpy as np
from flask import Flask, jsonify, request
from flask_cors import CORS
from PIL import Image, UnidentifiedImageError

from detector_engine import DetectorEngine
from distance_estimator import DEFAULT_HFOV_DEG, DEFAULT_VFOV_DEG, PinholeEstimator


def _load_backend_dotenv() -> None:
    """Loads backend/.env without overriding already-set process env vars."""
    env_path = Path(__file__).resolve().parent / ".env"
    if not env_path.exists():
        return
    try:
        from dotenv import load_dotenv

        load_dotenv(dotenv_path=env_path, override=False)
        return
    except ImportError:
        pass
    for raw_line in env_path.read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, v = line.split("=", 1)
        os.environ.setdefault(k.strip(), v.strip().strip('"').strip("'"))


_load_backend_dotenv()


class JsonFormatter(logging.Formatter):
    def format(self, record: logging.LogRecord) -> str:
        payload: dict[str, Any] = {
            "ts": self.formatTime(record, datefmt="%Y-%m-%dT%H:%M:%S"),
            "level": record.levelname,
            "logger": record.name,
            "msg": record.getMessage(),
        }
        extra = getattr(record, "extra_fields", None)
        if isinstance(extra, dict):
            payload.update(extra)
        return json.dumps(payload)


def _configure_logging() -> logging.Logger:
    root = logging.getLogger()
    root.setLevel(os.getenv("LOG_LEVEL", "INFO").upper())
    handler = logging.StreamHandler(sys.stdout)
    handler.setFormatter(JsonFormatter())
    root.handlers = [handler]
    return logging.getLogger("guidesight.api")


logger = _configure_logging()


def _parse_float_header(name: str, default: float) -> float:
    raw = request.headers.get(name) or request.form.get(name.lower())
    if not raw:
        return default
    try:
        return float(raw)
    except ValueError:
        return default


def create_app(detector: DetectorEngine | None = None) -> Flask:
    app = Flask(__name__)
    CORS(app)

    max_bytes = int(os.getenv("MAX_IMAGE_BYTES", str(5 * 1024 * 1024)))
    app.config["MAX_CONTENT_LENGTH"] = max_bytes

    estimator = PinholeEstimator()
    engine = detector or DetectorEngine(
        model_path=os.getenv("MODEL_PATH") or None,
        imgsz=int(os.getenv("INFERENCE_SIZE", "480")),
        conf_thres=float(os.getenv("CONF_THRESHOLD", "0.25")),
        iou_thres=float(os.getenv("IOU_THRESHOLD", "0.45")),
    )

    @app.errorhandler(413)
    def payload_too_large(_err: Any):
        return jsonify({"error": f"Image exceeds max size of {max_bytes} bytes"}), 413

    def _check_api_key() -> tuple[Any, int] | None:
        expected = os.getenv("GUIDESIGHT_API_KEY", "").strip()
        if not expected:
            return None
        provided = (request.headers.get("X-API-Key") or "").strip()
        if not provided or not hmac.compare_digest(provided, expected):
            logger.warning(
                "Unauthorized /detect request",
                extra={"extra_fields": {"remote_addr": request.remote_addr}},
            )
            return jsonify({"error": "Invalid or missing API key"}), 401
        return None

    @app.route("/", methods=["GET"])
    def home():
        return jsonify({"message": "Welcome to the backend!", "service": "GuideSight"}), 200

    @app.route("/health", methods=["GET"])
    def health_check():
        return (
            jsonify(
                {
                    "status": "Backend is healthy",
                    "ok": True,
                    "model": os.path.basename(engine.model_name),
                    "backend": engine.backend_name,
                    "imgsz": engine.imgsz,
                    "classes_count": len(engine.names),
                    "warmed_up": engine.warmed_up,
                }
            ),
            200,
        )

    @app.route("/detect", methods=["POST"])
    def detect():
        auth_err = _check_api_key()
        if auth_err is not None:
            return auth_err

        req_start = time.perf_counter()
        if "image" not in request.files:
            logger.warning("No image uploaded")
            return jsonify({"error": "No image uploaded"}), 400

        frame_id = str(
            request.form.get("frame_id") or request.headers.get("X-Frame-Id") or ""
        )
        hfov_deg = _parse_float_header("X-Camera-HFOV-Deg", DEFAULT_HFOV_DEG)
        vfov_deg = _parse_float_header("X-Camera-VFOV-Deg", DEFAULT_VFOV_DEG)

        image_file = request.files["image"]
        raw_bytes = image_file.read()
        if not raw_bytes:
            return jsonify({"error": "Empty image uploaded"}), 400

        try:
            with Image.open(io.BytesIO(raw_bytes)) as pil_img:
                if pil_img.mode != "RGB":
                    pil_img = pil_img.convert("RGB")
                image_w, image_h = pil_img.size
                image_rgb = np.array(pil_img)
        except UnidentifiedImageError:
            return jsonify({"error": "Unsupported or corrupted image file"}), 400
        except Exception as exc:
            logger.error("Image decode failure: %s", exc)
            return jsonify({"error": f"Failed to decode image: {exc}"}), 400

        try:
            raw_detections, inference_ms = engine.detect(image_rgb)
        except Exception as exc:
            logger.error("Inference error: %s", exc)
            return jsonify({"error": str(exc)}), 500

        detections_v11: list[dict[str, Any]] = []
        legacy_objects: list[dict[str, Any]] = []

        for det in raw_detections:
            est = estimator.estimate(
                label=det.label,
                bbox_norm=(det.x1, det.y1, det.x2, det.y2),
                hfov_deg=hfov_deg,
                vfov_deg=vfov_deg,
            )
            detections_v11.append(
                {
                    "label": det.label,
                    "confidence": det.confidence,
                    "bbox": [det.x1, det.y1, det.x2, det.y2],
                    "distance_m": est["distance_m"],
                    "direction": est["direction"],
                    "angle_deg": est["angle_deg"],
                }
            )
            # Legacy fields preserved (pixel-space bbox for older callers)
            legacy_objects.append(
                {
                    "name": det.label,
                    "confidence": det.confidence,
                    "bbox": [
                        round(det.x1 * image_w, 2),
                        round(det.y1 * image_h, 2),
                        round(det.x2 * image_w, 2),
                        round(det.y2 * image_h, 2),
                    ],
                }
            )

        total_ms = round((time.perf_counter() - req_start) * 1000.0, 2)
        logger.info(
            "Processed frame",
            extra={
                "extra_fields": {
                    "frame_id": frame_id,
                    "image_w": image_w,
                    "image_h": image_h,
                    "detections_count": len(detections_v11),
                    "inference_ms": inference_ms,
                    "total_ms": total_ms,
                }
            },
        )

        return (
            jsonify(
                {
                    "frame_id": frame_id,
                    "inference_ms": inference_ms,
                    "image_w": image_w,
                    "image_h": image_h,
                    "distance_disclaimer": "Monocular pinhole distance is approximate.",
                    "detections": detections_v11,
                    "objects": legacy_objects,
                }
            ),
            200,
        )

    return app


# WSGI factory entrypoint: `gunicorn --preload "app:create_app()"` or `python app.py`
if __name__ == "__main__":
    app = create_app()
    port = int(os.getenv("PORT", "5000"))
    app.run(host="0.0.0.0", port=port)
