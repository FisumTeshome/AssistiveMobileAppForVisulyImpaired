import 'dart:math' as math;

/// Mirror of `backend/config/object_heights.json` used for on-device fallback
/// pinhole distance estimation and small-object filtering.
///
/// Monocular pinhole distance estimation is approximate.
class ObjectHeights {
  const ObjectHeights._();

  static const double defaultHeightM = 1.0;

  static const Map<String, double> heightsM = {
    'person': 1.68,
    'pedestrian': 1.68,
    'bicycle': 1.05,
    'car': 1.50,
    'motorcycle': 1.15,
    'bus': 3.10,
    'truck': 2.80,
    'train': 3.60,
    'traffic light': 0.90,
    'fire hydrant': 0.75,
    'stop sign': 0.75,
    'parking meter': 1.25,
    'bench': 0.85,
    'chair': 0.85,
    'couch': 0.85,
    'sofa': 0.85,
    'dining table': 0.75,
    'table': 0.75,
    'desk': 0.75,
    'bed': 0.65,
    'potted plant': 0.75,
    'door': 2.05,
    'window': 1.20,
    'stairs': 1.50,
    'staircase': 1.50,
    'pole': 2.50,
    'street pole': 2.50,
    'bollard': 0.90,
    'curb': 0.18,
    'cone': 0.70,
    'traffic cone': 0.70,
    'trash can': 0.90,
    'bin': 0.90,
    'dog': 0.55,
    'cat': 0.30,
    'backpack': 0.48,
    'suitcase': 0.65,
    'handbag': 0.35,
    'umbrella': 0.90,
    'tv': 0.70,
    'refrigerator': 1.75,
    'toilet': 0.75,
    'sink': 0.85,
    'bottle': 0.25,
    'cup': 0.12,
    'cell phone': 0.15,
    'mouse': 0.05,
    'remote': 0.18,
    'book': 0.22,
    'fence': 1.20,
    'tree': 3.00,
    'wall': 2.40,
    'crosswalk': 0.40,
  };

  static double realHeightM(String label) {
    return heightsM[label.toLowerCase().trim()] ?? defaultHeightM;
  }

  /// Approximate pinhole distance (meters) from normalized bbox height.
  static double? estimateDistanceM({
    required String label,
    required double bboxHeightNorm,
    double y1Norm = 0.2,
    double y2Norm = 0.8,
    double vfovDeg = 48.0,
  }) {
    if (bboxHeightNorm < 0.015) return null;
    final vfovRad = vfovDeg.clamp(15.0, 120.0) * math.pi / 180.0;
    final focalNorm = 1.0 / (2.0 * math.tan(vfovRad / 2.0));
    var dist = (realHeightM(label) * focalNorm) / bboxHeightNorm;
    if ((y1Norm <= 0.02 || y2Norm >= 0.98) && bboxHeightNorm >= 0.75) {
      dist = math.min(dist, 1.0);
    }
    return dist.clamp(0.25, 40.0);
  }
}

