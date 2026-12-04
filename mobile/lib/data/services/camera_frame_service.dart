import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:image/image.dart' as img;

import '../../core/config/app_config.dart';
import '../../core/config/hazard_config.dart';

class EncodedCameraFrame {
  const EncodedCameraFrame({
    required this.frameId,
    required this.jpegBytes,
    required this.width,
    required this.height,
    required this.capturedAt,
    required this.lumaStdDev,
    required this.isLowTextureBlocked,
  });

  final int frameId;
  final Uint8List jpegBytes;
  final int width;
  final int height;
  final DateTime capturedAt;
  final double lumaStdDev;
  final bool isLowTextureBlocked;
}

class _RawYuvPayload {
  const _RawYuvPayload({
    required this.width,
    required this.height,
    required this.yBytes,
    required this.uBytes,
    required this.vBytes,
    required this.yRowStride,
    required this.uvRowStride,
    required this.uvPixelStride,
    required this.isBgra,
    required this.targetWidth,
    required this.jpegQuality,
    required this.lowTextureThreshold,
  });

  final int width;
  final int height;
  final Uint8List yBytes;
  final Uint8List uBytes;
  final Uint8List vBytes;
  final int yRowStride;
  final int uvRowStride;
  final int uvPixelStride;
  final bool isBgra;
  final int targetWidth;
  final int jpegQuality;
  final double lowTextureThreshold;
}

class _EncodeResult {
  const _EncodeResult({
    required this.jpegBytes,
    required this.width,
    required this.height,
    required this.lumaStdDev,
    required this.isLowTextureBlocked,
  });

  final Uint8List jpegBytes;
  final int width;
  final int height;
  final double lumaStdDev;
  final bool isLowTextureBlocked;
}

/// Pure top-level function executed inside a background [Isolate.run] worker:
/// converts YUV420/BGRA8888 -> resized RGB (<= 640px wide) -> JPEG (q=70)
/// and computes luma standard deviation to catch near-uniform close-range blockage.
_EncodeResult _encodeFrameInIsolate(_RawYuvPayload p) {
  final step = p.width > p.targetWidth ? (p.width / p.targetWidth).ceil() : 1;
  final outW = (p.width / step).floor().clamp(1, p.targetWidth);
  final outH = (p.height / step).floor().clamp(1, 640);

  final rgbImage = img.Image(width: outW, height: outH);

  var lumaSum = 0.0;
  var lumaSqSum = 0.0;
  var lumaCount = 0;

  if (p.isBgra) {
    for (var y = 0; y < outH; y++) {
      final sy = (y * step).clamp(0, p.height - 1);
      for (var x = 0; x < outW; x++) {
        final sx = (x * step).clamp(0, p.width - 1);
        final idx = sy * p.yRowStride + sx * 4;
        if (idx + 2 >= p.yBytes.length) continue;
        final b = p.yBytes[idx];
        final g = p.yBytes[idx + 1];
        final r = p.yBytes[idx + 2];
        rgbImage.setPixelRgb(x, y, r, g, b);
        if ((x & 3) == 0 && (y & 3) == 0) {
          final luma = 0.299 * r + 0.587 * g + 0.114 * b;
          lumaSum += luma;
          lumaSqSum += luma * luma;
          lumaCount++;
        }
      }
    }
  } else {
    for (var y = 0; y < outH; y++) {
      final sy = (y * step).clamp(0, p.height - 1);
      final uvY = sy >> 1;
      for (var x = 0; x < outW; x++) {
        final sx = (x * step).clamp(0, p.width - 1);
        final yIndex = sy * p.yRowStride + sx;
        if (yIndex >= p.yBytes.length) continue;
        final yp = p.yBytes[yIndex];

        if ((x & 3) == 0 && (y & 3) == 0) {
          lumaSum += yp;
          lumaSqSum += yp * yp;
          lumaCount++;
        }

        final uvIndex = uvY * p.uvRowStride + (sx >> 1) * p.uvPixelStride;
        final up = uvIndex < p.uBytes.length ? p.uBytes[uvIndex] : 128;
        final vp = uvIndex < p.vBytes.length ? p.vBytes[uvIndex] : 128;

        final r = (yp + 1.402 * (vp - 128)).round().clamp(0, 255);
        final g = (yp - 0.344136 * (up - 128) - 0.714136 * (vp - 128))
            .round()
            .clamp(0, 255);
        final b = (yp + 1.772 * (up - 128)).round().clamp(0, 255);
        rgbImage.setPixelRgb(x, y, r, g, b);
      }
    }
  }

  final mean = lumaCount > 0 ? lumaSum / lumaCount : 128.0;
  final variance =
      lumaCount > 0 ? math.max(0.0, (lumaSqSum / lumaCount) - mean * mean) : 999.0;
  final stdDev = math.sqrt(variance);
  final jpeg = Uint8List.fromList(img.encodeJpg(rgbImage, quality: p.jpegQuality));

  return _EncodeResult(
    jpegBytes: jpeg,
    width: outW,
    height: outH,
    lumaStdDev: stdDev,
    isLowTextureBlocked: stdDev < p.lowTextureThreshold,
  );
}

/// Streams throttled (3–5 FPS) isolate-encoded JPEG frames from the rear camera.
class CameraFrameService {
  CameraFrameService({
    this.minInterval = AppConfig.minFrameInterval,
    this.hazardConfig = const HazardConfig(),
  });

  final Duration minInterval;
  final HazardConfig hazardConfig;

  CameraController? _controller;
  bool _isStreaming = false;
  bool _isEncoding = false;
  int _frameCounter = 0;
  DateTime? _lastAcceptedAt;

  CameraController? get controller => _controller;
  bool get isInitialized => _controller?.value.isInitialized ?? false;
  bool get isStreaming => _isStreaming;

  Future<bool> initialize({void Function(String error)? onCameraError}) async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        onCameraError?.call('No camera available on device.');
        return false;
      }
      final rear = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );

      final ctrl = CameraController(
        rear,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );
      await ctrl.initialize();
      await ctrl.setFlashMode(FlashMode.off);
      _controller = ctrl;
      return true;
    } catch (e) {
      onCameraError?.call('Camera initialization failed: $e');
      return false;
    }
  }

  Future<void> startStreaming({
    required Future<void> Function(EncodedCameraFrame frame) onFrame,
    required bool Function() isConsumerBusy,
    void Function(String error)? onCameraLost,
  }) async {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized || _isStreaming) return;

    _isStreaming = true;
    try {
      await ctrl.startImageStream((CameraImage image) {
        if (!_isStreaming || _isEncoding || isConsumerBusy()) return;

        final now = DateTime.now();
        if (_lastAcceptedAt != null &&
            now.difference(_lastAcceptedAt!) < minInterval) {
          return;
        }
        _lastAcceptedAt = now;
        _isEncoding = true;

        final frameId = ++_frameCounter;
        final isBgra = image.format.group == ImageFormatGroup.bgra8888 ||
            image.planes.length == 1;

        final payload = _RawYuvPayload(
          width: image.width,
          height: image.height,
          yBytes: Uint8List.fromList(image.planes[0].bytes),
          uBytes: image.planes.length > 1
              ? Uint8List.fromList(image.planes[1].bytes)
              : Uint8List(0),
          vBytes: image.planes.length > 2
              ? Uint8List.fromList(image.planes[2].bytes)
              : Uint8List(0),
          yRowStride: image.planes[0].bytesPerRow,
          uvRowStride: image.planes.length > 1 ? image.planes[1].bytesPerRow : 0,
          uvPixelStride:
              image.planes.length > 1 ? (image.planes[1].bytesPerPixel ?? 1) : 1,
          isBgra: isBgra,
          targetWidth: AppConfig.targetFrameWidth,
          jpegQuality: AppConfig.jpegQuality,
          lowTextureThreshold: hazardConfig.lowTextureVarianceThreshold,
        );

        Isolate.run(() => _encodeFrameInIsolate(payload)).then((encoded) async {
          if (!_isStreaming) return;
          final frame = EncodedCameraFrame(
            frameId: frameId,
            jpegBytes: encoded.jpegBytes,
            width: encoded.width,
            height: encoded.height,
            capturedAt: now,
            lumaStdDev: encoded.lumaStdDev,
            isLowTextureBlocked: encoded.isLowTextureBlocked,
          );
          try {
            await onFrame(frame);
          } finally {
            _isEncoding = false;
          }
        }).catchError((Object e) {
          _isEncoding = false;
          onCameraLost?.call('Frame encode error: $e');
        });
      });
    } catch (e) {
      _isStreaming = false;
      onCameraLost?.call('Camera stream interrupted: $e');
    }
  }

  Future<void> stopStreaming() async {
    _isStreaming = false;
    final ctrl = _controller;
    if (ctrl != null && ctrl.value.isStreamingImages) {
      try {
        await ctrl.stopImageStream();
      } catch (_) {}
    }
  }

  Future<void> dispose() async {
    await stopStreaming();
    try {
      await _controller?.dispose();
    } catch (_) {}
    _controller = null;
  }
}

