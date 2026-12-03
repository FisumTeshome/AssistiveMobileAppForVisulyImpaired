import 'dart:math' as math;

import '../../core/config/hazard_config.dart';
import '../../core/config/object_heights.dart';
import '../../data/models/detection.dart';
import '../../data/models/hazard_models.dart';

/// Pure-Dart short-term obstacle memory in a user-centered coordinate frame:
/// `+x` = user's right (meters), `+z` = straight ahead (meters).
///
/// Solves the "chair disappears below camera FOV when getting close" problem:
/// - Associates detections across frames by class & planar position.
/// - Propagates all tracks between frames using step dead reckoning (accelerometer)
///   and heading rotation (gyroscope/compass).
/// - Keeps alerting on unseen nearby obstacles until they expire or the user clearly
///   passes them (`z < trackPassedZThresholdM`).
/// - Applies immediate close-obstacle heuristics for very large bboxes (>50% frame)
///   and near-uniform low-texture camera blockage.
class DeadReckoningTracker {
  DeadReckoningTracker({
    this.config = const HazardConfig(),
    double? stepLengthM,
  }) : stepLengthM = stepLengthM ?? config.defaultStepLengthM;

  HazardConfig config;
  double stepLengthM;

  final List<TrackedObstacle> _tracks = [];
  int _nextTrackSeq = 0;

  List<TrackedObstacle> get activeTracks => List.unmodifiable(_tracks);

  void reset() {
    _tracks.clear();
  }

  /// Called when the accelerometer detects one walking step forward.
  /// Translates every tracked obstacle closer along `-z`.
  void applyStep({double? overrideStepLengthM, DateTime? now}) {
    final step = overrideStepLengthM ?? stepLengthM;
    final currentTime = now ?? DateTime.now();

    for (var i = _tracks.length - 1; i >= 0; i--) {
      final t = _tracks[i];
      final nextZ = t.zM - step;
      if (nextZ < config.trackPassedZThresholdM) {
        _tracks.removeAt(i);
        continue;
      }
      final nextDist = _planarDist(t.xM, nextZ);
      final nextAngle = _bearingDeg(t.xM, nextZ);
      final approach = math.max(t.approachSpeedMps, step / 0.65);

      _tracks[i] = t.copyWith(
        zM: nextZ,
        distanceM: nextDist,
        angleDeg: nextAngle,
        approachSpeedMps: approach,
        isPredictedFromMemory: true,
      );
    }
    _pruneExpired(currentTime);
  }

  /// Called when the user rotates by [deltaHeadingDeg] (positive = turned right / clockwise).
  /// Applies the inverse planar rotation (`-deltaHeadingDeg`) to every tracked object.
  void applyHeadingDelta(double deltaHeadingDeg, {DateTime? now}) {
    if (deltaHeadingDeg.abs() < 0.05) return;
    final rad = deltaHeadingDeg * math.pi / 180.0;
    final c = math.cos(rad);
    final s = math.sin(rad);

    for (var i = _tracks.length - 1; i >= 0; i--) {
      final t = _tracks[i];
      // User turns clockwise (+rad) => world object rotates counter-clockwise in user frame:
      // x' = x*cos(rad) - z*sin(rad)
      // z' = x*sin(rad) + z*cos(rad)
      final nextX = t.xM * c - t.zM * s;
      final nextZ = t.xM * s + t.zM * c;

      if (nextZ < config.trackPassedZThresholdM) {
        _tracks.removeAt(i);
        continue;
      }

      _tracks[i] = t.copyWith(
        xM: nextX,
        zM: nextZ,
        distanceM: _planarDist(nextX, nextZ),
        angleDeg: _bearingDeg(nextX, nextZ),
      );
    }
    if (now != null) {
      _pruneExpired(now);
    }
  }

  /// Updates tracks with a new detection frame and returns the fused track list.
  List<TrackedObstacle> updateWithDetections(
    List<Detection> detections, {
    required DateTime now,
    bool lowTextureBlocked = false,
    double? hfovDeg,
  }) {
    final effectiveHfov = hfovDeg ?? config.defaultHfovDeg;
    final matchedTrackIds = <String>{};

    // Extra heuristic: near-uniform low-texture frame => immediate close blockage
    final effectiveDetections = List<Detection>.from(detections);
    if (lowTextureBlocked &&
        !effectiveDetections
            .any((d) => (d.distanceM ?? 99.0) <= 0.7 || d.bbox.area >= 0.5)) {
      effectiveDetections.add(
        const Detection(
          label: 'obstacle',
          confidence: 0.95,
          bbox: BoundingBox(x1: 0.05, y1: 0.05, x2: 0.95, y2: 0.95),
          distanceM: 0.45,
          direction: DetectionDirection.center,
          angleDeg: 0.0,
        ),
      );
    }

    for (final det in effectiveDetections) {
      final rawDist = det.distanceM ??
          ObjectHeights.estimateDistanceM(
            label: det.label,
            bboxHeightNorm: det.bbox.height,
            y1Norm: det.bbox.y1,
            y2Norm: det.bbox.y2,
          );
      if (rawDist == null) continue;

      // Extra heuristic: very large bbox (>50% of frame) => "obstacle very close"
      final distM = det.bbox.area >= config.closeFrameBboxAreaThreshold
          ? math.min(rawDist, 0.65)
          : rawDist;

      final angleRad = det.angleDeg * math.pi / 180.0;
      final measX = distM * math.sin(angleRad);
      final measZ = math.max(0.15, distM * math.cos(angleRad));

      // Approximate real-world horizontal width at measured distance
      final angularWidthRad =
          (det.bbox.width * effectiveHfov) * math.pi / 180.0;
      final estWidthM =
          (2.0 * distM * math.tan(angularWidthRad * 0.5)).clamp(0.2, 4.0);

      // Associate with closest existing track of the same label
      TrackedObstacle? bestTrack;
      var bestTrackIdx = -1;
      var bestSep = config.trackAssociationMaxDistM;

      for (var i = 0; i < _tracks.length; i++) {
        final t = _tracks[i];
        if (matchedTrackIds.contains(t.trackId)) continue;
        if (t.label != det.label) continue;
        final sep = _planarDist(t.xM - measX, t.zM - measZ);
        if (sep <= bestSep) {
          bestSep = sep;
          bestTrack = t;
          bestTrackIdx = i;
        }
      }

      if (bestTrack != null && bestTrackIdx >= 0) {
        matchedTrackIds.add(bestTrack.trackId);
        final dtSec = math.max(
          0.08,
          now.difference(bestTrack.lastSeenAt).inMilliseconds / 1000.0,
        );
        // Exponential smoothing (alpha = 0.65 favors fresh vision measurement)
        const alpha = 0.65;
        final fusedX = bestTrack.xM * (1 - alpha) + measX * alpha;
        final fusedZ = bestTrack.zM * (1 - alpha) + measZ * alpha;
        final fusedDist = _planarDist(fusedX, fusedZ);
        final approachSpeed = ((bestTrack.distanceM - fusedDist) / dtSec)
            .clamp(-4.0, 12.0);

        _tracks[bestTrackIdx] = bestTrack.copyWith(
          xM: fusedX,
          zM: fusedZ,
          distanceM: fusedDist,
          angleDeg: _bearingDeg(fusedX, fusedZ),
          bboxArea: det.bbox.area,
          bboxWidthNorm: det.bbox.width,
          estimatedWidthM: estWidthM,
          approachSpeedMps: approachSpeed,
          confidence: det.confidence,
          lastSeenAt: now,
          isPredictedFromMemory: false,
          unseenFrames: 0,
        );
      } else {
        final id = 'trk_${++_nextTrackSeq}_${det.label}';
        matchedTrackIds.add(id);
        _tracks.add(TrackedObstacle(
          trackId: id,
          label: det.label,
          xM: measX,
          zM: measZ,
          distanceM: distM,
          angleDeg: det.angleDeg,
          bboxArea: det.bbox.area,
          bboxWidthNorm: det.bbox.width,
          estimatedWidthM: estWidthM,
          approachSpeedMps: 0.0,
          confidence: det.confidence,
          lastSeenAt: now,
          isPredictedFromMemory: false,
          unseenFrames: 0,
        ));
      }
    }

    // Mark unmatched tracks as predicted from memory and increment unseen count
    for (var i = _tracks.length - 1; i >= 0; i--) {
      final t = _tracks[i];
      if (!matchedTrackIds.contains(t.trackId)) {
        // Only preserve near-field obstacles (< 3.5m) in short-term memory; far tracks drop faster
        final maxAge = t.distanceM <= 3.5
            ? config.trackMaxUnseenDuration
            : const Duration(milliseconds: 1200);
        if (now.difference(t.lastSeenAt) > maxAge) {
          _tracks.removeAt(i);
        } else {
          _tracks[i] = t.copyWith(
            isPredictedFromMemory: true,
            unseenFrames: t.unseenFrames + 1,
          );
        }
      }
    }

    _pruneExpired(now);
    return activeTracks;
  }

  void _pruneExpired(DateTime now) {
    _tracks.removeWhere(
      (t) =>
          t.zM < config.trackPassedZThresholdM ||
          now.difference(t.lastSeenAt) > config.trackMaxUnseenDuration,
    );
  }

  static double _planarDist(double x, double z) => math.sqrt(x * x + z * z);

  static double _bearingDeg(double x, double z) =>
      math.atan2(x, math.max(0.05, z)) * 180.0 / math.pi;
}

