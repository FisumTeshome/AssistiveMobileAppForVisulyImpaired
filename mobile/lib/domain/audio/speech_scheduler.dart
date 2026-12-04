import 'dart:async';

import '../../data/models/hazard_models.dart';
import '../../data/services/tts_service.dart';

typedef ClockNow = DateTime Function();

/// Pure-Dart single-channel priority speech scheduler.
///
/// Guarantees:
/// 1. Only one utterance plays at a time (zero overlapping audio).
/// 2. CRITICAL alerts interrupt and flush lower-priority speech immediately.
/// 3. Stale messages are dropped instead of spoken late.
/// 4. Navigation prompts delayed while a hazard is active are merged cleanly
///    into a single concise utterance (e.g. "Chair ahead, 1 meter. Then turn left in 10 meters.").
class SpeechScheduler {
  SpeechScheduler({
    required this.backend,
    ClockNow? clock,
    this.navMergeWindow = const Duration(seconds: 5),
    this.onSpoken,
  }) : _now = clock ?? DateTime.now;

  final SpeechOutputBackend backend;
  final ClockNow _now;
  final Duration navMergeWindow;
  final void Function(SpeechItem item)? onSpoken;

  final List<SpeechItem> _queue = [];
  SpeechItem? _activeItem;
  bool _isSpeaking = false;
  int _sequence = 0;
  String _lastSpokenText = '';
  bool _disposed = false;

  bool get isSpeaking => _isSpeaking;
  SpeechItem? get activeItem => _activeItem;
  List<SpeechItem> get pendingQueue => List.unmodifiable(_queue);
  String get lastSpokenText => _lastSpokenText;

  /// Enqueues an utterance at [priority].
  Future<void> enqueue({
    required String text,
    required SpeechPriority priority,
    Duration maxAge = const Duration(seconds: 4),
    bool isNavigation = false,
    String? dedupeKey,
  }) async {
    if (_disposed) return;
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;

    final now = _now();
    _purgeExpired(now);

    final item = SpeechItem(
      id: 'utt_${++_sequence}',
      text: trimmed,
      priority: priority,
      createdAt: now,
      maxAge: maxAge,
      isNavigation: isNavigation,
      dedupeKey: dedupeKey,
    );

    // Replace duplicate queued item with fresher version
    if (dedupeKey != null) {
      _queue.removeWhere((e) => e.dedupeKey == dedupeKey);
    }

    // CRITICAL or URGENT_SYSTEM interrupts lower-priority speech and flushes lower queue entries
    if (priority == SpeechPriority.critical) {
      _queue.removeWhere((e) => e.priority.index > SpeechPriority.critical.index);
      _queue.insert(0, item);
      if (_isSpeaking &&
          _activeItem != null &&
          _activeItem!.priority.index > SpeechPriority.critical.index) {
        await backend.stop();
      }
      _pump();
      return;
    }

    if (priority == SpeechPriority.urgentSystem &&
        _isSpeaking &&
        _activeItem != null &&
        _activeItem!.priority.index > SpeechPriority.urgentSystem.index) {
      _queue.insert(0, item);
      await backend.stop();
      _pump();
      return;
    }

    // Insert maintaining priority order (lowest enum index = highest priority)
    var insertIdx = _queue.length;
    for (var i = 0; i < _queue.length; i++) {
      if (item.priority.index < _queue[i].priority.index) {
        insertIdx = i;
        break;
      }
    }
    _queue.insert(insertIdx, item);
    _pump();
  }

  /// Repeats the last spoken instruction (for the "repeat" voice command).
  Future<void> repeatLast() async {
    if (_lastSpokenText.isEmpty) return;
    await enqueue(
      text: _lastSpokenText,
      priority: SpeechPriority.info,
      maxAge: const Duration(seconds: 6),
    );
  }

  /// Immediately stops speech and drops all queued messages.
  Future<void> flushAndStop() async {
    _queue.clear();
    _activeItem = null;
    await backend.stop();
  }

  void _purgeExpired(DateTime now) {
    _queue.removeWhere((item) => item.isExpired(now));
  }

  void _pump() {
    if (_isSpeaking || _disposed) return;
    _drainNext();
  }

  Future<void> _drainNext() async {
    if (_isSpeaking || _disposed) return;
    _isSpeaking = true;

    try {
      while (_queue.isNotEmpty && !_disposed) {
        final now = _now();
        _purgeExpired(now);
        if (_queue.isEmpty) break;

        var next = _queue.removeAt(0);

        // Merge a queued navigation prompt onto a high/medium hazard alert if fresh!
        if (_isHazardPriority(next.priority)) {
          final navIdx = _queue.indexWhere(
            (e) =>
                e.isNavigation &&
                now.difference(e.createdAt) <= navMergeWindow,
          );
          if (navIdx != -1) {
            final navItem = _queue.removeAt(navIdx);
            final mergedText = _mergeHazardAndNav(next.text, navItem.text);
            next = SpeechItem(
              id: next.id,
              text: mergedText,
              priority: next.priority,
              createdAt: next.createdAt,
              maxAge: next.maxAge,
              isNavigation: false,
              dedupeKey: next.dedupeKey,
            );
          }
        }

        _activeItem = next;
        _lastSpokenText = next.text;
        onSpoken?.call(next);

        await backend.speak(next.text);
        _activeItem = null;
      }
    } finally {
      _isSpeaking = false;
      _activeItem = null;
    }
  }

  static bool _isHazardPriority(SpeechPriority p) {
    return p == SpeechPriority.critical ||
        p == SpeechPriority.highHazard ||
        p == SpeechPriority.mediumHazard;
  }

  static String _mergeHazardAndNav(String hazardText, String navText) {
    final cleanHazard = hazardText.endsWith('.') || hazardText.endsWith('!')
        ? hazardText
        : '$hazardText.';
    final loweredNav = navText.isEmpty
        ? ''
        : navText[0].toLowerCase() + navText.substring(1);
    return '$cleanHazard Then $loweredNav';
  }

  void dispose() {
    _disposed = true;
    _queue.clear();
  }
}

