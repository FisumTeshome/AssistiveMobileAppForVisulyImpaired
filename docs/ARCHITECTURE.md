# GuideSight Architecture

> **Safety Notice**: GuideSight is an assistive navigation and obstacle-awareness aid for visually impaired users. It **never** replaces a white cane, guide dog, or orientation & mobility training. Monocular camera distance estimates and GPS readings are approximate and can fail in poor lighting, occlusion, or degraded signal conditions.

---

## 1. High-Level System Overview

```mermaid
flowchart LR
    subgraph Mobile["GuideSight Flutter App (/mobile - Android-first)"]
        UI["High-Contrast Accessible UI\n(TalkBack, Big Buttons, Volume Keys, Map Overlay)"]
        SM["Voice Flow State Machine\n(Riverpod Controllers)"]
        STT["Speech-to-Text + Fuzzy Matcher\n(Levenshtein + Soundex/Metaphone)"]
        NAV["Navigation Engine\n(Kalman GPS, Map Matching, Compass Fusion, A*)"]
        CAM["Camera Pipeline\n(Isolate JPEG 640px q70, 3-5 FPS, Single In-Flight)"]
        TFL["On-Device TFLite Fallback\n(YOLOv8n / Heuristic Fallback)"]
        MEM["Near-Object Memory\n(User-Frame Tracks + Step/Gyro Dead Reckoning)"]
        HAZ["Hazard Engine\n(Corridor, Tiers, Danger Score, Cooldown)"]
        GAP["Clear-Path Gap Finder\n(Angular Occupancy + Route-Biased Steering)"]
        AUD["Audio/Speech Scheduler\n(Priority Queue, Interrupt/Merge, Earcons, Haptics)"]
        SAFE["Safety, SOS, Health Monitor,\nSession Logger & Demo Replay"]
    end

    subgraph Backend["Inference Backend (/backend - Python + ONNX/YOLO)"]
        API["Flask + Gunicorn API\n(GET /health, POST /detect, X-API-Key)"]
        INF["Inference Engine\n(ONNX Runtime / OpenVINO / Ultralytics YOLO)"]
        DIST["Pinhole Distance & Bearing\n(config/object_heights.json)"]
    end

    CAM -- "HTTPS Multipart JPEG\nX-Frame-Id, X-Camera-HFOV/VFOV-Deg" --> API
    API --> INF --> DIST --> API
    API -- "JSON detections + distance + angle" --> CAM
    CAM -. "Offline / Timeout Fallback" .-> TFL
    CAM --> MEM
    TFL --> MEM
    MEM --> HAZ
    MEM --> GAP
    NAV --> GAP
    HAZ --> AUD
    GAP --> AUD
    NAV --> AUD
    SM --> STT
    SM --> NAV
    SM --> AUD
    SAFE --> AUD
    SM --> UI
```

---

## 2. Flutter Clean Architecture (`/mobile/lib`)

State management uses **Riverpod** (`flutter_riverpod`) with strict separation into `core/`, `data/`, `domain/`, and `presentation/`. All safety-critical decision modules live in **pure Dart** under `domain/` so they are fast, deterministic, and exhaustively unit-tested without platform channels.

```text
mobile/lib/
├── main.dart                          # Bootstrap, ProviderScope, HTTPS guard, error zone
├── app.dart                           # MaterialApp, high-contrast theme, l10n delegates
├── core/
│   ├── config/
│   │   ├── app_config.dart            # --dart-define API_BASE_URL, API_KEY, release HTTPS check
│   │   ├── hazard_config.dart         # Single source of truth for all hazard/corridor/cooldown thresholds
│   │   └── object_heights.dart        # Mirror of real-world class heights for on-device fallback
│   ├── constants/
│   │   └── app_colors.dart            # WCAG AAA high-contrast palette (dark & light)
│   ├── l10n/
│   │   └── app_strings.dart           # Localization abstraction (en, am, es extensible)
│   ├── logging/
│   │   └── session_logger.dart        # JSONL session telemetry (latency, FPS, detections, alerts)
│   └── utils/
│       └── geo_math.dart              # Haversine, initial bearing, point-to-segment projection, angle wrap
├── data/
│   ├── models/
│   │   ├── map_graph.dart             # GraphNode, GraphEdge, Poi, LocalMapGraph
│   │   ├── detection.dart             # Detection, DetectionResponse, BoundingBox
│   │   ├── navigation_models.dart     # RoutePlan, RouteStep, NavSnapshot, GpsSample
│   │   ├── settings_model.dart        # UserSettings (rate, volume, units, verbosity, SOS, etc.)
│   │   └── hazard_models.dart         # TrackedObstacle, HazardAlert, GapGuidance, SpeechItem
│   ├── repositories/
│   │   ├── map_repository.dart        # Loads assets/maps/campus_graph.json
│   │   ├── settings_repository.dart   # SharedPreferences persistence
│   │   └── detection_repository.dart  # Remote Dio client + backpressure + retry + TFLite fallback
│   └── services/
│       ├── speech_recognition_service.dart  # speech_to_text wrapper + mockable interface
│       ├── tts_service.dart                 # flutter_tts wrapper + completion callbacks
│       ├── earcon_haptic_service.dart       # Stereo-panned earcon generator + parking-sensor vibration
│       ├── location_sensor_service.dart     # geolocator + flutter_compass + sensors_plus
│       ├── camera_frame_service.dart        # CameraController + isolate JPEG resize/encode + frame brightness/variance check
│       ├── tflite_detector_service.dart     # Optional on-device TFLite YOLOv8 fallback
│       ├── foreground_safety_service.dart   # wakelock_plus + foreground notification + battery/connectivity monitor
│       ├── sos_service.dart                 # Shake detector + long-press SMS/call launcher with live GPS
│       └── demo_replay_service.dart         # Synthetic video/frame & simulated GPS route replay
├── domain/                            # PURE DART (zero Flutter UI/plugin dependencies)
│   ├── voice/
│   │   ├── fuzzy_matcher.dart         # Normalization, Levenshtein, phonetic (Metaphone/Soundex), disambiguation
│   │   └── voice_command_parser.dart  # Always-on commands: stop, repeat, where am I, how far, cancel, pause, resume, yes/no
│   ├── navigation/
│   │   ├── route_planner.dart         # A* shortest path + turn instruction generator
│   │   ├── gps_kalman_filter.dart     # 2D position/velocity Kalman smoother
│   │   ├── map_matcher.dart           # Snap GPS to nearest route/graph edge + off-route detection
│   │   └── navigation_engine.dart     # Heading fusion, 30m/10m/now prompts, >30deg heading correction, poor GPS handling
│   ├── detection/
│   │   ├── dead_reckoning_tracker.dart # User-frame (x right, z forward) tracks, step/gyro propagation, close-frame heuristic
│   │   ├── hazard_engine.dart          # Corridor filter, CRITICAL/HIGH/MEDIUM/LOW tiers, danger score, cooldown
│   │   └── gap_finder.dart             # Angular interval occupancy, >=0.8m walkable gap, route-biased steering
│   └── audio/
│       └── speech_scheduler.dart       # Single priority queue, CRITICAL interrupt/flush, stale drop, hazard+nav merge
└── presentation/
    ├── providers/
    │   ├── app_providers.dart         # DI wiring for services, repositories, engines
    │   ├── session_controller.dart    # Main state machine orchestrating voice flow + navigation + obstacle loop
    │   └── settings_controller.dart   # Riverpod Notifier for UserSettings
    ├── screens/
    │   ├── home_screen.dart           # Voice-first entry screen, huge accessible controls, volume key handler
    │   ├── navigation_screen.dart     # Split high-contrast flutter_map + live camera/HUD + big voice/SOS controls
    │   ├── settings_screen.dart       # TalkBack-friendly settings & emergency contact config
    │   ├── onboarding_screen.dart     # Safety disclaimer + phone-holding guidance (chest height, upright)
    │   └── demo_screen.dart           # Demo / Replay launcher with scenario selector & live telemetry HUD
    └── widgets/
        ├── accessible_action_button.dart # >=64dp high-contrast semantic button
        ├── hazard_banner.dart            # Visual mirror of active hazard & clear-path direction
        └── route_map_view.dart           # flutter_map with offline vector graph, route polyline, user heading marker
```

---

## 3. Core User Flow State Machine

```mermaid
stateDiagram-v2
    [*] --> Onboarding : First launch
    [*] --> Welcome : Returning user
    Onboarding --> Welcome : Acknowledged disclaimer & holding tip
    Welcome --> ListeningDestination : Speak welcome + hint + "Where do you want to go?"
    ListeningDestination --> Disambiguating : Multiple close POI matches
    ListeningDestination --> ConfirmingDestination : Single confident match
    ListeningDestination --> ListeningDestination : No match (retry < 3)
    ListeningDestination --> ListingNearby : 3 failed attempts
    ListingNearby --> ConfirmingDestination : User chooses nearby POI
    Disambiguating --> ConfirmingDestination : User picks option A or B
    ConfirmingDestination --> ComputingRoute : Yes (voice / big button / Volume Up)
    ConfirmingDestination --> ListeningDestination : No (voice / big button / Volume Down)
    ComputingRoute --> Navigating : Route found (speak distance & ETA)
    ComputingRoute --> Welcome : Route failed / cancelled
    Navigating --> Paused : "pause" or phone call interruption
    Paused --> Navigating : "resume"
    Navigating --> Arrived : Within arrival threshold (~8m)
    Navigating --> Welcome : "cancel navigation" or "stop"
    Arrived --> Welcome : Spoken arrival + entrance description
```

---

## 4. Key Engineering Design Decisions

1. **Back-pressure & Frame Ordering**: Camera frames are downscaled to max width `640 px` and JPEG-encoded (quality `70`) inside a background Dart isolate (`Isolate.run`), throttled to `3–5 FPS` (`200–333 ms` min interval). Only **one** HTTP request is ever in flight; incoming camera frames are dropped while busy. Each request carries a monotonically increasing `frame_id`, and any response whose `frame_id` is older than the last processed frame or older than `1.5 s` is discarded.
2. **Coordinate System for Near-Object Memory**: All detections are projected into a user-centered planar frame where `+z` is straight ahead (meters) and `+x` is to the user's right (meters):
   $$z = d \cos(\alpha), \qquad x = d \sin(\alpha)$$
   When the user walks forward by $\Delta s$ (from accelerometer step detection, default `0.7 m/step`) and turns by $\Delta \psi$ (from gyroscope/compass), each tracked obstacle undergoes the inverse rigid-body transform:
   $$z' = z - \Delta s, \qquad x'' = x \cos(\Delta\psi) - z' \sin(\Delta\psi), \qquad z'' = x \sin(\Delta\psi) + z' \cos(\Delta\psi)$$
   Thus a chair seen at `z = 1.5 m` that drops below the camera's bottom FOV after 1–2 steps propagates to `z = 0.5 m` and stays active until expired or passed (`z < -0.4 m`).
3. **Priority Speech Scheduling**: One utterance plays at a time. Priority order: `CRITICAL` (0) > `SOS/SYSTEM_URGENT` (1) > `HIGH` (2) > `MEDIUM` (3) > `NAVIGATION` (4) > `LOW` (5) > `INFO` (6). `CRITICAL` immediately interrupts and flushes lower-priority speech. Navigation prompts delayed during an active hazard can be merged into a concise combined phrase (`"Chair ahead, 1 meter. Then turn left in 10 meters."`).
4. **Offline & Demo Parity**: Demo/Replay mode feeds synthetic camera detections/frames and simulated GPS waypoints along a real graph route through the **exact same** `NavigationEngine`, `DeadReckoningTracker`, `HazardEngine`, `GapFinder`, and `SpeechScheduler` used in live operation, ensuring demos reflect real behavior.

