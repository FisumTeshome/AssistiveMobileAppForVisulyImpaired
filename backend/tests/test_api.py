"""Unit and API contract tests for the GuideSight backend."""

from __future__ import annotations

import io
import os
import sys
from pathlib import Path

import pytest
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from app import create_app  # noqa: E402
from detector_engine import DetectorEngine  # noqa: E402
from distance_estimator import PinholeEstimator  # noqa: E402


def _jpeg_bytes(w: int = 640, h: int = 480) -> bytes:
    img = Image.new("RGB", (w, h), color=(120, 140, 160))
    buf = io.BytesIO()
    img.save(buf, format="JPEG", quality=75)
    return buf.getvalue()


@pytest.fixture()
def client(monkeypatch: pytest.MonkeyPatch):
    monkeypatch.delenv("GUIDESIGHT_API_KEY", raising=False)
    detector = DetectorEngine(backend_hint="mock")
    app = create_app(detector=detector)
    app.config["TESTING"] = True
    return app.test_client()


def test_health_preserves_legacy_status(client):
    resp = client.get("/health")
    assert resp.status_code == 200
    body = resp.get_json()
    assert body["status"] == "Backend is healthy"
    assert body["ok"] is True
    assert body["warmed_up"] is True


def test_detect_returns_v11_and_legacy_fields(client):
    data = {
        "image": (io.BytesIO(_jpeg_bytes(640, 480)), "frame.jpg"),
        "frame_id": "frame-101",
    }
    resp = client.post(
        "/detect",
        data=data,
        content_type="multipart/form-data",
        headers={"X-Camera-HFOV-Deg": "62", "X-Camera-VFOV-Deg": "48"},
    )
    assert resp.status_code == 200
    body = resp.get_json()
    assert body["frame_id"] == "frame-101"
    assert body["image_w"] == 640
    assert body["image_h"] == 480
    assert isinstance(body["inference_ms"], (int, float))
    assert len(body["detections"]) == 1
    det = body["detections"][0]
    assert det["label"] == "chair"
    assert 0.0 <= det["confidence"] <= 1.0
    assert len(det["bbox"]) == 4
    assert all(0.0 <= c <= 1.0 for c in det["bbox"])
    assert det["direction"] == "center"
    assert det["distance_m"] is not None and det["distance_m"] > 0
    assert isinstance(det["angle_deg"], (int, float))
    # Legacy compatibility
    assert len(body["objects"]) == 1
    assert body["objects"][0]["name"] == "chair"


def test_detect_missing_image_returns_400(client):
    resp = client.post("/detect", data={}, content_type="multipart/form-data")
    assert resp.status_code == 400
    assert "error" in resp.get_json()


def test_api_key_enforcement(monkeypatch: pytest.MonkeyPatch):
    monkeypatch.setenv("GUIDESIGHT_API_KEY", "super-secret-key")
    detector = DetectorEngine(backend_hint="mock")
    app = create_app(detector=detector)
    c = app.test_client()

    # Health remains public
    assert c.get("/health").status_code == 200

    # Missing key rejected
    resp = c.post(
        "/detect",
        data={"image": (io.BytesIO(_jpeg_bytes()), "f.jpg")},
        content_type="multipart/form-data",
    )
    assert resp.status_code == 401

    # Valid key accepted
    resp_ok = c.post(
        "/detect",
        data={"image": (io.BytesIO(_jpeg_bytes()), "f.jpg")},
        content_type="multipart/form-data",
        headers={"X-API-Key": "super-secret-key"},
    )
    assert resp_ok.status_code == 200


def test_request_size_limit(monkeypatch: pytest.MonkeyPatch):
    monkeypatch.setenv("MAX_IMAGE_BYTES", "200")
    detector = DetectorEngine(backend_hint="mock")
    app = create_app(detector=detector)
    c = app.test_client()
    resp = c.post(
        "/detect",
        data={"image": (io.BytesIO(_jpeg_bytes(640, 480)), "big.jpg")},
        content_type="multipart/form-data",
    )
    assert resp.status_code == 413


def test_pinhole_estimator_direction_and_distance():
    est = PinholeEstimator()
    left = est.estimate("person", (0.05, 0.2, 0.25, 0.8), hfov_deg=60.0, vfov_deg=48.0)
    assert left["direction"] == "left"
    assert left["angle_deg"] < 0
    assert 2.5 < left["distance_m"] < 4.0

    right = est.estimate("car", (0.75, 0.3, 0.95, 0.7), hfov_deg=60.0, vfov_deg=48.0)
    assert right["direction"] == "right"
    assert right["angle_deg"] > 0


def test_model_url_download_and_cache(tmp_path: Path):
    src = tmp_path / "source_model.onnx"
    src.write_bytes(b"fake-onnx-binary-payload")
    dest = tmp_path / "cached" / "yolov8l.onnx"

    engine = DetectorEngine(backend_hint="mock")
    resolved = engine._ensure_downloaded_model(src.as_uri(), str(dest))
    assert resolved == str(dest)
    assert dest.exists()
    assert dest.read_bytes() == b"fake-onnx-binary-payload"

    # Second call reuses cache without overwriting
    src.unlink()
    resolved_again = engine._ensure_downloaded_model(src.as_uri(), str(dest))
    assert resolved_again == str(dest)

