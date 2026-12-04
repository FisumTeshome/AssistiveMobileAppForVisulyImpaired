import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_compass/flutter_compass.dart';
import 'package:geolocator/geolocator.dart';
import 'package:sensors_plus/sensors_plus.dart';

import '../models/navigation_models.dart';

/// Aggregates Android GPS, compass, accelerometer (step + shake detection),
/// and gyroscope (heading delta) streams.
class LocationSensorService {
  LocationSensorService();

  StreamSubscription<Position>? _gpsSub;
  StreamSubscription<CompassEvent>? _compassSub;
  StreamSubscription<UserAccelerometerEvent>? _accelSub;
  StreamSubscription<GyroscopeEvent>? _gyroSub;

  final _gpsController = StreamController<GpsSample>.broadcast();
  final _compassController = StreamController<double>.broadcast();
  final _stepController = StreamController<void>.broadcast();
  final _headingDeltaController = StreamController<double>.broadcast();
  final _shakeController = StreamController<void>.broadcast();

  Stream<GpsSample> get gpsStream => _gpsController.stream;
  Stream<double> get compassStream => _compassController.stream;
  Stream<void> get stepStream => _stepController.stream;
  Stream<double> get headingDeltaDegStream => _headingDeltaController.stream;
  Stream<void> get shakeStream => _shakeController.stream;

  GpsSample? _lastGps;
  double? _lastCompassDeg;
  DateTime? _lastStepAt;
  DateTime? _lastGyroAt;
  DateTime? _lastShakeAt;
  int _shakePeakCount = 0;

  GpsSample? get lastGps => _lastGps;
  double? get lastCompassDeg => _lastCompassDeg;

  Future<void> start() async {
    await stop();

    // GPS stream
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (serviceEnabled) {
        const settings = LocationSettings(
          accuracy: LocationAccuracy.bestForNavigation,
          distanceFilter: 1,
        );
        _gpsSub = Geolocator.getPositionStream(locationSettings: settings)
            .listen((pos) {
          final sample = GpsSample(
            lat: pos.latitude,
            lng: pos.longitude,
            accuracyM: pos.accuracy,
            timestamp: pos.timestamp,
            speedMps: pos.speed < 0 ? 0.0 : pos.speed,
            courseDeg: pos.heading >= 0 ? pos.heading : null,
          );
          _lastGps = sample;
          _gpsController.add(sample);
        }, onError: (_) {});
      }
    } catch (_) {}

    // Compass stream
    try {
      _compassSub = FlutterCompass.events?.listen((event) {
        final h = event.heading;
        if (h != null && !h.isNaN) {
          final normalized = (h % 360 + 360) % 360;
          _lastCompassDeg = normalized;
          _compassController.add(normalized);
        }
      }, onError: (_) {});
    } catch (_) {}

    // User accelerometer: step peak detection + emergency shake detection
    try {
      _accelSub = userAccelerometerEventStream(
        samplingPeriod: const Duration(milliseconds: 40),
      ).listen((event) {
        final mag = math.sqrt(
          event.x * event.x + event.y * event.y + event.z * event.z,
        );
        final now = DateTime.now();

        // Step peak detection (typical walking vertical impulse 2.0–8.5 m/s^2, min 380ms cadence)
        if (mag > 2.2 && mag < 11.0) {
          if (_lastStepAt == null ||
              now.difference(_lastStepAt!) >= const Duration(milliseconds: 380)) {
            _lastStepAt = now;
            _stepController.add(null);
          }
        }

        // Vigorous shake detection (>17 m/s^2 repeated 3 times within 1.5s) for SOS
        if (mag > 17.5) {
          if (_lastShakeAt == null ||
              now.difference(_lastShakeAt!) > const Duration(milliseconds: 1500)) {
            _shakePeakCount = 1;
          } else if (now.difference(_lastShakeAt!) >
              const Duration(milliseconds: 180)) {
            _shakePeakCount++;
          }
          _lastShakeAt = now;
          if (_shakePeakCount >= 3) {
            _shakePeakCount = 0;
            _shakeController.add(null);
          }
        }
      }, onError: (_) {});
    } catch (_) {}

    // Gyroscope: yaw rate integration for smooth dead-reckoning turns (upright phone -> Y axis yaw)
    try {
      _gyroSub = gyroscopeEventStream(
        samplingPeriod: const Duration(milliseconds: 50),
      ).listen((event) {
        final now = DateTime.now();
        if (_lastGyroAt != null) {
          final dt = now.difference(_lastGyroAt!).inMilliseconds / 1000.0;
          if (dt > 0 && dt < 0.5) {
            // Upright chest-mounted phone: clockwise turn produces negative y angular velocity
            final deltaDeg = (-event.y * dt) * (180.0 / math.pi);
            if (deltaDeg.abs() > 0.25) {
              _headingDeltaController.add(deltaDeg);
            }
          }
        }
        _lastGyroAt = now;
      }, onError: (_) {});
    } catch (_) {}
  }

  Future<GpsSample?> getCurrentPosition() async {
    try {
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 5),
        ),
      );
      final sample = GpsSample(
        lat: pos.latitude,
        lng: pos.longitude,
        accuracyM: pos.accuracy,
        timestamp: pos.timestamp,
        speedMps: pos.speed < 0 ? 0.0 : pos.speed,
        courseDeg: pos.heading >= 0 ? pos.heading : null,
      );
      _lastGps = sample;
      return sample;
    } catch (_) {
      return _lastGps;
    }
  }

  Future<void> stop() async {
    await _gpsSub?.cancel();
    await _compassSub?.cancel();
    await _accelSub?.cancel();
    await _gyroSub?.cancel();
    _gpsSub = null;
    _compassSub = null;
    _accelSub = null;
    _gyroSub = null;
  }

  Future<void> dispose() async {
    await stop();
    await _gpsController.close();
    await _compassController.close();
    await _stepController.close();
    await _headingDeltaController.close();
    await _shakeController.close();
  }
}

