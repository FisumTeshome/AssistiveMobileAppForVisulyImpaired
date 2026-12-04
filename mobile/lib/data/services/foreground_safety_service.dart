import 'dart:async';

import 'package:battery_plus/battery_plus.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// Top-level callback required by `flutter_foreground_task` when running
/// continuous navigation in the Android foreground service.
@pragma('vm:entry-point')
void startGuideSightForegroundCallback() {
  FlutterForegroundTask.setTaskHandler(_GuideSightTaskHandler());
}

class _GuideSightTaskHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}
}

/// Manages wakelock, Android foreground service, battery & internet health
/// monitors, and hardware volume-key confirmation interception.
class ForegroundSafetyService {
  ForegroundSafetyService({
    Battery? battery,
    Connectivity? connectivity,
  })  : _battery = battery ?? Battery(),
        _connectivity = connectivity ?? Connectivity();

  static const _hardwareKeyChannel = MethodChannel('guidesight/hardware_keys');

  final Battery _battery;
  final Connectivity _connectivity;

  Timer? _batteryTimer;
  StreamSubscription<List<ConnectivityResult>>? _connSub;
  final _volumeKeyController = StreamController<String>.broadcast();
  bool _lowBatteryWarned = false;
  bool _offlineWarned = false;
  bool _foregroundInitialized = false;

  Stream<String> get volumeKeyStream => _volumeKeyController.stream;

  void initHardwareKeys() {
    _hardwareKeyChannel.setMethodCallHandler((call) async {
      if (call.method == 'onVolumeKey' && call.arguments is String) {
        _volumeKeyController.add(call.arguments as String);
      }
    });
  }

  Future<void> setVolumeKeyInterception(bool enabled) async {
    try {
      await _hardwareKeyChannel.invokeMethod('setInterceptVolumeKeys', {
        'enabled': enabled,
      });
    } catch (_) {}
  }

  Future<void> startSafetyMonitoring({
    required void Function() onLowBattery,
    required void Function() onNoInternet,
    required void Function() onInternetRestored,
  }) async {
    await stopSafetyMonitoring();

    // Battery poll every 45 seconds
    Future<void> checkBattery() async {
      try {
        final level = await _battery.batteryLevel;
        final state = await _battery.batteryState;
        final charging = state == BatteryState.charging || state == BatteryState.full;
        if (level <= 15 && !charging) {
          if (!_lowBatteryWarned) {
            _lowBatteryWarned = true;
            onLowBattery();
          }
        } else if (level >= 20 || charging) {
          _lowBatteryWarned = false;
        }
      } catch (_) {}
    }

    await checkBattery();
    _batteryTimer = Timer.periodic(const Duration(seconds: 45), (_) {
      checkBattery();
    });

    // Connectivity monitor
    try {
      _connSub = _connectivity.onConnectivityChanged.listen((results) {
        final hasNet = results.any((r) => r != ConnectivityResult.none);
        if (!hasNet && !_offlineWarned) {
          _offlineWarned = true;
          onNoInternet();
        } else if (hasNet && _offlineWarned) {
          _offlineWarned = false;
          onInternetRestored();
        }
      }, onError: (_) {});
    } catch (_) {}
  }

  Future<void> startNavigationForeground({required String destinationName}) async {
    try {
      await WakelockPlus.enable();
    } catch (_) {}

    try {
      if (!_foregroundInitialized) {
        FlutterForegroundTask.init(
          androidNotificationOptions: AndroidNotificationOptions(
            channelId: 'guidesight_navigation',
            channelName: 'GuideSight Navigation',
            channelDescription:
                'Active turn-by-turn guidance and obstacle detection',
            channelImportance: NotificationChannelImportance.LOW,
            priority: NotificationPriority.LOW,
          ),
          iosNotificationOptions: const IOSNotificationOptions(
            showNotification: false,
            playSound: false,
          ),
          foregroundTaskOptions: ForegroundTaskOptions(
            eventAction: ForegroundTaskEventAction.repeat(10000),
            autoRunOnBoot: false,
            allowWakeLock: true,
            allowWifiLock: true,
          ),
        );
        _foregroundInitialized = true;
      }

      final running = await FlutterForegroundTask.isRunningService;
      if (!running) {
        await FlutterForegroundTask.startService(
          serviceId: 4041,
          notificationTitle: 'GuideSight Navigating',
          notificationText: 'Guiding to $destinationName',
          callback: startGuideSightForegroundCallback,
        );
      } else {
        await FlutterForegroundTask.updateService(
          notificationTitle: 'GuideSight Navigating',
          notificationText: 'Guiding to $destinationName',
        );
      }
    } catch (_) {}
  }

  Future<void> stopNavigationForeground() async {
    try {
      await WakelockPlus.disable();
    } catch (_) {}
    try {
      if (await FlutterForegroundTask.isRunningService) {
        await FlutterForegroundTask.stopService();
      }
    } catch (_) {}
  }

  Future<void> stopSafetyMonitoring() async {
    _batteryTimer?.cancel();
    _batteryTimer = null;
    await _connSub?.cancel();
    _connSub = null;
  }

  Future<void> dispose() async {
    await stopSafetyMonitoring();
    await stopNavigationForeground();
    await _volumeKeyController.close();
  }
}

