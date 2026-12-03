enum VoiceCommand {
  stop,
  repeat,
  whereAmI,
  howFar,
  cancelNavigation,
  pause,
  resume,
  sos,
}

enum ConfirmationReply { yes, no, unknown }

/// Parses always-on spoken commands and yes/no confirmation replies.
class VoiceCommandParser {
  const VoiceCommandParser._();

  static VoiceCommand? parseGlobalCommand(String raw) {
    final norm = _normalize(raw);
    if (norm.isEmpty) return null;

    if (_matchesAny(norm, const [
      'cancel navigation',
      'cancel route',
      'end navigation',
      'exit navigation',
      'abort navigation',
      'cancelar navegacion',
    ])) {
      return VoiceCommand.cancelNavigation;
    }

    if (_matchesAny(norm, const [
      'where am i',
      'my location',
      'current location',
      'donde estoy',
    ])) {
      return VoiceCommand.whereAmI;
    }

    if (_matchesAny(norm, const [
      'how far',
      'distance left',
      'how much longer',
      'time remaining',
      'cuanto falta',
    ])) {
      return VoiceCommand.howFar;
    }

    if (_matchesAny(norm, const [
      'repeat',
      'say again',
      'say that again',
      'repetir',
    ])) {
      return VoiceCommand.repeat;
    }

    if (_matchesAny(norm, const [
      'pause',
      'pause navigation',
      'hold on',
      'wait',
      'pausar',
    ])) {
      return VoiceCommand.pause;
    }

    if (_matchesAny(norm, const [
      'resume',
      'continue',
      'resume navigation',
      'keep going',
      'reanudar',
    ])) {
      return VoiceCommand.resume;
    }

    if (_matchesAny(norm, const [
      'help me emergency',
      'emergency sos',
      'trigger sos',
      'call emergency',
    ])) {
      return VoiceCommand.sos;
    }

    if (norm == 'stop' ||
        norm == 'halt' ||
        norm == 'detener' ||
        norm.startsWith('stop ')) {
      return VoiceCommand.stop;
    }

    return null;
  }

  static ConfirmationReply parseConfirmation(String raw) {
    final norm = _normalize(raw);
    if (norm.isEmpty) return ConfirmationReply.unknown;
    final words = norm.split(' ');

    const yesTokens = {
      'yes',
      'yeah',
      'yep',
      'yup',
      'confirm',
      'correct',
      'right',
      'ok',
      'okay',
      'sure',
      'si',
      'affirmative',
      'go',
      'start',
    };
    const noTokens = {
      'no',
      'nope',
      'nah',
      'cancel',
      'wrong',
      'retry',
      'again',
      'negative',
      'back',
    };

    for (final w in words) {
      if (noTokens.contains(w)) return ConfirmationReply.no;
    }
    for (final w in words) {
      if (yesTokens.contains(w)) return ConfirmationReply.yes;
    }
    return ConfirmationReply.unknown;
  }

  static String _normalize(String raw) {
    return raw
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static bool _matchesAny(String text, List<String> phrases) {
    for (final phrase in phrases) {
      if (text == phrase || text.contains(phrase)) return true;
    }
    return false;
  }
}

