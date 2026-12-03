import 'dart:math' as math;
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:vibration/vibration.dart';

import '../../core/config/app_config.dart';
import '../models/hazard_models.dart';

/// Generates pure-Dart PCM WAV earcons with stereo panning (`setBalance`)
/// and parking-sensor haptic pulse feedback whose cadence increases as an
/// obstacle gets closer.
class EarconHapticService {
  EarconHapticService({AudioPlayer? player}) : _player = player;

  AudioPlayer? _player;
  DateTime? _lastPulseAt;
  bool? _hasVibrator;

  AudioPlayer get _activePlayer => _player ??= AudioPlayer();

  // Cached runtime-synthesized PCM WAV clips (no binary asset bloat)
  late final Uint8List _listeningWav = _buildToneSequenceWav([
    (freqHz: 520, durationMs: 70),
    (freqHz: 780, durationMs: 90),
  ]);
  late final Uint8List _confirmWav = _buildToneSequenceWav([
    (freqHz: 660, durationMs: 75),
    (freqHz: 880, durationMs: 110),
  ]);
  late final Uint8List _criticalWav = _buildToneSequenceWav([
    (freqHz: 1180, durationMs: 65),
    (freqHz: 0, durationMs: 35),
    (freqHz: 1180, durationMs: 65),
  ]);
  late final Uint8List _highWav = _buildToneSequenceWav([
    (freqHz: 860, durationMs: 85),
  ]);
  late final Uint8List _mediumWav = _buildToneSequenceWav([
    (freqHz: 600, durationMs: 75),
  ]);

  Future<void> playListeningTone({bool earconsEnabled = true}) async {
    if (!earconsEnabled) return;
    await _playStereo(_listeningWav, pan: 0.0, volume: 0.55);
  }

  Future<void> playConfirmTone({bool earconsEnabled = true}) async {
    if (!earconsEnabled) return;
    await _playStereo(_confirmWav, pan: 0.0, volume: 0.55);
  }

  /// Triggers a parking-sensor stereo earcon and/or vibration pulse whose
  /// repeat rate scales inversely with obstacle distance.
  Future<void> triggerProximityFeedback({
    required HazardTier tier,
    required double distanceM,
    required double angleDeg,
    required bool earconsEnabled,
    required bool hapticsEnabled,
    double hfovDeg = AppConfig.defaultCameraHfovDeg,
  }) async {
    if (tier == HazardTier.none || tier == HazardTier.low) return;

    final minIntervalMs = switch (tier) {
      HazardTier.critical => 320,
      HazardTier.high => (450 + (distanceM - 1.0).clamp(0.0, 1.0) * 350).round(),
      HazardTier.medium =>
        (900 + (distanceM - 2.0).clamp(0.0, 3.0) * 350).round(),
      _ => 2000,
    };

    final now = DateTime.now();
    if (_lastPulseAt != null &&
        now.difference(_lastPulseAt!).inMilliseconds < minIntervalMs) {
      return;
    }
    _lastPulseAt = now;

    // Stereo pan: -1.0 (full left) .. +1.0 (full right)
    final halfFov = math.max(15.0, hfovDeg * 0.5);
    final pan = (angleDeg / halfFov).clamp(-1.0, 1.0);

    if (earconsEnabled) {
      final wav = switch (tier) {
        HazardTier.critical => _criticalWav,
        HazardTier.high => _highWav,
        _ => _mediumWav,
      };
      final vol = switch (tier) {
        HazardTier.critical => 0.9,
        HazardTier.high => 0.72,
        _ => 0.50,
      };
      await _playStereo(wav, pan: pan, volume: vol);
    }

    if (hapticsEnabled) {
      await _triggerVibration(tier);
    }
  }

  Future<void> triggerSosVibration() async {
    if (!await _canVibrate()) return;
    try {
      // SOS Morse pattern (... --- ...)
      await Vibration.vibrate(
        pattern: [0, 120, 80, 120, 80, 120, 150, 350, 100, 350, 100, 350],
      );
    } catch (_) {}
  }

  Future<void> _playStereo(
    Uint8List wavBytes, {
    required double pan,
    required double volume,
  }) async {
    try {
      final p = _activePlayer;
      await p.setBalance(pan.clamp(-1.0, 1.0));
      await p.setVolume(volume.clamp(0.0, 1.0));
      await p.play(BytesSource(wavBytes));
    } catch (_) {}
  }

  Future<bool> _canVibrate() async {
    if (_hasVibrator != null) return _hasVibrator!;
    try {
      _hasVibrator = await Vibration.hasVibrator();
    } catch (_) {
      _hasVibrator = false;
    }
    return _hasVibrator ?? false;
  }

  Future<void> _triggerVibration(HazardTier tier) async {
    if (!await _canVibrate()) return;
    try {
      switch (tier) {
        case HazardTier.critical:
          await Vibration.vibrate(pattern: [0, 130, 60, 130, 60, 160]);
        case HazardTier.high:
          await Vibration.vibrate(pattern: [0, 100, 70, 100]);
        case HazardTier.medium:
          await Vibration.vibrate(duration: 70);
        default:
          break;
      }
    } catch (_) {}
  }

  /// Builds a clean 16-bit mono PCM WAV buffer with cosine fade-in/out envelope.
  static Uint8List _buildToneSequenceWav(
    List<({double freqHz, int durationMs})> segments, {
    int sampleRate = 22050,
  }) {
    final totalSamples = segments.fold<int>(
      0,
      (acc, s) => acc + (sampleRate * s.durationMs ~/ 1000),
    );
    final dataSize = totalSamples * 2;
    final byteData = ByteData(44 + dataSize);

    // RIFF header
    void writeAscii(int offset, String text) {
      for (var i = 0; i < text.length; i++) {
        byteData.setUint8(offset + i, text.codeUnitAt(i));
      }
    }

    writeAscii(0, 'RIFF');
    byteData.setUint32(4, 36 + dataSize, Endian.little);
    writeAscii(8, 'WAVE');
    writeAscii(12, 'fmt ');
    byteData.setUint32(16, 16, Endian.little); // PCM header size
    byteData.setUint16(20, 1, Endian.little); // PCM format
    byteData.setUint16(22, 1, Endian.little); // Mono (panned by player balance)
    byteData.setUint32(24, sampleRate, Endian.little);
    byteData.setUint32(28, sampleRate * 2, Endian.little);
    byteData.setUint16(32, 2, Endian.little);
    byteData.setUint16(34, 16, Endian.little);
    writeAscii(36, 'data');
    byteData.setUint32(40, dataSize, Endian.little);

    var sampleOffset = 0;
    for (final seg in segments) {
      final count = sampleRate * seg.durationMs ~/ 1000;
      final fade = math.min(180, count ~/ 4);
      for (var i = 0; i < count; i++) {
        var sample = 0.0;
        if (seg.freqHz > 0) {
          var env = 1.0;
          if (i < fade) {
            env = i / fade;
          } else if (i > count - fade) {
            env = (count - i) / fade;
          }
          final phase = 2.0 * math.pi * seg.freqHz * i / sampleRate;
          sample = math.sin(phase) * 0.72 * env;
        }
        final pcm = (sample * 32767).round().clamp(-32768, 32767);
        byteData.setInt16(44 + sampleOffset * 2, pcm, Endian.little);
        sampleOffset++;
      }
    }

    return byteData.buffer.asUint8List();
  }

  Future<void> dispose() async {
    try {
      await _player?.dispose();
    } catch (_) {}
  }
}
