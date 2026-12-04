"""Unified YOLO inference engine supporting ONNX Runtime, OpenVINO, and Ultralytics/PyTorch.

Supports:
- ONNX models (.onnx) via lightweight onnxruntime (fastest CPU deployment, smallest RAM)
- OpenVINO exported directories (*_openvino_model/) or Ultralytics .pt weights (YOLOv8 / YOLOv5u)
- Legacy yolov5/yolov5s.pt if manually restored into backend/yolov5/
- Optional stub/mock backend for unit tests (DETECTOR_BACKEND=mock)
"""

from __future__ import annotations

import logging
import os
import shutil
import time
import urllib.request
from dataclasses import dataclass
from pathlib import Path
from typing import Any
from urllib.parse import urlparse

import cv2
import numpy as np

logger = logging.getLogger("guidesight.detector")

# Standard 80 COCO class names (fallback when ONNX metadata omits class map)
COCO_CLASSES: dict[int, str] = {
    0: "person", 1: "bicycle", 2: "car", 3: "motorcycle", 4: "airplane",
    5: "bus", 6: "train", 7: "truck", 8: "boat", 9: "traffic light",
    10: "fire hydrant", 11: "stop sign", 12: "parking meter", 13: "bench",
    14: "bird", 15: "cat", 16: "dog", 17: "horse", 18: "sheep", 19: "cow",
    20: "elephant", 21: "bear", 22: "zebra", 23: "giraffe", 24: "backpack",
    25: "umbrella", 26: "handbag", 27: "tie", 28: "suitcase", 29: "frisbee",
    30: "skis", 31: "snowboard", 32: "sports ball", 33: "kite",
    34: "baseball bat", 35: "baseball glove", 36: "skateboard", 37: "surfboard",
    38: "tennis racket", 39: "bottle", 40: "wine glass", 41: "cup", 42: "fork",
    43: "knife", 44: "spoon", 45: "bowl", 46: "banana", 47: "apple",
    48: "sandwich", 49: "orange", 50: "broccoli", 51: "carrot", 52: "hot dog",
    53: "pizza", 54: "donut", 55: "cake", 56: "chair", 57: "couch",
    58: "potted plant", 59: "bed", 60: "dining table", 61: "toilet", 62: "tv",
    63: "laptop", 64: "mouse", 65: "remote", 66: "keyboard", 67: "cell phone",
    68: "microwave", 69: "oven", 70: "toaster", 71: "sink", 72: "refrigerator",
    73: "book", 74: "clock", 75: "vase", 76: "scissors", 77: "teddy bear",
    78: "hair drier", 79: "toothbrush",
    # GuideSight fine-tuned assistive classes (backend/yolov8/yolov8l.pt)
    80: "wall", 81: "stairs", 82: "street pole", 83: "door",
}


@dataclass
class RawDetection:
    label: str
    confidence: float
    # Normalized [0, 1] x1, y1, x2, y2
    x1: float
    y1: float
    x2: float
    y2: float


def _letterbox(
    image_rgb: np.ndarray, new_size: int
) -> tuple[np.ndarray, float, tuple[float, float]]:
    """Resize with aspect-ratio-preserving letterbox padding to new_size x new_size."""
    h, w = image_rgb.shape[:2]
    scale = min(new_size / w, new_size / h)
    nw, nh = int(round(w * scale)), int(round(h * scale))
    resized = cv2.resize(image_rgb, (nw, nh), interpolation=cv2.INTER_LINEAR)
    pad_w = (new_size - nw) / 2.0
    pad_h = (new_size - nh) / 2.0
    top, bottom = int(round(pad_h - 0.1)), int(round(pad_h + 0.1))
    left, right = int(round(pad_w - 0.1)), int(round(pad_w + 0.1))
    padded = cv2.copyMakeBorder(
        resized, top, bottom, left, right, cv2.BORDER_CONSTANT, value=(114, 114, 114)
    )
    return padded, scale, (pad_w, pad_h)


def _nms(boxes: np.ndarray, scores: np.ndarray, iou_thres: float) -> list[int]:
    if len(boxes) == 0:
        return []
    x1 = boxes[:, 0]
    y1 = boxes[:, 1]
    x2 = boxes[:, 2]
    y2 = boxes[:, 3]
    areas = np.maximum(0.0, x2 - x1) * np.maximum(0.0, y2 - y1)
    order = scores.argsort()[::-1]
    keep: list[int] = []
    while order.size > 0:
        i = int(order[0])
        keep.append(i)
        xx1 = np.maximum(x1[i], x1[order[1:]])
        yy1 = np.maximum(y1[i], y1[order[1:]])
        xx2 = np.minimum(x2[i], x2[order[1:]])
        yy2 = np.minimum(y2[i], y2[order[1:]])
        w = np.maximum(0.0, xx2 - xx1)
        h = np.maximum(0.0, yy2 - yy1)
        inter = w * h
        union = areas[i] + areas[order[1:]] - inter + 1e-9
        iou = inter / union
        inds = np.where(iou <= iou_thres)[0]
        order = order[inds + 1]
    return keep


class DetectorEngine:
    """Loads ONNX Runtime / Ultralytics YOLO (or mock for CI tests) and runs warm-up."""

    def __init__(
        self,
        model_path: str | None = None,
        imgsz: int = 480,
        conf_thres: float = 0.25,
        iou_thres: float = 0.45,
        backend_hint: str | None = None,
    ) -> None:
        self.imgsz = max(320, min(640, int(imgsz)))
        self.conf_thres = float(conf_thres)
        self.iou_thres = float(iou_thres)
        self.backend_name = "uninitialized"
        self.model_name = model_path or "auto"
        self.names: dict[int, str] = dict(COCO_CLASSES)
        self.warmed_up = False
        self._ort_session: Any = None
        self._ort_input_name: str = ""
        self._ultra_model: Any = None

        hint = (backend_hint or os.getenv("DETECTOR_BACKEND", "auto")).lower().strip()
        if hint == "mock":
            self.backend_name = "mock"
            self.model_name = "mock-detector"
            self.warmed_up = True
            logger.info("Initialized mock detector backend")
            return

        resolved = self._resolve_model_path(model_path)
        self.model_name = resolved
        if resolved.endswith(".onnx"):
            self._load_onnx(resolved)
        else:
            self._load_ultralytics(resolved)
        self.warmup()

    def _resolve_model_path(self, explicit: str | None) -> str:
        base = Path(__file__).resolve().parent

        def _resolve_candidate(raw: str) -> str:
            p = Path(raw)
            if p.exists():
                return str(p)
            rel = base / raw
            if rel.exists():
                return str(rel)
            return raw

        if explicit:
            return _resolve_candidate(explicit)

        # Optional remote model auto-download (keeps large .onnx/.pt files out of Git)
        model_url = os.getenv("MODEL_URL", "").strip()
        env_path = os.getenv("MODEL_PATH", "").strip()
        if model_url:
            downloaded = self._ensure_downloaded_model(model_url, env_path or None)
            if downloaded:
                return downloaded

        if env_path:
            resolved_env = _resolve_candidate(env_path)
            if Path(resolved_env).exists():
                return resolved_env
            # If MODEL_PATH points to yolov8l.onnx before export, fall back to .pt sibling
            if env_path.endswith(".onnx"):
                pt_sibling = _resolve_candidate(env_path[:-5] + ".pt")
                if Path(pt_sibling).exists():
                    logger.warning(
                        "ONNX file %s not found; falling back to %s",
                        env_path,
                        pt_sibling,
                    )
                    return pt_sibling
            return resolved_env

        candidates = [
            base / "yolov8" / "yolov8l.onnx",
            base / "yolov8" / "yolov8l.pt",
            base / "yolov8" / "best.onnx",
            base / "yolov8" / "best.pt",
            base / "models" / "best.onnx",
            base / "models" / "best_openvino_model",
            base / "models" / "best.pt",
            base / "models" / "yolov8n.onnx",
            base / "models" / "yolov8n_openvino_model",
            base / "models" / "yolov8n.pt",
            base / "yolov5" / "yolov5s.pt",
        ]
        for cand in candidates:
            if cand.exists():
                return str(cand)
        return "yolov8n.pt"

    def _ensure_downloaded_model(
        self, model_url: str, target_path_hint: str | None = None
    ) -> str:
        """Downloads an ONNX/PT model from MODEL_URL once and caches it on disk."""
        base = Path(__file__).resolve().parent
        parsed = urlparse(model_url)
        url_name = Path(parsed.path).name or "model.onnx"
        if not (url_name.endswith(".onnx") or url_name.endswith(".pt")):
            url_name = "model.onnx"

        if target_path_hint:
            p = Path(target_path_hint)
            dest = p if p.is_absolute() else base / p
        else:
            dest = base / "models" / url_name

        if dest.exists() and dest.stat().st_size > 0:
            logger.info("Using cached model at %s", dest)
            return str(dest)

        dest.parent.mkdir(parents=True, exist_ok=True)
        tmp_path = dest.with_suffix(dest.suffix + ".part")
        logger.info("Downloading model from %s -> %s", model_url, dest)
        t0 = time.perf_counter()
        req = urllib.request.Request(
            model_url,
            headers={"User-Agent": "GuideSight-Backend/1.1"},
        )
        with urllib.request.urlopen(req, timeout=180) as resp, open(tmp_path, "wb") as out:
            shutil.copyfileobj(resp, out, length=1024 * 1024)
        if tmp_path.stat().st_size == 0:
            tmp_path.unlink(missing_ok=True)
            raise RuntimeError(f"Downloaded empty model file from {model_url}")
        tmp_path.replace(dest)
        size_mb = dest.stat().st_size / (1024 * 1024)
        logger.info(
            "Downloaded model %.1f MB in %.1fs -> %s",
            size_mb,
            time.perf_counter() - t0,
            dest,
        )
        return str(dest)

    def _load_onnx(self, onnx_path: str) -> None:
        import onnxruntime as ort

        opts = ort.SessionOptions()
        opts.graph_optimization_level = ort.GraphOptimizationLevel.ORT_ENABLE_ALL
        threads = int(os.getenv("ORT_INTRA_OP_THREADS", str(max(1, (os.cpu_count() or 2) // 2))))
        opts.intra_op_num_threads = threads
        self._ort_session = ort.InferenceSession(
            onnx_path, sess_options=opts, providers=["CPUExecutionProvider"]
        )
        inp = self._ort_session.get_inputs()[0]
        self._ort_input_name = inp.name
        # Match static ONNX spatial dims if fixed
        if len(inp.shape) == 4 and isinstance(inp.shape[2], int) and isinstance(inp.shape[3], int):
            self.imgsz = int(inp.shape[2])

        meta = self._ort_session.get_modelmeta().custom_metadata_map
        if "names" in meta:
            try:
                import ast
                parsed = ast.literal_eval(meta["names"])
                if isinstance(parsed, dict):
                    self.names = {int(k): str(v) for k, v in parsed.items()}
            except Exception:
                logger.warning("Could not parse ONNX class names metadata; using COCO defaults")

        self.backend_name = "onnxruntime"
        logger.info("Loaded ONNX model %s (imgsz=%d, threads=%d)", onnx_path, self.imgsz, threads)

    def _load_ultralytics(self, model_path: str) -> None:
        try:
            from ultralytics import YOLO
        except ImportError as exc:
            raise RuntimeError(
                f"Cannot load '{model_path}' without ultralytics installed. "
                "Export your weights to ONNX with backend/scripts/export_models.py "
                "and set MODEL_PATH=/path/to/model.onnx, or install backend/requirements-export.txt."
            ) from exc

        self._ultra_model = YOLO(model_path)
        if hasattr(self._ultra_model, "names") and isinstance(self._ultra_model.names, dict):
            self.names = {int(k): str(v) for k, v in self._ultra_model.names.items()}
        self.backend_name = (
            "openvino" if "openvino" in model_path.lower() else "ultralytics-cpu"
        )
        logger.info("Loaded Ultralytics model %s (backend=%s, imgsz=%d)", model_path, self.backend_name, self.imgsz)

    def warmup(self) -> None:
        if self.backend_name == "mock":
            self.warmed_up = True
            return
        t0 = time.perf_counter()
        dummy = np.zeros((self.imgsz, self.imgsz, 3), dtype=np.uint8)
        self.detect(dummy)
        self.warmed_up = True
        logger.info("Model warm-up completed in %.1f ms", (time.perf_counter() - t0) * 1000.0)

    def detect(self, image_rgb: np.ndarray) -> tuple[list[RawDetection], float]:
        t0 = time.perf_counter()
        if self.backend_name == "mock":
            # Deterministic synthetic detection for offline/CI API tests
            dets = [
                RawDetection(label="chair", confidence=0.91, x1=0.38, y1=0.42, x2=0.62, y2=0.84)
            ]
            return dets, round((time.perf_counter() - t0) * 1000.0, 2)

        if self._ort_session is not None:
            dets = self._detect_onnx(image_rgb)
        else:
            dets = self._detect_ultralytics(image_rgb)
        elapsed_ms = round((time.perf_counter() - t0) * 1000.0, 2)
        return dets, elapsed_ms

    def _detect_onnx(self, image_rgb: np.ndarray) -> list[RawDetection]:
        orig_h, orig_w = image_rgb.shape[:2]
        padded, scale, (pad_w, pad_h) = _letterbox(image_rgb, self.imgsz)
        blob = (padded.astype(np.float32) / 255.0).transpose(2, 0, 1)[None, ...]
        outputs = self._ort_session.run(None, {self._ort_input_name: blob})
        preds = outputs[0]

        # YOLOv8 ONNX output shape: [1, 4 + num_classes, num_anchors] -> transpose to [N, 4+C]
        if preds.ndim == 3 and preds.shape[1] < preds.shape[2]:
            preds = preds[0].T
        elif preds.ndim == 3:
            preds = preds[0]

        if preds.size == 0:
            return []

        boxes_xywh = preds[:, :4]
        class_scores = preds[:, 4:]
        cls_ids = np.argmax(class_scores, axis=1)
        scores = class_scores[np.arange(len(preds)), cls_ids]

        mask = scores >= self.conf_thres
        if not np.any(mask):
            return []

        boxes_xywh = boxes_xywh[mask]
        scores = scores[mask]
        cls_ids = cls_ids[mask]

        # Convert cx, cy, w, h -> x1, y1, x2, y2 in letterbox coords
        x1 = boxes_xywh[:, 0] - boxes_xywh[:, 2] * 0.5
        y1 = boxes_xywh[:, 1] - boxes_xywh[:, 3] * 0.5
        x2 = boxes_xywh[:, 0] + boxes_xywh[:, 2] * 0.5
        y2 = boxes_xywh[:, 1] + boxes_xywh[:, 3] * 0.5
        boxes = np.stack([x1, y1, x2, y2], axis=1)

        keep = _nms(boxes, scores, self.iou_thres)
        detections: list[RawDetection] = []
        for idx in keep:
            bx1 = (boxes[idx, 0] - pad_w) / scale
            by1 = (boxes[idx, 1] - pad_h) / scale
            bx2 = (boxes[idx, 2] - pad_w) / scale
            by2 = (boxes[idx, 3] - pad_h) / scale
            nx1 = float(max(0.0, min(1.0, bx1 / orig_w)))
            ny1 = float(max(0.0, min(1.0, by1 / orig_h)))
            nx2 = float(max(0.0, min(1.0, bx2 / orig_w)))
            ny2 = float(max(0.0, min(1.0, by2 / orig_h)))
            if nx2 <= nx1 or ny2 <= ny1:
                continue
            label = self.names.get(int(cls_ids[idx]), f"class_{int(cls_ids[idx])}")
            detections.append(
                RawDetection(
                    label=label.lower(),
                    confidence=round(float(scores[idx]), 4),
                    x1=round(nx1, 4),
                    y1=round(ny1, 4),
                    x2=round(nx2, 4),
                    y2=round(ny2, 4),
                )
            )
        return detections

    def _detect_ultralytics(self, image_rgb: np.ndarray) -> list[RawDetection]:
        orig_h, orig_w = image_rgb.shape[:2]
        # Ultralytics expects BGR numpy arrays or RGB PIL; pass BGR to avoid channel swap
        image_bgr = cv2.cvtColor(image_rgb, cv2.COLOR_RGB2BGR)
        results = self._ultra_model.predict(
            source=image_bgr,
            imgsz=self.imgsz,
            conf=self.conf_thres,
            iou=self.iou_thres,
            device="cpu",
            verbose=False,
        )
        detections: list[RawDetection] = []
        if not results:
            return detections
        boxes = results[0].boxes
        if boxes is None or len(boxes) == 0:
            return detections

        xyxyn = boxes.xyxyn.cpu().numpy()
        confs = boxes.conf.cpu().numpy()
        clss = boxes.cls.cpu().numpy()
        for box, conf, cls_id in zip(xyxyn, confs, clss):
            nx1, ny1, nx2, ny2 = [float(max(0.0, min(1.0, c))) for c in box]
            if nx2 <= nx1 or ny2 <= ny1:
                continue
            label = self.names.get(int(cls_id), f"class_{int(cls_id)}")
            detections.append(
                RawDetection(
                    label=label.lower(),
                    confidence=round(float(conf), 4),
                    x1=round(nx1, 4),
                    y1=round(ny1, 4),
                    x2=round(nx2, 4),
                    y2=round(ny2, 4),
                )
            )
        return detections
