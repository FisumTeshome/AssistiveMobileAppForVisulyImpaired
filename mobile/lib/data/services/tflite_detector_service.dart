import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:tflite_flutter/tflite_flutter.dart';

import '../../core/config/app_config.dart';
import '../../core/config/object_heights.dart';
import '../models/detection.dart';

/// Optional on-device YOLOv8 TFLite fallback detector used automatically when
/// server connectivity is lost.
///
/// Export a fallback model with `backend/scripts/export_models.py --formats tflite`
/// into `mobile/assets/models/guidesight_fallback.tflite`. When no `.tflite` asset
/// is bundled, this service gracefully reports `isModelAvailable == false` and
/// returns close-obstacle low-texture warnings without crashing.
class OnDeviceDetectorService {
  OnDeviceDetectorService({
    this.modelAssetPath = 'assets/models/guidesight_fallback.tflite',
    this.confThreshold = 0.30,
    this.iouThreshold = 0.45,
  });

  final String modelAssetPath;
  final double confThreshold;
  final double iouThreshold;

  Interpreter? _interpreter;
  int _inputSize = 320;
  bool _attemptedLoad = false;

  bool get isModelAvailable => _interpreter != null;

  static const List<String> _cocoLabels = [
    'person', 'bicycle', 'car', 'motorcycle', 'airplane', 'bus', 'train',
    'truck', 'boat', 'traffic light', 'fire hydrant', 'stop sign',
    'parking meter', 'bench', 'bird', 'cat', 'dog', 'horse', 'sheep', 'cow',
    'elephant', 'bear', 'zebra', 'giraffe', 'backpack', 'umbrella', 'handbag',
    'tie', 'suitcase', 'frisbee', 'skis', 'snowboard', 'sports ball', 'kite',
    'baseball bat', 'baseball glove', 'skateboard', 'surfboard',
    'tennis racket', 'bottle', 'wine glass', 'cup', 'fork', 'knife', 'spoon',
    'bowl', 'banana', 'apple', 'sandwich', 'orange', 'broccoli', 'carrot',
    'hot dog', 'pizza', 'donut', 'cake', 'chair', 'couch', 'potted plant',
    'bed', 'dining table', 'toilet', 'tv', 'laptop', 'mouse', 'remote',
    'keyboard', 'cell phone', 'microwave', 'oven', 'toaster', 'sink',
    'refrigerator', 'book', 'clock', 'vase', 'scissors', 'teddy bear',
    'hair drier', 'toothbrush',
    // GuideSight fine-tuned assistive classes (indices 80..83)
    'wall', 'stairs', 'street pole', 'door',
  ];

  Future<bool> initialize() async {
    if (_attemptedLoad) return isModelAvailable;
    _attemptedLoad = true;
    try {
      final options = InterpreterOptions()..threads = 2;
      _interpreter = await Interpreter.fromAsset(modelAssetPath, options: options);
      final shape = _interpreter!.getInputTensor(0).shape;
      if (shape.length >= 3 && shape[1] > 0) {
        _inputSize = shape[1];
      }
      return true;
    } catch (_) {
      _interpreter = null;
      return false;
    }
  }

  Future<DetectionResponse> detectJpeg({
    required Uint8List jpegBytes,
    required String frameId,
    required int imageW,
    required int imageH,
    required bool isLowTextureBlocked,
    double hfovDeg = AppConfig.defaultCameraHfovDeg,
    double vfovDeg = AppConfig.defaultCameraVfovDeg,
  }) async {
    final sw = Stopwatch()..start();
    if (!_attemptedLoad) {
      await initialize();
    }

    final interpreter = _interpreter;
    if (interpreter == null) {
      sw.stop();
      // Fallback heuristic if TFLite asset not bundled
      final dets = isLowTextureBlocked
          ? [
              const Detection(
                label: 'obstacle',
                confidence: 0.9,
                bbox: BoundingBox(x1: 0.05, y1: 0.05, x2: 0.95, y2: 0.95),
                distanceM: 0.45,
                direction: DetectionDirection.center,
                angleDeg: 0.0,
              ),
            ]
          : const <Detection>[];
      return DetectionResponse(
        frameId: frameId,
        inferenceMs: sw.elapsedMilliseconds.toDouble(),
        imageW: imageW,
        imageH: imageH,
        detections: dets,
        receivedAt: DateTime.now(),
        roundTripMs: sw.elapsedMilliseconds.toDouble(),
        source: DetectionSource.closeFrameHeuristic,
        lowTextureBlocked: isLowTextureBlocked,
      );
    }

    try {
      final decoded = img.decodeJpg(jpegBytes);
      if (decoded == null) {
        sw.stop();
        return DetectionResponse(
          frameId: frameId,
          inferenceMs: sw.elapsedMilliseconds.toDouble(),
          imageW: imageW,
          imageH: imageH,
          detections: const [],
          receivedAt: DateTime.now(),
          source: DetectionSource.onDeviceTflite,
          lowTextureBlocked: isLowTextureBlocked,
        );
      }

      final resized = img.copyResize(decoded, width: _inputSize, height: _inputSize);
      final input = List.generate(
        1,
        (_) => List.generate(
          _inputSize,
          (y) => List.generate(_inputSize, (x) {
            final p = resized.getPixel(x, y);
            return [p.r / 255.0, p.g / 255.0, p.b / 255.0];
          }),
        ),
      );

      final outShape = interpreter.getOutputTensor(0).shape;
      final rows = outShape[1];
      final cols = outShape[2];
      final output = List.generate(
        1,
        (_) => List.generate(rows, (_) => List<double>.filled(cols, 0.0)),
      );

      interpreter.run(input, output);
      final detections = _decodeYoloV8(
        output[0],
        rows: rows,
        cols: cols,
        hfovDeg: hfovDeg,
        vfovDeg: vfovDeg,
      );
      sw.stop();

      return DetectionResponse(
        frameId: frameId,
        inferenceMs: sw.elapsedMilliseconds.toDouble(),
        imageW: imageW,
        imageH: imageH,
        detections: detections,
        receivedAt: DateTime.now(),
        roundTripMs: sw.elapsedMilliseconds.toDouble(),
        source: DetectionSource.onDeviceTflite,
        lowTextureBlocked: isLowTextureBlocked,
      );
    } catch (_) {
      sw.stop();
      return DetectionResponse(
        frameId: frameId,
        inferenceMs: sw.elapsedMilliseconds.toDouble(),
        imageW: imageW,
        imageH: imageH,
        detections: const [],
        receivedAt: DateTime.now(),
        source: DetectionSource.onDeviceTflite,
        lowTextureBlocked: isLowTextureBlocked,
      );
    }
  }

  List<Detection> _decodeYoloV8(
    List<List<double>> matrix, {
    required int rows,
    required int cols,
    required double hfovDeg,
    required double vfovDeg,
  }) {
    // YOLOv8 TFLite typically outputs [1, 4+C, N]
    final transposed = rows < cols;
    final numBoxes = transposed ? cols : rows;
    final numAttrs = transposed ? rows : cols;
    final numClasses = numAttrs - 4;
    if (numClasses <= 0) return const [];

    final candidates = <({
      int cls,
      double conf,
      double x1,
      double y1,
      double x2,
      double y2,
    })>[];

    for (var i = 0; i < numBoxes; i++) {
      double readAttr(int a) => transposed ? matrix[a][i] : matrix[i][a];
      var bestCls = 0;
      var bestScore = 0.0;
      for (var c = 0; c < numClasses; c++) {
        final s = readAttr(4 + c);
        if (s > bestScore) {
          bestScore = s;
          bestCls = c;
        }
      }
      if (bestScore < confThreshold) continue;

      var cx = readAttr(0);
      var cy = readAttr(1);
      var w = readAttr(2);
      var h = readAttr(3);
      if (cx > 1.5 || w > 1.5) {
        cx /= _inputSize;
        cy /= _inputSize;
        w /= _inputSize;
        h /= _inputSize;
      }
      final x1 = (cx - w * 0.5).clamp(0.0, 1.0);
      final y1 = (cy - h * 0.5).clamp(0.0, 1.0);
      final x2 = (cx + w * 0.5).clamp(0.0, 1.0);
      final y2 = (cy + h * 0.5).clamp(0.0, 1.0);
      if (x2 <= x1 || y2 <= y1) continue;

      candidates.add((cls: bestCls, conf: bestScore, x1: x1, y1: y1, x2: x2, y2: y2));
    }

    candidates.sort((a, b) => b.conf.compareTo(a.conf));
    final kept = <Detection>[];
    final suppressed = List<bool>.filled(candidates.length, false);

    for (var i = 0; i < candidates.length; i++) {
      if (suppressed[i]) continue;
      final a = candidates[i];
      for (var j = i + 1; j < candidates.length; j++) {
        if (suppressed[j]) continue;
        final b = candidates[j];
        if (_iou(a.x1, a.y1, a.x2, a.y2, b.x1, b.y1, b.x2, b.y2) > iouThreshold) {
          suppressed[j] = true;
        }
      }

      final label = a.cls < _cocoLabels.length ? _cocoLabels[a.cls] : 'obstacle';
      final cx = (a.x1 + a.x2) * 0.5;
      final angle = (cx - 0.5) * hfovDeg;
      final dir = cx < 0.35
          ? DetectionDirection.left
          : cx > 0.65
              ? DetectionDirection.right
              : DetectionDirection.center;
      final dist = ObjectHeights.estimateDistanceM(
        label: label,
        bboxHeightNorm: a.y2 - a.y1,
        y1Norm: a.y1,
        y2Norm: a.y2,
        vfovDeg: vfovDeg,
      );

      kept.add(Detection(
        label: label,
        confidence: a.conf,
        bbox: BoundingBox(x1: a.x1, y1: a.y1, x2: a.x2, y2: a.y2),
        distanceM: dist,
        direction: dir,
        angleDeg: angle,
      ));
    }
    return kept;
  }

  static double _iou(
    double ax1,
    double ay1,
    double ax2,
    double ay2,
    double bx1,
    double by1,
    double bx2,
    double by2,
  ) {
    final ix1 = math.max(ax1, bx1);
    final iy1 = math.max(ay1, by1);
    final ix2 = math.min(ax2, bx2);
    final iy2 = math.min(ay2, by2);
    final inter = math.max(0.0, ix2 - ix1) * math.max(0.0, iy2 - iy1);
    final areaA = math.max(0.0, ax2 - ax1) * math.max(0.0, ay2 - ay1);
    final areaB = math.max(0.0, bx2 - bx1) * math.max(0.0, by2 - by1);
    return inter / (areaA + areaB - inter + 1e-9);
  }

  void dispose() {
    _interpreter?.close();
    _interpreter = null;
  }
}

