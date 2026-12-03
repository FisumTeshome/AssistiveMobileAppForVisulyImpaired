import 'map_graph.dart';

/// GPS sensor measurement before smoothing.
class GpsSample {
  const GpsSample({
    required this.lat,
    required this.lng,
    required this.accuracyM,
    required this.timestamp,
    this.speedMps = 0.0,
    this.courseDeg,
  });

  final double lat;
  final double lng;
  final double accuracyM;
  final DateTime timestamp;
  final double speedMps;
  final double? courseDeg;
}

enum ManeuverType {
  start,
  straight,
  slightLeft,
  turnLeft,
  sharpLeft,
  slightRight,
  turnRight,
  sharpRight,
  uTurn,
  arrive,
}

class RouteStep {
  const RouteStep({
    required this.index,
    required this.fromNode,
    required this.toNode,
    required this.edge,
    required this.bearingDeg,
    required this.maneuver,
    required this.distanceM,
    required this.cumulativeStartM,
  });

  final int index;
  final GraphNode fromNode;
  final GraphNode toNode;
  final GraphEdge edge;
  final double bearingDeg;
  final ManeuverType maneuver;
  final double distanceM;
  final double cumulativeStartM;

  double get cumulativeEndM => cumulativeStartM + distanceM;
}

class RoutePlan {
  const RoutePlan({
    required this.destination,
    required this.nodes,
    required this.steps,
    required this.totalDistanceM,
    required this.estimatedDuration,
  });

  final Poi destination;
  final List<GraphNode> nodes;
  final List<RouteStep> steps;
  final double totalDistanceM;
  final Duration estimatedDuration;
}

enum GpsQuality { good, degraded, poor }

class NavUpdate {
  const NavUpdate({
    required this.snappedLat,
    required this.snappedLng,
    required this.headingDeg,
    required this.routeBearingDeg,
    required this.headingErrorDeg,
    required this.distanceRemainingM,
    required this.distanceToNextTurnM,
    required this.currentStepIndex,
    required this.currentStreetName,
    required this.nextManeuver,
    required this.gpsQuality,
    required this.offRouteDistanceM,
    required this.needsReroute,
    required this.arrived,
    this.spokenPrompt,
    this.headingCorrectionPrompt,
    this.gpsWarningPrompt,
    this.lastKnownInstruction = '',
  });

  final double snappedLat;
  final double snappedLng;
  final double headingDeg;
  final double routeBearingDeg;
  final double headingErrorDeg;
  final double distanceRemainingM;
  final double distanceToNextTurnM;
  final int currentStepIndex;
  final String currentStreetName;
  final ManeuverType nextManeuver;
  final GpsQuality gpsQuality;
  final double offRouteDistanceM;
  final bool needsReroute;
  final bool arrived;
  final String? spokenPrompt;
  final String? headingCorrectionPrompt;
  final String? gpsWarningPrompt;
  final String lastKnownInstruction;
}

