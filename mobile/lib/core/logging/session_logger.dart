import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Writes structured JSON-Lines telemetry for thesis evaluation:
/// frame round-trip latency, inference time, effective FPS, detections, and alerts spoken.
class SessionLogger {
  SessionLogger({Directory? overrideDirectory})
      : _overrideDirectory = overrideDirectory;

  final Directory? _overrideDirectory;
  File? _logFile;
  final List<double> _recentLatenciesMs = [];
  final List<DateTime> _recentFrameTimes = [];
  int _totalFrames = 0;
  int _totalAlerts = 0;

  int get totalFrames => _totalFrames;
  int get totalAlerts => _totalAlerts;
  String? get currentLogPath => _logFile?.path;

  double get averageLatencyMs {
    if (_recentLatenciesMs.isEmpty) return 0.0;
    final sum = _recentLatenciesMs.reduce((a, b) => a + b);
    return sum / _recentLatenciesMs.length;
  }

  double get currentFps {
    if (_recentFrameTimes.length < 2) return 0.0;
    final spanMs = _recentFrameTimes.last
        .difference(_recentFrameTimes.first)
        .inMilliseconds;
    if (spanMs <= 0) return 0.0;
    return (_recentFrameTimes.length - 1) * 1000.0 / spanMs;
  }

  Future<void> startSession(String sessionName) async {
    try {
      final baseDir =
          _overrideDirectory ?? await getApplicationDocumentsDirectory();
      final logsDir = Directory('${baseDir.path}/guidesight_logs');
      if (!await logsDir.exists()) {
        await logsDir.create(recursive: true);
      }
      final ts = DateTime.now()
          .toIso8601String()
          .replaceAll(':', '-')
          .split('.')
          .first;
      final safeName = sessionName.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      _logFile = File('${logsDir.path}/session_${safeName}_$ts.jsonl');
      await logEvent('session_start', {'session': sessionName});
    } catch (_) {
      // Never crash navigation if storage is unavailable (e.g., unit tests).
    }
  }

  Future<void> logFrame({
    required String frameId,
    required double roundTripMs,
    required double inferenceMs,
    required int detectionCount,
    required String source,
  }) async {
    _totalFrames++;
    final now = DateTime.now();
    _recentLatenciesMs.add(roundTripMs);
    if (_recentLatenciesMs.length > 50) _recentLatenciesMs.removeAt(0);
    _recentFrameTimes.add(now);
    if (_recentFrameTimes.length > 20) _recentFrameTimes.removeAt(0);

    await logEvent('frame', {
      'frame_id': frameId,
      'round_trip_ms': roundTripMs,
      'inference_ms': inferenceMs,
      'fps': double.parse(currentFps.toStringAsFixed(2)),
      'detections': detectionCount,
      'source': source,
    });
  }

  Future<void> logAlert({
    required String text,
    required String priority,
    String? label,
    double? distanceM,
  }) async {
    _totalAlerts++;
    await logEvent('alert_spoken', {
      'text': text,
      'priority': priority,
      'label': label,
      'distance_m': distanceM,
    });
  }

  Future<void> logEvent(String type, Map<String, dynamic> payload) async {
    final file = _logFile;
    if (file == null) return;
    final entry = <String, dynamic>{
      'ts': DateTime.now().toIso8601String(),
      'type': type,
      ...payload,
    };
    try {
      await file.writeAsString(
        '${jsonEncode(entry)}\n',
        mode: FileMode.append,
        flush: false,
      );
    } catch (_) {}
  }
}

