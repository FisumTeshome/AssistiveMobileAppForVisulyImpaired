/// Detection data models matching GuideSight Backend API Contract v1.1.
class BoundingBox {
  const BoundingBox({
    required this.x1,
    required this.y1,
    required this.x2,
    required this.y2,
  });

  /// Normalized coordinates in `[0.0, 1.0]`.
  final double x1;
  final double y1;
  final double x2;
  final double y2;

  double get width => (x2 - x1).clamp(0.0, 1.0);
  double get height => (y2 - y1).clamp(0.0, 1.0);
  double get area => width * height;
  double get centerX => ((x1 + x2) * 0.5).clamp(0.0, 1.0);
  double get centerY => ((y1 + y2) * 0.5).clamp(0.0, 1.0);

  factory BoundingBox.fromList(List<dynamic> coords) {
    return BoundingBox(
      x1: (coords[0] as num).toDouble().clamp(0.0, 1.0),
      y1: (coords[1] as num).toDouble().clamp(0.0, 1.0),
      x2: (coords[2] as num).toDouble().clamp(0.0, 1.0),
      y2: (coords[3] as num).toDouble().clamp(0.0, 1.0),
    );
  }
}

enum DetectionDirection { left, center, right }

class Detection {
  const Detection({
    required this.label,
    required this.confidence,
    required this.bbox,
    required this.distanceM,
    required this.direction,
    required this.angleDeg,
  });

  final String label;
  final double confidence;
  final BoundingBox bbox;
  final double? distanceM;
  final DetectionDirection direction;
  final double angleDeg;

  factory Detection.fromJson(Map<String, dynamic> json) {
    final dirRaw = (json['direction'] as String? ?? 'center').toLowerCase();
    final dir = switch (dirRaw) {
      'left' => DetectionDirection.left,
      'right' => DetectionDirection.right,
      _ => DetectionDirection.center,
    };
    return Detection(
      label: (json['label'] as String? ?? json['name'] as String? ?? 'obstacle')
          .toLowerCase(),
      confidence: (json['confidence'] as num).toDouble(),
      bbox: BoundingBox.fromList(json['bbox'] as List<dynamic>),
      distanceM: (json['distance_m'] as num?)?.toDouble(),
      direction: dir,
      angleDeg: (json['angle_deg'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

enum DetectionSource { remoteBackend, onDeviceTflite, closeFrameHeuristic, demo }

class DetectionResponse {
  const DetectionResponse({
    required this.frameId,
    required this.inferenceMs,
    required this.imageW,
    required this.imageH,
    required this.detections,
    required this.receivedAt,
    this.roundTripMs = 0,
    this.source = DetectionSource.remoteBackend,
    this.lowTextureBlocked = false,
  });

  final String frameId;
  final double inferenceMs;
  final int imageW;
  final int imageH;
  final List<Detection> detections;
  final DateTime receivedAt;
  final double roundTripMs;
  final DetectionSource source;
  final bool lowTextureBlocked;

  factory DetectionResponse.fromJson(
    Map<String, dynamic> json, {
    required double roundTripMs,
    DateTime? receivedAt,
  }) {
    final detsRaw = json['detections'] as List<dynamic>? ?? const [];
    return DetectionResponse(
      frameId: (json['frame_id'] ?? '').toString(),
      inferenceMs: (json['inference_ms'] as num?)?.toDouble() ?? 0.0,
      imageW: (json['image_w'] as num?)?.toInt() ?? 640,
      imageH: (json['image_h'] as num?)?.toInt() ?? 480,
      detections: detsRaw
          .map((e) => Detection.fromJson(e as Map<String, dynamic>))
          .toList(),
      receivedAt: receivedAt ?? DateTime.now(),
      roundTripMs: roundTripMs,
      source: DetectionSource.remoteBackend,
    );
  }
}

