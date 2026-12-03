/// Pure-Dart models for the GuideSight Walkable Graph JSON v1.0 format.
class GraphNode {
  const GraphNode({
    required this.id,
    required this.lat,
    required this.lng,
    this.label,
    this.tactilePaving = false,
    this.hasCrossing = false,
  });

  final String id;
  final double lat;
  final double lng;
  final String? label;
  final bool tactilePaving;
  final bool hasCrossing;

  factory GraphNode.fromJson(Map<String, dynamic> json) {
    return GraphNode(
      id: json['id'] as String,
      lat: (json['lat'] as num).toDouble(),
      lng: (json['lng'] as num).toDouble(),
      label: json['label'] as String?,
      tactilePaving: json['tactile_paving'] as bool? ?? false,
      hasCrossing: json['has_crossing'] as bool? ?? false,
    );
  }
}

class GraphEdge {
  const GraphEdge({
    required this.id,
    required this.from,
    required this.to,
    required this.lengthM,
    required this.streetName,
    this.bidirectional = true,
    this.surface = 'paved',
    this.steps = false,
    this.hazardNote,
  });

  final String id;
  final String from;
  final String to;
  final double lengthM;
  final String streetName;
  final bool bidirectional;
  final String surface;
  final bool steps;
  final String? hazardNote;

  factory GraphEdge.fromJson(Map<String, dynamic> json) {
    return GraphEdge(
      id: json['id'] as String,
      from: json['from'] as String,
      to: json['to'] as String,
      lengthM: (json['length_m'] as num).toDouble(),
      streetName: json['street_name'] as String? ?? 'Walkway',
      bidirectional: json['bidirectional'] as bool? ?? true,
      surface: json['surface'] as String? ?? 'paved',
      steps: json['steps'] as bool? ?? false,
      hazardNote: json['hazard_note'] as String?,
    );
  }
}

class Poi {
  const Poi({
    required this.id,
    required this.name,
    required this.nodeId,
    required this.lat,
    required this.lng,
    this.aliases = const [],
    this.category = 'landmark',
    this.entranceDescription = '',
  });

  final String id;
  final String name;
  final List<String> aliases;
  final String category;
  final String nodeId;
  final double lat;
  final double lng;
  final String entranceDescription;

  factory Poi.fromJson(Map<String, dynamic> json) {
    return Poi(
      id: json['id'] as String,
      name: json['name'] as String,
      aliases: (json['aliases'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
      category: json['category'] as String? ?? 'landmark',
      nodeId: json['node_id'] as String,
      lat: (json['lat'] as num).toDouble(),
      lng: (json['lng'] as num).toDouble(),
      entranceDescription: json['entrance_description'] as String? ?? '',
    );
  }
}

class LocalMapGraph {
  LocalMapGraph({
    required this.name,
    required this.description,
    required this.nodes,
    required this.edges,
    required this.pois,
  }) : nodesById = {for (final n in nodes) n.id: n} {
    final map = <String, List<({String neighborId, GraphEdge edge})>>{};
    for (final node in nodes) {
      map[node.id] = [];
    }
    for (final edge in edges) {
      map[edge.from]?.add((neighborId: edge.to, edge: edge));
      if (edge.bidirectional) {
        map[edge.to]?.add((neighborId: edge.from, edge: edge));
      }
    }
    adjacency = map;
  }

  final String name;
  final String description;
  final List<GraphNode> nodes;
  final List<GraphEdge> edges;
  final List<Poi> pois;
  final Map<String, GraphNode> nodesById;
  late final Map<String, List<({String neighborId, GraphEdge edge})>> adjacency;

  factory LocalMapGraph.fromJson(Map<String, dynamic> json) {
    return LocalMapGraph(
      name: json['name'] as String? ?? 'Local Map',
      description: json['description'] as String? ?? '',
      nodes: (json['nodes'] as List<dynamic>)
          .map((e) => GraphNode.fromJson(e as Map<String, dynamic>))
          .toList(),
      edges: (json['edges'] as List<dynamic>)
          .map((e) => GraphEdge.fromJson(e as Map<String, dynamic>))
          .toList(),
      pois: (json['pois'] as List<dynamic>)
          .map((e) => Poi.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }
}

