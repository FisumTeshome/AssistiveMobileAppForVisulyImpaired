import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/config/app_config.dart';
import '../../core/config/hazard_config.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/logging/session_logger.dart';
import '../../data/models/detection.dart';
import '../../data/models/hazard_models.dart';
import '../../data/models/map_graph.dart';
import '../../data/models/navigation_models.dart';
import '../../data/models/settings_model.dart';
import '../../data/repositories/detection_repository.dart';
import '../../data/repositories/map_repository.dart';
import '../../data/services/camera_frame_service.dart';
import '../../data/services/demo_replay_service.dart';
import '../../data/services/earcon_haptic_service.dart';
import '../../data/services/foreground_safety_service.dart';
import '../../data/services/location_sensor_service.dart';
import '../../data/services/sos_service.dart';
import '../../data/services/speech_recognition_service.dart';
import '../../data/services/tts_service.dart';
import '../../domain/audio/speech_scheduler.dart';
import '../../domain/detection/dead_reckoning_tracker.dart';
import '../../domain/detection/gap_finder.dart';
import '../../domain/detection/hazard_engine.dart';
import '../../domain/navigation/navigation_engine.dart';
import '../../domain/navigation/route_planner.dart';
import '../../domain/voice/fuzzy_matcher.dart';
import '../../domain/voice/voice_command_parser.dart';

enum SessionPhase {
  loading,
  onboarding,
  welcome,
  listeningDestination,
  disambiguating,
  confirmingDestination,
  listingNearby,
  computingRoute,
  navigating,
  paused,
  arrived,
}

class SessionState {
  const SessionState({
    this.phase = SessionPhase.loading,
    this.graph,
    this.activePlan,
    this.navUpdate,
    this.pendingDestination,
    this.disambiguationOptions = const [],
    this.nearbyDestinations = const [],
    this.failedMatchAttempts = 0,
    this.isListening = false,
    this.lastRecognizedSpeech = '',
    this.lastSpokenPrompt = '',
    this.activeTracks = const [],
    this.latestDetections = const [],
    this.activeAlerts = const [],
    this.gapGuidance,
    this.isDemoMode = false,
    this.demoCaption = '',
    this.isOfflineFallback = false,
    this.cameraReady = false,
    this.averageLatencyMs = 0.0,
    this.currentFps = 0.0,
    this.statusMessage = 'Starting GuideSight...',
    this.lastLogPath,
  });

  final SessionPhase phase;
  final LocalMapGraph? graph;
  final RoutePlan? activePlan;
  final NavUpdate? navUpdate;
  final Poi? pendingDestination;
  final List<Poi> disambiguationOptions;
  final List<Poi> nearbyDestinations;
  final int failedMatchAttempts;
  final bool isListening;
  final String lastRecognizedSpeech;
  final String lastSpokenPrompt;
  final List<TrackedObstacle> activeTracks;
  final List<Detection> latestDetections;
  final List<HazardAlert> activeAlerts;
  final GapGuidance? gapGuidance;
  final bool isDemoMode;
  final String demoCaption;
  final bool isOfflineFallback;
  final bool cameraReady;
  final double averageLatencyMs;
  final double currentFps;
  final String statusMessage;
  final String? lastLogPath;

  SessionState copyWith({
    SessionPhase? phase,
    LocalMapGraph? graph,
    RoutePlan? activePlan,
    bool clearActivePlan = false,
    NavUpdate? navUpdate,
    bool clearNavUpdate = false,
    Poi? pendingDestination,
    bool clearPendingDestination = false,
    List<Poi>? disambiguationOptions,
    List<Poi>? nearbyDestinations,
    int? failedMatchAttempts,
    bool? isListening,
    String? lastRecognizedSpeech,
    String? lastSpokenPrompt,
    List<TrackedObstacle>? activeTracks,
    List<Detection>? latestDetections,
    List<HazardAlert>? activeAlerts,
    GapGuidance? gapGuidance,
    bool clearGapGuidance = false,
    bool? isDemoMode,
    String? demoCaption,
    bool? isOfflineFallback,
    bool? cameraReady,
    double? averageLatencyMs,
    double? currentFps,
    String? statusMessage,
    String? lastLogPath,
  }) {
    return SessionState(
      phase: phase ?? this.phase,
      graph: graph ?? this.graph,
      activePlan: clearActivePlan ? null : (activePlan ?? this.activePlan),
      navUpdate: clearNavUpdate ? null : (navUpdate ?? this.navUpdate),
      pendingDestination: clearPendingDestination
          ? null
          : (pendingDestination ?? this.pendingDestination),
      disambiguationOptions:
          disambiguationOptions ?? this.disambiguationOptions,
      nearbyDestinations: nearbyDestinations ?? this.nearbyDestinations,
      failedMatchAttempts: failedMatchAttempts ?? this.failedMatchAttempts,
      isListening: isListening ?? this.isListening,
      lastRecognizedSpeech: lastRecognizedSpeech ?? this.lastRecognizedSpeech,
      lastSpokenPrompt: lastSpokenPrompt ?? this.lastSpokenPrompt,
      activeTracks: activeTracks ?? this.activeTracks,
      latestDetections: latestDetections ?? this.latestDetections,
      activeAlerts: activeAlerts ?? this.activeAlerts,
      gapGuidance: clearGapGuidance ? null : (gapGuidance ?? this.gapGuidance),
      isDemoMode: isDemoMode ?? this.isDemoMode,
      demoCaption: demoCaption ?? this.demoCaption,
      isOfflineFallback: isOfflineFallback ?? this.isOfflineFallback,
      cameraReady: cameraReady ?? this.cameraReady,
      averageLatencyMs: averageLatencyMs ?? this.averageLatencyMs,
      currentFps: currentFps ?? this.currentFps,
      statusMessage: statusMessage ?? this.statusMessage,
      lastLogPath: lastLogPath ?? this.lastLogPath,
    );
  }
}

/// Core state machine orchestrating voice flow, offline A* navigation,
/// camera obstacle detection, near-object memory, clear-path guidance,
/// priority speech scheduling, safety monitors, and demo replay.
class SessionController extends StateNotifier<SessionState> {
  SessionController({
    required this.mapRepository,
    required this.speechInput,
    required this.ttsBackend,
    required this.earconHaptic,
    required this.locationSensors,
    required this.cameraService,
    required this.detectionClient,
    required this.safetyService,
    required this.sosService,
    required this.demoReplay,
    required this.sessionLogger,
    required UserSettings Function() readSettings,
    this.fuzzyMatcher = const DestinationFuzzyMatcher(),
    this.routePlanner = const RoutePlanner(),
    this.enableHardwareSideEffects = true,
  })  : _readSettings = readSettings,
        super(const SessionState()) {
    _speechScheduler = SpeechScheduler(
      backend: ttsBackend,
      onSpoken: (item) {
        if (!mounted) return;
        state = state.copyWith(lastSpokenPrompt: item.text);
        sessionLogger.logAlert(
          text: item.text,
          priority: item.priority.name,
        );
      },
    );
  }

  final MapRepository mapRepository;
  final SpeechInputService speechInput;
  final SpeechOutputBackend ttsBackend;
  final EarconHapticService earconHaptic;
  final LocationSensorService locationSensors;
  final CameraFrameService cameraService;
  final DetectionClient detectionClient;
  final ForegroundSafetyService safetyService;
  final SosService sosService;
  final DemoReplayService demoReplay;
  final SessionLogger sessionLogger;
  final UserSettings Function() _readSettings;
  final DestinationFuzzyMatcher fuzzyMatcher;
  final RoutePlanner routePlanner;
  final bool enableHardwareSideEffects;

  late final SpeechScheduler _speechScheduler;
  NavigationEngine? _navEngine;
  final DeadReckoningTracker _tracker = DeadReckoningTracker();
  final HazardEngine _hazardEngine = HazardEngine();
  final ClearPathGapFinder _gapFinder = const ClearPathGapFinder();

  StreamSubscription<String>? _volumeSub;
  StreamSubscription<GpsSample>? _gpsSub;
  StreamSubscription<double>? _compassSub;
  StreamSubscription<void>? _stepSub;
  StreamSubscription<double>? _gyroSub;
  StreamSubscription<void>? _shakeSub;

  bool _initialized = false;
  DateTime? _lastGapSpokenAt;
  bool _pausedByLifecycle = false;

  UserSettings get _settings => _readSettings();
  AppStrings get _strings => AppStrings(_settings.localeCode);

  /// Bootstraps map data, TTS settings, safety monitors, and initial phase.
  Future<void> initialize({bool autoSpeakWelcome = true}) async {
    if (_initialized) return;
    _initialized = true;

    final graph = await mapRepository.loadGraph();
    _navEngine = NavigationEngine(graph: graph, routePlanner: routePlanner);
    await applySettings(_settings);

    if (enableHardwareSideEffects) {
      safetyService.initHardwareKeys();
      _volumeSub = safetyService.volumeKeyStream.listen(_handleVolumeKey);
      await safetyService.startSafetyMonitoring(
        onLowBattery: () => _speak(
          _strings.lowBatteryWarning,
          priority: SpeechPriority.urgentSystem,
        ),
        onNoInternet: () => _speak(
          _strings.noInternetWarning,
          priority: SpeechPriority.urgentSystem,
        ),
        onInternetRestored: () => _speak(
          _strings.connectionRestored,
          priority: SpeechPriority.info,
        ),
      );
    }

    final initialPhase = _settings.onboardingCompleted
        ? SessionPhase.welcome
        : SessionPhase.onboarding;

    state = state.copyWith(
      phase: initialPhase,
      graph: graph,
      nearbyDestinations: graph.pois.take(5).toList(),
      statusMessage: initialPhase == SessionPhase.onboarding
          ? 'Review safety notice and holding instructions'
          : 'Ready. Tap Speak or say your destination.',
    );

    if (initialPhase == SessionPhase.onboarding && autoSpeakWelcome) {
      await _speak(
        '${_strings.safetyDisclaimer} ${_strings.phoneHoldingTip}',
        priority: SpeechPriority.info,
        maxAge: const Duration(seconds: 12),
      );
    } else if (initialPhase == SessionPhase.welcome && autoSpeakWelcome) {
      await beginWelcomeAndAskDestination();
    }
  }

  Future<void> applySettings(UserSettings s) async {
    final strings = AppStrings(s.localeCode);
    await ttsBackend.configure(
      speechRate: s.speechRate,
      volume: s.volume,
      localeTag: strings.ttsLocaleTag,
    );
    final updatedHazardConfig = HazardConfig(
      criticalDistanceM: s.criticalDistanceM,
      highDistanceM: s.highDistanceM,
      mediumDistanceM: s.mediumDistanceM,
      defaultStepLengthM: s.stepLengthM,
    );
    _hazardEngine.updateConfig(updatedHazardConfig);
    _tracker.config = updatedHazardConfig;
    _tracker.stepLengthM = s.stepLengthM;
  }

  Future<void> completeOnboarding({bool requestPermissions = true}) async {
    if (requestPermissions && enableHardwareSideEffects) {
      try {
        await [
          Permission.camera,
          Permission.microphone,
          Permission.locationWhenInUse,
          Permission.notification,
        ].request();
      } catch (_) {}
    }
    state = state.copyWith(
      phase: SessionPhase.welcome,
      statusMessage: 'Ready for destination.',
    );
    await beginWelcomeAndAskDestination();
  }

  /// Step 1 & 2 of Core User Flow:
  /// Speaks welcome + short usage hint, then asks "Where do you want to go?",
  /// plays listening tone, and invokes STT.
  Future<void> beginWelcomeAndAskDestination() async {
    state = state.copyWith(
      phase: SessionPhase.welcome,
      failedMatchAttempts: 0,
      clearPendingDestination: true,
      disambiguationOptions: const [],
      statusMessage: _strings.askDestination,
    );
    await _speak(
      '${_strings.welcomePrompt} ${_strings.askDestination}',
      priority: SpeechPriority.info,
      maxAge: const Duration(seconds: 15),
    );
    await promptAndListenForDestination(speakQuestion: false);
  }

  Future<void> promptAndListenForDestination({bool speakQuestion = true}) async {
    if (enableHardwareSideEffects) {
      await safetyService.setVolumeKeyInterception(false);
    }
    state = state.copyWith(
      phase: SessionPhase.listeningDestination,
      statusMessage: _strings.askDestination,
    );
    if (speakQuestion) {
      await _speak(
        _strings.askDestination,
        priority: SpeechPriority.info,
        maxAge: const Duration(seconds: 8),
      );
    }
    await listenForUtterance();
  }

  /// Plays listening earcon, runs STT once, and routes transcript into state machine.
  Future<void> listenForUtterance() async {
    if (state.isListening) return;
    await _speechScheduler.flushAndStop();
    await earconHaptic.playListeningTone(earconsEnabled: _settings.earconsEnabled);
    state = state.copyWith(isListening: true, statusMessage: 'Listening...');

    String? transcript;
    try {
      transcript = await speechInput.listenOnce(
        localeId: _strings.ttsLocaleTag.replaceAll('-', '_'),
        onPartial: (partial) {
          if (mounted) {
            state = state.copyWith(lastRecognizedSpeech: partial);
          }
        },
      );
    } finally {
      if (mounted) {
        state = state.copyWith(isListening: false);
      }
    }

    if (transcript == null || transcript.trim().isEmpty) {
      if (mounted) {
        state = state.copyWith(
          statusMessage: 'No speech heard. Tap Speak to try again.',
        );
      }
      return;
    }

    await handleSpokenInput(transcript);
  }

  /// Processes any spoken utterance (from real STT or mocked integration test input).
  Future<void> handleSpokenInput(String transcript) async {
    final cleaned = transcript.trim();
    if (cleaned.isEmpty) return;

    state = state.copyWith(lastRecognizedSpeech: cleaned);

    // 1. Always-on global voice commands take precedence
    final globalCmd = VoiceCommandParser.parseGlobalCommand(cleaned);
    if (globalCmd != null) {
      await _executeGlobalCommand(globalCmd);
      return;
    }

    final graph = state.graph;
    if (graph == null) return;

    switch (state.phase) {
      case SessionPhase.welcome:
      case SessionPhase.listeningDestination:
        await _handleDestinationQuery(cleaned, graph);
      case SessionPhase.disambiguating:
        final picked = fuzzyMatcher.resolveDisambiguation(
          cleaned,
          state.disambiguationOptions,
        );
        if (picked != null) {
          await _enterConfirmation(picked);
        } else {
          await _handleNoMatch(graph);
        }
      case SessionPhase.confirmingDestination:
        final reply = VoiceCommandParser.parseConfirmation(cleaned);
        if (reply == ConfirmationReply.yes) {
          await confirmPendingDestination();
        } else if (reply == ConfirmationReply.no) {
          await rejectPendingDestination();
        } else {
          // User might have spoken a completely new destination directly
          await _handleDestinationQuery(cleaned, graph);
        }
      case SessionPhase.listingNearby:
        // Match ordinals ("first", "second") against nearby list; otherwise match full POI list
        final normClean = DestinationFuzzyMatcher.normalizeLabel(cleaned);
        final isOrdinal = const {
          'first',
          'one',
          '1',
          'a',
          'second',
          'two',
          '2',
          'b',
          'third',
          'three',
          '3',
          'c',
        }.contains(normClean);
        if (isOrdinal) {
          final picked = fuzzyMatcher.resolveDisambiguation(
            cleaned,
            state.nearbyDestinations,
          );
          if (picked != null) {
            await _enterConfirmation(picked);
            return;
          }
        }
        await _handleDestinationQuery(cleaned, graph);
      case SessionPhase.navigating:
      case SessionPhase.paused:
      case SessionPhase.arrived:
        await _speak(
          'Command not recognized. Say stop, repeat, where am I, how far, pause, resume, or cancel navigation.',
          priority: SpeechPriority.info,
        );
      case SessionPhase.loading:
      case SessionPhase.onboarding:
      case SessionPhase.computingRoute:
        break;
    }
  }

  Future<void> _handleDestinationQuery(
    String query,
    LocalMapGraph graph,
  ) async {
    final match = fuzzyMatcher.match(query, graph.pois);
    switch (match.status) {
      case FuzzyMatchStatus.matched:
        await _enterConfirmation(match.bestMatch!);
      case FuzzyMatchStatus.ambiguous:
        final opts = match.candidates.take(2).map((c) => c.poi).toList();
        state = state.copyWith(
          phase: SessionPhase.disambiguating,
          disambiguationOptions: opts,
          statusMessage: _strings.disambiguatePrompt(opts[0].name, opts[1].name),
        );
        await _speak(
          _strings.disambiguatePrompt(opts[0].name, opts[1].name),
          priority: SpeechPriority.info,
          maxAge: const Duration(seconds: 8),
        );
      case FuzzyMatchStatus.noMatch:
        await _handleNoMatch(graph);
    }
  }

  Future<void> _handleNoMatch(LocalMapGraph graph) async {
    final attempts = state.failedMatchAttempts + 1;
    if (attempts >= 3) {
      final pos = locationSensors.lastGps;
      final lat = pos?.lat ?? graph.nodes.first.lat;
      final lng = pos?.lng ?? graph.nodes.first.lng;
      final nearby = mapRepository
          .nearbyPois(graph, lat, lng, limit: 5)
          .map((e) => e.poi)
          .toList();
      final names = nearby.map((p) => p.name).toList();
      state = state.copyWith(
        phase: SessionPhase.listingNearby,
        failedMatchAttempts: attempts,
        nearbyDestinations: nearby,
        statusMessage: 'Select or speak a nearby destination',
      );
      await _speak(
        _strings.offerNearbyDestinations(names),
        priority: SpeechPriority.info,
        maxAge: const Duration(seconds: 12),
      );
      return;
    }

    state = state.copyWith(
      phase: SessionPhase.listeningDestination,
      failedMatchAttempts: attempts,
      statusMessage: 'No match ($attempts/3). Please try again.',
    );
    await _speak(
      _strings.retryDestinationPrompt,
      priority: SpeechPriority.info,
      maxAge: const Duration(seconds: 8),
    );
  }

  Future<void> _enterConfirmation(Poi destination) async {
    if (enableHardwareSideEffects) {
      await safetyService.setVolumeKeyInterception(true);
    }
    await earconHaptic.playConfirmTone(earconsEnabled: _settings.earconsEnabled);
    final prompt = _strings.confirmDestination(destination.name);
    state = state.copyWith(
      phase: SessionPhase.confirmingDestination,
      pendingDestination: destination,
      disambiguationOptions: const [],
      statusMessage: 'Confirm: ${destination.name}',
    );
    await _speak(
      prompt,
      priority: SpeechPriority.info,
      maxAge: const Duration(seconds: 10),
    );
  }

  /// Called by UI touch, voice, or nearby button selection.
  Future<void> selectDestinationCandidate(Poi poi) async {
    await _enterConfirmation(poi);
  }

  /// Accepts pending destination (via voice "yes", big button, or Volume Up).
  Future<void> confirmPendingDestination({bool isDemo = false}) async {
    final dest = state.pendingDestination;
    if (dest == null) return;
    if (enableHardwareSideEffects) {
      await safetyService.setVolumeKeyInterception(false);
    }
    await startNavigationTo(dest, isDemo: isDemo);
  }

  /// Rejects pending destination (via voice "no", big button, or Volume Down).
  Future<void> rejectPendingDestination() async {
    if (enableHardwareSideEffects) {
      await safetyService.setVolumeKeyInterception(false);
    }
    final graph = state.graph;
    if (graph == null) return;
    state = state.copyWith(clearPendingDestination: true);
    await _handleNoMatch(graph);
  }

  void _handleVolumeKey(String key) {
    if (state.phase != SessionPhase.confirmingDestination) return;
    if (key == 'up') {
      confirmPendingDestination();
    } else if (key == 'down') {
      rejectPendingDestination();
    }
  }

  /// Computes A* shortest path and launches concurrent navigation + obstacle detection.
  Future<void> startNavigationTo(
    Poi destination, {
    bool isDemo = false,
    DemoScenario? demoScenario,
  }) async {
    final graph = state.graph;
    final navEngine = _navEngine;
    if (graph == null || navEngine == null) return;

    state = state.copyWith(
      phase: SessionPhase.computingRoute,
      pendingDestination: destination,
      statusMessage: 'Computing route to ${destination.name}...',
    );

    RoutePlan? plan;
    if (isDemo && demoScenario != null) {
      plan = routePlanner.planBetweenNodes(
        graph: graph,
        startNodeId: demoScenario.startNodeId,
        destination: destination,
        avoidSteps: _settings.avoidSteps,
      );
    } else {
      final currentPos = enableHardwareSideEffects
          ? await locationSensors.getCurrentPosition()
          : locationSensors.lastGps;
      final startLat = currentPos?.lat ?? graph.nodes.first.lat;
      final startLng = currentPos?.lng ?? graph.nodes.first.lng;
      plan = routePlanner.planRoute(
        graph: graph,
        startLat: startLat,
        startLng: startLng,
        destination: destination,
        avoidSteps: _settings.avoidSteps,
      );
    }

    if (plan == null) {
      state = state.copyWith(
        phase: SessionPhase.welcome,
        statusMessage: 'No walkable route found to ${destination.name}.',
      );
      await _speak(
        'Sorry, I could not find a walkable route to ${destination.name}.',
        priority: SpeechPriority.info,
      );
      return;
    }

    navEngine.startRoute(plan);
    _tracker.reset();
    _hazardEngine.reset();
    await sessionLogger.startSession(
      isDemo ? 'demo_${destination.id}' : destination.id,
    );

    final summary = _strings.routeSummary(
      destinationName: destination.name,
      distanceM: plan.totalDistanceM,
      eta: plan.estimatedDuration,
      unit: _settings.distanceUnit,
      stepLengthM: _settings.stepLengthM,
    );

    state = state.copyWith(
      phase: SessionPhase.navigating,
      activePlan: plan,
      isDemoMode: isDemo,
      demoCaption: isDemo ? 'Demo replay started' : '',
      failedMatchAttempts: 0,
      statusMessage: 'Navigating to ${destination.name}',
      lastLogPath: sessionLogger.currentLogPath,
    );

    await _speak(
      summary,
      priority: SpeechPriority.navigation,
      maxAge: const Duration(seconds: 12),
      isNavigation: false,
    );

    if (enableHardwareSideEffects) {
      await safetyService.startNavigationForeground(
        destinationName: destination.name,
      );
    }

    if (isDemo && demoScenario != null) {
      _startDemoStreams(demoScenario, plan);
    } else if (enableHardwareSideEffects) {
      await _startLiveStreams();
    }
  }

  /// Launches a curated indoor Demo / Replay Mode scenario immediately.
  Future<void> startDemoScenario(DemoScenario scenario) async {
    final graph = state.graph ?? await mapRepository.loadGraph();
    if (state.graph == null) {
      _navEngine = NavigationEngine(graph: graph, routePlanner: routePlanner);
      state = state.copyWith(graph: graph);
    }
    final dest = graph.pois.firstWhere(
      (p) => p.id == scenario.destinationPoiId,
      orElse: () => graph.pois.first,
    );
    await startNavigationTo(dest, isDemo: true, demoScenario: scenario);
  }

  void _startDemoStreams(DemoScenario scenario, RoutePlan plan) {
    demoReplay.start(
      scenario: scenario,
      plan: plan,
      onTick: (tick) {
        if (!mounted || state.phase != SessionPhase.navigating) return;
        state = state.copyWith(demoCaption: tick.caption);
        if (tick.stepTaken) {
          _tracker.applyStep(
            overrideStepLengthM: _settings.stepLengthM,
            now: tick.gps.timestamp,
          );
        }
        _handleGpsSample(
          tick.gps,
          compassOverride: tick.compassHeadingDeg,
        );
        _processDetectionResponse(tick.detectionResponse);
      },
    );
  }

  Future<void> _startLiveStreams() async {
    await locationSensors.start();

    _gpsSub?.cancel();
    _gpsSub = locationSensors.gpsStream.listen((sample) {
      if (state.phase == SessionPhase.navigating) {
        _handleGpsSample(sample);
      }
    });

    _compassSub?.cancel();
    _compassSub = locationSensors.compassStream.listen((heading) {
      _navEngine?.updateCompassHeading(heading);
    });

    _stepSub?.cancel();
    _stepSub = locationSensors.stepStream.listen((_) {
      if (state.phase == SessionPhase.navigating) {
        _tracker.applyStep(overrideStepLengthM: _settings.stepLengthM);
        _evaluateMemoryHazards(DateTime.now());
      }
    });

    _gyroSub?.cancel();
    _gyroSub = locationSensors.headingDeltaDegStream.listen((deltaDeg) {
      if (state.phase == SessionPhase.navigating) {
        _tracker.applyHeadingDelta(deltaDeg);
      }
    });

    _shakeSub?.cancel();
    _shakeSub = locationSensors.shakeStream.listen((_) {
      if (_settings.shakeForSosEnabled) {
        triggerSos();
      }
    });

    // Camera obstacle pipeline
    final ok = await cameraService.initialize(
      onCameraError: (_) {
        _speak(
          _strings.lostCameraWarning,
          priority: SpeechPriority.urgentSystem,
        );
      },
    );
    if (!mounted) return;
    state = state.copyWith(cameraReady: ok);

    if (ok) {
      await cameraService.startStreaming(
        isConsumerBusy: () =>
            detectionClient.isInFlight || state.phase != SessionPhase.navigating,
        onCameraLost: (_) {
          _speak(
            _strings.lostCameraWarning,
            priority: SpeechPriority.urgentSystem,
          );
        },
        onFrame: (EncodedCameraFrame frame) async {
          if (!mounted || state.phase != SessionPhase.navigating) return;
          final resp = await detectionClient.detectFrame(
            frame,
            hfovDeg: AppConfig.cameraHfovDeg,
            vfovDeg: AppConfig.cameraVfovDeg,
            onConnectionLost: () {
              if (!mounted) return;
              state = state.copyWith(isOfflineFallback: true);
              _speak(
                _strings.connectionLostStop,
                priority: SpeechPriority.critical,
              );
            },
            onConnectionRestored: () {
              if (!mounted) return;
              state = state.copyWith(isOfflineFallback: false);
              _speak(
                _strings.connectionRestored,
                priority: SpeechPriority.info,
              );
            },
          );
          if (resp != null && mounted && state.phase == SessionPhase.navigating) {
            _processDetectionResponse(resp);
          }
        },
      );
    }
  }

  /// Exposed for unit/integration testing and live/demo GPS ticks.
  void injectGpsForTest(GpsSample sample, {double? compassDeg}) {
    _handleGpsSample(sample, compassOverride: compassDeg);
  }

  /// Exposed for unit/integration testing and live/demo detection responses.
  void injectDetectionForTest(DetectionResponse response) {
    _processDetectionResponse(response);
  }

  void _handleGpsSample(GpsSample sample, {double? compassOverride}) {
    final engine = _navEngine;
    if (engine == null) return;

    final update = engine.processGps(
      sample,
      compassHeadingDeg: compassOverride ?? locationSensors.lastCompassDeg,
      unit: _settings.distanceUnit,
      stepLengthM: _settings.stepLengthM,
      localeCode: _settings.localeCode,
      avoidSteps: _settings.avoidSteps,
    );

    state = state.copyWith(
      navUpdate: update,
      activePlan: engine.activePlan,
    );

    if (update.gpsWarningPrompt != null) {
      _speak(
        update.gpsWarningPrompt!,
        priority: SpeechPriority.urgentSystem,
        dedupeKey: 'gps_warn',
      );
    }

    if (update.arrived) {
      state = state.copyWith(
        phase: SessionPhase.arrived,
        statusMessage: 'Arrived at ${state.activePlan?.destination.name ?? ''}',
      );
      if (update.spokenPrompt != null) {
        _speak(
          update.spokenPrompt!,
          priority: SpeechPriority.navigation,
          maxAge: const Duration(seconds: 10),
        );
      }
      _stopNavigationStreams();
      return;
    }

    if (update.spokenPrompt != null) {
      _speak(
        update.spokenPrompt!,
        priority: SpeechPriority.navigation,
        maxAge: const Duration(seconds: 6),
        isNavigation: true,
        dedupeKey: 'nav_turn_${update.currentStepIndex}',
      );
    } else if (update.headingCorrectionPrompt != null) {
      _speak(
        update.headingCorrectionPrompt!,
        priority: SpeechPriority.navigation,
        maxAge: const Duration(seconds: 4),
        isNavigation: true,
        dedupeKey: 'heading_corr',
      );
    }
  }

  void _processDetectionResponse(DetectionResponse resp) {
    sessionLogger.logFrame(
      frameId: resp.frameId,
      roundTripMs: resp.roundTripMs,
      inferenceMs: resp.inferenceMs,
      detectionCount: resp.detections.length,
      source: resp.source.name,
    );

    final tracks = _tracker.updateWithDetections(
      resp.detections,
      now: resp.receivedAt,
      lowTextureBlocked: resp.lowTextureBlocked,
      hfovDeg: AppConfig.cameraHfovDeg,
    );

    _evaluateAndDispatchHazards(
      tracks: tracks,
      rawDetections: resp.detections,
      now: resp.receivedAt,
    );
  }

  void _evaluateMemoryHazards(DateTime now) {
    if (_tracker.activeTracks.isEmpty) return;
    _evaluateAndDispatchHazards(
      tracks: _tracker.activeTracks,
      rawDetections: state.latestDetections,
      now: now,
    );
  }

  void _evaluateAndDispatchHazards({
    required List<TrackedObstacle> tracks,
    required List<Detection> rawDetections,
    required DateTime now,
  }) {
    final routeErr = state.navUpdate?.headingErrorDeg ?? 0.0;
    final gap = _gapFinder.computeGuidance(
      tracks,
      routeHeadingErrorDeg: routeErr,
      hfovDeg: AppConfig.cameraHfovDeg,
    );
    final alerts = _hazardEngine.evaluate(tracks, now: now, gapGuidance: gap);

    state = state.copyWith(
      activeTracks: tracks,
      latestDetections: rawDetections,
      activeAlerts: alerts,
      gapGuidance: gap,
      averageLatencyMs: sessionLogger.averageLatencyMs,
      currentFps: sessionLogger.currentFps,
      isOfflineFallback: detectionClient.isOfflineFallbackActive,
    );

    // Stereo earcon + parking-sensor haptic pulse for closest active hazard
    if (alerts.isNotEmpty) {
      final top = alerts.first;
      earconHaptic.triggerProximityFeedback(
        tier: top.tier,
        distanceM: top.distanceM,
        angleDeg: top.angleDeg,
        earconsEnabled: _settings.earconsEnabled,
        hapticsEnabled: _settings.hapticsEnabled,
      );
    }

    // Blocked path takes CRITICAL priority
    if (gap.blocked && alerts.any((a) => a.tier == HazardTier.critical)) {
      _speak(
        gap.reason,
        priority: SpeechPriority.critical,
        maxAge: const Duration(seconds: 2),
        dedupeKey: 'path_blocked',
      );
      return;
    }

    // Speak top 1–2 prioritized hazards
    for (final alert in alerts) {
      final phrase = HazardEngine.formatAlertPhrase(
        alert,
        unit: _settings.distanceUnit,
        stepLengthM: _settings.stepLengthM,
        verbosity: _settings.verbosity,
        localeCode: _settings.localeCode,
      );
      final priority = switch (alert.tier) {
        HazardTier.critical => SpeechPriority.critical,
        HazardTier.high => SpeechPriority.highHazard,
        HazardTier.medium => SpeechPriority.mediumHazard,
        _ => SpeechPriority.lowHazard,
      };
      _speak(
        phrase,
        priority: priority,
        maxAge: alert.tier == HazardTier.critical
            ? const Duration(seconds: 2)
            : const Duration(seconds: 4),
        dedupeKey: 'hazard_${alert.trackId}',
      );
    }

    // Speak gap steering detail on detailed verbosity when obstacles require steering
    if (_settings.verbosity == VerbosityLevel.detailed &&
        alerts.isEmpty &&
        !gap.blocked &&
        gap.hint != SteeringHint.straight &&
        tracks.any((t) => t.distanceM <= 3.0)) {
      if (_lastGapSpokenAt == null ||
          now.difference(_lastGapSpokenAt!) >= const Duration(seconds: 5)) {
        _lastGapSpokenAt = now;
        _speak(
          gap.reason,
          priority: SpeechPriority.mediumHazard,
          maxAge: const Duration(seconds: 3),
          dedupeKey: 'gap_hint',
        );
      }
    }
  }

  Future<void> _executeGlobalCommand(VoiceCommand cmd) async {
    switch (cmd) {
      case VoiceCommand.stop:
        await emergencyStop();
      case VoiceCommand.repeat:
        await repeatLastInstruction();
      case VoiceCommand.whereAmI:
        await speakWhereAmI();
      case VoiceCommand.howFar:
        await speakHowFar();
      case VoiceCommand.cancelNavigation:
        await cancelNavigation();
      case VoiceCommand.pause:
        await pauseNavigation();
      case VoiceCommand.resume:
        await resumeNavigation();
      case VoiceCommand.sos:
        await triggerSos();
    }
  }

  Future<void> emergencyStop() async {
    await _speechScheduler.flushAndStop();
    if (state.phase == SessionPhase.navigating) {
      state = state.copyWith(
        phase: SessionPhase.paused,
        statusMessage: 'Stopped. Say resume or cancel.',
      );
    }
    await _speak(
      '${_strings.stopImmediately} Navigation paused.',
      priority: SpeechPriority.critical,
    );
  }

  Future<void> repeatLastInstruction() async {
    final navLast = _navEngine?.lastKnownInstruction ?? '';
    if (navLast.isNotEmpty && state.phase == SessionPhase.navigating) {
      await _speak(navLast, priority: SpeechPriority.info);
    } else {
      await _speechScheduler.repeatLast();
    }
  }

  Future<void> speakWhereAmI() async {
    final engine = _navEngine;
    if (engine == null) return;
    final lat = state.navUpdate?.snappedLat ??
        locationSensors.lastGps?.lat ??
        state.graph?.nodes.first.lat;
    final lng = state.navUpdate?.snappedLng ??
        locationSensors.lastGps?.lng ??
        state.graph?.nodes.first.lng;
    if (lat == null || lng == null) {
      await _speak('Current location is not available yet.', priority: SpeechPriority.info);
      return;
    }
    final desc = engine.describeWhereAmI(lat, lng);
    await _speak(desc, priority: SpeechPriority.info);
  }

  Future<void> speakHowFar() async {
    final engine = _navEngine;
    if (engine == null || state.activePlan == null) {
      await _speak('No active navigation route.', priority: SpeechPriority.info);
      return;
    }
    final rem = state.navUpdate?.distanceRemainingM ??
        state.activePlan!.totalDistanceM;
    final desc = engine.describeHowFar(
      remainingM: rem,
      unit: _settings.distanceUnit,
      stepLengthM: _settings.stepLengthM,
      strings: _strings,
    );
    await _speak(desc, priority: SpeechPriority.info);
  }

  Future<void> pauseNavigation() async {
    if (state.phase != SessionPhase.navigating) return;
    state = state.copyWith(
      phase: SessionPhase.paused,
      statusMessage: 'Navigation paused.',
    );
    await _speak(_strings.navigationPaused, priority: SpeechPriority.info);
  }

  Future<void> resumeNavigation() async {
    if (state.phase != SessionPhase.paused) return;
    state = state.copyWith(
      phase: SessionPhase.navigating,
      statusMessage:
          'Navigating to ${state.activePlan?.destination.name ?? ''}',
    );
    await _speak(_strings.navigationResumed, priority: SpeechPriority.info);
  }

  Future<void> cancelNavigation() async {
    await _stopNavigationStreams();
    await _speechScheduler.flushAndStop();
    _navEngine?.clearRoute();
    _tracker.reset();
    _hazardEngine.reset();
    state = state.copyWith(
      phase: SessionPhase.welcome,
      clearActivePlan: true,
      clearNavUpdate: true,
      clearPendingDestination: true,
      clearGapGuidance: true,
      activeTracks: const [],
      latestDetections: const [],
      activeAlerts: const [],
      isDemoMode: false,
      demoCaption: '',
      statusMessage: 'Navigation cancelled. Ready for a new destination.',
    );
    await _speak(_strings.navigationCancelled, priority: SpeechPriority.info);
  }

  Future<void> triggerSos() async {
    final lat = state.navUpdate?.snappedLat ?? locationSensors.lastGps?.lat;
    final lng = state.navUpdate?.snappedLng ?? locationSensors.lastGps?.lng;
    final acc = locationSensors.lastGps?.accuracyM;

    await _speak(
      _strings.sosTriggered(_settings.emergencyContactName.isNotEmpty
          ? _settings.emergencyContactName
          : _settings.emergencyContactPhone),
      priority: SpeechPriority.urgentSystem,
    );

    final result = await sosService.triggerSos(
      contactPhone: _settings.emergencyContactPhone,
      contactName: _settings.emergencyContactName,
      lat: lat,
      lng: lng,
      accuracyM: acc,
      callFallback: true,
    );

    await sessionLogger.logEvent('sos_triggered', {
      'method': result.method,
      'dispatched': result.dispatched,
      'lat': lat,
      'lng': lng,
    });
  }

  /// Handles phone calls & app switching interruptions cleanly.
  Future<void> onAppLifecycleChanged(AppLifecycleState lifecycleState) async {
    if (lifecycleState == AppLifecycleState.inactive ||
        lifecycleState == AppLifecycleState.paused) {
      if (state.phase == SessionPhase.navigating && !state.isDemoMode) {
        _pausedByLifecycle = true;
        await cameraService.stopStreaming();
      }
    } else if (lifecycleState == AppLifecycleState.resumed) {
      if (_pausedByLifecycle && state.phase == SessionPhase.navigating) {
        _pausedByLifecycle = false;
        await _startLiveStreams();
        await _speak(
          'GuideSight resumed. ${_navEngine?.lastKnownInstruction ?? ''}',
          priority: SpeechPriority.info,
        );
      }
    }
  }

  Future<void> _stopNavigationStreams() async {
    demoReplay.stop();
    await _gpsSub?.cancel();
    await _compassSub?.cancel();
    await _stepSub?.cancel();
    await _gyroSub?.cancel();
    await _shakeSub?.cancel();
    _gpsSub = null;
    _compassSub = null;
    _stepSub = null;
    _gyroSub = null;
    _shakeSub = null;
    if (enableHardwareSideEffects) {
      await cameraService.stopStreaming();
      await locationSensors.stop();
      await safetyService.stopNavigationForeground();
    }
  }

  Future<void> _speak(
    String text, {
    required SpeechPriority priority,
    Duration maxAge = const Duration(seconds: 4),
    bool isNavigation = false,
    String? dedupeKey,
  }) async {
    await _speechScheduler.enqueue(
      text: text,
      priority: priority,
      maxAge: maxAge,
      isNavigation: isNavigation,
      dedupeKey: dedupeKey,
    );
  }

  @override
  void dispose() {
    _volumeSub?.cancel();
    _stopNavigationStreams();
    _speechScheduler.dispose();
    super.dispose();
  }
}
