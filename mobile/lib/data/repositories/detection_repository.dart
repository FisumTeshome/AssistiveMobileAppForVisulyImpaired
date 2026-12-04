import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';

import '../../core/config/app_config.dart';
import '../models/detection.dart';
import '../services/camera_frame_service.dart';
import '../services/tflite_detector_service.dart';

/// Interface for obstacle detection (mockable in integration tests and demo mode).
abstract class DetectionClient {
  bool get isInFlight;
  bool get isOfflineFallbackActive;

  Future<bool> checkHealth();

  /// Submits one camera frame; returns `null` if dropped due to back-pressure or staleness.
  Future<DetectionResponse?> detectFrame(
    EncodedCameraFrame frame, {
    double hfovDeg = AppConfig.defaultCameraHfovDeg,
    double vfovDeg = AppConfig.defaultCameraVfovDeg,
    void Function()? onConnectionLost,
    void Function()? onConnectionRestored,
  });
}

/// Manages single-in-flight backpressure, frame-ID staleness filtering,
/// 1.5 s network timeouts, exponential backoff reconnection, and automatic
/// on-device TFLite / heuristic fallback.
class DetectionRepository implements DetectionClient {
  DetectionRepository({
    Dio? dio,
    OnDeviceDetectorService? onDeviceFallback,
    String? baseUrlOverride,
    String? apiKeyOverride,
    String? healthEndpointOverride,
    String? detectEndpointOverride,
  })  : _baseUrl = (baseUrlOverride ?? AppConfig.validatedApiBaseUrl)
            .replaceAll(RegExp(r'/+$'), ''),
        _apiKey = apiKeyOverride ?? AppConfig.apiKey,
        _healthEndpoint = healthEndpointOverride ?? AppConfig.healthEndpoint,
        _detectEndpoint = detectEndpointOverride ?? AppConfig.detectEndpoint,
        _fallback = onDeviceFallback ?? OnDeviceDetectorService(),
        _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: AppConfig.detectionTimeout,
                sendTimeout: AppConfig.detectionTimeout,
                receiveTimeout: AppConfig.detectionTimeout,
              ),
            );

  final Dio _dio;
  final String _baseUrl;
  final String _apiKey;
  final String _healthEndpoint;
  final String _detectEndpoint;
  final OnDeviceDetectorService _fallback;

  bool _inFlight = false;
  int _lastProcessedFrameId = -1;
  int _consecutiveFailures = 0;
  bool _offlineMode = false;
  DateTime? _nextRetryAt;

  @override
  bool get isInFlight => _inFlight;

  @override
  bool get isOfflineFallbackActive => _offlineMode;

  @override
  Future<bool> checkHealth() async {
    try {
      final resp = await _dio.get<Map<String, dynamic>>(
        '$_baseUrl$_healthEndpoint',
        options: Options(receiveTimeout: const Duration(milliseconds: 1500)),
      );
      return resp.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<DetectionResponse?> detectFrame(
    EncodedCameraFrame frame, {
    double hfovDeg = AppConfig.defaultCameraHfovDeg,
    double vfovDeg = AppConfig.defaultCameraVfovDeg,
    void Function()? onConnectionLost,
    void Function()? onConnectionRestored,
  }) async {
    // Strict back-pressure: only one request in flight at a time
    if (_inFlight) return null;

    // Drop already-stale frames before sending
    final now = DateTime.now();
    if (now.difference(frame.capturedAt) > AppConfig.maxFrameAge) {
      return null;
    }

    _inFlight = true;
    try {
      final shouldTryRemote = !_offlineMode ||
          _nextRetryAt == null ||
          !now.isBefore(_nextRetryAt!);

      if (shouldTryRemote) {
        final remoteResp = await _sendRemote(
          frame,
          hfovDeg: hfovDeg,
          vfovDeg: vfovDeg,
        );
        if (remoteResp != null) {
          final wasOffline = _offlineMode;
          _offlineMode = false;
          _consecutiveFailures = 0;
          _nextRetryAt = null;
          if (wasOffline) {
            onConnectionRestored?.call();
          }

          // Drop stale or out-of-order responses by frame_id & age
          final respFrameNum = int.tryParse(remoteResp.frameId) ?? frame.frameId;
          final age = DateTime.now().difference(frame.capturedAt);
          if (respFrameNum < _lastProcessedFrameId ||
              age > AppConfig.maxFrameAge) {
            return null;
          }
          _lastProcessedFrameId = respFrameNum;

          return DetectionResponse(
            frameId: remoteResp.frameId,
            inferenceMs: remoteResp.inferenceMs,
            imageW: remoteResp.imageW,
            imageH: remoteResp.imageH,
            detections: remoteResp.detections,
            receivedAt: remoteResp.receivedAt,
            roundTripMs: remoteResp.roundTripMs,
            source: DetectionSource.remoteBackend,
            lowTextureBlocked: frame.isLowTextureBlocked,
          );
        }

        // Remote call failed -> update backoff
        _consecutiveFailures++;
        if (_consecutiveFailures >= 2 && !_offlineMode) {
          _offlineMode = true;
          onConnectionLost?.call();
        }
        final backoffSec = math.min(15, 1 << math.min(_consecutiveFailures, 4));
        _nextRetryAt = DateTime.now().add(Duration(seconds: backoffSec));
      }

      // Run on-device TFLite / close-frame heuristic while offline
      final local = await _fallback.detectJpeg(
        jpegBytes: frame.jpegBytes,
        frameId: frame.frameId.toString(),
        imageW: frame.width,
        imageH: frame.height,
        isLowTextureBlocked: frame.isLowTextureBlocked,
        hfovDeg: hfovDeg,
        vfovDeg: vfovDeg,
      );
      _lastProcessedFrameId = frame.frameId;
      return local;
    } finally {
      _inFlight = false;
    }
  }

  Future<DetectionResponse?> _sendRemote(
    EncodedCameraFrame frame, {
    required double hfovDeg,
    required double vfovDeg,
  }) async {
    final sw = Stopwatch()..start();
    try {
      final formData = FormData.fromMap({
        'frame_id': frame.frameId.toString(),
        'image': MultipartFile.fromBytes(
          frame.jpegBytes,
          filename: 'frame_${frame.frameId}.jpg',
        ),
      });

      final headers = <String, dynamic>{
        'X-Frame-Id': frame.frameId.toString(),
        'X-Camera-HFOV-Deg': hfovDeg.toStringAsFixed(1),
        'X-Camera-VFOV-Deg': vfovDeg.toStringAsFixed(1),
      };
      if (_apiKey.isNotEmpty) {
        headers['X-API-Key'] = _apiKey;
      }

      final resp = await _dio.post<Map<String, dynamic>>(
        '$_baseUrl$_detectEndpoint',
        data: formData,
        options: Options(
          headers: headers,
          sendTimeout: AppConfig.detectionTimeout,
          receiveTimeout: AppConfig.detectionTimeout,
        ),
      );
      sw.stop();

      if (resp.statusCode == 200 && resp.data != null) {
        return DetectionResponse.fromJson(
          resp.data!,
          roundTripMs: sw.elapsedMilliseconds.toDouble(),
        );
      }
      return null;
    } catch (_) {
      sw.stop();
      return null;
    }
  }

  void dispose() {
    _fallback.dispose();
  }
}

