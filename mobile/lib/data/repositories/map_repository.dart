import 'dart:convert';

import 'package:flutter/services.dart';

import '../../core/utils/geo_math.dart';
import '../models/map_graph.dart';

class MapRepository {
  MapRepository({this.assetPath = 'assets/maps/campus_graph.json'});

  final String assetPath;
  LocalMapGraph? _cached;

  Future<LocalMapGraph> loadGraph() async {
    if (_cached != null) return _cached!;
    final raw = await rootBundle.loadString(assetPath);
    final jsonMap = jsonDecode(raw) as Map<String, dynamic>;
    _cached = LocalMapGraph.fromJson(jsonMap);
    return _cached!;
  }

  LocalMapGraph loadFromJsonString(String jsonStr) {
    final jsonMap = jsonDecode(jsonStr) as Map<String, dynamic>;
    _cached = LocalMapGraph.fromJson(jsonMap);
    return _cached!;
  }

  /// Returns POIs ordered by Haversine distance from `(lat, lng)`.
  List<({Poi poi, double distanceM})> nearbyPois(
    LocalMapGraph graph,
    double lat,
    double lng, {
    int limit = 5,
  }) {
    final scored = graph.pois
        .map((p) => (
              poi: p,
              distanceM: GeoMath.haversineMeters(lat, lng, p.lat, p.lng),
            ))
        .toList()
      ..sort((a, b) => a.distanceM.compareTo(b.distanceM));
    return scored.take(limit).toList();
  }
}

