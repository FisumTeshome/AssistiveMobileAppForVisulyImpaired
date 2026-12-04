import 'dart:math' as math;

import '../../core/utils/geo_math.dart';
import '../../data/models/navigation_models.dart';

/// Lightweight 2D position Kalman filter operating in local tangent-plane meters
/// to smooth noisy smartphone GPS fixes without lag during walking.
class GpsKalmanFilter {
  GpsKalmanFilter({
    this.processNoiseMps = 1.4,
    this.minAccuracyM = 3.0,
    this.maxJumpSpeedMps = 12.0,
  });

  final double processNoiseMps;
  final double minAccuracyM;
  final double maxJumpSpeedMps;

  bool _initialized = false;
  double _originLat = 0.0;
  double _originLng = 0.0;
  double _eastM = 0.0;
  double _northM = 0.0;
  double _varianceM2 = 25.0;
  DateTime? _lastTimestamp;

  bool get isInitialized => _initialized;

  void reset() {
    _initialized = false;
    _lastTimestamp = null;
    _varianceM2 = 25.0;
  }

  ({double lat, double lng, double estimatedAccuracyM}) update(GpsSample sample) {
    final acc = math.max(sample.accuracyM, minAccuracyM);
    final measVar = acc * acc;

    if (!_initialized) {
      _initialized = true;
      _originLat = sample.lat;
      _originLng = sample.lng;
      _eastM = 0.0;
      _northM = 0.0;
      _varianceM2 = measVar;
      _lastTimestamp = sample.timestamp;
      return (lat: sample.lat, lng: sample.lng, estimatedAccuracyM: acc);
    }

    final dtSec = math.max(
      0.05,
      sample.timestamp.difference(_lastTimestamp!).inMilliseconds / 1000.0,
    );
    _lastTimestamp = sample.timestamp;

    final meas = GeoMath.toLocalMeters(
      sample.lat,
      sample.lng,
      _originLat,
      _originLng,
    );

    // Reject physically impossible pedestrian GPS teleports unless accuracy improved dramatically.
    final jumpDist = math.sqrt(
      math.pow(meas.eastM - _eastM, 2) + math.pow(meas.northM - _northM, 2),
    );
    final maxPlausibleDist = math.max(25.0, maxJumpSpeedMps * dtSec + acc * 2.0);
    if (jumpDist > maxPlausibleDist && acc > 20.0) {
      final geo = GeoMath.fromLocalMeters(_eastM, _northM, _originLat, _originLng);
      return (
        lat: geo.lat,
        lng: geo.lng,
        estimatedAccuracyM: math.sqrt(_varianceM2),
      );
    }

    // Predict step: process noise grows with walking time
    final q = dtSec * processNoiseMps * processNoiseMps;
    final predictedVar = _varianceM2 + q;

    // Kalman gain K = P / (P + R)
    final k = predictedVar / (predictedVar + measVar);
    _eastM = _eastM + k * (meas.eastM - _eastM);
    _northM = _northM + k * (meas.northM - _northM);
    _varianceM2 = (1.0 - k) * predictedVar;

    final geo = GeoMath.fromLocalMeters(_eastM, _northM, _originLat, _originLng);
    return (
      lat: geo.lat,
      lng: geo.lng,
      estimatedAccuracyM: math.sqrt(_varianceM2),
    );
  }
}

