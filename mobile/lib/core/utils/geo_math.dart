import 'dart:math' as math;

/// Pure-Dart geospatial and angular math utilities (WGS-84 spherical earth).
class GeoMath {
  const GeoMath._();

  static const double earthRadiusM = 6371000.0;

  static double degToRad(double deg) => deg * math.pi / 180.0;
  static double radToDeg(double rad) => rad * 180.0 / math.pi;

  /// Great-circle Haversine distance in meters.
  static double haversineMeters(
    double lat1,
    double lng1,
    double lat2,
    double lng2,
  ) {
    final p1 = degToRad(lat1);
    final p2 = degToRad(lat2);
    final dp = degToRad(lat2 - lat1);
    final dl = degToRad(lng2 - lng1);
    final a = math.sin(dp / 2) * math.sin(dp / 2) +
        math.cos(p1) * math.cos(p2) * math.sin(dl / 2) * math.sin(dl / 2);
    final c = 2 * math.atan2(math.sqrt(a), math.sqrt(math.max(0.0, 1.0 - a)));
    return earthRadiusM * c;
  }

  /// Initial compass bearing in degrees `[0, 360)` from point 1 to point 2.
  static double bearingDegrees(
    double lat1,
    double lng1,
    double lat2,
    double lng2,
  ) {
    final p1 = degToRad(lat1);
    final p2 = degToRad(lat2);
    final dl = degToRad(lng2 - lng1);
    final y = math.sin(dl) * math.cos(p2);
    final x = math.cos(p1) * math.sin(p2) -
        math.sin(p1) * math.cos(p2) * math.cos(dl);
    final deg = radToDeg(math.atan2(y, x));
    return (deg + 360.0) % 360.0;
  }

  /// Signed smallest angular difference `target - current` in `(-180, 180]`.
  /// Positive = turn clockwise (right); negative = turn counter-clockwise (left).
  static double signedAngleDeltaDeg(double currentDeg, double targetDeg) {
    var diff = (targetDeg - currentDeg + 540.0) % 360.0 - 180.0;
    if (diff <= -180.0) diff += 360.0;
    return diff;
  }

  /// Normalize angle into `[0, 360)`.
  static double normalizeBearing(double deg) {
    final r = deg % 360.0;
    return r < 0 ? r + 360.0 : r;
  }

  /// Circular blend between two headings `a` and `b` with `weightB` in `[0, 1]`.
  static double blendAnglesDeg(double aDeg, double bDeg, double weightB) {
    final w = weightB.clamp(0.0, 1.0);
    final delta = signedAngleDeltaDeg(aDeg, bDeg);
    return normalizeBearing(aDeg + delta * w);
  }

  /// Local equirectangular projection (meters East, meters North) relative to origin.
  static ({double eastM, double northM}) toLocalMeters(
    double lat,
    double lng,
    double originLat,
    double originLng,
  ) {
    final cosLat = math.cos(degToRad(originLat));
    final northM = degToRad(lat - originLat) * earthRadiusM;
    final eastM = degToRad(lng - originLng) * earthRadiusM * cosLat;
    return (eastM: eastM, northM: northM);
  }

  /// Inverse local equirectangular projection back to WGS-84 lat/lng.
  static ({double lat, double lng}) fromLocalMeters(
    double eastM,
    double northM,
    double originLat,
    double originLng,
  ) {
    final cosLat = math.cos(degToRad(originLat)).clamp(1e-6, 1.0);
    final lat = originLat + radToDeg(northM / earthRadiusM);
    final lng = originLng + radToDeg(eastM / (earthRadiusM * cosLat));
    return (lat: lat, lng: lng);
  }

  /// Projects point `(lat, lng)` onto segment `A -> B`.
  /// Returns projected coordinates, perpendicular distance (m), and parameter `t` in `[0, 1]`.
  static ({double lat, double lng, double distanceM, double t})
      projectPointToSegment({
    required double lat,
    required double lng,
    required double aLat,
    required double aLng,
    required double bLat,
    required double bLng,
  }) {
    final p = toLocalMeters(lat, lng, aLat, aLng);
    final b = toLocalMeters(bLat, bLng, aLat, aLng);
    final lenSq = b.eastM * b.eastM + b.northM * b.northM;
    if (lenSq < 1e-9) {
      return (
        lat: aLat,
        lng: aLng,
        distanceM: _hypot(p.eastM, p.northM),
        t: 0.0,
      );
    }
    final t = ((p.eastM * b.eastM + p.northM * b.northM) / lenSq).clamp(0.0, 1.0);
    final projEast = b.eastM * t;
    final projNorth = b.northM * t;
    final dist = _hypot(p.eastM - projEast, p.northM - projNorth);
    final geo = fromLocalMeters(projEast, projNorth, aLat, aLng);
    return (lat: geo.lat, lng: geo.lng, distanceM: dist, t: t);
  }

  static double _hypot(double a, double b) => math.sqrt(a * a + b * b);
}
