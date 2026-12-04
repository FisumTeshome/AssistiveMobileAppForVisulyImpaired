# GuideSight CPU Inference Container (ONNX Runtime slim production image)
# Works out of the box on Hugging Face Spaces (PORT=7860), Render (PORT=10000),
# Google Cloud Run (PORT=8080), Railway, Fly.io, and local Docker (PORT=5000).
#
# Supply your model weights either by:
#   1) Setting MODEL_URL=https://... at runtime (recommended: keeps large weights out of Git!), OR
#   2) Mounting/placing the exported .onnx in backend/yolov8/ or backend/models/ before docker build.

FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PORT=5000 \
    INFERENCE_SIZE=480 \
    CONF_THRESHOLD=0.25 \
    IOU_THRESHOLD=0.45 \
    MAX_IMAGE_BYTES=5242880 \
    ORT_INTRA_OP_THREADS=2

WORKDIR /app

# Minimal native libs needed by opencv-python-headless & onnxruntime
RUN apt-get update \
    && apt-get install -y --no-install-recommends libglib2.0-0 libgomp1 \
    && rm -rf /var/lib/apt/lists/*

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY config/ ./config/
COPY app.py detector_engine.py distance_estimator.py ./
COPY models/ ./models/
COPY yolov8/ ./yolov8/

# Run as non-root user with writable /app/models for MODEL_URL auto-download
RUN useradd --create-home --shell /bin/bash appuser \
    && mkdir -p /app/models /app/yolov8 \
    && chown -R appuser:appuser /app
USER appuser

EXPOSE 5000 7860

HEALTHCHECK --interval=30s --timeout=5s --start-period=45s --retries=3 \
    CMD python -c "import os, urllib.request; p=os.getenv('PORT','5000'); urllib.request.urlopen(f'http://127.0.0.1:{p}/health', timeout=3)" || exit 1

# Single worker with 2 threads keeps RAM low and avoids duplicating model weights in memory.
# Timeout=120 allows first-startup MODEL_URL download and ONNX warm-up without worker kill.
CMD ["sh", "-c", "exec gunicorn --bind 0.0.0.0:${PORT:-5000} --workers 1 --threads 2 --timeout 120 --preload 'app:create_app()'"]
