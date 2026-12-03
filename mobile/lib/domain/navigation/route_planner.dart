import '../../core/utils/geo_math.dart';
import '../../data/models/map_graph.dart';
import '../../data/models/navigation_models.dart';

/// Pure-Dart A* shortest-path route planner on [LocalMapGraph].
class RoutePlanner {
  const RoutePlanner({
    this.walkingSpeedMps = 1.1,
    this.stepsPenaltyFactor = 2.5,
  });

  /// Cautious assistive walking speed (~1.1 m/s ≈ 4.0 km/h).
  final double walkingSpeedMps;

  /// Cost multiplier applied to stair edges when `avoidSteps` is enabled.
  final double stepsPenaltyFactor;

  /// Finds the nearest graph node to an arbitrary `(lat, lng)`.
  GraphNode? nearestNode(LocalMapGraph graph, double lat, double lng) {
    if (graph.nodes.isEmpty) return null;
    GraphNode? best;
    var bestDist = double.infinity;
    for (final node in graph.nodes) {
      final d = GeoMath.haversineMeters(lat, lng, node.lat, node.lng);
      if (d < bestDist) {
        bestDist = d;
        best = node;
      }
    }
    return best;
  }

  /// Computes shortest path using A* from `(startLat, startLng)` to [destination].
  RoutePlan? planRoute({
    required LocalMapGraph graph,
    required double startLat,
    required double startLng,
    required Poi destination,
    bool avoidSteps = false,
  }) {
    final startNode = nearestNode(graph, startLat, startLng);
    final goalNode = graph.nodesById[destination.nodeId];
    if (startNode == null || goalNode == null) return null;
    return planBetweenNodes(
      graph: graph,
      startNodeId: startNode.id,
      destination: destination,
      avoidSteps: avoidSteps,
    );
  }

  /// Computes shortest path using A* between explicit node IDs.
  RoutePlan? planBetweenNodes({
    required LocalMapGraph graph,
    required String startNodeId,
    required Poi destination,
    bool avoidSteps = false,
  }) {
    final startNode = graph.nodesById[startNodeId];
    final goalNode = graph.nodesById[destination.nodeId];
    if (startNode == null || goalNode == null) return null;

    if (startNode.id == goalNode.id) {
      return RoutePlan(
        destination: destination,
        nodes: [startNode],
        steps: const [],
        totalDistanceM: 0.0,
        estimatedDuration: Duration.zero,
      );
    }

    final openSet = <String>{startNode.id};
    final cameFrom = <String, ({String prevId, GraphEdge edge})>{};
    final gScore = <String, double>{startNode.id: 0.0};
    final fScore = <String, double>{
      startNode.id: GeoMath.haversineMeters(
        startNode.lat,
        startNode.lng,
        goalNode.lat,
        goalNode.lng,
      ),
    };

    while (openSet.isNotEmpty) {
      String currentId = openSet.first;
      var lowestF = fScore[currentId] ?? double.infinity;
      for (final id in openSet) {
        final f = fScore[id] ?? double.infinity;
        if (f < lowestF) {
          lowestF = f;
          currentId = id;
        }
      }

      if (currentId == goalNode.id) {
        return _reconstructPlan(graph, startNode, goalNode, destination, cameFrom);
      }

      openSet.remove(currentId);
      final currentG = gScore[currentId] ?? double.infinity;

      for (final adj in graph.adjacency[currentId] ?? const []) {
        final edgeCost = (avoidSteps && adj.edge.steps)
            ? adj.edge.lengthM * stepsPenaltyFactor
            : adj.edge.lengthM;
        final tentativeG = currentG + edgeCost;
        if (tentativeG < (gScore[adj.neighborId] ?? double.infinity)) {
          cameFrom[adj.neighborId] = (prevId: currentId, edge: adj.edge);
          gScore[adj.neighborId] = tentativeG;
          final neighborNode = graph.nodesById[adj.neighborId]!;
          final h = GeoMath.haversineMeters(
            neighborNode.lat,
            neighborNode.lng,
            goalNode.lat,
            goalNode.lng,
          );
          fScore[adj.neighborId] = tentativeG + h;
          openSet.add(adj.neighborId);
        }
      }
    }

    return null; // Unreachable
  }

  RoutePlan _reconstructPlan(
    LocalMapGraph graph,
    GraphNode startNode,
    GraphNode goalNode,
    Poi destination,
    Map<String, ({String prevId, GraphEdge edge})> cameFrom,
  ) {
    final reversedNodes = <GraphNode>[goalNode];
    final reversedEdges = <GraphEdge>[];
    var cursor = goalNode.id;

    while (cursor != startNode.id) {
      final link = cameFrom[cursor]!;
      reversedEdges.add(link.edge);
      cursor = link.prevId;
      reversedNodes.add(graph.nodesById[cursor]!);
    }

    final nodes = reversedNodes.reversed.toList();
    final edges = reversedEdges.reversed.toList();

    final steps = <RouteStep>[];
    var cumulativeM = 0.0;
    double? prevBearing;

    for (var i = 0; i < edges.length; i++) {
      final from = nodes[i];
      final to = nodes[i + 1];
      final edge = edges[i];
      final bearing = GeoMath.bearingDegrees(from.lat, from.lng, to.lat, to.lng);

      final maneuver = prevBearing == null
          ? ManeuverType.start
          : classifyTurn(GeoMath.signedAngleDeltaDeg(prevBearing, bearing));

      steps.add(RouteStep(
        index: i,
        fromNode: from,
        toNode: to,
        edge: edge,
        bearingDeg: bearing,
        maneuver: maneuver,
        distanceM: edge.lengthM,
        cumulativeStartM: cumulativeM,
      ));

      cumulativeM += edge.lengthM;
      prevBearing = bearing;
    }

    final etaSeconds = (cumulativeM / walkingSpeedMps).round();
    return RoutePlan(
      destination: destination,
      nodes: nodes,
      steps: steps,
      totalDistanceM: double.parse(cumulativeM.toStringAsFixed(2)),
      estimatedDuration: Duration(seconds: etaSeconds),
    );
  }

  static ManeuverType classifyTurn(double signedDeltaDeg) {
    final absDeg = signedDeltaDeg.abs();
    if (absDeg < 22.0) return ManeuverType.straight;
    if (absDeg > 150.0) return ManeuverType.uTurn;
    if (signedDeltaDeg > 0) {
      if (absDeg < 55.0) return ManeuverType.slightRight;
      if (absDeg < 125.0) return ManeuverType.turnRight;
      return ManeuverType.sharpRight;
    } else {
      if (absDeg < 55.0) return ManeuverType.slightLeft;
      if (absDeg < 125.0) return ManeuverType.turnLeft;
      return ManeuverType.sharpLeft;
    }
  }
}

