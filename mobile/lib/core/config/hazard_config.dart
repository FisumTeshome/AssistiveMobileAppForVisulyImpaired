/// Single source of truth for all Hazard Engine, Near-Object Memory,
/// and Clear-Path Guidance thresholds.
///
/// Pure Dart — zero Flutter dependencies so unit tests can override or inspect
/// every parameter deterministically.
class HazardConfig {
  const HazardConfig({
    this.maxRelevantDistanceM = 10.0,
    this.criticalDistanceM = 1.0,
    this.highDistanceM = 2.0,
    this.mediumDistanceM = 5.0,
    this.lowDistanceM = 10.0,
    this.corridorHalfWidthM = 0.5,
    this.minPassableGapWidthM = 0.8,
    this.minBboxAreaRatio = 0.008,
    this.minEstimatedHeightM = 0.3,
    this.veryNearSmallObstacleM = 1.2,
    this.closeFrameBboxAreaThreshold = 0.50,
    this.lowTextureVarianceThreshold = 14.0,
    this.maxAlertsPerCycle = 2,
    this.repeatDistanceDeltaM = 1.0,
    this.cooldownDuration = const Duration(seconds: 4),
    this.trackMaxUnseenDuration = const Duration(seconds: 5),
    this.trackAssociationMaxDistM = 1.1,
    this.trackPassedZThresholdM = -0.4,
    this.defaultStepLengthM = 0.7,
    this.defaultHfovDeg = 62.0,
  });

  /// Objects beyond this distance are ignored.
  final double maxRelevantDistanceM;

  /// Tier boundaries (meters).
  final double criticalDistanceM;
  final double highDistanceM;
  final double mediumDistanceM;
  final double lowDistanceM;

  /// Walking corridor half-width (~1.0 m total corridor straight ahead).
  final double corridorHalfWidthM;

  /// Minimum physical width (m) required for a safe passable gap.
  final double minPassableGapWidthM;

  /// Minimum normalized bbox area (`w * h`) before ignoring small clutter.
  final double minBboxAreaRatio;

  /// Minimum typical object height (m) unless very close and inside corridor.
  final double minEstimatedHeightM;
  final double veryNearSmallObstacleM;

  /// Bbox area ratio (>50% of frame) triggering immediate "obstacle very close".
  final double closeFrameBboxAreaThreshold;

  /// Grayscale pixel stddev threshold indicating near-uniform blocked camera.
  final double lowTextureVarianceThreshold;

  /// Speak at most top 1–2 hazards per evaluation cycle.
  final int maxAlertsPerCycle;

  /// Distance change (m) that overrides per-object repeat cooldown.
  final double repeatDistanceDeltaM;

  /// Minimum repeat interval for an unchanged obstacle at the same tier.
  final Duration cooldownDuration;

  /// How long an unseen near obstacle remains in dead-reckoning memory.
  final Duration trackMaxUnseenDuration;

  /// Max Euclidean matching distance (m) for cross-frame track association.
  final double trackAssociationMaxDistM;

  /// Once a tracked object's z falls behind this value (meters), user passed it.
  final double trackPassedZThresholdM;

  /// Default pedestrian stride length (meters) for accelerometer dead reckoning.
  final double defaultStepLengthM;

  /// Default camera horizontal FOV (degrees) for angular gap calculations.
  final double defaultHfovDeg;

  /// Relative danger weights per obstacle class.
  static const Map<String, double> classWeights = {
    'car': 2.5,
    'bus': 2.6,
    'truck': 2.6,
    'motorcycle': 2.3,
    'bicycle': 1.9,
    'train': 3.0,
    'stairs': 2.4,
    'staircase': 2.4,
    'curb': 1.8,
    'pole': 1.7,
    'street pole': 1.75,
    'bollard': 1.7,
    'fire hydrant': 1.6,
    'person': 1.5,
    'pedestrian': 1.5,
    'door': 1.4,
    'fence': 1.5,
    'wall': 1.6,
    'tree': 1.5,
    'table': 1.3,
    'dining table': 1.3,
    'desk': 1.3,
    'chair': 1.25,
    'bench': 1.3,
    'couch': 1.25,
    'sofa': 1.25,
    'traffic cone': 1.4,
    'cone': 1.4,
    'trash can': 1.2,
    'bin': 1.2,
    'potted plant': 1.15,
    'dog': 1.35,
    'suitcase': 1.2,
    'backpack': 1.0,
    'window': 1.1,
    'obstacle': 2.2,
  };

  /// Vehicles and stairs warrant earlier alerts at MEDIUM (2–5m) & LOW (5–10m).
  static const Set<String> highRiskClasses = {
    'car',
    'bus',
    'truck',
    'motorcycle',
    'bicycle',
    'train',
    'stairs',
    'staircase',
  };

  /// Large obstacles that can also be announced once at LOW (5–10m) in corridor.
  static const Set<String> largeObstacleClasses = {
    'car',
    'bus',
    'truck',
    'stairs',
    'staircase',
    'wall',
    'fence',
    'door',
    'tree',
    'bench',
    'table',
    'dining table',
    'couch',
    'sofa',
  };

  static double weightForClass(String label) {
    return classWeights[label.toLowerCase().trim()] ?? 1.1;
  }

  static bool isHighRiskClass(String label) {
    return highRiskClasses.contains(label.toLowerCase().trim());
  }

  static bool isLargeObstacle(String label) {
    return largeObstacleClasses.contains(label.toLowerCase().trim());
  }
}

