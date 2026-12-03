import 'dart:async';

import 'package:flutter_tts/flutter_tts.dart';

/// Abstract TTS backend so [SpeechScheduler] can be tested in pure Dart
/// without platform channels.
abstract class SpeechOutputBackend {
  Future<void> configure({
    required double speechRate,
    required double volume,
    required String localeTag,
  });

  /// Speaks [text] and completes when speech finishes or is stopped.
  Future<void> speak(String text);

  /// Immediately halts current utterance (used for CRITICAL interrupt).
  Future<void> stop();
}

class DeviceTtsService implements SpeechOutputBackend {
  DeviceTtsService({FlutterTts? tts}) : _tts = tts ?? FlutterTts() {
    _tts.awaitSpeakCompletion(true);
  }

  final FlutterTts _tts;
  bool _initialized = false;

  Future<void> _ensureInit() async {
    if (_initialized) return;
    _initialized = true;
    try {
      await _tts.awaitSpeakCompletion(true);
      await _tts.setPitch(1.0);
    } catch (_) {}
  }

  @override
  Future<void> configure({
    required double speechRate,
    required double volume,
    required String localeTag,
  }) async {
    await _ensureInit();
    try {
      await _tts.setSpeechRate(speechRate.clamp(0.25, 0.9));
      await _tts.setVolume(volume.clamp(0.1, 1.0));
      final available = await _tts.isLanguageAvailable(localeTag);
      if (available == true) {
        await _tts.setLanguage(localeTag);
      } else {
        await _tts.setLanguage('en-US');
      }
    } catch (_) {}
  }

  @override
  Future<void> speak(String text) async {
    await _ensureInit();
    try {
      await _tts.speak(text);
    } catch (_) {}
  }

  @override
  Future<void> stop() async {
    try {
      await _tts.stop();
    } catch (_) {}
  }
}

