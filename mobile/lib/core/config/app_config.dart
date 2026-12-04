import 'package:flutter/foundation.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

/// Runtime API configuration loaded from `mobile/.env` with optional
/// `--dart-define` overrides for CI / release builds.
///
/// Precedence (highest first):
/// 1. `--dart-define=API_BASE_URL=...` / `API_KEY=...` / `HEALTH_ENDPOINT=...` / `DETECT_ENDPOINT=...`
/// 2. `mobile/.env` values (`API_BASE_URL`, `API_KEY`, `HEALTH_ENDPOINT`, `DETECT_ENDPOINT`)
/// 3. Local emulator fallback (`http://10.0.2.2:5000`, `/health`, `/detect`)
///
/// Never hardcode production server URLs or API keys in source code.
class AppConfig {
  const AppConfig._();

  static const String _defineApiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: '',
  );

  static const String _defineApiKey = String.fromEnvironment(
    'API_KEY',
    defaultValue: '',
  );

  static const String _defineHealthEndpoint = String.fromEnvironment(
    'HEALTH_ENDPOINT',
    defaultValue: '',
  );

  static const String _defineDetectEndpoint = String.fromEnvironment(
    'DETECT_ENDPOINT',
    defaultValue: '',
  );

  static const String _defineTimeoutMs = String.fromEnvironment(
    'DETECTION_TIMEOUT_MS',
    defaultValue: '',
  );

  static const String _defineMaxFrameAgeMs = String.fromEnvironment(
    'MAX_FRAME_AGE_MS',
    defaultValue: '',
  );

  static bool _envLoaded = false;

  /// Loads `mobile/.env` bundled in app assets. Gracefully falls back if absent
  /// (e.g., in unit tests or fresh clones before `.env` is created).
  static Future<void> load({String fileName = '.env'}) async {
    if (_envLoaded) return;
    try {
      await dotenv.load(fileName: fileName);
      _envLoaded = true;
    } catch (_) {
      _envLoaded = false;
    }
  }

  static String _readEnv(String key) {
    if (!dotenv.isInitialized) return '';
    return (dotenv.env[key] ?? '').trim();
  }

  static String get rawApiBaseUrl {
    if (_defineApiBaseUrl.trim().isNotEmpty) return _defineApiBaseUrl.trim();
    final fromEnv = _readEnv('API_BASE_URL');
    if (fromEnv.isNotEmpty) return fromEnv;
    return 'http://10.0.2.2:5000';
  }

  static String get apiKey {
    if (_defineApiKey.trim().isNotEmpty) return _defineApiKey.trim();
    return _readEnv('API_KEY');
  }

  static String get healthEndpoint {
    final raw = _defineHealthEndpoint.trim().isNotEmpty
        ? _defineHealthEndpoint.trim()
        : (_readEnv('HEALTH_ENDPOINT').isNotEmpty
            ? _readEnv('HEALTH_ENDPOINT')
            : '/health');
    return raw.startsWith('/') ? raw : '/$raw';
  }

  static String get detectEndpoint {
    final raw = _defineDetectEndpoint.trim().isNotEmpty
        ? _defineDetectEndpoint.trim()
        : (_readEnv('DETECT_ENDPOINT').isNotEmpty
            ? _readEnv('DETECT_ENDPOINT')
            : '/detect');
    return raw.startsWith('/') ? raw : '/$raw';
  }

  static double get cameraHfovDeg =>
      double.tryParse(_readEnv('CAMERA_HFOV_DEG')) ?? defaultCameraHfovDeg;

  static double get cameraVfovDeg =>
      double.tryParse(_readEnv('CAMERA_VFOV_DEG')) ?? defaultCameraVfovDeg;

  static const double defaultCameraHfovDeg = 62.0;
  static const double defaultCameraVfovDeg = 48.0;

  /// Target frame dimensions and quality for isolate JPEG encoding.
  static const int targetFrameWidth = 640;
  static const int jpegQuality = 70;

  /// Detection polling cadence (3–5 FPS => 200–333 ms min spacing).
  static const Duration minFrameInterval = Duration(milliseconds: 220);

  /// Max network timeout per detection request (defaults to 1.5 s; overridable via --dart-define or `.env`).
  static Duration get detectionTimeout {
    final raw = _defineTimeoutMs.trim().isNotEmpty
        ? _defineTimeoutMs.trim()
        : _readEnv('DETECTION_TIMEOUT_MS');
    final ms = int.tryParse(raw) ?? 1500;
    return Duration(milliseconds: ms.clamp(800, 15000));
  }

  /// Stale threshold beyond which late frames are discarded (defaults to 1.5 s; overridable via --dart-define or `.env`).
  static Duration get maxFrameAge {
    final raw = _defineMaxFrameAgeMs.trim().isNotEmpty
        ? _defineMaxFrameAgeMs.trim()
        : _readEnv('MAX_FRAME_AGE_MS');
    final ms = int.tryParse(raw) ?? 1500;
    return Duration(milliseconds: ms.clamp(800, 16000));
  }

  /// Returns a normalized base URL without trailing slash.
  ///
  /// Throws [StateError] in release builds if the configured URL is not HTTPS.
  static String get validatedApiBaseUrl {
    final trimmed = rawApiBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw StateError('Invalid API_BASE_URL: "$rawApiBaseUrl"');
    }
    if (kReleaseMode && uri.scheme != 'https') {
      throw StateError(
        'Release builds require an HTTPS API_BASE_URL. Got: "$trimmed". '
        'Set API_BASE_URL=https://... in mobile/.env or pass --dart-define=API_BASE_URL=https://...',
      );
    }
    return trimmed;
  }

  static String get healthUrl => '$validatedApiBaseUrl$healthEndpoint';
  static String get detectUrl => '$validatedApiBaseUrl$detectEndpoint';

  static bool get isHttpsConfigured {
    final uri = Uri.tryParse(rawApiBaseUrl.trim());
    return uri != null && uri.scheme == 'https';
  }
}
