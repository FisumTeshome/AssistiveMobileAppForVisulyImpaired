import 'dart:math' as math;

import '../../core/config/hazard_config.dart';
import '../../core/config/object_heights.dart';
import '../../core/l10n/app_strings.dart';
import '../../data/models/detection.dart';
import '../../data/models/hazard_models.dart';
import '../../data/models/settings_model.dart';

class _AlertHistoryEntry {
  _AlertHistoryEntry({
    required this.lastTier,
    required this.lastDistanceM,
    required this.lastSpokenAt,
    required this.announcedAtLow,
  });

  HazardTier lastTier;
  double lastDistanceM;
  DateTime lastSpokenAt;
  bool announcedAtLow;
}

/// Pure-Dart obstacle hazard prioritization & cooldown engine.
///
/// All thresholds come from [HazardConfig] so they are configurable and unit-testable.
class HazardEngine {
  HazardEngine({this.config = const HazardConfig()});

  HazardConfig config;

  final Map<String, _AlertHistoryEntry> _history = {};

  void updateConfig(HazardConfig next) {
    config = next;
  }

  void reset() {
    _history.clear();
  }

  /// Evaluates all current [tracks] (including dead-reckoning memory tracks)
  /// and returns up to [HazardConfig.maxAlertsPerCycle] alerts ready to announce.
  List<HazardAlert> evaluate(
    List<TrackedObstacle> tracks, {
    required DateTime now,
    GapGuidance? gapGuidance,
  }) {
    // Prune stale history entries for expired tracks
    final activeIds = tracks.map((t) => t.trackId).toSet();
    _history.removeWhere((id, entry) =>
        !activeIds.contains(id) &&
        now.difference(entry.lastSpokenAt) > const Duration(seconds: 20));

    final scored = <HazardAlert>[];

    for (final track in tracks) {
      if (track.zM <= 0.0) continue; // Already behind the user
      final dist = track.distanceM;
      if (dist > config.maxRelevantDistanceM) continue;

      final inCorridor = _isInsideCorridor(track);
      final estHeight = ObjectHeights.realHeightM(track.label);
      final isSmall = track.bboxArea < config.minBboxAreaRatio ||
          estHeight < config.minEstimatedHeightM;

      // Ignore tiny non-blocking clutter unless very close & inside walking corridor
      if (isSmall &&
          !(inCorridor && dist <= config.veryNearSmallObstacleM) &&
          !track.isPredictedFromMemory) {
        continue;
      }

      final tier = _classifyTier(track, inCorridor: inCorridor);
      if (tier == HazardTier.none) continue;

      final dangerScore = computeDangerScore(track, inCorridor: inCorridor);
      final suggestedAction = _suggestAction(track, gapGuidance);

      scored.add(HazardAlert(
        trackId: track.trackId,
        label: track.label,
        tier: tier,
        distanceM: double.parse(dist.toStringAsFixed(2)),
        angleDeg: track.angleDeg,
        direction: track.direction,
        dangerScore: double.parse(dangerScore.toStringAsFixed(3)),
        inCorridor: inCorridor,
        isMemoryGhost: track.isPredictedFromMemory,
        suggestedAction: suggestedAction,
      ));
    }

    // Sort by severity tier first, then highest danger score
    scored.sort((a, b) {
      final tierCmp = a.tier.index.compareTo(b.tier.index);
      if (tierCmp != 0) return tierCmp;
      return b.dangerScore.compareTo(a.dangerScore);
    });

    // Apply per-object cooldown and cap to top 1–2 hazards per cycle
    final toSpeak = <HazardAlert>[];
    for (final alert in scored) {
      if (toSpeak.length >= config.maxAlertsPerCycle) break;
      if (_shouldAnnounce(alert, now)) {
        _recordAnnounced(alert, now);
        toSpeak.add(alert);
      }
    }

    return toSpeak;
  }

  /// Danger score = classWeight × proximity × corridorOverlap × bboxSize × approachSpeed.
  double computeDangerScore(
    TrackedObstacle track, {
    required bool inCorridor,
  }) {
    final classWeight = HazardConfig.weightForClass(track.label);
    final proximity = 1.0 / math.max(0.35, track.distanceM);

    // Smooth corridor overlap score in [0.35, 2.0]
    final halfExtent = config.corridorHalfWidthM + track.estimatedWidthM * 0.5;
    final lateralRatio = (track.xM.abs() / math.max(0.1, halfExtent)).clamp(0.0, 2.5);
    final corridorOverlap =
        inCorridor ? (2.0 - 0.5 * lateralRatio).clamp(1.2, 2.0) : 0.45;

    final bboxFactor = (0.7 + math.min(track.bboxArea, 0.8) * 2.5);
    final approachFactor = 1.0 + math.max(0.0, track.approachSpeedMps) * 0.6;

    return classWeight * proximity * corridorOverlap * bboxFactor * approachFactor;
  }

  bool _isInsideCorridor(TrackedObstacle track) {
    final allowedX = config.corridorHalfWidthM + (track.estimatedWidthM * 0.5);
    return track.xM.abs() <= allowedX;
  }

  HazardTier _classifyTier(
    TrackedObstacle track, {
    required bool inCorridor,
  }) {
    final dist = track.distanceM;
    final isHighRisk = HazardConfig.isHighRiskClass(track.label);
    final isLarge = HazardConfig.isLargeObstacle(track.label);
    final approaching = track.approachSpeedMps > 0.35;

    if (dist < config.criticalDistanceM) {
      return HazardTier.critical;
    }
    if (dist < config.highDistanceM) {
      return HazardTier.high;
    }
    if (dist < config.mediumDistanceM) {
      if (inCorridor || (isHighRisk && (approaching || track.label.contains('stair')))) {
        return HazardTier.medium;
      }
      return HazardTier.none;
    }
    if (dist <= config.lowDistanceM) {
      if (inCorridor && (isHighRisk || isLarge)) {
        return HazardTier.low;
      }
      return HazardTier.none;
    }
    return HazardTier.none;
  }

  bool _shouldAnnounce(HazardAlert alert, DateTime now) {
    final prev = _history[alert.trackId];
    if (prev == null) return true;

    // LOW tier hazards (5–10m) are announced only once unless tier worsens
    if (alert.tier == HazardTier.low) {
      return !prev.announcedAtLow;
    }

    // Tier worsened (smaller enum index = more severe) -> always announce immediately
    if (alert.tier.index < prev.lastTier.index) {
      return true;
    }

    // Distance changed significantly (> ~1m) -> announce update
    if ((prev.lastDistanceM - alert.distanceM).abs() >= config.repeatDistanceDeltaM) {
      return true;
    }

    // CRITICAL obstacles still repeat more frequently if user hasn't cleared them
    final effectiveCooldown = alert.tier == HazardTier.critical
        ? const Duration(milliseconds: 1800)
        : config.cooldownDuration;

    return now.difference(prev.lastSpokenAt) >= effectiveCooldown;
  }

  void _recordAnnounced(HazardAlert alert, DateTime now) {
    final existing = _history[alert.trackId];
    if (existing == null) {
      _history[alert.trackId] = _AlertHistoryEntry(
        lastTier: alert.tier,
        lastDistanceM: alert.distanceM,
        lastSpokenAt: now,
        announcedAtLow: alert.tier == HazardTier.low,
      );
    } else {
      existing.lastTier = alert.tier;
      existing.lastDistanceM = alert.distanceM;
      existing.lastSpokenAt = now;
      if (alert.tier == HazardTier.low) {
        existing.announcedAtLow = true;
      }
    }
  }

  String _suggestAction(TrackedObstacle track, GapGuidance? gap) {
    if (gap != null) {
      if (gap.blocked) return 'Stop';
      if (gap.hint == SteeringHint.slightlyLeft) return 'Move left';
      if (gap.hint == SteeringHint.slightlyRight) return 'Move right';
    }
    if (track.distanceM < config.criticalDistanceM && track.direction == DetectionDirection.center) {
      return 'Stop';
    }
    return switch (track.direction) {
      DetectionDirection.left => 'Keep right',
      DetectionDirection.right => 'Keep left',
      DetectionDirection.center => track.xM >= 0 ? 'Move left' : 'Move right',
    };
  }

  /// Formats a concise, actionable spoken phrase for a [HazardAlert].
  /// Example: `"Chair ahead, 1.5 meters. Move left."`
  static String formatAlertPhrase(
    HazardAlert alert, {
    DistanceUnit unit = DistanceUnit.meters,
    double stepLengthM = 0.7,
    VerbosityLevel verbosity = VerbosityLevel.standard,
    String localeCode = 'en',
  }) {
    final strings = AppStrings(localeCode);
    final label = _capitalize(alert.label);
    final distText = strings.formatDistance(alert.distanceM, unit, stepLengthM);
    final posText = switch (alert.direction) {
      DetectionDirection.left => 'on your left',
      DetectionDirection.right => 'on your right',
      DetectionDirection.center => 'ahead',
    };

    if (alert.tier == HazardTier.critical && alert.suggestedAction == 'Stop') {
      return 'Stop! $label very close $posText, $distText.';
    }

    if (verbosity == VerbosityLevel.minimal) {
      return '$label $posText, $distText.';
    }

    final action = alert.suggestedAction.isNotEmpty ? ' ${alert.suggestedAction}.' : '';
    return '$label $posText, $distText.$action';
  }

  static String _capitalize(String s) {
    if (s.isEmpty) return 'Obstacle';
    return s[0].toUpperCase() + s.substring(1);
  }
}

