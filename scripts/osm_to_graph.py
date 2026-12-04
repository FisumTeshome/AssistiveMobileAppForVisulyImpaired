#!/usr/bin/env python3
"""Convert an OpenStreetMap (.osm XML) export into GuideSight Graph JSON v1.0.

Usage:
    python3 scripts/osm_to_graph.py \
        --input area.osm \
        --output data/maps/custom_graph.json \
        --name "Neighborhood Walkable Map"

Uses only the Python 3 standard library (no GDAL/osmnx required).
"""

from __future__ import annotations

import argparse
import json
import math
import xml.etree.ElementTree as ET
from collections import defaultdict, deque
from pathlib import Path
from typing import Any

WALKABLE_HIGHWAYS = {
    "footway",
    "pedestrian",
    "path",
    "sidewalk",
    "living_street",
    "residential",
    "service",
    "steps",
    "unclassified",
    "cycleway",
    "track",
    "corridor",
    "tertiary",
    "secondary",
}

POI_TAG_CATEGORIES = {
    "amenity": {
        "library": "education",
        "university": "education",
        "school": "education",
        "college": "education",
        "cafe": "food",
        "restaurant": "food",
        "fast_food": "food",
        "hospital": "health",
        "clinic": "health",
        "pharmacy": "health",
        "doctors": "health",
        "bank": "service",
        "atm": "service",
        "post_office": "service",
        "bus_station": "transit",
        "toilets": "service",
    },
    "shop": {"default": "shop"},
    "building": {"default": "building"},
    "tourism": {"default": "landmark"},
    "leisure": {"default": "park"},
    "office": {"default": "office"},
    "highway": {"bus_stop": "transit"},
    "barrier": {"gate": "gate", "entrance": "gate"},
    "entrance": {"default": "gate"},
}


def haversine_m(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    """Compute great-circle distance in meters between two WGS-84 coordinates."""
    r = 6371000.0
    phi1 = math.radians(lat1)
    phi2 = math.radians(lat2)
    dphi = math.radians(lat2 - lat1)
    dlambda = math.radians(lng2 - lng1)
    a = (
        math.sin(dphi / 2.0) ** 2
        + math.cos(phi1) * math.cos(phi2) * math.sin(dlambda / 2.0) ** 2
    )
    return 2.0 * r * math.atan2(math.sqrt(a), math.sqrt(1.0 - a))


def _infer_poi_category(tags: dict[str, str]) -> str | None:
    if "name" not in tags or not tags["name"].strip():
        return None
    for key, mapping in POI_TAG_CATEGORIES.items():
        val = tags.get(key)
        if not val:
            continue
        if val in mapping:
            return mapping[val]
        if "default" in mapping:
            return mapping["default"]
    return None


def _largest_component(node_ids: set[str], edges: list[dict[str, Any]]) -> set[str]:
    adj: dict[str, set[str]] = defaultdict(set)
    for edge in edges:
        adj[edge["from"]].add(edge["to"])
        adj[edge["to"]].add(edge["from"])

    visited: set[str] = set()
    best: set[str] = set()
    for start in node_ids:
        if start in visited:
            continue
        comp: set[str] = set()
        queue: deque[str] = deque([start])
        visited.add(start)
        while queue:
            cur = queue.popleft()
            comp.add(cur)
            for nxt in adj[cur]:
                if nxt not in visited:
                    visited.add(nxt)
                    queue.append(nxt)
        if len(comp) > len(best):
            best = comp
    return best


def convert_osm_to_graph(
    osm_path: Path,
    map_name: str = "GuideSight Converted OSM Map",
    description: str = "Converted from OpenStreetMap XML export",
    max_poi_snap_m: float = 80.0,
    keep_disconnected: bool = False,
) -> dict[str, Any]:
    tree = ET.parse(osm_path)
    root = tree.getroot()

    raw_nodes: dict[str, tuple[float, float, dict[str, str]]] = {}
    for elem in root.findall("node"):
        nid = elem.attrib["id"]
        lat = float(elem.attrib["lat"])
        lng = float(elem.attrib["lon"])
        tags = {t.attrib["k"]: t.attrib["v"] for t in elem.findall("tag")}
        raw_nodes[nid] = (lat, lng, tags)

    used_node_ids: set[str] = set()
    edges: list[dict[str, Any]] = []
    raw_pois: list[dict[str, Any]] = []

    edge_counter = 1
    for way in root.findall("way"):
        tags = {t.attrib["k"]: t.attrib["v"] for t in way.findall("tag")}
        nd_refs = [nd.attrib["ref"] for nd in way.findall("nd") if nd.attrib["ref"] in raw_nodes]

        # Extract polygon/building POIs
        poi_category = _infer_poi_category(tags)
        if poi_category and nd_refs and "highway" not in tags:
            avg_lat = sum(raw_nodes[r][0] for r in nd_refs) / len(nd_refs)
            avg_lng = sum(raw_nodes[r][1] for r in nd_refs) / len(nd_refs)
            aliases = [a.strip() for a in tags.get("alt_name", "").split(";") if a.strip()]
            raw_pois.append(
                {
                    "id": f"poi_way_{way.attrib['id']}",
                    "name": tags["name"].strip(),
                    "aliases": aliases,
                    "category": poi_category,
                    "lat": round(avg_lat, 7),
                    "lng": round(avg_lng, 7),
                    "entrance_description": tags.get("description") or tags.get("wheelchair:description") or "",
                }
            )

        highway = tags.get("highway")
        if highway not in WALKABLE_HIGHWAYS:
            continue
        if tags.get("foot") == "no" or tags.get("access") == "private":
            continue
        if len(nd_refs) < 2:
            continue

        street_name = tags.get("name") or (
            "Steps" if highway == "steps" else f"{highway.replace('_', ' ').title()}"
        )
        is_steps = highway == "steps"
        surface = tags.get("surface", "paved")
        hazard_note = "Stairs ahead; use handrail." if is_steps else tags.get("note")

        for a, b in zip(nd_refs[:-1], nd_refs[1:]):
            if a == b:
                continue
            lat1, lng1, _ = raw_nodes[a]
            lat2, lng2, _ = raw_nodes[b]
            dist = round(haversine_m(lat1, lng1, lat2, lng2), 2)
            if dist <= 0.1:
                continue
            used_node_ids.add(a)
            used_node_ids.add(b)
            edges.append(
                {
                    "id": f"e{edge_counter}",
                    "from": f"n{a}",
                    "to": f"n{b}",
                    "length_m": dist,
                    "street_name": street_name,
                    "bidirectional": True,
                    "surface": surface,
                    "steps": is_steps,
                    "hazard_note": hazard_note,
                }
            )
            edge_counter += 1

    # Extract node POIs
    for nid, (lat, lng, tags) in raw_nodes.items():
        poi_category = _infer_poi_category(tags)
        if poi_category:
            aliases = [a.strip() for a in tags.get("alt_name", "").split(";") if a.strip()]
            raw_pois.append(
                {
                    "id": f"poi_node_{nid}",
                    "name": tags["name"].strip(),
                    "aliases": aliases,
                    "category": poi_category,
                    "lat": round(lat, 7),
                    "lng": round(lng, 7),
                    "entrance_description": tags.get("description") or "",
                }
            )

    prefixed_used = {f"n{nid}" for nid in used_node_ids}
    if not keep_disconnected and prefixed_used:
        keep_ids = _largest_component(prefixed_used, edges)
        edges = [e for e in edges if e["from"] in keep_ids and e["to"] in keep_ids]
        prefixed_used = keep_ids

    nodes: list[dict[str, Any]] = []
    for prefixed in sorted(prefixed_used):
        orig_id = prefixed[1:]
        lat, lng, tags = raw_nodes[orig_id]
        nodes.append(
            {
                "id": prefixed,
                "lat": round(lat, 7),
                "lng": round(lng, 7),
                "label": tags.get("name") or tags.get("crossing") or None,
                "tactile_paving": tags.get("tactile_paving") == "yes",
                "has_crossing": tags.get("highway") == "crossing" or "crossing" in tags,
            }
        )

    # Snap POIs to nearest walkable node
    snapped_pois: list[dict[str, Any]] = []
    seen_names: set[str] = set()
    for poi in raw_pois:
        norm_name = poi["name"].lower()
        if norm_name in seen_names or not nodes:
            continue
        nearest_node = None
        nearest_dist = float("inf")
        for node in nodes:
            d = haversine_m(poi["lat"], poi["lng"], node["lat"], node["lng"])
            if d < nearest_dist:
                nearest_dist = d
                nearest_node = node
        if nearest_node is not None and nearest_dist <= max_poi_snap_m:
            seen_names.add(norm_name)
            snapped_pois.append({**poi, "node_id": nearest_node["id"]})

    lats = [n["lat"] for n in nodes] or [0.0]
    lngs = [n["lng"] for n in nodes] or [0.0]

    return {
        "schema_version": "1.0",
        "name": map_name,
        "description": description,
        "bounds": {
            "min_lat": min(lats),
            "max_lat": max(lats),
            "min_lng": min(lngs),
            "max_lng": max(lngs),
        },
        "nodes": nodes,
        "edges": edges,
        "pois": snapped_pois,
    }


def main() -> None:
    parser = argparse.ArgumentParser(description="Convert OSM XML to GuideSight Graph JSON v1.0")
    parser.add_argument("--input", "-i", required=True, type=Path, help="Path to input .osm XML file")
    parser.add_argument("--output", "-o", required=True, type=Path, help="Path to output .json file")
    parser.add_argument("--name", default="GuideSight Converted OSM Map", help="Map title")
    parser.add_argument("--max-poi-snap-m", type=float, default=80.0, help="Max meters to snap POI to graph")
    parser.add_argument("--keep-disconnected", action="store_true", help="Keep all disconnected components")
    args = parser.parse_args()

    graph = convert_osm_to_graph(
        osm_path=args.input,
        map_name=args.name,
        max_poi_snap_m=args.max_poi_snap_m,
        keep_disconnected=args.keep_disconnected,
    )
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(graph, indent=2), encoding="utf-8")
    print(
        f"Wrote {args.output}: {len(graph['nodes'])} nodes, "
        f"{len(graph['edges'])} edges, {len(graph['pois'])} POIs"
    )


if __name__ == "__main__":
    main()

