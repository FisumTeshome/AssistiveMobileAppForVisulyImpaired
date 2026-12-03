import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:guidesight/data/models/hazard_models.dart';
import 'package:guidesight/domain/detection/gap_finder.dart';

TrackedObstacle _obs({
  required String id,
  required String label,
  required double angleDeg,
  required double distM,
  double widthM = 0.5,
  double bboxWidthNorm = 0.14,
  double bboxArea = 0.08,
}) {
  final rad = angleDeg * math.pi / 180.0;
  return TrackedObstacle(
    trackId: id,
    label: label,
    xM: distM * math.sin(rad),
    zM: distM * math.cos(rad),
    distanceM: distM,
    angleDeg: angleDeg,
    bboxArea: bboxArea,
    bboxWidthNorm: bboxWidthNorm,
    estimatedWidthM: widthM,
    approachSpeedMps: 0.0,
    confidence: 0.9,
    lastSeenAt: DateTime(2026, 1, 1, 12, 0, 0),
    isPredictedFromMemory: false,
  );
}

void main() {
  group('ClearPathGapFinder', () {
    const finder = ClearPathGapFinder();

    test('returns straight when no obstacles exist', () {
      final res = finder.computeGuidance(const []);
      expect(res.blocked, isFalse);
      expect(res.hint, SteeringHint.straight);
    });

    test('finds passable gap between table and pole and describes neighbors', () {
      final res = finder.computeGuidance([
        _obs(id: 't', label: 'table', angleDeg: -22, distM: 2.5, widthM: 0.55),
        _obs(id: 'p', label: 'pole', angleDeg: 24, distM: 2.5, widthM: 0.25),
      ]);

      expect(res.blocked, isFalse);
      expect(res.gapWidthM, greaterThanOrEqualTo(0.8));
      expect(res.reason.toLowerCase(), contains('table'));
      expect(res.reason.toLowerCase(), contains('pole'));
    });

    test('prefers safe gap closest to route heading direction', () {
      // Single obstacle dead center at 2.5m creates two symmetric gaps: left (~-22 deg) and right (~+22 deg)
      final obstacle = [
        _obs(id: 'c', label: 'chair', angleDeg: 0, distM: 2.8, widthM: 0.5),
      ];

      final goRight = finder.computeGuidance(obstacle, routeHeadingErrorDeg: 18.0);
      expect(goRight.blocked, isFalse);
      expect(goRight.hint, SteeringHint.slightlyRight);

      final goLeft = finder.computeGuidance(obstacle, routeHeadingErrorDeg: -18.0);
      expect(goLeft.blocked, isFalse);
      expect(goLeft.hint, SteeringHint.slightlyLeft);
    });

    test('returns STOP when obstacles leave no gap >= 0.8m', () {
      final res = finder.computeGuidance([
        _obs(id: 'a', label: 'table', angleDeg: -18, distM: 1.5, widthM: 0.9, bboxWidthNorm: 0.35),
        _obs(id: 'b', label: 'chair', angleDeg: 0, distM: 1.5, widthM: 0.7, bboxWidthNorm: 0.30),
        _obs(id: 'c', label: 'pole', angleDeg: 18, distM: 1.5, widthM: 0.8, bboxWidthNorm: 0.35),
      ]);

      expect(res.blocked, isTrue);
      expect(res.hint, SteeringHint.stop);
      expect(res.reason.toLowerCase(), contains('stop'));
      expect(res.reason.toLowerCase(), contains('blocked'));
    });

    test('triggers immediate STOP for very close large bounding box (>50%)', () {
      final res = finder.computeGuidance([
        _obs(id: 'w', label: 'door', angleDeg: 0, distM: 0.5, widthM: 1.2, bboxArea: 0.62),
      ]);

      expect(res.blocked, isTrue);
      expect(res.hint, SteeringHint.stop);
    });
  });
}

