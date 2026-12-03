# GuideSight Backend API Contract

This document captures the **real pre-existing backend API** discovered during Phase 0 inspection of [`backend/app.py`](../backend/app.py), followed by the **additive v1.1 contract** introduced for the GuideSight mobile app without breaking any existing fields or endpoints.

---

## 1. Pre-Existing Backend Inspection (Baseline)

Inspected commit: `5cc6269` (`backend/app.py`, `backend/requirements.txt`, `backend/yolov5/`).

### 1.1 Runtime & Framework
- **Framework**: Flask (`flask.Flask`) with `flask_cors.CORS(app)` enabled globally.
- **Entrypoint**: `python backend/app.py`, binds `0.0.0.0:5000` (Flask dev server).
- **Listed dependencies** (`backend/requirements.txt`): only `torch`, `ultralytics`, `opencv-python`. Notably missing `flask`, `flask-cors`, `Pillow`, `numpy`, and any production WSGI server (e.g., `gunicorn`).

### 1.2 Model, Weights & Class Names
- **Pre-existing baseline**:
  - `backend/app.py` originally attempted to load **YOLOv5** (`yolov5/yolov5s.pt`) via `yolov5.models.common.DetectMultiBackend`, while `backend/yolov5/` was an empty gitlink.
- **Fine-tuned YOLOv8 model integrated (`backend/yolov8/yolov8l.pt` → `backend/yolov8/yolov8l.onnx`)**:
  - **Model**: Fine-tuned **YOLOv8-Large (`yolov8l.pt`, 87.7 MB)**, trained at `imgsz = 640`, exported to CPU-optimized ONNX (`yolov8l.onnx`, `imgsz = 480`) for faster CPU inference.
  - **Classes (84 total)**: Standard 80 COCO classes (`0..79`) **plus 4 custom assistive classes**:
    - `80`: `wall`
    - `81`: `stairs`
    - `82`: `street pole`
    - `83`: `door`
  - All 84 classes (including `street pole`, `stairs`, `wall`, `door`) are mapped in `backend/config/object_heights.json`, `mobile/lib/core/config/object_heights.dart`, and `mobile/lib/core/config/hazard_config.dart`.
- **Distance / position logic**: **None** in the original baseline; added in v1.1 via pinhole model (`backend/distance_estimator.py`).

### 1.3 Existing Endpoints

#### `GET /`
- **Response `200 OK`**:
  ```json
  { "message": "Welcome to the backend!" }
  ```

#### `GET /health`
- **Response `200 OK`**:
  ```json
  { "status": "Backend is healthy" }
  ```

#### `POST /detect`
- **Content-Type**: `multipart/form-data`
- **Form Field**: `image` — binary image file readable by Pillow (`PIL.Image.open`), converted to `RGB` if needed.
- **Response `200 OK`**:
  ```json
  {
    "objects": [
      {
        "name": "chair",
        "confidence": 0.87,
        "bbox": [120.4, 210.1, 340.8, 510.2]
      }
    ]
  }
  ```
- **Known bug in baseline**: `scale = 640.0 / max(image.size)` multiplied `xyxy` outputs from the `640×640` tensor, producing distorted pixel-scale coordinates rather than true original-image or normalized `[0, 1]` coordinates.
- **Error Responses**:
  - `400 Bad Request`: `{"error": "No image uploaded"}` when `image` form field is absent.
  - `500 Internal Server Error`: `{"error": "<exception message>"}` on processing failure.

---

## 2. Additive v1.1 API Contract (Backward-Compatible)

All existing endpoints (`GET /`, `GET /health`, `POST /detect`) and the legacy `"objects"` array in `POST /detect` are **preserved** so existing clients do not break.

### 2.1 Security & Request Limits
- **API Key Header**: `X-API-Key: <key>`
  - Enforced on `POST /detect` when the server environment variable `GUIDESIGHT_API_KEY` is non-empty.
  - Returns `401 Unauthorized` (`{"error": "Invalid or missing API key"}`) when mismatched.
  - `GET /health` remains unauthenticated for container liveness/readiness probes.
- **Request Size Limit**: Enforced via Flask `MAX_CONTENT_LENGTH` (default `5 MB`, configurable via `MAX_IMAGE_BYTES`). Oversized uploads return `413 Payload Too Large`.
- **Transport Security**: Production deployments MUST terminate TLS (HTTPS). Release builds of the Flutter app reject non-`https://` URLs.

### 2.2 `GET /health`
Returns service health and active model runtime metadata (retaining `"status": "Backend is healthy"`):
```json
{
  "status": "Backend is healthy",
  "ok": true,
  "model": "yolov8n.onnx",
  "backend": "onnxruntime",
  "imgsz": 480,
  "classes_count": 80,
  "warmed_up": true
}
```

### 2.3 `POST /detect`

#### Request
- **Content-Type**: `multipart/form-data`
- **Form Fields**:
  - `image` (required): JPEG/PNG binary image (mobile sends ~640 px wide, JPEG quality ~70).
  - `frame_id` (optional): string or integer identifier echoed back to drop stale responses.
- **Headers**:
  - `X-API-Key` (required in production): API key matching `GUIDESIGHT_API_KEY`.
  - `X-Frame-Id` (optional): alternative to form field `frame_id`.
  - `X-Camera-HFOV-Deg` (optional, default `62.0`): horizontal camera field of view in degrees.
  - `X-Camera-VFOV-Deg` (optional, default `48.0`): vertical camera field of view in degrees.

#### Response `200 OK`
```json
{
  "frame_id": "42",
  "inference_ms": 68.4,
  "image_w": 640,
  "image_h": 480,
  "distance_disclaimer": "Monocular pinhole distance is approximate.",
  "detections": [
    {
      "label": "chair",
      "confidence": 0.89,
      "bbox": [0.325, 0.412, 0.560, 0.815],
      "distance_m": 2.18,
      "direction": "center",
      "angle_deg": -3.6
    }
  ],
  "objects": [
    {
      "name": "chair",
      "confidence": 0.89,
      "bbox": [208.0, 197.76, 358.4, 391.2]
    }
  ]
}
```

#### Field Specifications
| Field | Type | Description |
|---|---|---|
| `frame_id` | `string` | Echoed from `frame_id` form field or `X-Frame-Id` header (empty string if omitted). |
| `inference_ms` | `number` | Pure model inference + postprocessing duration in milliseconds. |
| `image_w`, `image_h` | `integer` | Decoded input image width and height in pixels. |
| `detections[].label` | `string` | Class name from loaded YOLO weights (normalized lowercase). |
| `detections[].confidence` | `number` | Detection confidence in `[0.0, 1.0]`. |
| `detections[].bbox` | `number[4]` | Normalized `[x1, y1, x2, y2]` coordinates clamped to `[0.0, 1.0]`. |
| `detections[].distance_m` | `number \| null` | Approximate distance in meters using pinhole model (`null` if bbox height is degenerate). |
| `detections[].direction` | `"left" \| "center" \| "right"` | Horizontal zone based on bbox center `cx`: `< 0.35` left, `0.35..0.65` center, `> 0.65` right. |
| `detections[].angle_deg` | `number` | Horizontal bearing offset from optical center in degrees (`negative = left`, `positive = right`), computed as `(cx - 0.5) * hfov_deg`. |
| `objects` | `array` | Legacy array preserved for backward compatibility (`name`, `confidence`, pixel `[x1, y1, x2, y2]`). |

### 2.4 Monocular Distance Estimation Model (Approximate)
> **Important Safety Note**: Monocular camera distance estimation using a single RGB frame is **inherently approximate** (±20–40% error depending on camera tilt, partial occlusion, posture/size variance, and cropping at frame edges). It is an assistive cue only and **never** replaces a white cane or guide dog.

Using the pinhole camera model with vertical FOV $\theta_v$ (radians) and typical real-world object height $H_{\text{real}}$ (meters) from `backend/config/object_heights.json`:
$$f_y^{\text{norm}} = \frac{1}{2 \tan(\theta_v / 2)}, \qquad d \approx \frac{H_{\text{real}} \cdot f_y^{\text{norm}}}{h_{\text{norm}}}$$
where $h_{\text{norm}} = y_2 - y_1$ is the normalized bounding-box height. When a box touches the top or bottom image border (truncated object), distance may be overestimated; the mobile hazard engine also inspects raw bounding-box area and close-frame occupancy heuristics to avoid missing very close obstacles.

