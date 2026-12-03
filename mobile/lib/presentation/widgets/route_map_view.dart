import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../core/constants/app_colors.dart';
import '../../data/models/map_graph.dart';
import '../../data/models/navigation_models.dart';

/// High-contrast `flutter_map` view displaying:
/// - OpenStreetMap tiles (when online, zero paid API keys)
/// - Full offline vector pedestrian graph edges
/// - Bright cyan active A* route polyline
/// - Named POI pins and directional user heading marker
class RouteMapView extends StatelessWidget {
  const RouteMapView({
    super.key,
    required this.graph,
    this.routePlan,
    this.navUpdate,
    this.enableOnlineTiles = true,
  });

  final LocalMapGraph graph;
  final RoutePlan? routePlan;
  final NavUpdate? navUpdate;
  final bool enableOnlineTiles;

  @override
  Widget build(BuildContext context) {
    final center = _resolveCenter();

    // Base walkable graph edges (visible even completely offline)
    final graphPolylines = <Polyline>[];
    for (final edge in graph.edges) {
      final a = graph.nodesById[edge.from];
      final b = graph.nodesById[edge.to];
      if (a == null || b == null) continue;
      graphPolylines.add(
        Polyline(
          points: [LatLng(a.lat, a.lng), LatLng(b.lat, b.lng)],
          strokeWidth: edge.steps ? 4.0 : 3.0,
          color: edge.steps
              ? AppColors.dangerMedium.withValues(alpha: 0.75)
              : Colors.white.withValues(alpha: 0.35),
        ),
      );
    }

    // Active A* shortest path polyline
    final routePolylines = <Polyline>[];
    if (routePlan != null && routePlan!.nodes.length >= 2) {
      routePolylines.add(
        Polyline(
          points: routePlan!.nodes
              .map((n) => LatLng(n.lat, n.lng))
              .toList(),
          strokeWidth: 7.5,
          color: AppColors.secondary,
          borderColor: Colors.black,
          borderStrokeWidth: 2.0,
        ),
      );
    }

    // POI & User markers
    final markers = <Marker>[];
    for (final poi in graph.pois) {
      final isDest = routePlan?.destination.id == poi.id;
      markers.add(
        Marker(
          point: LatLng(poi.lat, poi.lng),
          width: isDest ? 44 : 26,
          height: isDest ? 44 : 26,
          child: Semantics(
            label: isDest ? 'Destination ${poi.name}' : poi.name,
            child: Tooltip(
              message: poi.name,
              child: Icon(
                isDest ? Icons.flag_circle : Icons.place,
                color: isDest ? AppColors.primary : Colors.white70,
                size: isDest ? 40 : 22,
              ),
            ),
          ),
        ),
      );
    }

    if (navUpdate != null) {
      markers.add(
        Marker(
          point: LatLng(navUpdate!.snappedLat, navUpdate!.snappedLng),
          width: 46,
          height: 46,
          child: Transform.rotate(
            angle: navUpdate!.headingDeg * math.pi / 180.0,
            child: Container(
              decoration: BoxDecoration(
                color: AppColors.safeGreen,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.black, width: 3),
              ),
              child: const Icon(
                Icons.navigation,
                color: Colors.black,
                size: 28,
              ),
            ),
          ),
        ),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.surface,
          border: Border.all(color: AppColors.border, width: 2),
          borderRadius: BorderRadius.circular(14),
        ),
        child: FlutterMap(
          options: MapOptions(
            initialCenter: center,
            initialZoom: 17.5,
            minZoom: 15.0,
            maxZoom: 20.0,
          ),
          children: [
            if (enableOnlineTiles)
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'com.guidesight.guidesight',
                tileBuilder: (context, widget, tile) => ColorFiltered(
                  colorFilter: const ColorFilter.matrix(<double>[
                    -0.75, 0, 0, 0, 210,
                    0, -0.75, 0, 0, 215,
                    0, 0, -0.75, 0, 225,
                    0, 0, 0, 0.55, 0,
                  ]),
                  child: widget,
                ),
              ),
            PolylineLayer(polylines: [...graphPolylines, ...routePolylines]),
            MarkerLayer(markers: markers),
          ],
        ),
      ),
    );
  }

  LatLng _resolveCenter() {
    if (navUpdate != null) {
      return LatLng(navUpdate!.snappedLat, navUpdate!.snappedLng);
    }
    if (routePlan != null && routePlan!.nodes.isNotEmpty) {
      final mid = routePlan!.nodes[routePlan!.nodes.length ~/ 2];
      return LatLng(mid.lat, mid.lng);
    }
    if (graph.nodes.isNotEmpty) {
      final avgLat =
          graph.nodes.map((n) => n.lat).reduce((a, b) => a + b) / graph.nodes.length;
      final avgLng =
          graph.nodes.map((n) => n.lng).reduce((a, b) => a + b) / graph.nodes.length;
      return LatLng(avgLat, avgLng);
    }
    return const LatLng(9.0475, 38.7635);
  }
}

