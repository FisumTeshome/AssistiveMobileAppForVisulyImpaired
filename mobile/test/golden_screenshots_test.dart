import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guidesight/app.dart';
import 'package:guidesight/core/logging/session_logger.dart';
import 'package:guidesight/data/models/detection.dart';
import 'package:guidesight/data/models/map_graph.dart';
import 'package:guidesight/data/models/navigation_models.dart';
import 'package:guidesight/data/models/settings_model.dart';
import 'package:guidesight/data/repositories/detection_repository.dart';
import 'package:guidesight/data/repositories/map_repository.dart';
import 'package:guidesight/data/repositories/settings_repository.dart';
import 'package:guidesight/data/services/camera_frame_service.dart';
import 'package:guidesight/data/services/demo_replay_service.dart';
import 'package:guidesight/data/services/earcon_haptic_service.dart';
import 'package:guidesight/data/services/foreground_safety_service.dart';
import 'package:guidesight/data/services/location_sensor_service.dart';
import 'package:guidesight/data/services/sos_service.dart';
import 'package:guidesight/data/services/speech_recognition_service.dart';
import 'package:guidesight/data/services/tts_service.dart';
import 'package:guidesight/presentation/providers/app_providers.dart';
import 'package:guidesight/presentation/providers/session_controller.dart';
import 'package:guidesight/presentation/providers/settings_controller.dart';

class _StubStt implements SpeechInputService {
  @override
  bool get isAvailable => true;
  @override
  bool get isListening => false;
  @override
  Future<bool> initialize() async => true;
  @override
  Future<String?> listenOnce({
    String localeId = 'en_US',
    Duration listenFor = const Duration(seconds: 7),
    Duration pauseFor = const Duration(seconds: 2),
    void Function(String partial)? onPartial,
  }) async =>
      null;
  @override
  Future<void> stop() async {}
}

class _StubTts implements SpeechOutputBackend {
  @override
  Future<void> configure({
    required double speechRate,
    required double volume,
    required String localeTag,
  }) async {}
  @override
  Future<void> speak(String text) async {}
  @override
  Future<void> stop() async {}
}

class _StubMapRepo extends MapRepository {
  @override
  Future<LocalMapGraph> loadGraph() async {
    return loadFromJsonString(
      File('assets/maps/campus_graph.json').readAsStringSync(),
    );
  }
}

class _StubSettingsRepo extends SettingsRepository {
  UserSettings value = const UserSettings(onboardingCompleted: false);
  @override
  Future<UserSettings> load() async => value;
  @override
  Future<void> save(UserSettings settings) async => value = settings;
}

class _StubDetector implements DetectionClient {
  @override
  bool get isInFlight => false;
  @override
  bool get isOfflineFallbackActive => true; // Uses offline vector graph cleanly without network tiles
  @override
  Future<bool> checkHealth() async => true;
  @override
  Future<DetectionResponse?> detectFrame(
    EncodedCameraFrame frame, {
    double hfovDeg = 62.0,
    double vfovDeg = 48.0,
    void Function()? onConnectionLost,
    void Function()? onConnectionRestored,
  }) async =>
      null;
}

const bool _capture = bool.fromEnvironment('CAPTURE_SCREENSHOTS');

void main() {
  testWidgets(
    'capture documentation golden screenshots',
    skip: !_capture,
    (tester) async {
      tester.view.physicalSize = const Size(430, 880);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final settingsRepo = _StubSettingsRepo();
      final earcon = EarconHapticService();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settingsRepo),
            mapRepositoryProvider.overrideWithValue(_StubMapRepo()),
            speechInputProvider.overrideWithValue(_StubStt()),
            ttsBackendProvider.overrideWithValue(_StubTts()),
            earconHapticProvider.overrideWithValue(earcon),
            detectionClientProvider.overrideWithValue(_StubDetector()),
            settingsProvider
                .overrideWith((ref) => SettingsController(settingsRepo)),
            sessionProvider.overrideWith(
              (ref) => SessionController(
                mapRepository: ref.watch(mapRepositoryProvider),
                speechInput: ref.watch(speechInputProvider),
                ttsBackend: ref.watch(ttsBackendProvider),
                earconHaptic: earcon,
                locationSensors: LocationSensorService(),
                cameraService: CameraFrameService(),
                detectionClient: ref.watch(detectionClientProvider),
                safetyService: ForegroundSafetyService(),
                sosService: SosService(earconHaptic: earcon),
                demoReplay: DemoReplayService(),
                sessionLogger: SessionLogger(),
                readSettings: () => ref.read(settingsProvider),
                enableHardwareSideEffects: false,
              ),
            ),
          ],
          child: const GuideSightApp(autoInitialize: false),
        ),
      );

      final container = ProviderScope.containerOf(
        tester.element(find.byType(GuideSightApp)),
      );
      final ctrl = container.read(sessionProvider.notifier);
      await container.read(settingsProvider.notifier).load();
      await ctrl.initialize(autoSpeakWelcome: false);
      await tester.pumpAndSettle();

      // 1. Onboarding screen
      await expectLater(
        find.byType(GuideSightApp),
        matchesGoldenFile('../../docs/assets/onboarding.png'),
      );

      // 2. Voice confirmation screen
      await ctrl.completeOnboarding(requestPermissions: false);
      await ctrl.handleSpokenInput('Main Library');
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(GuideSightApp),
        matchesGoldenFile('../../docs/assets/voice_confirm.png'),
      );

      // 3. Live Navigation + Obstacle + Offline Map screen
      await ctrl.confirmPendingDestination(isDemo: true);
      final now = DateTime.now();
      ctrl.injectGpsForTest(
        GpsSample(lat: 9.0468, lng: 38.7635, accuracyM: 4.0, timestamp: now),
        compassDeg: 0.0,
      );
      ctrl.injectDetectionForTest(
        DetectionResponse(
          frameId: '14',
          inferenceMs: 48.0,
          imageW: 640,
          imageH: 480,
          detections: const [
            Detection(
              label: 'chair',
              confidence: 0.93,
              bbox: BoundingBox(x1: 0.34, y1: 0.44, x2: 0.64, y2: 0.88),
              distanceM: 0.9,
              direction: DetectionDirection.center,
              angleDeg: -2.0,
            ),
            Detection(
              label: 'pole',
              confidence: 0.87,
              bbox: BoundingBox(x1: 0.78, y1: 0.14, x2: 0.88, y2: 0.90),
              distanceM: 2.1,
              direction: DetectionDirection.right,
              angleDeg: 21.0,
            ),
          ],
          receivedAt: now,
          roundTripMs: 62.0,
          source: DetectionSource.demo,
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      await expectLater(
        find.byType(GuideSightApp),
        matchesGoldenFile('../../docs/assets/navigation_demo.png'),
      );
    },
  );
}

