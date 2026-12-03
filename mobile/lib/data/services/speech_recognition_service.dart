import 'dart:async';

import 'package:speech_to_text/speech_to_text.dart';

/// Abstract interface so integration tests can drive the full voice flow
/// deterministically with mocked spoken inputs.
abstract class SpeechInputService {
  bool get isAvailable;
  bool get isListening;

  Future<bool> initialize();

  /// Listens for one utterance and returns the recognized text (or null on timeout/cancel).
  Future<String?> listenOnce({
    String localeId = 'en_US',
    Duration listenFor = const Duration(seconds: 7),
    Duration pauseFor = const Duration(seconds: 2),
    void Function(String partial)? onPartial,
  });

  Future<void> stop();
}

class DeviceSpeechInputService implements SpeechInputService {
  DeviceSpeechInputService({SpeechToText? stt}) : _stt = stt ?? SpeechToText();

  final SpeechToText _stt;
  bool _initialized = false;
  bool _available = false;

  @override
  bool get isAvailable => _available;

  @override
  bool get isListening => _stt.isListening;

  @override
  Future<bool> initialize() async {
    if (_initialized) return _available;
    _initialized = true;
    try {
      _available = await _stt.initialize(
        onError: (_) {},
        onStatus: (_) {},
      );
    } catch (_) {
      _available = false;
    }
    return _available;
  }

  @override
  Future<String?> listenOnce({
    String localeId = 'en_US',
    Duration listenFor = const Duration(seconds: 7),
    Duration pauseFor = const Duration(seconds: 2),
    void Function(String partial)? onPartial,
  }) async {
    if (!_initialized) {
      await initialize();
    }
    if (!_available) return null;

    final completer = Completer<String?>();
    String latest = '';

    // Pick requested locale if installed on device, otherwise let engine default.
    String? chosenLocale;
    try {
      final locales = await _stt.locales();
      final normReq = localeId.replaceAll('-', '_').toLowerCase();
      for (final loc in locales) {
        if (loc.localeId.replaceAll('-', '_').toLowerCase() == normReq ||
            loc.localeId.toLowerCase().startsWith(normReq.split('_').first)) {
          chosenLocale = loc.localeId;
          break;
        }
      }
    } catch (_) {}

    final timeoutTimer = Timer(listenFor + const Duration(seconds: 2), () {
      if (!completer.isCompleted) {
        _stt.stop();
        completer.complete(latest.trim().isEmpty ? null : latest.trim());
      }
    });

    try {
      await _stt.listen(
        listenOptions: SpeechListenOptions(
          localeId: chosenLocale,
          listenFor: listenFor,
          pauseFor: pauseFor,
          cancelOnError: true,
          partialResults: true,
        ),
        onResult: (result) {
          latest = result.recognizedWords;
          onPartial?.call(latest);
          if (result.finalResult && !completer.isCompleted) {
            timeoutTimer.cancel();
            completer.complete(latest.trim().isEmpty ? null : latest.trim());
          }
        },
      );
    } catch (_) {
      timeoutTimer.cancel();
      if (!completer.isCompleted) completer.complete(null);
    }

    return completer.future;
  }

  @override
  Future<void> stop() async {
    try {
      await _stt.stop();
    } catch (_) {}
  }
}
