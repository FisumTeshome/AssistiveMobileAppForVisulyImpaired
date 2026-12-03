import '../../core/utils/geo_math.dart';
import '../../data/models/map_graph.dart';
import '../../data/models/navigation_models.dart';

class MapMatchResult {
  const MapMatchResult({
    required this.snappedLat,
    required this.snappedLng,
    required this.stepIndex,
    required this.progressAlongStepT,
    required this.lateralOffsetM,
    required this.distanceRemainingOnRouteM,
    required this.distanceToStepEndM,
    required this.streetName,
    required this.routeBearingDeg,
  });

  final double snappedLat;
  final double snappedLng;
  final int stepIndex;
  final double progressAlongStepT;
  final double lateralOffsetM;
  final double distanceRemainingOnRouteM;
  final double distanceToStepEndM;
  final String streetName;
  final double routeBearingDeg;
}

/// Snaps a smoothed GPS coordinate onto the active [RoutePlan] or nearest graph edge.
class MapMatcher {
  const MapMatcher({this.continuityBonusM = 4.0});

  /// Slight preference for staying on the current/next step to avoid flip-flopping at junctions.
  final double continuityBonusM;

  MapMatchResult snapToRoute({
    required RoutePlan plan,
    required double lat,
    required double lng,
    required int previousStepIndex,
  }) {
    if (plan.steps.isEmpty) {
      final dest = plan.destination;
      final dist = GeoMath.haversineMeters(lat, lng, dest.lat, dest.lng);
      return MapMatchResult(
        snappedLat: dest.lat,
        snappedLng: dest.lng,
        stepIndex: 0,
        progressAlongStepT: 1.0,
        lateralOffsetM: dist,
        distanceRemainingOnRouteM: dist,
        distanceToStepEndM: dist,
        streetName: dest.name,
        routeBearingDeg: GeoMath.bearingDegrees(lat, lng, dest.lat, dest.lng),
      );
    }

    var bestStepIdx = previousStepIndex.clamp(0, plan.steps.length - 1);
    var bestScore = double.infinity;
    var bestProj = GeoMath.projectPointToSegment(
      lat: lat,
      lng: lng,
      aLat: plan.steps[bestStepIdx].fromNode.lat,
      aLng: plan.steps[bestStepIdx].fromNode.lng,
      bLat: plan.steps[bestStepIdx].toNode.lat,
      bLng: plan.steps[bestStepIdx].toNode.lng,
    );

    for (var i = 0; i < plan.steps.length; i++) {
      final step = plan.steps[i];
      final proj = GeoMath.projectPointToSegment(
        lat: lat,
        lng: lng,
        aLat: step.fromNode.lat,
        aLng: step.fromNode.lng,
        bLat: step.toNode.lat,
        bLng: step.toNode.lng,
      );
      var score = proj.distanceM;
      if (i == previousStepIndex || i == previousStepIndex + 1) {
        score -= continuityBonusM;
      }
      if (score < bestScore) {
        bestScore = score;
        bestStepIdx = i;
        bestProj = proj;
      }
    }

    final matchedStep = plan.steps[bestStepIdx];
    final distToStepEnd = matchedStep.distanceM * (1.0 - bestProj.t);
    final trailingStepsDist =
        plan.totalDistanceM - matchedStep.cumulativeEndM;
    final remaining = (distToStepEnd + trailingStepsDist).clamp(0.0, double.infinity);

    return MapMatchResult(
      snappedLat: bestProj.lat,
      snappedLng: bestProj.lng,
      stepIndex: bestStepIdx,
      progressAlongStepT: bestProj.t,
      lateralOffsetM: bestProj.distanceM,
      distanceRemainingOnRouteM: remaining,
      distanceToStepEndM: distToStepEnd,
      streetName: matchedStep.edge.streetName,
      routeBearingDeg: matchedStep.bearingDeg,
    );
  }

  /// Finds the nearest edge in the entire local graph (used for "where am I").
  ({GraphEdge edge, GraphNode nearestNode, double distanceM})?
      describeNearestLocation(LocalMapGraph graph, double lat, double lng) {
    if (graph.edges.isEmpty) return null;
    GraphEdge? bestEdge;
    GraphNode? bestNode;
    var bestDist = double.infinity;

    for (final edge in graph.edges) {
      final a = graph.nodesById[edge.from];
      final b = graph.nodesById[edge.to];
      if (a == null || b == null) continue;
      final proj = GeoMath.projectPointToSegment(
        lat: lat,
        lng: lng,
        aLat: a.lat,
        aLng: a.lng,
        bLat: b.lat,
        bLng: b.lng,
      );
      if (proj.distanceM < bestDist) {
        bestDist = proj.distanceM;
        bestEdge = edge;
        bestNode = proj.t < 0.5 ? a : b;
      }
    }

    if (bestEdge == null || bestNode == null) return null;
    return (edge: bestEdge, nearestNode: bestNode, distanceM: bestDist);
  }
}

