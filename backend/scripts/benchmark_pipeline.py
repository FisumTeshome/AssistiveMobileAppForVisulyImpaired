#!/usr/bin/env python3
"""Measure real end-to-end HTTP /detect latency and throughput (FPS).

Runs against either:
  - A live server URL (`--url http://127.0.0.1:5000`), OR
  - An embedded Flask WSGI server in a local thread (default, using MODEL_PATH if set,
    or mock detector if no model file exists).
"""

from __future__ import annotations

import argparse
import io
import os
import statistics
import sys
import threading
import time
import urllib.request
from pathlib import Path

from PIL import Image, ImageDraw
from werkzeug.serving import make_server

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from app import create_app  # noqa: E402
from detector_engine import DetectorEngine  # noqa: E402


def _make_sample_jpeg(width: int = 640, height: int = 480, quality: int = 70) -> bytes:
    img = Image.new("RGB", (width, height), color=(90, 110, 130))
    draw = ImageDraw.Draw(img)
    draw.rectangle([220, 180, 410, 420], fill=(180, 120, 60), outline=(255, 255, 255), width=3)
    draw.ellipse([80, 120, 170, 340], fill=(70, 160, 210))
    buf = io.BytesIO()
    img.save(buf, format="JPEG", quality=quality)
    return buf.getvalue()


def _multipart_body(jpeg: bytes, frame_id: str) -> tuple[bytes, str]:
    boundary = "----GuideSightBenchmarkBoundary"
    lines = [
        f"--{boundary}\r\n".encode(),
        b'Content-Disposition: form-data; name="frame_id"\r\n\r\n',
        f"{frame_id}\r\n".encode(),
        f"--{boundary}\r\n".encode(),
        b'Content-Disposition: form-data; name="image"; filename="frame.jpg"\r\n',
        b"Content-Type: image/jpeg\r\n\r\n",
        jpeg,
        b"\r\n",
        f"--{boundary}--\r\n".encode(),
    ]
    return b"".join(lines), f"multipart/form-data; boundary={boundary}"


def main() -> None:
    parser = argparse.ArgumentParser(description="Benchmark GuideSight /detect endpoint")
    parser.add_argument("--url", default=None, help="Existing server base URL (e.g. http://127.0.0.1:5000)")
    parser.add_argument("--frames", type=int, default=40, help="Number of frames to send")
    parser.add_argument("--api-key", default="", help="Optional X-API-Key header")
    args = parser.parse_args()

    server = None
    base_url = args.url
    if not base_url:
        backend_hint = "auto" if os.getenv("MODEL_PATH") else "mock"
        engine = DetectorEngine(backend_hint=backend_hint)
        app = create_app(detector=engine)
        server = make_server("127.0.0.1", 0, app)
        port = server.server_port
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        base_url = f"http://127.0.0.1:{port}"
        print(f"Started embedded server at {base_url} (backend={engine.backend_name})")

    jpeg = _make_sample_jpeg(640, 480, quality=70)
    print(f"Payload: 640x480 JPEG q=70 ({len(jpeg) / 1024:.1f} KiB)")

    latencies_ms: list[float] = []
    t_wall_start = time.perf_counter()

    try:
        for i in range(1, args.frames + 1):
            body, ctype = _multipart_body(jpeg, str(i))
            headers = {
                "Content-Type": ctype,
                "X-Frame-Id": str(i),
                "X-Camera-HFOV-Deg": "62.0",
                "X-Camera-VFOV-Deg": "48.0",
            }
            if args.api_key:
                headers["X-API-Key"] = args.api_key
            req = urllib.request.Request(f"{base_url}/detect", data=body, headers=headers, method="POST")
            t0 = time.perf_counter()
            with urllib.request.urlopen(req, timeout=5) as resp:
                assert resp.status == 200
                _ = resp.read()
            latencies_ms.append((time.perf_counter() - t0) * 1000.0)
    finally:
        if server is not None:
            server.shutdown()

    total_sec = time.perf_counter() - t_wall_start
    fps = args.frames / total_sec
    latencies_sorted = sorted(latencies_ms)
    p50 = statistics.median(latencies_sorted)
    p95 = latencies_sorted[int(0.95 * len(latencies_sorted)) - 1]
    mean = statistics.mean(latencies_sorted)
    print(
        f"Measured {args.frames} frames in {total_sec:.2f}s => {fps:.1f} FPS | "
        f"mean={mean:.2f}ms, p50={p50:.2f}ms, p95={p95:.2f}ms, max={max(latencies_sorted):.2f}ms"
    )


if __name__ == "__main__":
    main()

