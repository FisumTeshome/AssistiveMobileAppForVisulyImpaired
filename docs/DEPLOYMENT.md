# GuideSight Backend Deployment Guide (CPU Container Hosts)

This guide covers building, optimizing, and deploying the GuideSight obstacle-detection backend (`/backend`) to CPU container hosts such as **Google Cloud Run**, **Fly.io**, **Railway**, or **Render**.

---

## 1. Memory & Free-Tier Warning

> **WARNING — Free Container Memory Limits (512 MB RAM) & YOLOv8-Large (`yolov8l`)**
> - Your fine-tuned **`yolov8l.pt` (84 classes, ~88 MB FP32 / ~168 MB FP32 ONNX)** is a **YOLOv8-Large** model. Even with the slim ONNX Runtime image (`onnxruntime`, 1 Gunicorn worker), `yolov8l.onnx` consumes roughly **900 MB–1.6 GB RAM** under inference and **will OOM-crash (`Exit 137`) on 512 MB free tiers** (Render Free, Fly.io 256–512 MB).
> - Running PyTorch + Ultralytics directly consumes **1.8–2.5 GB RAM**.
> - **Recommendation**:
>   - Always deploy the **exported ONNX model** (`backend/yolov8/yolov8l.onnx`, `imgsz=480`) in the slim `Dockerfile`.
>   - Provision at least **2 GB RAM / 2+ vCPU** for `yolov8l.onnx` (or distill/fine-tune a `yolov8n` / `yolov8s` variant if targeting 1 GB containers and higher CPU FPS).
>   - Avoid cold-start scale-to-zero during live navigation sessions; a 10–25 s cold start triggers GuideSight's offline fallback ("Connection lost, please stop").

---

## 2. Export Your Fine-Tuned Model (ONNX + Mobile TFLite Fallback)

On your dev machine (with PyTorch & Ultralytics installed from `backend/requirements-export.txt`):

```bash
python3 -m venv .venv-export
source .venv-export/bin/activate
pip install -r backend/requirements-export.txt

# Replace yolov8n.pt with your fine-tuned weights (e.g. best.pt)
python3 backend/scripts/export_models.py \
  --weights yolov8n.pt \
  --imgsz 480 \
  --formats onnx tflite \
  --out-dir backend/models \
  --copy-tflite-to mobile/assets/models/guidesight_fallback.tflite
```

Verify that `backend/models/yolov8n.onnx` (or `best.onnx`) exists before building the Docker image.

---

## 3. Build & Test the Docker Container Locally

```bash
docker build -t guidesight-backend ./backend

docker run --rm -p 5000:5000 \
  -e MODEL_PATH=/app/models/yolov8n.onnx \
  -e GUIDESIGHT_API_KEY=replace-with-strong-random-key \
  -e INFERENCE_SIZE=480 \
  guidesight-backend
```

Verify health and detection:
```bash
curl -s http://localhost:5000/health | python3 -m json.tool

curl -s -X POST http://localhost:5000/detect \
  -H "X-API-Key: replace-with-strong-random-key" \
  -H "X-Frame-Id: 1" \
  -H "X-Camera-HFOV-Deg: 62" \
  -H "X-Camera-VFOV-Deg: 48" \
  -F "image=@sample.jpg" | python3 -m json.tool
```

---

## 4. Environment Variables

| Variable | Default | Description |
|---|---|---|
| `MODEL_PATH` | auto-detects `models/best.onnx`, `models/yolov8n.onnx`, etc. | Path to `.onnx` (preferred) or `.pt`/OpenVINO model. |
| `GUIDESIGHT_API_KEY` | *(empty — open for local dev)* | Required `X-API-Key` secret in production. **Always set in prod.** |
| `INFERENCE_SIZE` | `480` | Square inference resolution (`480` to `640`). `480` is ~1.7× faster on CPU. |
| `CONF_THRESHOLD` | `0.25` | Minimum confidence threshold for returned detections. |
| `IOU_THRESHOLD` | `0.45` | NMS IoU threshold. |
| `MAX_IMAGE_BYTES` | `5242880` (5 MB) | Rejects oversized uploads with `413`. |
| `ORT_INTRA_OP_THREADS` | half of CPU cores | ONNX Runtime CPU threads per inference. |
| `PORT` | `5000` | Listening HTTP port inside container. |

---

## 5. Cloud Deployment Recipes

### Option A: Google Cloud Run (Recommended — HTTPS built in, 2 vCPU / 1 GiB)
```bash
gcloud run deploy guidesight-backend \
  --source ./backend \
  --region us-central1 \
  --cpu 2 \
  --memory 1Gi \
  --min-instances 1 \
  --max-instances 3 \
  --concurrency 4 \
  --port 5000 \
  --set-env-vars "MODEL_PATH=/app/models/yolov8n.onnx,INFERENCE_SIZE=480,GUIDESIGHT_API_KEY=YOUR_SECRET_KEY" \
  --allow-unauthenticated
```

### Option B: Fly.io (`1 GB` shared-cpu-2x)
```bash
fly launch --path ./backend --no-deploy
fly secrets set GUIDESIGHT_API_KEY=YOUR_SECRET_KEY
fly scale vm shared-cpu-2x --memory 1024
fly deploy
```

### Option C: Render / Railway
- Connect repository with Root Directory set to `backend` and Dockerfile path `Dockerfile`.
- Select at least the **Starter (512 MB+ → prefer 1–2 GB plan)** instance.
- Set Health Check Path to `/health`.
- Configure `GUIDESIGHT_API_KEY` and `MODEL_PATH` in service environment variables.
- HTTPS is provisioned automatically by the platform.

---

## 6. Connect the Mobile App (via `mobile/.env` or `--dart-define`)

Switch between your local PC backend and your deployed remote server by editing **`mobile/.env`** (copied from `mobile/.env.example`, never committed to git):

```dotenv
API_BASE_URL=https://your-deployed-host.example.com
API_KEY=YOUR_SECRET_KEY
HEALTH_ENDPOINT=/health
DETECT_ENDPOINT=/detect
```

You can also override `mobile/.env` at build time via `--dart-define`:

```bash
cd mobile
flutter build apk --release \
  --dart-define=API_BASE_URL=https://your-deployed-host.example.com \
  --dart-define=API_KEY=YOUR_SECRET_KEY
```

Release builds strictly refuse non-`https://` `API_BASE_URL` values at startup.

> **YOLOv8-Large (`yolov8l`) Memory Note**: `backend/yolov8/yolov8l.pt` (~88 MB) exports to ~168 MB FP32 ONNX (`yolov8l.onnx`). Plan for at least **2 GB RAM / 2 vCPU** on CPU container hosts (512 MB free tiers will OOM).

