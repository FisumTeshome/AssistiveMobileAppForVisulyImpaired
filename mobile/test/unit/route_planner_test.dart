import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:guidesight/data/models/map_graph.dart';
import 'package:guidesight/data/models/navigation_models.dart';
import 'package:guidesight/domain/navigation/navigation_engine.dart';
import 'package:guidesight/domain/navigation/route_planner.dart';

LocalMapGraph _loadCampusGraph() {
  final file = File('assets/maps/campus_graph.json');
  final map = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
  return LocalMapGraph.fromJson(map);
}

void main() {
  group('RoutePlanner & NavigationEngine', () {
    late LocalMapGraph graph;
    const planner = RoutePlanner();

    setUp(() {
      graph = _loadCampusGraph();
    });

    test('computes shortest A* path from Main Gate to Main Library', () {
      final lib = graph.pois.firstWhere((p) => p.id == 'poi_main_library');
      final plan = planner.planBetweenNodes(
        graph: graph,
        startNodeId: 'n1',
        destination: lib,
      );

      expect(plan, isNotNull);
      expect(plan!.nodes.first.id, 'n1');
      expect(plan.nodes.last.id, 'n12');
      // Direct Central Promenade: n1 -> n4 -> n7 -> n12 (3 edges)
      expect(plan.nodes.map((n) => n.id).toList(), ['n1', 'n4', 'n7', 'n12']);
      expect(plan.totalDistanceM, greaterThan(140));
      expect(plan.totalDistanceM, lessThan(200));
    });

    test('penalizes steps edge when avoidSteps is enabled', () {
      final sci = graph.pois.firstWhere((p) => p.id == 'poi_science_building');

      final defaultPlan = planner.planBetweenNodes(
        graph: graph,
        startNodeId: 'n12', // Library Terrace (adjacent to n14 via steps!)
        destination: sci,
        avoidSteps: false,
      );
      final stepFreePlan = planner.planBetweenNodes(
        graph: graph,
        startNodeId: 'n12',
        destination: sci,
        avoidSteps: true,
      );

      expect(defaultPlan, isNotNull);
      expect(stepFreePlan, isNotNull);
      expect(stepFreePlan!.steps.any((s) => s.edge.steps), isFalse);
    });

    test('triggers turn announcements (30m, 10m, now), heading error >30 deg, and arrival', () {
      final cafe = graph.pois.firstWhere((p) => p.id == 'poi_student_cafe');
      final plan = planner.planBetweenNodes(
        graph: graph,
        startNodeId: 'n7',
        destination: cafe,
      )!;
      expect(plan.steps.length, greaterThanOrEqualTo(2));
      final engine = NavigationEngine(graph: graph);
      engine.startRoute(plan);

      final first = plan.steps.first;
      final t0 = DateTime(2026, 1, 1, 12, 0, 0);

      // Position ~28 m before end of first step, heading 45 deg off route bearing
      final t30 = ((first.distanceM - 28.0) / first.distanceM).clamp(0.05, 0.9);
      final lat30 = first.fromNode.lat + (first.toNode.lat - first.fromNode.lat) * t30;
      final lng30 = first.fromNode.lng + (first.toNode.lng - first.fromNode.lng) * t30;
      final u1 = engine.processGps(
        GpsSample(lat: lat30, lng: lng30, accuracyM: 4.0, timestamp: t0),
        compassHeadingDeg: (first.bearingDeg + 45.0) % 360.0,
      );
      expect(u1.spokenPrompt, contains('30'));
      expect(u1.headingCorrectionPrompt, isNotNull);
      expect(u1.headingCorrectionPrompt!.toLowerCase(), contains('left'));

      // Approach ~9 m before end of first step across two 1Hz GPS ticks (Kalman converges)
      final t10 = ((first.distanceM - 9.0) / first.distanceM).clamp(0.1, 0.98);
      final lat10 = first.fromNode.lat + (first.toNode.lat - first.fromNode.lat) * t10;
      final lng10 = first.fromNode.lng + (first.toNode.lng - first.fromNode.lng) * t10;
      var u2 = engine.processGps(
        GpsSample(
          lat: lat10,
          lng: lng10,
          accuracyM: 4.0,
          timestamp: t0.add(const Duration(seconds: 20)),
        ),
        compassHeadingDeg: first.bearingDeg,
      );
      u2 = u2.spokenPrompt != null
          ? u2
          : engine.processGps(
              GpsSample(
                lat: lat10,
                lng: lng10,
                accuracyM: 4.0,
                timestamp: t0.add(const Duration(seconds: 23)),
              ),
              compassHeadingDeg: first.bearingDeg,
            );
      expect(u2.spokenPrompt, contains('10'));
      expect(u2.spokenPrompt!.toLowerCase(), contains('turn'));

      // Right at destination node -> arrival announcement
      final destNode = graph.nodesById[cafe.nodeId]!;
      var uArrive = engine.processGps(
        GpsSample(
          lat: destNode.lat,
          lng: destNode.lng,
          accuracyM: 3.5,
          timestamp: t0.add(const Duration(seconds: 95)),
        ),
        compassHeadingDeg: plan.steps.last.bearingDeg,
      );
      if (!uArrive.arrived) {
        uArrive = engine.processGps(
          GpsSample(
            lat: destNode.lat,
            lng: destNode.lng,
            accuracyM: 3.5,
            timestamp: t0.add(const Duration(seconds: 98)),
          ),
          compassHeadingDeg: plan.steps.last.bearingDeg,
        );
      }
      expect(uArrive.arrived, isTrue);
      expect(uArrive.spokenPrompt, contains('Student Cafe'));
    });

    test('warns on poor GPS and preserves last known instruction without crashing', () {
      final lib = graph.pois.firstWhere((p) => p.id == 'poi_main_library');
      final plan = planner.planBetweenNodes(
        graph: graph,
        startNodeId: 'n1',
        destination: lib,
      )!;
      final engine = NavigationEngine(graph: graph);
      engine.startRoute(plan);

      final u = engine.processGps(
        GpsSample(
          lat: 9.0462,
          lng: 38.7635,
          accuracyM: 40.0, // Poor GPS
          timestamp: DateTime(2026, 1, 1, 12, 0, 0),
        ),
      );

      expect(u.gpsQuality, GpsQuality.poor);
      expect(u.gpsWarningPrompt, isNotNull);
      expect(u.lastKnownInstruction, isNotEmpty);
      expect(u.needsReroute, isFalse);
    });

    test('detects off-route drift and automatically reroutes', () {
      final lib = graph.pois.firstWhere((p) => p.id == 'poi_main_library');
      final plan = planner.planBetweenNodes(
        graph: graph,
        startNodeId: 'n1',
        destination: lib,
      )!;
      final engine = NavigationEngine(graph: graph);
      engine.startRoute(plan);

      final t0 = DateTime(2026, 1, 1, 12, 0, 0);
      // Place user ~110m west at n5 (well over 18m off Central Promenade) for 2 consecutive good fixes
      engine.processGps(
        GpsSample(lat: 9.04650, lng: 38.76250, accuracyM: 4.0, timestamp: t0),
      );
      final rerouted = engine.processGps(
        GpsSample(
          lat: 9.04650,
          lng: 38.76250,
          accuracyM: 4.0,
          timestamp: t0.add(const Duration(seconds: 3)),
        ),
      );

      expect(rerouted.needsReroute, isTrue);
      expect(rerouted.spokenPrompt!.toLowerCase(), contains('recalculating'));
    });
  });
}
