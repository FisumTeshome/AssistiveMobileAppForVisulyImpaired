import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logging/session_logger.dart';
import '../../data/models/settings_model.dart';
import '../../data/repositories/detection_repository.dart';
import '../../data/repositories/map_repository.dart';
import '../../data/repositories/settings_repository.dart';
import '../../data/services/camera_frame_service.dart';
import '../../data/services/demo_replay_service.dart';
import '../../data/services/earcon_haptic_service.dart';
import '../../data/services/foreground_safety_service.dart';
import '../../data/services/location_sensor_service.dart';
import '../../data/services/sos_service.dart';
import '../../data/services/speech_recognition_service.dart';
import '../../data/services/tflite_detector_service.dart';
import '../../data/services/tts_service.dart';
import 'session_controller.dart';
import 'settings_controller.dart';

final mapRepositoryProvider = Provider<MapRepository>((ref) => MapRepository());

final settingsRepositoryProvider =
    Provider<SettingsRepository>((ref) => SettingsRepository());

final settingsProvider =
    StateNotifierProvider<SettingsController, UserSettings>((ref) {
  final controller = SettingsController(ref.watch(settingsRepositoryProvider));
  return controller;
});

final speechInputProvider =
    Provider<SpeechInputService>((ref) => DeviceSpeechInputService());

final ttsBackendProvider =
    Provider<SpeechOutputBackend>((ref) => DeviceTtsService());

final earconHapticProvider = Provider<EarconHapticService>((ref) {
  final service = EarconHapticService();
  ref.onDispose(service.dispose);
  return service;
});

final locationSensorProvider = Provider<LocationSensorService>((ref) {
  final service = LocationSensorService();
  ref.onDispose(service.dispose);
  return service;
});

final cameraFrameServiceProvider = Provider<CameraFrameService>((ref) {
  final service = CameraFrameService();
  ref.onDispose(service.dispose);
  return service;
});

final onDeviceDetectorProvider = Provider<OnDeviceDetectorService>((ref) {
  final service = OnDeviceDetectorService();
  ref.onDispose(service.dispose);
  return service;
});

final detectionClientProvider = Provider<DetectionClient>((ref) {
  final repo = DetectionRepository(
    onDeviceFallback: ref.watch(onDeviceDetectorProvider),
  );
  ref.onDispose(repo.dispose);
  return repo;
});

final foregroundSafetyProvider = Provider<ForegroundSafetyService>((ref) {
  final service = ForegroundSafetyService();
  ref.onDispose(service.dispose);
  return service;
});

final sosServiceProvider = Provider<SosService>((ref) {
  return SosService(earconHaptic: ref.watch(earconHapticProvider));
});

final demoReplayProvider = Provider<DemoReplayService>((ref) {
  final service = DemoReplayService();
  ref.onDispose(service.stop);
  return service;
});

final sessionLoggerProvider = Provider<SessionLogger>((ref) => SessionLogger());

final sessionProvider =
    StateNotifierProvider<SessionController, SessionState>((ref) {
  final controller = SessionController(
    mapRepository: ref.watch(mapRepositoryProvider),
    speechInput: ref.watch(speechInputProvider),
    ttsBackend: ref.watch(ttsBackendProvider),
    earconHaptic: ref.watch(earconHapticProvider),
    locationSensors: ref.watch(locationSensorProvider),
    cameraService: ref.watch(cameraFrameServiceProvider),
    detectionClient: ref.watch(detectionClientProvider),
    safetyService: ref.watch(foregroundSafetyProvider),
    sosService: ref.watch(sosServiceProvider),
    demoReplay: ref.watch(demoReplayProvider),
    sessionLogger: ref.watch(sessionLoggerProvider),
    readSettings: () => ref.read(settingsProvider),
  );

  ref.listen<UserSettings>(settingsProvider, (_, next) {
    controller.applySettings(next);
  });

  return controller;
});

