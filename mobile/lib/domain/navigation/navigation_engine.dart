import '../../core/l10n/app_strings.dart';
import '../../core/utils/geo_math.dart';
import '../../data/models/map_graph.dart';
import '../../data/models/navigation_models.dart';
import '../../data/models/settings_model.dart';
import 'gps_kalman_filter.dart';
import 'map_matcher.dart';
import 'route_planner.dart';

/// Pure-Dart turn-by-turn pedestrian navigation engine.
///
/// Handles:
/// - Kalman GPS smoothing + map matching
/// - Compass + GPS course heading fusion
/// - Turn announcements at ~30 m, ~10 m, and "now"
/// - Heading misalignment warning (>30 deg off route bearing)
/// - Off-route detection & automatic rerouting
/// - Poor GPS accuracy warning while preserving last known instructions
class NavigationEngine {
  NavigationEngine({
    required this.graph,
    this.routePlanner = const RoutePlanner(),
    this.mapMatcher = const MapMatcher(),
    GpsKalmanFilter? kalmanFilter,
    this.offRouteThresholdM = 18.0,
    this.arrivalThresholdM = 8.0,
    this.headingDeviationThresholdDeg = 30.0,
    this.poorGpsThresholdM = 25.0,
    this.degradedGpsThresholdM = 14.0,
  }) : _kalman = kalmanFilter ?? GpsKalmanFilter();

  final LocalMapGraph graph;
  final RoutePlanner routePlanner;
  final MapMatcher mapMatcher;
  final GpsKalmanFilter _kalman;

  final double offRouteThresholdM;
  final double arrivalThresholdM;
  final double headingDeviationThresholdDeg;
  final double poorGpsThresholdM;
  final double degradedGpsThresholdM;

  RoutePlan? _activePlan;
  int _currentStepIndex = 0;
  double _fusedHeadingDeg = 0.0;
  bool _hasHeading = false;
  int _offRouteStrikeCount = 0;
  String _lastKnownInstruction = '';
  bool _poorGpsWarned = false;
  bool _arrivedAnnounced = false;
  DateTime? _lastHeadingCorrectionAt;

  // Tracks which turn milestones (30m, 10m, now) were announced per step index
  final Map<int, Set<String>> _announcedMilestones = {};

  RoutePlan? get activePlan => _activePlan;
  String get lastKnownInstruction => _lastKnownInstruction;

  void startRoute(RoutePlan plan) {
    _activePlan = plan;
    _currentStepIndex = 0;
    _offRouteStrikeCount = 0;
    _poorGpsWarned = false;
    _arrivedAnnounced = false;
    _announcedMilestones.clear();
    _kalman.reset();
    if (plan.steps.isNotEmpty) {
      final first = plan.steps.first;
      _lastKnownInstruction =
          'Walk straight along ${first.edge.streetName} for ${first.distanceM.round()} meters.';
    } else {
      _lastKnownInstruction = 'You are already at ${plan.destination.name}.';
    }
  }

  void clearRoute() {
    _activePlan = null;
    _announcedMilestones.clear();
    _kalman.reset();
  }

  /// Updates compass heading (degrees 0..360) independent of GPS ticks.
  void updateCompassHeading(double compassDeg) {
    final norm = GeoMath.normalizeBearing(compassDeg);
    _fusedHeadingDeg =
        _hasHeading ? GeoMath.blendAnglesDeg(_fusedHeadingDeg, norm, 0.35) : norm;
    _hasHeading = true;
  }

  /// Processes a new GPS sample and returns full navigation state + optional spoken prompts.
  NavUpdate processGps(
    GpsSample sample, {
    double? compassHeadingDeg,
    DistanceUnit unit = DistanceUnit.meters,
    double stepLengthM = 0.7,
    String localeCode = 'en',
    bool avoidSteps = false,
  }) {
    final strings = AppStrings(localeCode);
    if (compassHeadingDeg != null) {
      updateCompassHeading(compassHeadingDeg);
    }

    // Fuse GPS course when moving reliably
    if (sample.courseDeg != null &&
        sample.speedMps >= 0.7 &&
        sample.accuracyM <= degradedGpsThresholdM) {
      final course = GeoMath.normalizeBearing(sample.courseDeg!);
      _fusedHeadingDeg = _hasHeading
          ? GeoMath.blendAnglesDeg(_fusedHeadingDeg, course, 0.4)
          : course;
      _hasHeading = true;
    }

    final gpsQuality = _classifyGpsQuality(sample.accuracyM);
    String? gpsWarning;
    if (gpsQuality == GpsQuality.poor) {
      if (!_poorGpsWarned) {
        _poorGpsWarned = true;
        gpsWarning = strings.poorGpsWarning;
      }
    } else {
      _poorGpsWarned = false;
    }

    final smoothed = _kalman.update(sample);
    final plan = _activePlan;
    if (plan == null) {
      return NavUpdate(
        snappedLat: smoothed.lat,
        snappedLng: smoothed.lng,
        headingDeg: _fusedHeadingDeg,
        routeBearingDeg: _fusedHeadingDeg,
        headingErrorDeg: 0.0,
        distanceRemainingM: 0.0,
        distanceToNextTurnM: 0.0,
        currentStepIndex: 0,
        currentStreetName: '',
        nextManeuver: ManeuverType.straight,
        gpsQuality: gpsQuality,
        offRouteDistanceM: 0.0,
        needsReroute: false,
        arrived: false,
        gpsWarningPrompt: gpsWarning,
        lastKnownInstruction: _lastKnownInstruction,
      );
    }

    final match = mapMatcher.snapToRoute(
      plan: plan,
      lat: smoothed.lat,
      lng: smoothed.lng,
      previousStepIndex: _currentStepIndex,
    );
    _currentStepIndex = match.stepIndex;

    final destNode = graph.nodesById[plan.destination.nodeId];
    final distToDestDirect = destNode == null
        ? match.distanceRemainingOnRouteM
        : GeoMath.haversineMeters(
            smoothed.lat,
            smoothed.lng,
            destNode.lat,
            destNode.lng,
          );

    // Arrival check
    if ((distToDestDirect <= arrivalThresholdM ||
            match.distanceRemainingOnRouteM <= arrivalThresholdM) &&
        gpsQuality != GpsQuality.poor) {
      String? arrivalPrompt;
      if (!_arrivedAnnounced) {
        _arrivedAnnounced = true;
        final entrance = plan.destination.entranceDescription.isNotEmpty
            ? ' ${plan.destination.entranceDescription}'
            : '';
        arrivalPrompt = 'You have arrived at ${plan.destination.name}.$entrance';
        _lastKnownInstruction = arrivalPrompt;
      }
      return NavUpdate(
        snappedLat: match.snappedLat,
        snappedLng: match.snappedLng,
        headingDeg: _fusedHeadingDeg,
        routeBearingDeg: match.routeBearingDeg,
        headingErrorDeg: 0.0,
        distanceRemainingM: 0.0,
        distanceToNextTurnM: 0.0,
        currentStepIndex: match.stepIndex,
        currentStreetName: match.streetName,
        nextManeuver: ManeuverType.arrive,
        gpsQuality: gpsQuality,
        offRouteDistanceM: match.lateralOffsetM,
        needsReroute: false,
        arrived: true,
        spokenPrompt: arrivalPrompt,
        gpsWarningPrompt: gpsWarning,
        lastKnownInstruction: _lastKnownInstruction,
      );
    }

    // Off-route detection & automatic reroute (skip reroute when GPS is poor)
    var needsReroute = false;
    String? spokenPrompt;
    if (gpsQuality != GpsQuality.poor &&
        match.lateralOffsetM > offRouteThresholdM) {
      _offRouteStrikeCount++;
      if (_offRouteStrikeCount >= 2) {
        final rerouted = routePlanner.planRoute(
          graph: graph,
          startLat: smoothed.lat,
          startLng: smoothed.lng,
          destination: plan.destination,
          avoidSteps: avoidSteps,
        );
        if (rerouted != null) {
          _activePlan = rerouted;
          _currentStepIndex = 0;
          _offRouteStrikeCount = 0;
          _announcedMilestones.clear();
          needsReroute = true;
          final distLabel = strings.formatDistance(
            rerouted.totalDistanceM,
            unit,
            stepLengthM,
          );
          spokenPrompt =
              'Off route. Recalculating path to ${plan.destination.name}, $distLabel remaining.';
          _lastKnownInstruction = spokenPrompt;
        }
      }
    } else {
      _offRouteStrikeCount = 0;
    }

    // Determine next upcoming turn (either next step's maneuver or arrival)
    final active = _activePlan!;
    final hasNextStep = _currentStepIndex + 1 < active.steps.length;
    final nextStep = hasNextStep ? active.steps[_currentStepIndex + 1] : null;
    final nextManeuver =
        nextStep != null ? nextStep.maneuver : ManeuverType.arrive;
    final distToTurn = match.distanceToStepEndM;

    if (spokenPrompt == null && gpsQuality != GpsQuality.poor) {
      spokenPrompt = _evaluateTurnPrompt(
        stepIndex: _currentStepIndex,
        distToTurnM: distToTurn,
        nextManeuver: nextManeuver,
        nextStreetName: nextStep?.edge.streetName ?? active.destination.name,
        nextEdgeHasSteps: nextStep?.edge.steps ?? false,
        strings: strings,
        unit: unit,
        stepLengthM: stepLengthM,
      );
      if (spokenPrompt != null) {
        _lastKnownInstruction = spokenPrompt;
      }
    }

    // Heading alignment check (>30 deg away from route direction)
    final headingError = _hasHeading
        ? GeoMath.signedAngleDeltaDeg(_fusedHeadingDeg, match.routeBearingDeg)
        : 0.0;
    String? headingCorrection;
    if (_hasHeading && headingError.abs() > headingDeviationThresholdDeg) {
      final now = sample.timestamp;
      final canSpeakHeading = _lastHeadingCorrectionAt == null ||
          now.difference(_lastHeadingCorrectionAt!) >= const Duration(seconds: 6);
      if (canSpeakHeading) {
        _lastHeadingCorrectionAt = now;
        headingCorrection = formatHeadingCorrection(headingError);
      }
    }

    return NavUpdate(
      snappedLat: match.snappedLat,
      snappedLng: match.snappedLng,
      headingDeg: _fusedHeadingDeg,
      routeBearingDeg: match.routeBearingDeg,
      headingErrorDeg: headingError,
      distanceRemainingM: match.distanceRemainingOnRouteM,
      distanceToNextTurnM: distToTurn,
      currentStepIndex: _currentStepIndex,
      currentStreetName: match.streetName,
      nextManeuver: nextManeuver,
      gpsQuality: gpsQuality,
      offRouteDistanceM: match.lateralOffsetM,
      needsReroute: needsReroute,
      arrived: false,
      spokenPrompt: spokenPrompt,
      headingCorrectionPrompt: headingCorrection,
      gpsWarningPrompt: gpsWarning,
      lastKnownInstruction: _lastKnownInstruction,
    );
  }

  /// Human-readable "where am I" response using local map graph.
  String describeWhereAmI(double lat, double lng) {
    final nearest = mapMatcher.describeNearestLocation(graph, lat, lng);
    if (nearest == null) {
      return 'Location coordinates recorded, but no local walkway matched nearby.';
    }
    final landmark = nearest.nearestNode.label != null
        ? ' near ${nearest.nearestNode.label}'
        : '';
    return 'You are on ${nearest.edge.streetName}$landmark.';
  }

  /// Human-readable "how far" response.
  String describeHowFar({
    required double remainingM,
    required DistanceUnit unit,
    required double stepLengthM,
    required AppStrings strings,
  }) {
    final plan = _activePlan;
    if (plan == null) return 'No active navigation route.';
    final distText = strings.formatDistance(remainingM, unit, stepLengthM);
    final mins = (remainingM / routePlanner.walkingSpeedMps / 60.0)
        .ceil()
        .clamp(1, 999);
    return '$distText remaining to ${plan.destination.name}, about $mins minute${mins == 1 ? '' : 's'}.';
  }

  String? _evaluateTurnPrompt({
    required int stepIndex,
    required double distToTurnM,
    required ManeuverType nextManeuver,
    required String nextStreetName,
    required bool nextEdgeHasSteps,
    required AppStrings strings,
    required DistanceUnit unit,
    required double stepLengthM,
  }) {
    final spokenSet = _announcedMilestones.putIfAbsent(stepIndex, () => {});
    final actionPhrase = formatManeuver(nextManeuver);
    final stepsNote = nextEdgeHasSteps ? ' Caution, stairs ahead.' : '';

    if (distToTurnM <= 4.5 && !spokenSet.contains('now')) {
      spokenSet.addAll(const ['30m', '10m', 'now']);
      if (nextManeuver == ManeuverType.arrive) {
        return 'Destination $nextStreetName is directly ahead.';
      }
      if (nextManeuver == ManeuverType.straight) {
        return 'Continue straight onto $nextStreetName.$stepsNote';
      }
      return '$actionPhrase now onto $nextStreetName.$stepsNote';
    }

    if (distToTurnM <= 12.0 && distToTurnM > 4.5 && !spokenSet.contains('10m')) {
      spokenSet.addAll(const ['30m', '10m']);
      final distStr = strings.formatDistance(10.0, unit, stepLengthM);
      if (nextManeuver == ManeuverType.arrive) {
        return 'In $distStr, you will arrive at $nextStreetName.';
      }
      return 'In $distStr, ${actionPhrase.toLowerCase()} onto $nextStreetName.$stepsNote';
    }

    if (distToTurnM <= 33.0 && distToTurnM > 15.0 && !spokenSet.contains('30m')) {
      spokenSet.add('30m');
      final distStr = strings.formatDistance(30.0, unit, stepLengthM);
      if (nextManeuver == ManeuverType.arrive) {
        return 'In $distStr, you will reach $nextStreetName.';
      }
      return 'In $distStr, ${actionPhrase.toLowerCase()} onto $nextStreetName.';
    }

    return null;
  }

  GpsQuality _classifyGpsQuality(double accuracyM) {
    if (accuracyM >= poorGpsThresholdM) return GpsQuality.poor;
    if (accuracyM >= degradedGpsThresholdM) return GpsQuality.degraded;
    return GpsQuality.good;
  }

  static String formatManeuver(ManeuverType type) {
    return switch (type) {
      ManeuverType.start => 'Head forward',
      ManeuverType.straight => 'Continue straight',
      ManeuverType.slightLeft => 'Bear slightly left',
      ManeuverType.turnLeft => 'Turn left',
      ManeuverType.sharpLeft => 'Turn sharp left',
      ManeuverType.slightRight => 'Bear slightly right',
      ManeuverType.turnRight => 'Turn right',
      ManeuverType.sharpRight => 'Turn sharp right',
      ManeuverType.uTurn => 'Turn around',
      ManeuverType.arrive => 'Arrive',
    };
  }

  static String formatHeadingCorrection(double headingErrorDeg) {
    final absErr = headingErrorDeg.abs();
    if (absErr >= 145.0) {
      return 'Turn around to face the route.';
    }
    final dir = headingErrorDeg > 0 ? 'right' : 'left';
    if (absErr < 65.0) {
      return 'Turn slightly $dir to face the route.';
    }
    return 'Turn $dir to face the route.';
  }
}

