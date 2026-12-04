import 'detection.dart';

enum HazardTier {
  critical, // < 1.0 m
  high, // 1.0 - 2.0 m
  medium, // 2.0 - 5.0 m
  low, // 5.0 - 10.0 m
  none,
}

/// Obstacle tracked in user-centered coordinates:
/// `+x` = right (meters), `+z` = forward (meters).
class TrackedObstacle {
  const TrackedObstacle({
    required this.trackId,
    required this.label,
    required this.xM,
    required this.zM,
    required this.distanceM,
    required this.angleDeg,
    required this.bboxArea,
    required this.bboxWidthNorm,
    required this.estimatedWidthM,
    required this.approachSpeedMps,
    required this.confidence,
    required this.lastSeenAt,
    required this.isPredictedFromMemory,
    this.unseenFrames = 0,
  });

  final String trackId;
  final String label;
  final double xM;
  final double zM;
  final double distanceM;
  final double angleDeg;
  final double bboxArea;
  final double bboxWidthNorm;
  final double estimatedWidthM;
  final double approachSpeedMps;
  final double confidence;
  final DateTime lastSeenAt;
  final bool isPredictedFromMemory;
  final int unseenFrames;

  DetectionDirection get direction {
    if (angleDeg < -8.0) return DetectionDirection.left;
    if (angleDeg > 8.0) return DetectionDirection.right;
    return DetectionDirection.center;
  }

  TrackedObstacle copyWith({
    double? xM,
    double? zM,
    double? distanceM,
    double? angleDeg,
    double? bboxArea,
    double? bboxWidthNorm,
    double? estimatedWidthM,
    double? approachSpeedMps,
    double? confidence,
    DateTime? lastSeenAt,
    bool? isPredictedFromMemory,
    int? unseenFrames,
  }) {
    return TrackedObstacle(
      trackId: trackId,
      label: label,
      xM: xM ?? this.xM,
      zM: zM ?? this.zM,
      distanceM: distanceM ?? this.distanceM,
      angleDeg: angleDeg ?? this.angleDeg,
      bboxArea: bboxArea ?? this.bboxArea,
      bboxWidthNorm: bboxWidthNorm ?? this.bboxWidthNorm,
      estimatedWidthM: estimatedWidthM ?? this.estimatedWidthM,
      approachSpeedMps: approachSpeedMps ?? this.approachSpeedMps,
      confidence: confidence ?? this.confidence,
      lastSeenAt: lastSeenAt ?? this.lastSeenAt,
      isPredictedFromMemory:
          isPredictedFromMemory ?? this.isPredictedFromMemory,
      unseenFrames: unseenFrames ?? this.unseenFrames,
    );
  }
}

class HazardAlert {
  const HazardAlert({
    required this.trackId,
    required this.label,
    required this.tier,
    required this.distanceM,
    required this.angleDeg,
    required this.direction,
    required this.dangerScore,
    required this.inCorridor,
    required this.isMemoryGhost,
    required this.suggestedAction,
  });

  final String trackId;
  final String label;
  final HazardTier tier;
  final double distanceM;
  final double angleDeg;
  final DetectionDirection direction;
  final double dangerScore;
  final bool inCorridor;
  final bool isMemoryGhost;
  final String suggestedAction;
}

enum SteeringHint { straight, slightlyLeft, slightlyRight, stop }

class GapGuidance {
  const GapGuidance({
    required this.hint,
    required this.targetAngleDeg,
    required this.gapWidthM,
    required this.reason,
    required this.blocked,
  });

  final SteeringHint hint;
  final double targetAngleDeg;
  final double gapWidthM;
  final String reason;
  final bool blocked;
}

enum SpeechPriority {
  critical, // 0: interrupts & flushes lower speech immediately
  urgentSystem, // 1: SOS, connection lost, low camera blockage
  highHazard, // 2: 1–2m obstacle
  mediumHazard, // 3: 2–5m obstacle
  navigation, // 4: turn-by-turn prompts (can merge after hazard)
  lowHazard, // 5: 5–10m vehicle/stairs/large obstacle
  info, // 6: confirmations, tips, status
}

class SpeechItem {
  const SpeechItem({
    required this.id,
    required this.text,
    required this.priority,
    required this.createdAt,
    this.maxAge = const Duration(seconds: 4),
    this.isNavigation = false,
    this.dedupeKey,
  });

  final String id;
  final String text;
  final SpeechPriority priority;
  final DateTime createdAt;
  final Duration maxAge;
  final bool isNavigation;
  final String? dedupeKey;

  bool isExpired(DateTime now) => now.difference(createdAt) > maxAge;
}

