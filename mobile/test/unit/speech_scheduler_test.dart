import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:guidesight/data/models/hazard_models.dart';
import 'package:guidesight/data/services/tts_service.dart';
import 'package:guidesight/domain/audio/speech_scheduler.dart';

class FakeTtsBackend implements SpeechOutputBackend {
  final List<String> spoken = [];
  int stopCount = 0;
  Completer<void>? _activeCompleter;
  bool holdUtterances = false;

  @override
  Future<void> configure({
    required double speechRate,
    required double volume,
    required String localeTag,
  }) async {}

  @override
  Future<void> speak(String text) async {
    spoken.add(text);
    if (holdUtterances) {
      _activeCompleter = Completer<void>();
      await _activeCompleter!.future;
    }
  }

  void finishCurrent() {
    if (_activeCompleter != null && !_activeCompleter!.isCompleted) {
      _activeCompleter!.complete();
    }
  }

  @override
  Future<void> stop() async {
    stopCount++;
    finishCurrent();
  }
}

void main() {
  group('SpeechScheduler', () {
    test('CRITICAL alert interrupts and flushes lower-priority speech', () async {
      final tts = FakeTtsBackend()..holdUtterances = true;
      var fakeNow = DateTime(2026, 1, 1, 12, 0, 0);
      final scheduler = SpeechScheduler(backend: tts, clock: () => fakeNow);

      // Start speaking a navigation prompt
      unawaited(scheduler.enqueue(
        text: 'In 30 meters, turn right.',
        priority: SpeechPriority.navigation,
        isNavigation: true,
      ));
      await Future<void>.delayed(Duration.zero);
      expect(tts.spoken, ['In 30 meters, turn right.']);

      // Queue another low priority item while busy
      unawaited(scheduler.enqueue(
        text: 'Car far ahead.',
        priority: SpeechPriority.lowHazard,
      ));

      // Now enqueue a CRITICAL obstacle alert -> must interrupt and flush low items
      await scheduler.enqueue(
        text: 'Stop! Chair very close ahead, 0.7 meters.',
        priority: SpeechPriority.critical,
      );
      await Future<void>.delayed(Duration.zero);

      expect(tts.stopCount, greaterThanOrEqualTo(1));
      expect(tts.spoken.last, 'Stop! Chair very close ahead, 0.7 meters.');
      expect(scheduler.pendingQueue, isEmpty);

      tts.finishCurrent();
      scheduler.dispose();
    });

    test('drops stale expired messages instead of speaking them late', () async {
      final tts = FakeTtsBackend()..holdUtterances = true;
      var fakeNow = DateTime(2026, 1, 1, 12, 0, 0);
      final scheduler = SpeechScheduler(backend: tts, clock: () => fakeNow);

      unawaited(scheduler.enqueue(
        text: 'First message.',
        priority: SpeechPriority.info,
      ));
      await Future<void>.delayed(Duration.zero);

      unawaited(scheduler.enqueue(
        text: 'Stale chair alert.',
        priority: SpeechPriority.mediumHazard,
        maxAge: const Duration(seconds: 2),
      ));

      // Advance clock 5 seconds before first message ends
      fakeNow = fakeNow.add(const Duration(seconds: 5));
      tts.finishCurrent();
      await Future<void>.delayed(Duration.zero);

      expect(tts.spoken, ['First message.']);
      scheduler.dispose();
    });

    test('merges delayed navigation prompt onto active hazard alert', () async {
      final tts = FakeTtsBackend()..holdUtterances = true;
      var fakeNow = DateTime(2026, 1, 1, 12, 0, 0);
      final scheduler = SpeechScheduler(backend: tts, clock: () => fakeNow);

      // Occupy speaker briefly
      unawaited(scheduler.enqueue(
        text: 'Starting.',
        priority: SpeechPriority.info,
      ));
      await Future<void>.delayed(Duration.zero);

      // Both a navigation prompt and a higher-priority hazard arrive while busy
      unawaited(scheduler.enqueue(
        text: 'Turn left in 10 meters.',
        priority: SpeechPriority.navigation,
        isNavigation: true,
        maxAge: const Duration(seconds: 6),
      ));
      unawaited(scheduler.enqueue(
        text: 'Chair ahead, 1.0 meters.',
        priority: SpeechPriority.highHazard,
        maxAge: const Duration(seconds: 5),
      ));

      tts.holdUtterances = false;
      tts.finishCurrent();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(tts.spoken.length, 2);
      expect(
        tts.spoken[1],
        'Chair ahead, 1.0 meters. Then turn left in 10 meters.',
      );
      scheduler.dispose();
    });
  });
}

