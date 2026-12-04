# GuideSight Local Map Data Format

## 1. Repository Inspection Result (Phase 0)

A full scan of the repository found **no pre-existing local map data** (no `.geojson`, `.osm`, `.osm.pbf`, graph JSON, vector/raster tiles, or POI lists).

To enable fully offline shortest-path routing, spoken POI search, and reproducible demos without paid APIs, GuideSight defines a lightweight **Walkable Graph JSON v1.0** format and provides:
1. A realistic sample pedestrian map graph: [`data/maps/campus_graph.json`](../data/maps/campus_graph.json) (also bundled into the Flutter app at `mobile/assets/maps/campus_graph.json`).
2. A zero-dependency Python converter script: [`scripts/osm_to_graph.py`](../scripts/osm_to_graph.py) that converts standard OpenStreetMap `.osm` XML exports into the GuideSight Graph JSON format.

---

## 2. Walkable Graph JSON v1.0 Schema

```json
{
  "schema_version": "1.0",
  "name": "GuideSight Sample Campus Map",
  "description": "Pedestrian walkway graph for offline routing and demo replay",
  "bounds": {
    "min_lat": 9.0458,
    "max_lat": 9.0492,
    "min_lng": 38.7615,
    "max_lng": 38.7658
  },
  "nodes": [
    {
      "id": "n1",
      "lat": 9.0462,
      "lng": 38.7632,
      "label": "Main Gate Plaza",
      "tactile_paving": true,
      "has_crossing": true
    }
  ],
  "edges": [
    {
      "id": "e1",
      "from": "n1",
      "to": "n2",
      "length_m": 44.5,
      "street_name": "Main Gate Walkway",
      "bidirectional": true,
      "surface": "paved",
      "steps": false,
      "hazard_note": null
    }
  ],
  "pois": [
    {
      "id": "poi_main_library",
      "name": "Main Library",
      "aliases": ["Library", "Central Library", "Study Hall"],
      "category": "education",
      "node_id": "n7",
      "lat": 9.04755,
      "lng": 38.76395,
      "entrance_description": "Automatic glass doors facing south with ramp on the right"
    }
  ]
}
```

### Field Reference
- **`nodes[]`**:
  - `id` (`string`, required): Unique node identifier.
  - `lat`, `lng` (`double`, required): WGS-84 coordinates.
  - `label` (`string`, optional): Human-readable intersection/landmark name spoken on `"where am I"`.
  - `tactile_paving` (`bool`, optional): Indicates tactile guide strip presence.
  - `has_crossing` (`bool`, optional): Indicates pedestrian crossing / curb cut.
- **`edges[]`**:
  - `id` (`string`, required): Unique edge identifier.
  - `from`, `to` (`string`, required): Endpoint node IDs.
  - `length_m` (`double`, required): Haversine ground distance in meters.
  - `street_name` (`string`, required): Spoken walkway/street name for turn prompts.
  - `bidirectional` (`bool`, default `true`): Whether pedestrians can traverse `to -> from`.
  - `surface` (`string`, optional): `paved`, `gravel`, `cobblestone`, `indoor`.
  - `steps` (`bool`, default `false`): Flags stairways so routing can announce or optionally penalize them.
  - `hazard_note` (`string | null`, optional): Contextual note (e.g., `"Narrow walkway near parked cars"`).
- **`pois[]`**:
  - `id` (`string`, required): Unique POI identifier.
  - `name` (`string`, required): Primary spoken name.
  - `aliases` (`string[]`, optional): Alternative spoken names matched by the fuzzy matcher.
  - `category` (`string`, optional): `education`, `food`, `health`, `transit`, `gate`, `service`, `park`.
  - `node_id` (`string`, required): Graph node ID representing the walkable entrance.
  - `lat`, `lng` (`double`, required): Exact POI coordinates for map pin rendering.
  - `entrance_description` (`string`, optional): Spoken upon arrival.

---

## 3. Sample Map Contents (`data/maps/campus_graph.json`)

The bundled sample graph models a ~400 m × 400 m university campus pedestrian network (centered at `9.0475, 38.7635`, Addis Ababa University 6 Kilo area) with:
- **24 walkable intersection/waypoint nodes**
- **35 bidirectional walkway edges** (including alternate routes and a flagged `steps: true` shortcut)
- **17 named POIs**, intentionally including similar names (`Science Building` vs. `Social Science Building`, `Main Gate` vs. `North Gate`, `Main Library` vs. `Law Library`, `South Bus Stop` vs. `North Bus Stop`) to exercise voice disambiguation (`"Did you mean Science Building or Social Science Building?"`).

---

## 4. Converting Real OpenStreetMap Data

Export any walkable area from [openstreetmap.org/export](https://www.openstreetmap.org/export) or Overpass API as `.osm` XML, then run:

```bash
python3 scripts/osm_to_graph.py \
  --input area.osm \
  --output data/maps/custom_graph.json \
  --name "My Neighborhood Map"
```

### What `scripts/osm_to_graph.py` Does
1. Parses `<node>` and `<way>` elements using Python's standard `xml.etree.ElementTree` (no native GIS libraries required).
2. Filters walkable ways (`highway` in `footway`, `pedestrian`, `path`, `sidewalk`, `living_street`, `residential`, `service`, `steps`, `unclassified`, `cycleway`, `track`, `corridor`) excluding `access=private` / `foot=no`.
3. Builds graph edges with exact Haversine `length_m`, preserving `name`, `surface`, and `steps` metadata, and keeps the largest connected component (or all components if `--keep-disconnected` is passed).
4. Extracts named POIs from nodes/ways tagged with `amenity`, `shop`, `building`, `tourism`, `leisure`, `office`, or `highway=bus_stop`, snapping each POI to its nearest walkable graph node within `--max-poi-snap-m` (default `80 m`).

---

## 5. Map Tiles (Visual Layer)

- Navigation and routing run **100% offline** on the local Walkable Graph JSON — no paid APIs or Google Maps SDK.
- The visual map layer for sighted helpers and demos uses `flutter_map` + `latlong2` with OpenStreetMap raster tiles when online, plus a clean high-contrast vector graph & route overlay that renders clearly even completely offline with zero tiles loaded.
