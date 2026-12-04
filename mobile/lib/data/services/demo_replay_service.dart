import 'dart:async';

import '../../core/utils/geo_math.dart';
import '../models/detection.dart';
import '../models/navigation_models.dart';

enum DemoScenarioId {
  campusWalkChairMemory,
  vehicleAndGapSteering,
  offRouteAndPoorGps,
}

class DemoScenario {
  const DemoScenario({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.destinationPoiId,
    required this.startNodeId,
  });

  final DemoScenarioId id;
  final String title;
  final String subtitle;
  final String destinationPoiId;
  final String startNodeId;

  static const List<DemoScenario> all = [
    DemoScenario(
      id: DemoScenarioId.campusWalkChairMemory,
      title: 'Campus Walk + Near-Object Memory',
      subtitle:
          'Main Gate → Main Library: chair ahead disappears below camera FOV while dead reckoning keeps alerting, plus turn-by-turn & arrival.',
      destinationPoiId: 'poi_main_library',
      startNodeId: 'n1',
    ),
    DemoScenario(
      id: DemoScenarioId.vehicleAndGapSteering,
      title: 'Gap Guidance + Vehicle Interrupt',
      subtitle:
          'Main Gate → Science Building: table & pole gap steering, approaching bicycle/car CRITICAL interrupt, and hazard + turn speech merge.',
      destinationPoiId: 'poi_science_building',
      startNodeId: 'n1',
    ),
    DemoScenario(
      id: DemoScenarioId.offRouteAndPoorGps,
      title: 'Off-Route Reroute + Weak GPS',
      subtitle:
          'Main Gate → Student Cafe: simulated GPS drift & weak signal warning, automatic A* rerouting, and recovery.',
      destinationPoiId: 'poi_student_cafe',
      startNodeId: 'n1',
    ),
  ];
}

class DemoReplayTick {
  const DemoReplayTick({
    required this.tickIndex,
    required this.gps,
    required this.compassHeadingDeg,
    required this.stepTaken,
    required this.detectionResponse,
    required this.caption,
  });

  final int tickIndex;
  final GpsSample gps;
  final double compassHeadingDeg;
  final bool stepTaken;
  final DetectionResponse detectionResponse;
  final String caption;
}

/// Generates realistic recorded-route GPS + simulated camera detection frames
/// so GuideSight can be demonstrated indoors without walking outdoors.
class DemoReplayService {
  Timer? _timer;
  int _tick = 0;

  bool get isRunning => _timer != null;

  void start({
    required DemoScenario scenario,
    required RoutePlan plan,
    required void Function(DemoReplayTick tick) onTick,
    Duration interval = const Duration(milliseconds: 850),
  }) {
    stop();
    _tick = 0;

    // Interpolate smooth pedestrian waypoints (~3.5 m per tick) along route edges
    final waypoints = <({double lat, double lng, double bearing})>[];
    for (final step in plan.steps) {
      final subSteps = (step.distanceM / 4.0).ceil().clamp(2, 40);
      for (var i = 0; i < subSteps; i++) {
        final t = i / subSteps;
        final lat = step.fromNode.lat + (step.toNode.lat - step.fromNode.lat) * t;
        final lng = step.fromNode.lng + (step.toNode.lng - step.fromNode.lng) * t;
        waypoints.add((lat: lat, lng: lng, bearing: step.bearingDeg));
      }
    }
    if (plan.nodes.isNotEmpty) {
      final last = plan.nodes.last;
      final lastBearing =
          plan.steps.isNotEmpty ? plan.steps.last.bearingDeg : 0.0;
      waypoints.add((lat: last.lat, lng: last.lng, bearing: lastBearing));
    }

    _timer = Timer.periodic(interval, (_) {
      if (_tick >= waypoints.length) {
        stop();
        return;
      }

      final wp = waypoints[_tick];
      final now = DateTime.now();
      var lat = wp.lat;
      var lng = wp.lng;
      var accuracy = 4.5;
      var heading = wp.bearing;
      var caption = 'Walking smoothly along route';
      var dets = <Detection>[];

      if (scenario.id == DemoScenarioId.campusWalkChairMemory) {
        if (_tick == 3) {
          caption = 'Chair detected ahead at 1.6 m';
          dets = const [
            Detection(
              label: 'chair',
              confidence: 0.92,
              bbox: BoundingBox(x1: 0.38, y1: 0.45, x2: 0.62, y2: 0.88),
              distanceM: 1.6,
              direction: DetectionDirection.center,
              angleDeg: 0.0,
            ),
          ];
        } else if (_tick == 4) {
          caption =
              'Chair dropped below camera FOV — Dead-Reckoning Memory tracks it at ~0.9 m!';
          dets = const [];
        } else if (_tick == 5) {
          caption = 'Stepping around remembered chair';
          dets = const [];
        } else if (_tick == 10) {
          caption = 'Person ahead on left (2.6 m) — keep right';
          dets = const [
            Detection(
              label: 'person',
              confidence: 0.94,
              bbox: BoundingBox(x1: 0.12, y1: 0.18, x2: 0.36, y2: 0.85),
              distanceM: 2.6,
              direction: DetectionDirection.left,
              angleDeg: -16.0,
            ),
          ];
        } else if (_tick == 16) {
          caption = 'Heading drifted 40° left — route alignment prompt';
          heading = GeoMath.normalizeBearing(wp.bearing - 42.0);
        }
      } else if (scenario.id == DemoScenarioId.vehicleAndGapSteering) {
        if (_tick == 3 || _tick == 4) {
          caption = 'Table (left) and pole (right) — wide safe gap between them';
          dets = const [
            Detection(
              label: 'table',
              confidence: 0.88,
              bbox: BoundingBox(x1: 0.04, y1: 0.45, x2: 0.30, y2: 0.85),
              distanceM: 2.1,
              direction: DetectionDirection.left,
              angleDeg: -20.0,
            ),
            Detection(
              label: 'pole',
              confidence: 0.86,
              bbox: BoundingBox(x1: 0.78, y1: 0.12, x2: 0.88, y2: 0.92),
              distanceM: 2.2,
              direction: DetectionDirection.right,
              angleDeg: 20.0,
            ),
          ];
        } else if (_tick == 8) {
          caption = 'Approaching bicycle at 3.2 m';
          dets = const [
            Detection(
              label: 'bicycle',
              confidence: 0.90,
              bbox: BoundingBox(x1: 0.40, y1: 0.35, x2: 0.60, y2: 0.72),
              distanceM: 3.2,
              direction: DetectionDirection.center,
              angleDeg: 2.0,
            ),
          ];
        } else if (_tick == 9) {
          caption = 'CRITICAL: Bicycle at 0.85 m — interrupts lower speech!';
          dets = const [
            Detection(
              label: 'bicycle',
              confidence: 0.95,
              bbox: BoundingBox(x1: 0.25, y1: 0.15, x2: 0.75, y2: 0.95),
              distanceM: 0.85,
              direction: DetectionDirection.center,
              angleDeg: 0.0,
            ),
          ];
        }
      } else if (scenario.id == DemoScenarioId.offRouteAndPoorGps) {
        if (_tick == 4 || _tick == 5) {
          caption = 'Simulated weak GPS accuracy (32 m) — warning spoken';
          accuracy = 32.0;
        } else if (_tick == 8 || _tick == 9) {
          caption = 'Simulated 24 m off-route drift — automatic A* reroute';
          lat += 0.00022;
          lng += 0.00022;
        }
      }

      final gps = GpsSample(
        lat: lat,
        lng: lng,
        accuracyM: accuracy,
        timestamp: now,
        speedMps: 1.1,
        courseDeg: wp.bearing,
      );

      final resp = DetectionResponse(
        frameId: 'demo_${_tick + 1}',
        inferenceMs: 46.5,
        imageW: 640,
        imageH: 480,
        detections: dets,
        receivedAt: now,
        roundTripMs: 62.0,
        source: DetectionSource.demo,
      );

      onTick(DemoReplayTick(
        tickIndex: _tick,
        gps: gps,
        compassHeadingDeg: heading,
        stepTaken: true,
        detectionResponse: resp,
        caption: caption,
      ));

      _tick++;
    });
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }
}
