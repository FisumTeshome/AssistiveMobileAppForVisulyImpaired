# GuideSight CPU Inference Container (ONNX Runtime slim production image)
# Build from repository root or backend/:
#   docker build -t guidesight-backend ./backend
#
# To bundle a custom fine-tuned ONNX model:
#   place backend/models/best.onnx before building, OR mount it at /app/models/best.onnx
#   and set MODEL_PATH=/app/models/best.onnx.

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

# Run as non-root user
RUN useradd --create-home --shell /bin/bash appuser \
    && chown -R appuser:appuser /app
USER appuser

EXPOSE 5000

HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
    CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:5000/health', timeout=3)" || exit 1

# Single worker with 2 threads keeps RAM low and avoids duplicating model weights in memory
CMD ["gunicorn", "--bind", "0.0.0.0:5000", "--workers", "1", "--threads", "2", "--timeout", "30", "--preload", "app:create_app()"]
