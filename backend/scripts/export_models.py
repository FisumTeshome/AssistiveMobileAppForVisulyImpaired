#!/usr/bin/env python3
"""Export YOLO (.pt) weights to optimized CPU ONNX, OpenVINO, and mobile TFLite.

Examples:
    # Export default yolov8n.pt to 480px ONNX for slim CPU Docker deployment
    python3 backend/scripts/export_models.py --weights yolov8n.pt --imgsz 480 --formats onnx

    # Export your fine-tuned weights for both server (ONNX) and mobile fallback (TFLite)
    python3 backend/scripts/export_models.py \
        --weights backend/models/best.pt \
        --imgsz 480 \
        --formats onnx tflite \
        --copy-tflite-to mobile/assets/models/guidesight_fallback.tflite
"""

from __future__ import annotations

import argparse
import shutil
from pathlib import Path


def main() -> None:
    parser = argparse.ArgumentParser(description="Export YOLO weights for GuideSight")
    parser.add_argument("--weights", default="yolov8n.pt", help="Input .pt weights path or model name")
    parser.add_argument("--imgsz", type=int, default=480, help="Square inference size (480..640)")
    parser.add_argument(
        "--formats",
        nargs="+",
        default=["onnx"],
        choices=["onnx", "openvino", "tflite"],
        help="Target export formats",
    )
    parser.add_argument("--out-dir", type=Path, default=Path("backend/models"), help="Output directory")
    parser.add_argument("--copy-tflite-to", type=Path, default=None, help="Optional mobile asset path")
    parser.add_argument(
        "--quantize-int8",
        action="store_true",
        help="Also generate a dynamic INT8 quantized .onnx (~4x smaller RAM & disk for 512MB free hosts)",
    )
    args = parser.parse_args()

    from ultralytics import YOLO

    args.out_dir.mkdir(parents=True, exist_ok=True)
    model = YOLO(args.weights)

    for fmt in args.formats:
        print(f"Exporting {args.weights} -> {fmt} (imgsz={args.imgsz})...")
        if fmt == "onnx":
            exported = Path(model.export(format="onnx", imgsz=args.imgsz, simplify=True, opset=12))
            dest = args.out_dir / exported.name
            if exported.resolve() != dest.resolve():
                shutil.copy2(exported, dest)
            print(f"Saved ONNX model: {dest}")
            if args.quantize_int8:
                from onnxruntime.quantization import QuantType, quantize_dynamic

                int8_dest = dest.with_name(f"{dest.stem}_int8.onnx")
                quantize_dynamic(
                    model_input=str(dest),
                    model_output=str(int8_dest),
                    weight_type=QuantType.QUInt8,
                )
                print(f"Saved INT8 ONNX model: {int8_dest}")
        elif fmt == "openvino":
            exported = Path(model.export(format="openvino", imgsz=args.imgsz, half=False))
            dest = args.out_dir / exported.name
            if exported.resolve() != dest.resolve():
                if dest.exists():
                    shutil.rmtree(dest)
                shutil.copytree(exported, dest)
            print(f"Saved OpenVINO model: {dest}")
        elif fmt == "tflite":
            exported = Path(model.export(format="tflite", imgsz=args.imgsz, half=True))
            dest = args.out_dir / exported.name
            if exported.resolve() != dest.resolve():
                shutil.copy2(exported, dest)
            print(f"Saved TFLite model: {dest}")
            if args.copy_tflite_to:
                args.copy_tflite_to.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(dest, args.copy_tflite_to)
                print(f"Copied TFLite fallback to mobile asset: {args.copy_tflite_to}")


if __name__ == "__main__":
    main()

