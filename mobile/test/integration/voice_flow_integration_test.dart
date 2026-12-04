import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guidesight/app.dart';
import 'package:guidesight/core/logging/session_logger.dart';
import 'package:guidesight/data/models/detection.dart';
import 'package:guidesight/data/models/hazard_models.dart';
import 'package:guidesight/data/models/map_graph.dart';
import 'package:guidesight/data/models/navigation_models.dart';
import 'package:guidesight/data/models/settings_model.dart';
import 'package:guidesight/data/repositories/detection_repository.dart';
import 'package:guidesight/data/repositories/map_repository.dart';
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
import 'package:guidesight/data/repositories/settings_repository.dart';

class MockSpeechInput implements SpeechInputService {
  final List<String?> scriptedReplies;
  int _idx = 0;

  MockSpeechInput(this.scriptedReplies);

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
  }) async {
    if (_idx >= scriptedReplies.length) return null;
    final reply = scriptedReplies[_idx++];
    if (reply != null) onPartial?.call(reply);
    return reply;
  }

  @override
  Future<void> stop() async {}
}

class RecordingTts implements SpeechOutputBackend {
  final List<String> utterances = [];

  @override
  Future<void> configure({
    required double speechRate,
    required double volume,
    required String localeTag,
  }) async {}

  @override
  Future<void> speak(String text) async {
    utterances.add(text);
  }

  @override
  Future<void> stop() async {}
}

class NoOpEarconHaptic extends EarconHapticService {
  @override
  Future<void> playListeningTone({bool earconsEnabled = true}) async {}

  @override
  Future<void> playConfirmTone({bool earconsEnabled = true}) async {}

  @override
  Future<void> triggerProximityFeedback({
    required HazardTier tier,
    required double distanceM,
    required double angleDeg,
    required bool earconsEnabled,
    required bool hapticsEnabled,
    double hfovDeg = 62.0,
  }) async {}

  @override
  Future<void> triggerSosVibration() async {}
}

class MockDetectionClient implements DetectionClient {
  @override
  bool get isInFlight => false;

  @override
  bool get isOfflineFallbackActive => false;

  @override
  Future<bool> checkHealth() async => true;

  @override
  Future<DetectionResponse?> detectFrame(
    EncodedCameraFrame frame, {
    double hfovDeg = 62.0,
    double vfovDeg = 48.0,
    void Function()? onConnectionLost,
    void Function()? onConnectionRestored,
  }) async {
    return DetectionResponse(
      frameId: frame.frameId.toString(),
      inferenceMs: 42.0,
      imageW: frame.width,
      imageH: frame.height,
      detections: const [
        Detection(
          label: 'chair',
          confidence: 0.91,
          bbox: BoundingBox(x1: 0.38, y1: 0.45, x2: 0.62, y2: 0.85),
          distanceM: 1.4,
          direction: DetectionDirection.center,
          angleDeg: 0.0,
        ),
      ],
      receivedAt: DateTime.now(),
      roundTripMs: 55.0,
    );
  }
}

class MemoryMapRepository extends MapRepository {
  @override
  Future<LocalMapGraph> loadGraph() async {
    final jsonStr = File('assets/maps/campus_graph.json').readAsStringSync();
    return loadFromJsonString(jsonStr);
  }
}

class InMemorySettingsRepository extends SettingsRepository {
  UserSettings stored = const UserSettings(onboardingCompleted: true);

  @override
  Future<UserSettings> load() async => stored;

  @override
  Future<void> save(UserSettings settings) async {
    stored = settings;
  }
}

void main() {
  group('Full Voice Flow Integration Test (mocked STT, TTS & backend)', () {
    test('disambiguation -> reject -> 3 failures offer nearby -> confirm -> navigate -> obstacle alert -> commands', () async {
      final tts = RecordingTts();
      final stt = MockSpeechInput(const [
        'library', // ambiguous: Main Library vs Law Library
      ]);
      final earcon = NoOpEarconHaptic();
      final tempDir = await Directory.systemTemp.createTemp('gs_test_');
      final controller = SessionController(
        mapRepository: MemoryMapRepository(),
        speechInput: stt,
        ttsBackend: tts,
        earconHaptic: earcon,
        locationSensors: LocationSensorService(),
        cameraService: CameraFrameService(),
        detectionClient: MockDetectionClient(),
        safetyService: ForegroundSafetyService(),
        sosService: SosService(earconHaptic: earcon),
        demoReplay: DemoReplayService(),
        sessionLogger: SessionLogger(overrideDirectory: tempDir),
        readSettings: () => const UserSettings(onboardingCompleted: true),
        enableHardwareSideEffects: false,
      );

      // 1. Initialize -> welcome + asks "Where do you want to go?" -> STT returns "library"
      await controller.initialize(autoSpeakWelcome: true);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(
        tts.utterances.any((u) => u.contains('Where do you want to go')),
        isTrue,
      );
      expect(controller.state.phase, SessionPhase.disambiguating);
      expect(
        tts.utterances.any((u) => u.contains('Did you mean')),
        isTrue,
      );

      // 2. Pick option 1 ("Main Library") -> enters confirmation
      await controller.handleSpokenInput('Main Library');
      expect(controller.state.phase, SessionPhase.confirmingDestination);
      expect(controller.state.pendingDestination?.name, 'Main Library');
      expect(
        tts.utterances.last,
        contains('You said Main Library. Say yes to confirm'),
      );

      // 3. Say "no" + two unmatched tries -> 3 failures -> offers nearby destinations!
      await controller.handleSpokenInput('no');
      expect(controller.state.failedMatchAttempts, 1);
      await controller.handleSpokenInput('zzzz unknown');
      expect(controller.state.failedMatchAttempts, 2);
      await controller.handleSpokenInput('blorf unknown');
      expect(controller.state.phase, SessionPhase.listingNearby);
      expect(controller.state.nearbyDestinations, isNotEmpty);
      expect(
        tts.utterances.any((u) => u.contains('Nearby destinations')),
        isTrue,
      );

      // 4. Select "Main Library" and confirm with "yes" -> computes A* route & starts navigation
      await controller.handleSpokenInput('Main Library');
      expect(controller.state.phase, SessionPhase.confirmingDestination);
      await controller.handleSpokenInput('yes');
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(controller.state.phase, SessionPhase.navigating);
      expect(controller.state.activePlan, isNotNull);
      expect(
        tts.utterances.any((u) => u.contains('Route to Main Library ready')),
        isTrue,
      );

      // 5. Inject GPS & obstacle detection -> hazard alert spoken + logged!
      final now = DateTime.now();
      controller.injectGpsForTest(
        GpsSample(lat: 9.0462, lng: 38.7635, accuracyM: 4.0, timestamp: now),
        compassDeg: 0.0,
      );
      controller.injectDetectionForTest(
        DetectionResponse(
          frameId: '1',
          inferenceMs: 45.0,
          imageW: 640,
          imageH: 480,
          detections: const [
            Detection(
              label: 'chair',
              confidence: 0.93,
              bbox: BoundingBox(x1: 0.38, y1: 0.44, x2: 0.62, y2: 0.85),
              distanceM: 1.4,
              direction: DetectionDirection.center,
              angleDeg: 0.0,
            ),
          ],
          receivedAt: now,
          roundTripMs: 60.0,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(controller.state.activeAlerts, isNotEmpty);
      expect(
        tts.utterances.any((u) => u.toLowerCase().contains('chair ahead')),
        isTrue,
      );

      // 6. Test always-on voice commands during navigation
      await controller.handleSpokenInput('where am I');
      expect(
        tts.utterances.any((u) => u.contains('Central Promenade')),
        isTrue,
      );

      await controller.handleSpokenInput('how far');
      expect(
        tts.utterances.any((u) => u.contains('remaining to Main Library')),
        isTrue,
      );

      await controller.handleSpokenInput('pause');
      expect(controller.state.phase, SessionPhase.paused);

      await controller.handleSpokenInput('resume');
      expect(controller.state.phase, SessionPhase.navigating);

      await controller.handleSpokenInput('cancel navigation');
      expect(controller.state.phase, SessionPhase.welcome);

      controller.dispose();
      await tempDir.delete(recursive: true);
    });

    testWidgets('renders high-contrast Onboarding -> Home -> Confirmation flow', (tester) async {
      final tts = RecordingTts();
      final earcon = NoOpEarconHaptic();
      final settingsRepo = InMemorySettingsRepository()
        ..stored = const UserSettings(onboardingCompleted: false);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settingsRepo),
            mapRepositoryProvider.overrideWithValue(MemoryMapRepository()),
            speechInputProvider.overrideWithValue(MockSpeechInput(const [null])),
            ttsBackendProvider.overrideWithValue(tts),
            earconHapticProvider.overrideWithValue(earcon),
            detectionClientProvider.overrideWithValue(MockDetectionClient()),
            settingsProvider.overrideWith(
              (ref) => SettingsController(settingsRepo),
            ),
            sessionProvider.overrideWith(
              (ref) => SessionController(
                mapRepository: ref.watch(mapRepositoryProvider),
                speechInput: ref.watch(speechInputProvider),
                ttsBackend: ref.watch(ttsBackendProvider),
                earconHaptic: ref.watch(earconHapticProvider),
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
      await container.read(settingsProvider.notifier).load();
      await container
          .read(sessionProvider.notifier)
          .initialize(autoSpeakWelcome: false);
      await tester.pumpAndSettle();

      // Onboarding shows safety disclaimer & holding tip
      expect(find.text('Important Safety Notice'), findsOneWidget);
      expect(find.text('How to Hold Your Phone'), findsOneWidget);
      expect(find.text('I Understand & Start GuideSight'), findsOneWidget);

      // Tap continue -> transitions to Home screen
      await tester.ensureVisible(find.text('I Understand & Start GuideSight'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('I Understand & Start GuideSight'));
      await tester.pumpAndSettle();
      expect(find.text('Speak Destination or Command'), findsOneWidget);
      expect(find.text('HOLD FOR EMERGENCY SOS'), findsOneWidget);
    });
  });
}
