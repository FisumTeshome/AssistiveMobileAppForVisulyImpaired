import 'dart:math' as math;

import '../../core/config/hazard_config.dart';
import '../../data/models/hazard_models.dart';

class _OccupiedInterval {
  const _OccupiedInterval({
    required this.startDeg,
    required this.endDeg,
    required this.label,
    required this.distanceM,
  });

  final double startDeg;
  final double endDeg;
  final String label;
  final double distanceM;
}

class _MergedBlock {
  _MergedBlock({
    required this.startDeg,
    required this.endDeg,
    required this.labels,
    required this.minDistanceM,
  });

  double startDeg;
  double endDeg;
  final List<String> labels;
  double minDistanceM;
}

/// Pure-Dart clear-path angular gap finder.
///
/// Projects active obstacles into occupied angular intervals across the forward
/// FOV `[-hfov/2, +hfov/2]`, finds all free angular gaps that fit the user
/// (`>= minPassableGapWidthM`, default 0.8 m) at the reference obstacle distance,
/// and picks the safest steering hint biased toward the desired route direction.
class ClearPathGapFinder {
  const ClearPathGapFinder({
    this.config = const HazardConfig(),
    this.relevantMaxDistanceM = 4.5,
    this.safetyMarginDeg = 3.0,
  });

  final HazardConfig config;
  final double relevantMaxDistanceM;
  final double safetyMarginDeg;

  GapGuidance computeGuidance(
    List<TrackedObstacle> tracks, {
    double routeHeadingErrorDeg = 0.0,
    double? hfovDeg,
  }) {
    final fov = hfovDeg ?? config.defaultHfovDeg;
    final halfFov = fov * 0.5;
    final preferredAngle = routeHeadingErrorDeg.clamp(-halfFov, halfFov);

    // Filter forward obstacles within guidance range
    final obstacles = tracks
        .where((t) =>
            t.zM > 0.08 &&
            t.distanceM <= relevantMaxDistanceM &&
            t.distanceM > 0.0)
        .toList();

    if (obstacles.isEmpty) {
      return GapGuidance(
        hint: _hintForAngle(preferredAngle),
        targetAngleDeg: preferredAngle,
        gapWidthM: 4.0,
        reason: 'Path ahead is clear.',
        blocked: false,
      );
    }

    // Immediate full-width blockage if any obstacle spans almost entire FOV very close
    final veryCloseBlockers = obstacles
        .where((o) => o.distanceM <= 0.65 && o.bboxArea >= config.closeFrameBboxAreaThreshold)
        .toList();
    if (veryCloseBlockers.isNotEmpty) {
      final blockerName = veryCloseBlockers.first.label;
      return GapGuidance(
        hint: SteeringHint.stop,
        targetAngleDeg: 0.0,
        gapWidthM: 0.0,
        reason: 'Stop, path blocked by $blockerName directly ahead.',
        blocked: true,
      );
    }

    // Build occupied angular intervals
    final intervals = <_OccupiedInterval>[];
    var nearestDistM = relevantMaxDistanceM;

    for (final obs in obstacles) {
      if (obs.distanceM < nearestDistM) {
        nearestDistM = obs.distanceM;
      }
      final halfSpanRad = math.atan2(obs.estimatedWidthM * 0.5, obs.distanceM);
      final halfSpanFromBboxDeg = (obs.bboxWidthNorm * fov) * 0.5;
      final halfSpanDeg = math.max(
            halfSpanRad * 180.0 / math.pi,
            halfSpanFromBboxDeg,
          ) +
          safetyMarginDeg;

      final start = (obs.angleDeg - halfSpanDeg).clamp(-halfFov, halfFov);
      final end = (obs.angleDeg + halfSpanDeg).clamp(-halfFov, halfFov);
      if (end > start) {
        intervals.add(_OccupiedInterval(
          startDeg: start,
          endDeg: end,
          label: obs.label,
          distanceM: obs.distanceM,
        ));
      }
    }

    if (intervals.isEmpty) {
      return GapGuidance(
        hint: SteeringHint.straight,
        targetAngleDeg: 0.0,
        gapWidthM: 4.0,
        reason: 'Path ahead is clear.',
        blocked: false,
      );
    }

    // Sort and merge overlapping occupied intervals
    intervals.sort((a, b) => a.startDeg.compareTo(b.startDeg));
    final merged = <_MergedBlock>[];
    for (final iv in intervals) {
      if (merged.isEmpty || iv.startDeg > merged.last.endDeg) {
        merged.add(_MergedBlock(
          startDeg: iv.startDeg,
          endDeg: iv.endDeg,
          labels: [iv.label],
          minDistanceM: iv.distanceM,
        ));
      } else {
        final last = merged.last;
        last.endDeg = math.max(last.endDeg, iv.endDeg);
        if (!last.labels.contains(iv.label)) {
          last.labels.add(iv.label);
        }
        last.minDistanceM = math.min(last.minDistanceM, iv.distanceM);
      }
    }

    // Extract free angular gaps across [-halfFov, +halfFov]
    final refDist = math.max(0.7, nearestDistM);
    final freeGaps = <({
      double startDeg,
      double endDeg,
      double centerDeg,
      double widthM,
      String? leftNeighbor,
      String? rightNeighbor,
    })>[];

    var cursor = -halfFov;
    String? prevNeighbor;
    for (final block in merged) {
      if (block.startDeg > cursor + 1.0) {
        final spanDeg = block.startDeg - cursor;
        final widthM = _chordWidthM(refDist, spanDeg);
        freeGaps.add((
          startDeg: cursor,
          endDeg: block.startDeg,
          centerDeg: (cursor + block.startDeg) * 0.5,
          widthM: widthM,
          leftNeighbor: prevNeighbor,
          rightNeighbor: block.labels.first,
        ));
      }
      cursor = math.max(cursor, block.endDeg);
      prevNeighbor = block.labels.last;
    }
    if (halfFov > cursor + 1.0) {
      final spanDeg = halfFov - cursor;
      final widthM = _chordWidthM(refDist, spanDeg);
      freeGaps.add((
        startDeg: cursor,
        endDeg: halfFov,
        centerDeg: (cursor + halfFov) * 0.5,
        widthM: widthM,
        leftNeighbor: prevNeighbor,
        rightNeighbor: null,
      ));
    }

    // Filter gaps that can physically fit the user (>= 0.8 m)
    final safeGaps =
        freeGaps.where((g) => g.widthM >= config.minPassableGapWidthM).toList();

    if (safeGaps.isEmpty) {
      final uniqueBlockers =
          merged.expand((m) => m.labels).toSet().take(3).toList();
      final desc = uniqueBlockers.join(' and ');
      return GapGuidance(
        hint: SteeringHint.stop,
        targetAngleDeg: 0.0,
        gapWidthM: 0.0,
        reason: 'Stop, path blocked by $desc.',
        blocked: true,
      );
    }

    // Choose best gap: prefer gaps closest to desired route angle, with width tie-break
    safeGaps.sort((a, b) {
      // If preferred angle lies inside a safe gap, strongly prefer that gap
      final aContainsPref =
          preferredAngle >= a.startDeg && preferredAngle <= a.endDeg;
      final bContainsPref =
          preferredAngle >= b.startDeg && preferredAngle <= b.endDeg;
      if (aContainsPref != bContainsPref) {
        return aContainsPref ? -1 : 1;
      }

      // Score combines alignment to route direction and generous gap width
      final aAngleErr = (a.centerDeg - preferredAngle).abs();
      final bAngleErr = (b.centerDeg - preferredAngle).abs();
      final aScore = a.widthM * 1.4 - (aAngleErr / 18.0);
      final bScore = b.widthM * 1.4 - (bAngleErr / 18.0);
      return bScore.compareTo(aScore);
    });

    final best = safeGaps.first;
    final targetAngle =
        (preferredAngle >= best.startDeg && preferredAngle <= best.endDeg)
            ? preferredAngle
            : best.centerDeg;
    final hint = _hintForAngle(targetAngle);
    final reason = _formatReason(
      hint: hint,
      leftNeighbor: best.leftNeighbor,
      rightNeighbor: best.rightNeighbor,
    );

    return GapGuidance(
      hint: hint,
      targetAngleDeg: double.parse(targetAngle.toStringAsFixed(1)),
      gapWidthM: double.parse(best.widthM.toStringAsFixed(2)),
      reason: reason,
      blocked: false,
    );
  }

  static double _chordWidthM(double distanceM, double spanDeg) {
    final halfRad = (spanDeg * 0.5) * math.pi / 180.0;
    return 2.0 * distanceM * math.tan(halfRad.clamp(0.0, 1.4));
  }

  static SteeringHint _hintForAngle(double angleDeg) {
    if (angleDeg.abs() <= 7.0) return SteeringHint.straight;
    return angleDeg < 0
        ? SteeringHint.slightlyLeft
        : SteeringHint.slightlyRight;
  }

  static String _formatReason({
    required SteeringHint hint,
    required String? leftNeighbor,
    required String? rightNeighbor,
  }) {
    final dirText = switch (hint) {
      SteeringHint.slightlyLeft => 'move left',
      SteeringHint.slightlyRight => 'move right',
      SteeringHint.straight => 'continue straight',
      SteeringHint.stop => 'stop',
    };

    if (leftNeighbor != null && rightNeighbor != null) {
      return 'Gap between $leftNeighbor and $rightNeighbor, $dirText.';
    }
    if (leftNeighbor != null) {
      return 'Clear space to the right of $leftNeighbor, $dirText.';
    }
    if (rightNeighbor != null) {
      return 'Clear space to the left of $rightNeighbor, $dirText.';
    }
    return 'Clear path ahead, $dirText.';
  }
}

