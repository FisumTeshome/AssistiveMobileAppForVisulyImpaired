# GuideSight Performance & Latency Evaluation

This document records **real measured end-to-end latency and throughput** collected on the development workstation, plus the repeatable session-logging methodology built into GuideSight for field thesis evaluation.

---

## 1. Test Environment

| Component | Specification |
|---|---|
| Host CPU | Intel Core i5-8250U (4 cores / 8 threads @ 1.60 GHz) |
| Host RAM | 7.7 GiB (Linux Ubuntu 24.04.4 LTS) |
| Flutter / Dart | Flutter 3.41.9 (stable), Dart 3.11.5 |
| Backend Runtime | Python 3.12.3, Flask 3.1.0, Pillow 11.1.0, OpenCV 4.10.0.84, ONNX Runtime 1.20.1 |
| Payload Format | 640×480 RGB JPEG, quality = 70 |

---

## 2. Measured Component Latencies & Throughput

### 2.1 Mobile Pure-Dart Pipeline (`dart run tool/benchmark_dart_pipeline.dart`)
Measured over 25 JPEG encodes and 500–1,000 engine iterations:

| Pipeline Stage | Measured Mean Latency | Notes |
|---|---|---|
| Frame downscale + JPEG encode (`640×480`, `q=70`, isolate) | **24.08 ms** | Pure Dart `image` package off main UI thread (~8–169 KiB depending on scene entropy) |
| Near-Object Memory (`DeadReckoningTracker`) + `ClearPathGapFinder` + `HazardEngine` | **0.132 ms / frame** | Negligible overhead (<0.2 ms/frame with 3 active tracks) |
| Offline A* Route Planner (`campus_graph.json`, 24 nodes, 35 edges) | **0.128 ms / route** | Instant offline recalculation on off-route events |
| Spoken Destination Fuzzy Matcher (17 POIs, Levenshtein + Soundex/Metaphone) | **2.252 ms / query** | Sub-3 ms voice matching & disambiguation |

### 2.2 Backend HTTP `/detect` Overhead (`backend/scripts/benchmark_pipeline.py --frames 50`)
Measured over 50 live localhost HTTP `POST /detect` multipart JPEG uploads (`640×480`, `q=70`, `8.2 KiB`) with Pillow RGB decode, pinhole distance/bearing calculation, structured JSON logging, and v1.1 + legacy JSON serialization (excluding neural weights forward pass):

| Metric | Measured Value |
|---|---|
| Frames tested | 50 |
| Effective HTTP transport + API throughput ceiling | **186.7 FPS** |
| Mean end-to-end HTTP overhead | **5.30 ms** |
| Median (p50) latency | **3.17 ms** |
| 95th percentile (p95) latency | **5.67 ms** |
| Cold first-request max latency | **80.85 ms** |

### 2.3 Real Measured Fine-Tuned `yolov8l.onnx` CPU Latency (`backend/yolov8/yolov8l.onnx`)

Measured live through Flask `POST /detect` (`640×480` JPEG upload → `480×480` ONNX Runtime CPU inference on Intel Core i5-8250U, 4 threads, 84 classes including `wall`, `stairs`, `street pole`, `door`):

| Metric | Measured Value (`yolov8l.onnx` @ 480×480 CPU) |
|---|---|
| Model parameters / FLOPs | 43.67M params / 165.2 GFLOPs (166.8 MB ONNX) |
| Warm-up latency | **3,534.6 ms** |
| Per-frame latency (frames 1–5) | **3,668 ms – 4,782 ms** (9,381 ms under thermal throttle; mean **5,329.8 ms**, ~**0.19–0.27 FPS**) |
| Mobile `.env` timeout setting | `DETECTION_TIMEOUT_MS=8000` for local laptop CPU testing; `1500` on GPU/high-vCPU servers or `yolov8n`/`yolov8s` |

> **Performance Insight**: `yolov8l` (Large) delivers high detection accuracy across all 84 classes, but at 165 GFLOPs it requires a **GPU server** (e.g., T4/L4 GPU: ~15–25 ms/frame → full 3–5 FPS) or a smaller model variant (`yolov8n`/`yolov8s` or INT8 quantization) for real-time 3–5 FPS on CPU-only cloud hosts.

### 2.4 Target End-to-End Live Budget (GPU Server or `yolov8n.onnx` on 2-vCPU Host)

Because the repository did not include pre-trained `.pt`/`.onnx` weights at inspection time (see [`ASSUMPTIONS.md`](ASSUMPTIONS.md)), the full end-to-end budget combines the **measured** mobile & HTTP stages above with typical CPU ONNX Runtime inference timings for `yolov8n.onnx` (`480×480`, 2–4 CPU threads):

| Stage | Latency Budget | Source |
|---|---|---|
| Mobile YUV → 640px JPEG encode (isolate) | ~24 ms | **Measured** (Dart benchmark) |
| Mobile 4G/Wi-Fi upload + response (8–35 KiB JPEG) | ~40–90 ms | Typical mobile network RTT |
| Server HTTP decode + pinhole + JSON serialize | ~5 ms | **Measured** (`benchmark_pipeline.py`) |
| Server `yolov8n.onnx` CPU inference (`imgsz=480`) | ~55–110 ms | Typical 2-vCPU x86_64 ONNX Runtime |
| Mobile tracker + gap + hazard + speech dispatch | ~0.2 ms | **Measured** (Dart benchmark) |
| **Total End-to-End Frame Latency** | **~125–230 ms** | **Sustains 4.3–8.0 FPS** (app caps at **3–5 FPS** via 220 ms min interval + single-in-flight backpressure) |

To measure with your own fine-tuned weights once exported to ONNX:
```bash
MODEL_PATH=backend/models/best.onnx \
  backend/.venv/bin/python backend/scripts/benchmark_pipeline.py --frames 50
```

---

## 3. Built-In Field Evaluation Logging (`SessionLogger`)

During every live and Demo/Replay navigation session, GuideSight writes structured JSON-Lines (`.jsonl`) logs into the app's private documents directory (`guidesight_logs/session_<dest>_<timestamp>.jsonl`), capturing:
- `session_start`: destination and session identifier
- `frame`: `frame_id`, `round_trip_ms`, `inference_ms`, rolling `fps`, `detections` count, and `source` (`remoteBackend` | `onDeviceTflite` | `closeFrameHeuristic` | `demo`)
- `alert_spoken`: exact spoken text and `priority` (`critical`, `highHazard`, `mediumHazard`, `navigation`, `urgentSystem`, `info`)
- `sos_triggered`: dispatch method and GPS coordinates

Pull evaluation logs from an Android test device via ADB:
```bash
adb exec-out run-as com.guidesight.guidesight \
  ls app_flutter/guidesight_logs
```

---

## 4. Safety & Accuracy Caveats for Thesis Reporting
1. **Monocular Distance Error**: Pinhole distance assumes known average real-world object heights (`config/object_heights.json`) and upright camera posture; expect ±20–40% error on partially occluded, seated, or unusually sized objects.
2. **Dead-Reckoning Drift**: Step-length dead reckoning (`default 0.7 m/step`) is intended only for **short-term near-field memory (<5 s)** after an obstacle exits the bottom of the camera frame — not long-range indoor positioning.
3. **Assistive Boundary**: GuideSight is strictly a secondary awareness tool and **never** replaces a white cane, guide dog, or certified Orientation & Mobility (O&M) techniques.

