import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:guidesight/data/models/detection.dart';
import 'package:guidesight/data/models/map_graph.dart';
import 'package:guidesight/domain/detection/dead_reckoning_tracker.dart';
import 'package:guidesight/domain/detection/gap_finder.dart';
import 'package:guidesight/domain/detection/hazard_engine.dart';
import 'package:guidesight/domain/navigation/route_planner.dart';
import 'package:guidesight/domain/voice/fuzzy_matcher.dart';
import 'package:image/image.dart' as img;

/// Runs real micro-benchmarks of the GuideSight Dart pipeline for /docs/EVALUATION.md.
void main() {
  final graphJson =
      jsonDecode(File('assets/maps/campus_graph.json').readAsStringSync())
          as Map<String, dynamic>;
  final graph = LocalMapGraph.fromJson(graphJson);

  // 1. JPEG 640x480 q=70 encode latency
  final sampleImg = img.Image(width: 640, height: 480);
  for (var y = 0; y < 480; y += 2) {
    for (var x = 0; x < 640; x += 2) {
      sampleImg.setPixelRgb(x, y, (x * 255) ~/ 640, (y * 255) ~/ 480, 120);
    }
  }
  const encodeRuns = 25;
  final swEncode = Stopwatch()..start();
  var lastSize = 0;
  for (var i = 0; i < encodeRuns; i++) {
    final bytes = Uint8List.fromList(img.encodeJpg(sampleImg, quality: 70));
    lastSize = bytes.length;
  }
  swEncode.stop();
  final encodeMs = swEncode.elapsedMicroseconds / 1000.0 / encodeRuns;

  // 2. DeadReckoning + GapFinder + HazardEngine per-frame processing
  final tracker = DeadReckoningTracker();
  const gapFinder = ClearPathGapFinder();
  final hazardEngine = HazardEngine();
  final baseTime = DateTime(2026, 1, 1, 12, 0, 0);
  final sampleDets = const [
    Detection(
      label: 'chair',
      confidence: 0.91,
      bbox: BoundingBox(x1: 0.35, y1: 0.45, x2: 0.58, y2: 0.85),
      distanceM: 1.5,
      direction: DetectionDirection.center,
      angleDeg: -2.0,
    ),
    Detection(
      label: 'table',
      confidence: 0.88,
      bbox: BoundingBox(x1: 0.05, y1: 0.42, x2: 0.28, y2: 0.82),
      distanceM: 2.3,
      direction: DetectionDirection.left,
      angleDeg: -19.0,
    ),
    Detection(
      label: 'pole',
      confidence: 0.85,
      bbox: BoundingBox(x1: 0.78, y1: 0.12, x2: 0.87, y2: 0.90),
      distanceM: 2.5,
      direction: DetectionDirection.right,
      angleDeg: 20.0,
    ),
  ];

  const logicRuns = 1000;
  final swLogic = Stopwatch()..start();
  for (var i = 0; i < logicRuns; i++) {
    final now = baseTime.add(Duration(milliseconds: i * 250));
    tracker.applyStep(now: now);
    final tracks = tracker.updateWithDetections(sampleDets, now: now);
    final gap = gapFinder.computeGuidance(tracks, routeHeadingErrorDeg: 5.0);
    hazardEngine.evaluate(tracks, now: now, gapGuidance: gap);
  }
  swLogic.stop();
  final logicMs = swLogic.elapsedMicroseconds / 1000.0 / logicRuns;

  // 3. A* RoutePlanner latency
  const planner = RoutePlanner();
  final dest = graph.pois.firstWhere((p) => p.id == 'poi_north_bus_stop');
  const routeRuns = 500;
  final swRoute = Stopwatch()..start();
  for (var i = 0; i < routeRuns; i++) {
    planner.planBetweenNodes(graph: graph, startNodeId: 'n1', destination: dest);
  }
  swRoute.stop();
  final routeMs = swRoute.elapsedMicroseconds / 1000.0 / routeRuns;

  // 4. DestinationFuzzyMatcher latency
  const matcher = DestinationFuzzyMatcher();
  const fuzzyRuns = 500;
  final swFuzzy = Stopwatch()..start();
  for (var i = 0; i < fuzzyRuns; i++) {
    matcher.match('take me to the studnt caffe please', graph.pois);
  }
  swFuzzy.stop();
  final fuzzyMs = swFuzzy.elapsedMicroseconds / 1000.0 / fuzzyRuns;

  stdout.writeln(
    'JPEG 640x480 q=70 encode: ${encodeMs.toStringAsFixed(2)} ms (${(lastSize / 1024).toStringAsFixed(1)} KiB)',
  );
  stdout.writeln(
    'Tracker + GapFinder + HazardEngine: ${logicMs.toStringAsFixed(3)} ms/frame',
  );
  stdout.writeln('A* RoutePlanner (24 nodes, 35 edges): ${routeMs.toStringAsFixed(3)} ms');
  stdout.writeln('FuzzyMatcher (17 POIs): ${fuzzyMs.toStringAsFixed(3)} ms');
}

