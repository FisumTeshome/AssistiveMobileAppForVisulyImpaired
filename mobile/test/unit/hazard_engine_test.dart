import 'package:flutter_test/flutter_test.dart';
import 'package:guidesight/core/config/hazard_config.dart';
import 'package:guidesight/data/models/hazard_models.dart';
import 'package:guidesight/domain/detection/hazard_engine.dart';

TrackedObstacle _track({
  required String id,
  required String label,
  required double xM,
  required double zM,
  double bboxArea = 0.08,
  double estWidthM = 0.6,
  double approachSpeedMps = 0.0,
  bool fromMemory = false,
}) {
  final dist = (xM * xM + zM * zM);
  final d = dist > 0 ? (zM.abs() >= xM.abs() ? zM : xM.abs()) : 0.1;
  return TrackedObstacle(
    trackId: id,
    label: label,
    xM: xM,
    zM: zM,
    distanceM: d,
    angleDeg: xM == 0 ? 0.0 : (xM > 0 ? 15.0 : -15.0),
    bboxArea: bboxArea,
    bboxWidthNorm: 0.2,
    estimatedWidthM: estWidthM,
    approachSpeedMps: approachSpeedMps,
    confidence: 0.9,
    lastSeenAt: DateTime(2026, 1, 1, 12, 0, 0),
    isPredictedFromMemory: fromMemory,
  );
}

void main() {
  group('HazardEngine', () {
    test('ignores obstacles farther than 10 meters', () {
      final engine = HazardEngine();
      final now = DateTime(2026, 1, 1, 12, 0, 1);
      final alerts = engine.evaluate(
        [_track(id: 't1', label: 'car', xM: 0.0, zM: 12.5)],
        now: now,
      );
      expect(alerts, isEmpty);
    });

    test('ignores small low-height objects unless very near and in corridor', () {
      final engine = HazardEngine();
      final now = DateTime(2026, 1, 1, 12, 0, 1);

      // Bottle at 2.5m (height 0.25m < 0.3m) -> ignored
      final farSmall = engine.evaluate(
        [_track(id: 'b1', label: 'bottle', xM: 0.0, zM: 2.5, bboxArea: 0.004)],
        now: now,
      );
      expect(farSmall, isEmpty);

      // Bottle at 0.9m inside corridor -> alerted as CRITICAL
      final nearSmall = engine.evaluate(
        [_track(id: 'b2', label: 'bottle', xM: 0.1, zM: 0.9, bboxArea: 0.02)],
        now: now,
      );
      expect(nearSmall, hasLength(1));
      expect(nearSmall.first.tier, HazardTier.critical);
    });

    test('assigns CRITICAL / HIGH / MEDIUM / LOW tiers accurately', () {
      final engine = HazardEngine(
        config: const HazardConfig(maxAlertsPerCycle: 5),
      );
      final now = DateTime(2026, 1, 1, 12, 0, 1);

      final alerts = engine.evaluate([
        _track(id: 'c1', label: 'chair', xM: 0.0, zM: 0.8),
        _track(id: 'h1', label: 'table', xM: 0.2, zM: 1.5),
        _track(id: 'm1', label: 'pole', xM: 0.0, zM: 3.5),
        _track(id: 'm_out', label: 'chair', xM: 2.5, zM: 3.5), // outside corridor -> ignored
        _track(id: 'l1', label: 'car', xM: 0.0, zM: 7.5),
        _track(id: 'l_small', label: 'chair', xM: 0.0, zM: 7.5), // not large/vehicle -> ignored
      ], now: now);

      final tiers = {for (final a in alerts) a.trackId: a.tier};
      expect(tiers['c1'], HazardTier.critical);
      expect(tiers['h1'], HazardTier.high);
      expect(tiers['m1'], HazardTier.medium);
      expect(tiers.containsKey('m_out'), isFalse);
      expect(tiers['l1'], HazardTier.low);
      expect(tiers.containsKey('l_small'), isFalse);
    });

    test('caps spoken hazards to max 2 per cycle and ranks higher danger first', () {
      final engine = HazardEngine();
      final now = DateTime(2026, 1, 1, 12, 0, 1);

      final alerts = engine.evaluate([
        _track(id: 'chair', label: 'chair', xM: 0.1, zM: 1.5, approachSpeedMps: 0.0),
        _track(id: 'car', label: 'car', xM: 0.0, zM: 1.5, approachSpeedMps: 2.5, bboxArea: 0.25),
        _track(id: 'pole', label: 'pole', xM: 0.2, zM: 1.8),
      ], now: now);

      expect(alerts, hasLength(2));
      expect(alerts.first.trackId, 'car');
    });

    test('enforces per-object cooldown unless tier worsens or distance drops > 1m', () {
      final engine = HazardEngine();
      final t0 = DateTime(2026, 1, 1, 12, 0, 0);

      // First announcement at 3.5m (MEDIUM)
      final a1 = engine.evaluate(
        [_track(id: 'p1', label: 'pole', xM: 0.0, zM: 3.5)],
        now: t0,
      );
      expect(a1, hasLength(1));

      // 1s later at 3.2m (same tier, <1m change) -> suppressed by cooldown
      final a2 = engine.evaluate(
        [_track(id: 'p1', label: 'pole', xM: 0.0, zM: 3.2)],
        now: t0.add(const Duration(seconds: 1)),
      );
      expect(a2, isEmpty);

      // 1.5s later at 2.3m (>1m change) -> announced!
      final a3 = engine.evaluate(
        [_track(id: 'p1', label: 'pole', xM: 0.0, zM: 2.3)],
        now: t0.add(const Duration(milliseconds: 1500)),
      );
      expect(a3, hasLength(1));

      // 2s later tier worsens to HIGH (1.7m) -> announced immediately!
      final a4 = engine.evaluate(
        [_track(id: 'p1', label: 'pole', xM: 0.0, zM: 1.7)],
        now: t0.add(const Duration(seconds: 2)),
      );
      expect(a4, hasLength(1));
      expect(a4.first.tier, HazardTier.high);
    });

    test('LOW tier obstacle (5-10m) is announced only once', () {
      final engine = HazardEngine();
      final t0 = DateTime(2026, 1, 1, 12, 0, 0);

      final first = engine.evaluate(
        [_track(id: 'car1', label: 'car', xM: 0.0, zM: 8.5)],
        now: t0,
      );
      expect(first, hasLength(1));
      expect(first.first.tier, HazardTier.low);

      // Even 10s later and 2m closer (still LOW at 6.5m) -> not repeated
      final second = engine.evaluate(
        [_track(id: 'car1', label: 'car', xM: 0.0, zM: 6.5)],
        now: t0.add(const Duration(seconds: 10)),
      );
      expect(second, isEmpty);
    });
  });
}

