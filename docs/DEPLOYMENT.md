# GuideSight Backend Deployment Guide (Portfolio & Production)

This guide covers hosting your fine-tuned `yolov8l.onnx` weights **outside Git** (fixing GitHub's 50 MB / 100 MB file-size warnings), deploying the Docker backend to free or paid cloud hosts, and building the portfolio release APK pointing to your deployed HTTPS server.

---

## 1. Keep Large Model Weights Out of Git (Fix GitHub's 50 MB Warning)

GitHub warns on files `> 50 MB` (`yolov8l.pt` is `83.7 MB`) and **hard-rejects** files `> 100 MB` (`yolov8l.onnx` is `166.8 MB`).

GuideSight's backend automatically downloads and caches your model on container startup whenever the `MODEL_URL` environment variable is set (`backend/detector_engine.py`).

### Step 1A: Upload `backend/yolov8/yolov8l.onnx` to Free Model Storage
Choose either free option:
1. **Hugging Face Model Hub (Recommended — unlimited free direct downloads)**:
   - Create a free public Model repo at [huggingface.co/new](https://huggingface.co/new) (e.g., `yourname/guidesight-yolov8l`).
   - Upload `backend/yolov8/yolov8l.onnx`.
   - Your direct download `MODEL_URL` is:
     ```text
     https://huggingface.co/<yourname>/guidesight-yolov8l/resolve/main/yolov8l.onnx
     ```
2. **GitHub Releases (Free up to 2 GB per release asset)**:
   - In your GitHub repository, click **Releases → Draft a new release** (tag `v1.0-models`).
   - Attach `backend/yolov8/yolov8l.onnx` as a release asset and publish.
   - Right-click the asset link → copy URL:
     ```text
     https://github.com/<user>/<repo>/releases/download/v1.0-models/yolov8l.onnx
     ```

### Step 1B: Remove `yolov8l.pt` from Git Tracking (Keeps Your Local Copy!)
```bash
git rm --cached backend/yolov8/yolov8l.pt
git commit -m "Stop tracking large yolov8l.pt weights; load via MODEL_URL in prod"
git push
```
*(Both `backend/yolov8/*.pt` and `backend/yolov8/*.onnx` are now in `.gitignore`, while `backend/yolov8/.gitkeep` keeps the directory valid for Docker builds.)*

---

## 2. Memory & Free-Tier Reality Check (`yolov8l` vs `yolov8n`)

| Host & Plan | RAM / vCPU | Works with `yolov8l.onnx` (167 MB)? | Notes |
|---|---|---|---|
| **Hugging Face Spaces (Docker — FREE)** | **16 GB RAM / 2 vCPU** | **YES (Best FREE option!)** | Built-in HTTPS (`https://<user>-<space>.hf.space`), zero OOM risk, sleeps after 48h idle. |
| **Render Free Web Service** | **512 MB RAM / 0.1 vCPU** | **NO — OOM Crash (`Exit 137`)** | 512 MB RAM is too small for `yolov8l.onnx` (~650–900 MB active RAM). Only works if you retrain/export a smaller **`yolov8n.onnx` (~12 MB)**. |
| **Render Standard (\$25/mo)** | **2 GB RAM / 1 vCPU** | **YES** | Included Blueprint in [`render.yaml`](../render.yaml). |
| **Google Cloud Run** | **2 GiB RAM / 2 vCPU** | **YES** | Pay-per-request (generous free tier), built-in HTTPS. |

> **Speed Note**: Because `yolov8l` is a 165 GFLOPs Large backbone, CPU inference takes ~2–5 seconds per frame on 2 vCPUs. When building your portfolio APK against a CPU deployment, pass `--dart-define=DETECTION_TIMEOUT_MS=8000 --dart-define=MAX_FRAME_AGE_MS=8500` (or set them in `mobile/.env`). For real-time 3–5 FPS on CPU, retrain a lightweight `yolov8n` or `yolov8s` checkpoint on your same 84-class dataset, or deploy `yolov8l` on a GPU Space / Cloud Run GPU.

---

## 3. Recommended FREE Portfolio Deployment: Hugging Face Spaces (Docker)

1. Go to [huggingface.co/new-space](https://huggingface.co/new-space):
   - **Space name**: `guidesight-backend`
   - **SDK**: **Docker** → **Blank**
   - **Hardware**: **CPU basic · 2 vCPU · 16 GB RAM · Free**
2. Upload the contents of your `backend/` folder (`Dockerfile`, `requirements.txt`, `app.py`, `detector_engine.py`, `distance_estimator.py`, `config/`, `models/.gitkeep`, `yolov8/.gitkeep`) — **or** connect via Git.
3. In the Space's **Settings → Variables and secrets**:
   - **Variable `PORT`**: `7860`
   - **Variable `MODEL_URL`**: `https://huggingface.co/<yourname>/guidesight-yolov8l/resolve/main/yolov8l.onnx`
   - **Variable `MODEL_PATH`**: `models/yolov8l.onnx`
   - **Variable `INFERENCE_SIZE`**: `480`
   - **Variable `ORT_INTRA_OP_THREADS`**: `2`
   - *(Optional)* **Secret `GUIDESIGHT_API_KEY`**: `<your-api-key>`
4. Wait ~2 minutes for Docker build + model warm-up, then verify:
   ```bash
   curl https://<your-hf-username>-guidesight-backend.hf.space/health
   ```
   Expected JSON: `"status": "Backend is healthy"`, `"classes_count": 84`, `"warmed_up": true`.

---

## 4. Deploying on Render (`render.yaml`)

1. Push your cleaned repo (without `yolov8l.pt`) to GitHub.
2. In Render Dashboard → **New → Blueprint** (or **New → Web Service → Docker** with Root Directory `backend`).
3. Set Environment Variables:
   - `PORT` = `10000`
   - `MODEL_URL` = your Hugging Face Hub or GitHub Release URL for `yolov8l.onnx`
   - `MODEL_PATH` = `models/yolov8l.onnx`
   - `INFERENCE_SIZE` = `480`
   - `GUIDESIGHT_API_KEY` = *(optional secret; leave empty if anyone downloading your portfolio APK should be able to test without entering a key, or bake the same key into the APK)*
4. Select **Standard (2 GB RAM)** for `yolov8l.onnx` (or **Free** ONLY if you switch `MODEL_URL` to a compact `yolov8n.onnx`).
5. Verify health:
   ```bash
   curl https://<your-service>.onrender.com/health
   ```

---

## 5. Deploying on Google Cloud Run (2 vCPU / 2 GiB)

```bash
gcloud run deploy guidesight-backend \
  --source ./backend \
  --region us-central1 \
  --cpu 2 \
  --memory 2Gi \
  --min-instances 0 \
  --max-instances 3 \
  --port 8080 \
  --set-env-vars "PORT=8080,MODEL_URL=https://huggingface.co/<user>/guidesight-yolov8l/resolve/main/yolov8l.onnx,MODEL_PATH=models/yolov8l.onnx,INFERENCE_SIZE=480" \
  --allow-unauthenticated
```

---

## 6. Build the Portfolio Release APK Connected to Your Deployed Server

Update `mobile/.env` **OR** pass `--dart-define` directly on the build command (which overrides `mobile/.env`):

```bash
cd mobile

# Build signed release APK targeting your deployed HTTPS server
flutter build apk --release \
  --dart-define=API_BASE_URL=https://<your-deployed-server-url> \
  --dart-define=HEALTH_ENDPOINT=/health \
  --dart-define=DETECT_ENDPOINT=/detect \
  --dart-define=DETECTION_TIMEOUT_MS=8000 \
  --dart-define=MAX_FRAME_AGE_MS=8500
```
*(If you set `GUIDESIGHT_API_KEY` on your server, add `--dart-define=API_KEY=your-key`. If deployed on GPU or using `yolov8n`, set `DETECTION_TIMEOUT_MS=1500` and `MAX_FRAME_AGE_MS=1500`.)*

Your signed, distributable portfolio APK is created at:
```text
mobile/build/app/outputs/flutter-apk/app-release.apk
```
