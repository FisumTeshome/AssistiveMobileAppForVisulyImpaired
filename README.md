# GuideSight — Voice-First Assistive Navigation & Obstacle Awareness

> **CRITICAL SAFETY DISCLAIMER**: GuideSight is a supplemental assistive navigation and obstacle-awareness aid for visually impaired users. It **never** replaces a white cane, a guide dog, or certified Orientation & Mobility (O&M) training. Monocular camera distance estimates, GPS fixes, and neural object detections are approximate and can fail under poor lighting, occlusion, glare, or degraded signal conditions.

---

## Visual Preview & Indoor Demo Mode

![GuideSight Demo Walkthrough](docs/assets/guidesight_demo.gif)

| Safety Onboarding & Holding Guide | Voice Destination Confirmation | Live Split Vision + Offline Map & Hazard HUD |
| :---: | :---: | :---: |
| ![Onboarding](docs/assets/onboarding.png) | ![Voice Confirm](docs/assets/voice_confirm.png) | ![Navigation Demo](docs/assets/navigation_demo.png) |

---

## System Architecture

```mermaid
flowchart LR
    subgraph Mobile["GuideSight Android App (/mobile — Flutter + Riverpod)"]
        V["Voice State Machine\n(STT, Fuzzy Matcher, Commands, Volume Keys)"]
        N["Offline Navigation Engine\n(A* Graph, Kalman GPS, Compass Fusion)"]
        C["Camera Pipeline\n(Isolate JPEG 640px q70, 3-5 FPS, Single In-Flight)"]
        T["On-Device TFLite & Heuristic Fallback"]
        M["Near-Object Memory\n(User-Frame Tracks + Step/Gyro Dead Reckoning)"]
        H["Hazard Engine\n(1m Corridor, 4 Tiers, Danger Score, Cooldown)"]
        G["Clear-Path Gap Finder\n(Angular Occupancy + Route-Biased Steering)"]
        A["Audio / Speech Scheduler\n(Priority Queue, CRITICAL Interrupt, Nav Merge, Stereo Earcons, Haptics)"]
    end

    subgraph Backend["Inference Server (/backend — Flask + ONNX/YOLO)"]
        API["POST /detect & GET /health\n(X-API-Key, 5MB Limit, JSON Logs)"]
        INF["ONNX Runtime / OpenVINO / Ultralytics\n(Warm-up, 480–640px)"]
        PIN["Monocular Pinhole Distance & Bearing\n(config/object_heights.json)"]
    end

    C -- "HTTPS Multipart JPEG" --> API --> INF --> PIN --> API
    API -- "Normalized Detections + Approx. Distance" --> C
    C -. "Offline / Timeout" .-> T
    C --> M
    T --> M
    M --> H --> A
    M --> G --> A
    N --> G
    N --> A
    V --> N
    V --> A
```

See full technical docs:
- [`docs/ARCHITECTURE.md`](docs/ARCHITECTURE.md) — Clean architecture layers, state machine, and math models
- [`docs/API_CONTRACT.md`](docs/API_CONTRACT.md) — Pre-existing baseline API and additive v1.1 contract
- [`docs/MAP_DATA.md`](docs/MAP_DATA.md) — Walkable Graph JSON v1.0 schema and OSM conversion
- [`docs/DEPLOYMENT.md`](docs/DEPLOYMENT.md) — Docker / Cloud Run / Fly.io CPU container guide & RAM warnings
- [`docs/EVALUATION.md`](docs/EVALUATION.md) — Measured latencies, FPS benchmarks, and JSONL field telemetry
- [`docs/ASSUMPTIONS.md`](docs/ASSUMPTIONS.md) — Engineering assumptions recorded during Phase 0 inspection

---

## Core Capabilities

1. **100% Eyes-Free Voice Flow**: Speaks welcome & phone-holding tip (upright at chest height), prompts `"Where do you want to go?"`, matches spoken POIs via normalized Levenshtein + phonetic (Soundex/Metaphone) matching, disambiguates close matches (`"Did you mean A or B?"`), confirms via voice (`yes`/`no`), giant accessible buttons, or hardware Volume Up/Down keys, and lists nearby destinations after 3 unmatched attempts.
2. **Always-On Voice Commands**: `"stop"`, `"repeat"`, `"where am I"`, `"how far"`, `"cancel navigation"`, `"pause"`, `"resume"`.
3. **Offline Map & Turn-by-Turn Navigation**: A* shortest path on local walkable graph JSON (no Google Maps, no paid APIs), 2D Kalman GPS smoothing, route map-matching, compass + GPS course heading fusion, turn announcements at `30 m`, `10 m`, and `"now"`, heading correction when `>30°` off route, automatic off-route rerouting, and graceful poor-GPS degradation.
4. **Real-Time Obstacle Pipeline + Offline Fallback**: Isolate-encoded 640 px JPEG (`q=70`, 3–5 FPS), single-in-flight backpressure, stale frame-ID drop (`1.5 s` timeout), exponential backoff retry, `"Connection lost, please stop"` warning, and automatic on-device TFLite / close-frame low-texture fallback.
5. **Hazard Engine & Priority Speech Scheduler**: 1 m walking corridor, 4 tiers (`CRITICAL <1m`, `HIGH 1–2m`, `MEDIUM 2–5m`, `LOW 5–10m`), multi-factor danger scoring, per-object cooldown, single priority queue where `CRITICAL` immediately interrupts lower speech and merges delayed turn prompts (`"Chair ahead, 1.0 meters. Then turn left in 10 meters."`), plus stereo-panned earcons and parking-sensor haptic feedback.
6. **Near-Object Memory & Clear-Path Guidance**: User-centered `(x, z)` tracks updated between frames via accelerometer step detection and gyroscope/compass rotation so obstacles disappearing below the camera lens continue warning until safely passed; angular gap finder identifies passable `>=0.8 m` corridors biased toward the route direction.
7. **Safety, Accessibility & Localization**: Long-press or shake-to-SOS (direct SMS / dialer fallback with live GPS link), spoken warnings for low battery / no internet / poor GPS / lost camera, wakelock + Android foreground service, TalkBack semantic labels, WCAG AAA high contrast, extensible localization (`en`, `am`, `es`), and JSONL thesis session logging.

---

## Quick Demo for Clients & Evaluators (No Outdoor Walk Needed)

GuideSight includes a built-in **Demo & Replay Mode** that feeds simulated GPS routes, compass headings, walking steps, and scripted obstacle detections through the exact live engines:

1. Install the APK (`mobile/build/app/outputs/flutter-apk/app-release.apk`) on an Android 7+ device (`minSdk 24`), or run `cd mobile && flutter run`.
2. Complete the safety onboarding screen.
3. Tap **Demo Replay** (or the play icon in the top bar) and choose one of three scenarios:
   - **Campus Walk + Near-Object Memory**: Chair at `1.6 m` drops out of camera view while dead reckoning continues warning as the user steps closer.
   - **Gap Guidance + Vehicle Interrupt**: Table & pole gap steering followed by an approaching bicycle triggering a `CRITICAL` speech interrupt.
   - **Off-Route Reroute + Weak GPS**: Simulated weak GPS warning followed by off-route drift and automatic A* rerouting.

---

## Setup & Build Instructions

### 1. Backend (Python + ONNX Runtime / YOLO)

```bash
# Install runtime dependencies
python3 -m venv backend/.venv
source backend/.venv/bin/activate
pip install -r backend/requirements.txt

# Export fine-tuned YOLO weights to ONNX (480px recommended for CPU hosts) and mobile TFLite
pip install -r backend/requirements-export.txt
python3 backend/scripts/export_models.py \
  --weights path/to/best.pt \
  --imgsz 480 \
  --formats onnx tflite \
  --out-dir backend/models \
  --copy-tflite-to mobile/assets/models/guidesight_fallback.tflite

# Run backend locally
MODEL_PATH=backend/models/best.onnx GUIDESIGHT_API_KEY=dev-secret \
  gunicorn --bind 0.0.0.0:5000 --workers 1 --threads 2 --preload "app:create_app()"

# Run backend tests
pytest -v backend/tests/test_api.py
```

Or run via Docker (see [`docs/DEPLOYMENT.md`](docs/DEPLOYMENT.md) for Cloud Run / Fly.io / Render instructions and RAM warnings):
```bash
docker build -t guidesight-backend ./backend
docker run --rm -p 5000:5000 -e GUIDESIGHT_API_KEY=your-secret guidesight-backend
```

### 2. Custom Offline Maps from OpenStreetMap

Export any neighborhood as `.osm` XML from OpenStreetMap / Overpass API and convert it with the stdlib script:
```bash
python3 scripts/osm_to_graph.py \
  --input my_area.osm \
  --output mobile/assets/maps/campus_graph.json \
  --name "My Neighborhood Map"
```

### 3. Flutter Mobile App & `.env` Endpoint Switching

The Flutter app reads its backend connection & endpoint names from `mobile/.env` (gitignored; template in [`mobile/.env.example`](mobile/.env.example)):

```dotenv
# Switch ONE line when moving from your local PC backend to your deployed remote server:
API_BASE_URL=http://127.0.0.1:5000
# API_BASE_URL=https://your-deployed-backend.example.com
API_KEY=
HEALTH_ENDPOINT=/health
DETECT_ENDPOINT=/detect
```

- **Precedence**: CLI `--dart-define=API_BASE_URL=...` overrides `mobile/.env`, which overrides the default fallback.
- **Release safety**: Release builds (`--release`) strictly require `https://` in `API_BASE_URL`.

```bash
cd mobile
cp .env.example .env   # Edit API_BASE_URL (and API_KEY if set on server)
flutter pub get
flutter analyze
flutter test
```

Configure release signing locally (never commit `key.properties` or `.jks` files):
```bash
cp android/key.properties.example android/key.properties
# Edit android/key.properties with your keystore alias and passwords
```

Build a signed release APK (either set `API_BASE_URL=https://...` in `mobile/.env` or pass `--dart-define`):
```bash
flutter build apk --release \
  --dart-define=API_BASE_URL=https://your-deployed-backend.example.com \
  --dart-define=API_KEY=your-production-api-key
```

Output APK path:
```text
mobile/build/app/outputs/flutter-apk/app-release.apk
```

---

## Known Limitations

- **Approximate Monocular Distance**: Single-camera pinhole estimation depends on class average heights (`backend/config/object_heights.json`) and upright chest-level orientation; expect ±20–40% error on partially occluded, seated, or irregular obstacles.
- **No Pre-Trained Custom Weights in Repository**: The initial repository contained an empty `backend/yolov5` submodule with no `.pt` weights; drop your fine-tuned `.onnx` into `backend/models/` and optional `.tflite` into `mobile/assets/models/guidesight_fallback.tflite` using `backend/scripts/export_models.py`.
- **Drop-Offs & Ground Hazards**: Standard 2D object detection cannot reliably detect open manholes, wet surfaces, glass doors, or downward curbs/drop-offs — always pair with a white cane or guide dog.
- **Indoor & Urban-Canyon GPS**: Smartphone GPS degrades indoors or near tall buildings; GuideSight warns the user and holds the last known instruction rather than issuing erratic reroutes.
- **Free CPU Container Memory**: Free 512 MB cloud tiers may OOM on larger YOLO variants or PyTorch images; deploy the slim ONNX image with at least 1 GB RAM (see [`docs/DEPLOYMENT.md`](docs/DEPLOYMENT.md)).

