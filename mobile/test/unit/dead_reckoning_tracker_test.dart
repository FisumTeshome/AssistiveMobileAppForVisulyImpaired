import 'package:flutter_test/flutter_test.dart';
import 'package:guidesight/data/models/detection.dart';
import 'package:guidesight/data/models/hazard_models.dart';
import 'package:guidesight/domain/detection/dead_reckoning_tracker.dart';
import 'package:guidesight/domain/detection/hazard_engine.dart';

void main() {
  group('DeadReckoningTracker (Near-Object Memory)', () {
    test('tracks a chair at 1.5m after it disappears from FOV and user walks ~1m', () {
      final tracker = DeadReckoningTracker(stepLengthM: 0.5);
      final hazardEngine = HazardEngine();
      final t0 = DateTime(2026, 1, 1, 12, 0, 0);

      // Frame 1: Chair clearly visible straight ahead at 1.5 m
      final tracks1 = tracker.updateWithDetections(
        const [
          Detection(
            label: 'chair',
            confidence: 0.92,
            bbox: BoundingBox(x1: 0.4, y1: 0.5, x2: 0.6, y2: 0.85),
            distanceM: 1.5,
            direction: DetectionDirection.center,
            angleDeg: 0.0,
          ),
        ],
        now: t0,
      );
      expect(tracks1, hasLength(1));
      expect(tracks1.first.zM, closeTo(1.5, 0.05));

      // User takes 2 steps (~1.0 m forward) while chair drops below camera FOV
      tracker.applyStep(now: t0.add(const Duration(milliseconds: 600)));
      tracker.applyStep(now: t0.add(const Duration(milliseconds: 1200)));

      // Frame 2: Camera sees NOTHING (chair disappeared below lens)
      final tracks2 = tracker.updateWithDetections(
        const [],
        now: t0.add(const Duration(milliseconds: 1500)),
      );
      expect(tracks2, hasLength(1));
      expect(tracks2.first.isPredictedFromMemory, isTrue);
      expect(tracks2.first.zM, closeTo(0.5, 0.05));
      expect(tracks2.first.distanceM, closeTo(0.5, 0.05));

      // HazardEngine MUST emit CRITICAL alert for remembered chair at ~0.5 m!
      final alerts = hazardEngine.evaluate(
        tracks2,
        now: t0.add(const Duration(milliseconds: 1500)),
      );
      expect(alerts, hasLength(1));
      expect(alerts.first.tier, HazardTier.critical);
      expect(alerts.first.isMemoryGhost, isTrue);

      // User walks another 1.0 m -> clearly passed the chair (z = -0.5 < -0.4) -> expired!
      tracker.applyStep(now: t0.add(const Duration(seconds: 2)));
      tracker.applyStep(now: t0.add(const Duration(milliseconds: 2600)));
      expect(tracker.activeTracks, isEmpty);
    });

    test('rotates tracked obstacle inversely when user turns', () {
      final tracker = DeadReckoningTracker();
      final t0 = DateTime(2026, 1, 1, 12, 0, 0);

      tracker.updateWithDetections(
        const [
          Detection(
            label: 'pole',
            confidence: 0.9,
            bbox: BoundingBox(x1: 0.45, y1: 0.2, x2: 0.55, y2: 0.8),
            distanceM: 2.0,
            direction: DetectionDirection.center,
            angleDeg: 0.0,
          ),
        ],
        now: t0,
      );

      // User turns 45° clockwise (right) -> pole is now 45° to the user's LEFT (negative x)
      tracker.applyHeadingDelta(45.0, now: t0.add(const Duration(seconds: 1)));
      final track = tracker.activeTracks.first;
      expect(track.xM, lessThan(-1.2));
      expect(track.angleDeg, closeTo(-45.0, 2.0));
    });

    test('applies very large bbox (>50%) and low-texture close-obstacle heuristics', () {
      final tracker = DeadReckoningTracker();
      final t0 = DateTime(2026, 1, 1, 12, 0, 0);

      // Huge bbox (>50% area) with overestimated distance -> clamped <= 0.65m
      final bigBox = tracker.updateWithDetections(
        const [
          Detection(
            label: 'wall',
            confidence: 0.85,
            bbox: BoundingBox(x1: 0.1, y1: 0.1, x2: 0.9, y2: 0.9),
            distanceM: 3.0,
            direction: DetectionDirection.center,
            angleDeg: 0.0,
          ),
        ],
        now: t0,
      );
      expect(bigBox.first.distanceM, lessThanOrEqualTo(0.65));

      // Empty detections + near-uniform low-texture frame -> synthesizes CRITICAL close obstacle
      tracker.reset();
      final blocked = tracker.updateWithDetections(
        const [],
        now: t0.add(const Duration(seconds: 1)),
        lowTextureBlocked: true,
      );
      expect(blocked, hasLength(1));
      expect(blocked.first.distanceM, lessThan(0.6));
    });
  });
}

