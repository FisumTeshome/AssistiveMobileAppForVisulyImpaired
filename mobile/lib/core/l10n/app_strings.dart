import '../../data/models/settings_model.dart';

/// Extensible localization layer for GuideSight spoken and visual strings.
///
/// Defaults to English (`en`), with built-in templates for Amharic (`am`) and
/// Spanish (`es`). Speech engines switch locales automatically if installed
/// on the device, otherwise gracefully falling back to `en-US`.
class AppStrings {
  const AppStrings(this.localeCode);

  final String localeCode;

  static const List<({String code, String label, String ttsLocale})>
      supportedLocales = [
    (code: 'en', label: 'English', ttsLocale: 'en-US'),
    (code: 'am', label: 'አማርኛ (Amharic)', ttsLocale: 'am-ET'),
    (code: 'es', label: 'Español (Spanish)', ttsLocale: 'es-ES'),
  ];

  String get ttsLocaleTag {
    for (final loc in supportedLocales) {
      if (loc.code == localeCode) return loc.ttsLocale;
    }
    return 'en-US';
  }

  String get appTitle => 'GuideSight';

  String get safetyDisclaimer => switch (localeCode) {
        'es' =>
          'GuideSight es una ayuda de navegación y detección de obstáculos. Nunca reemplaza un bastón blanco ni un perro guía.',
        'am' =>
          'GuideSight የመንገድ እና የእንቅፋት ማስጠንቀቂያ ረዳት ነው። ነጭ ዘንግ ወይም መሪ ውሻን በፍጹም አይተካም።',
        _ =>
          'GuideSight is an assistive navigation and obstacle-awareness aid. It never replaces a white cane or a guide dog.',
      };

  String get phoneHoldingTip => switch (localeCode) {
        'es' =>
          'Sostenga el teléfono en posición vertical a la altura del pecho con la cámara trasera mirando hacia adelante, o use un soporte de pecho.',
        'am' =>
          'ስልኩን በደረትዎ ከፍታ ቀጥ አድርገው የኋላ ካሜራውን ወደ ፊት ያዙሩት፣ ወይም የደረት መያዣ ይጠቀሙ።',
        _ =>
          'Hold your phone upright at chest height with the rear camera facing forward, or use a chest mount.',
      };

  String get welcomePrompt => switch (localeCode) {
        'es' =>
          'Bienvenido a GuideSight. Sostenga el teléfono a la altura del pecho. Puede decir detener, repetir o cancelar en cualquier momento.',
        'am' =>
          'እንኳን ወደ GuideSight በደህና መጡ። ስልኩን በደረት ከፍታ ይያዙት። በማንኛውም ጊዜ አቁም፣ ድገም ወይም ሰርዝ ማለት ይችላሉ።',
        _ =>
          'Welcome to GuideSight. Hold your phone upright at chest height facing forward. You can say stop, repeat, where am I, or cancel navigation at any time.',
      };

  String get askDestination => switch (localeCode) {
        'es' => '¿A dónde quiere ir?',
        'am' => 'ወዴት መሄድ ይፈልጋሉ?',
        _ => 'Where do you want to go?',
      };

  String confirmDestination(String name) => switch (localeCode) {
        'es' =>
          'Dijo $name. Diga sí para confirmar o no para intentar de nuevo.',
        'am' => '$name ብለዋል። ለማረጋገጥ አዎ ይበሉ ወይም እንደገና ለመሞከር አይ ይበሉ።',
        _ =>
          'You said $name. Say yes to confirm or no to try again. You can also press volume up for yes, or volume down for no.',
      };

  String disambiguatePrompt(String optionA, String optionB) => switch (localeCode) {
        'es' => '¿Quiso decir $optionA o $optionB?',
        'am' => '$optionA ወይስ $optionB ማለትዎ ነው?',
        _ => 'Did you mean $optionA or $optionB?',
      };

  String get retryDestinationPrompt => switch (localeCode) {
        'es' => 'No encontré ese lugar. Por favor diga el destino de nuevo.',
        'am' => 'ያንን ቦታ ማግኘት አልቻልኩም። እባክዎ መድረሻዎን እንደገና ይናገሩ።',
        _ => 'I could not match that destination. Please say where you want to go again.',
      };

  String offerNearbyDestinations(List<String> names) {
    final joined = names.join(', ');
    return switch (localeCode) {
      'es' => 'Lugares cercanos disponibles: $joined. Diga el nombre de uno.',
      'am' => 'በአቅራቢያ ያሉ መድረሻዎች፡ $joined። የአንዱን ስም ይናገሩ።',
      _ =>
        'Having trouble matching. Nearby destinations are: $joined. Say the name of one, or tap a destination button.',
    };
  }

  String routeSummary({
    required String destinationName,
    required double distanceM,
    required Duration eta,
    required DistanceUnit unit,
    required double stepLengthM,
  }) {
    final distText = formatDistance(distanceM, unit, stepLengthM);
    final mins = eta.inMinutes.clamp(1, 999);
    return switch (localeCode) {
      'es' =>
        'Ruta hacia $destinationName lista. Distancia $distText, tiempo estimado $mins minutos. Iniciando navegación.',
      'am' =>
        'ወደ $destinationName መንገድ ተዘጋጅቷል። ርቀት $distText፣ የሚፈጀው ጊዜ $mins ደቂቃ። ጉዞ እየጀመረ ነው።',
      _ =>
        'Route to $destinationName ready. Distance $distText, about $mins minute${mins == 1 ? '' : 's'} walking. Starting navigation.',
    };
  }

  String formatDistance(
    double meters,
    DistanceUnit unit,
    double stepLengthM,
  ) {
    if (unit == DistanceUnit.steps) {
      final safeStep = stepLengthM.clamp(0.4, 1.2);
      final steps = (meters / safeStep).round().clamp(1, 99999);
      return '$steps step${steps == 1 ? '' : 's'}';
    }
    if (meters < 2.0) {
      return '${meters.toStringAsFixed(1)} meters';
    }
    final rounded = meters.round();
    return '$rounded meter${rounded == 1 ? '' : 's'}';
  }

  String get connectionLostStop => switch (localeCode) {
        'es' => 'Conexión perdida, por favor deténgase. Cambiando a detección local.',
        'am' => 'ግንኙነት ተቋርጧል፣ እባክዎ ይቁሙ። ወደ ስልክ ውስጥ መፈተሻ እየተቀየረ ነው።',
        _ => 'Connection lost, please stop. Switching to on-device fallback.',
      };

  String get connectionRestored => switch (localeCode) {
        'es' => 'Conexión restaurada.',
        'am' => 'ግንኙነት ተመልሷል።',
        _ => 'Server connection restored.',
      };

  String get lowBatteryWarning => switch (localeCode) {
        'es' => 'Advertencia: batería baja. Considere guardar batería o finalizar la ruta.',
        'am' => 'ማስጠንቀቂያ፡ ባትሪ ዝቅተኛ ነው።',
        _ => 'Warning: low battery. Please plan to stop safely soon.',
      };

  String get noInternetWarning => switch (localeCode) {
        'es' => 'Sin conexión a internet. Usando detección local reducida.',
        'am' => 'ኢንተርኔት የለም። የስልኩን መፈተሻ እየተጠቀመ ነው።',
        _ => 'No internet connection. Local map works offline, using on-device obstacle fallback.',
      };

  String get poorGpsWarning => switch (localeCode) {
        'es' => 'Señal GPS débil. Manteniendo las últimas instrucciones.',
        'am' => 'የጂፒኤስ ምልክት ደካማ ነው። የመጨረሻውን አቅጣጫ ይከተሉ።',
        _ => 'GPS signal is weak. Keeping your last known direction; move cautiously.',
      };

  String get lostCameraWarning => switch (localeCode) {
        'es' => 'Cámara interrumpida. Por favor deténgase.',
        'am' => 'ካሜራ ተቋርጧል። እባክዎ ይቁሙ።',
        _ => 'Camera feed interrupted. Please stop while camera restarts.',
      };

  String get navigationPaused => 'Navigation paused. Say resume to continue.';
  String get navigationResumed => 'Navigation resumed.';
  String get navigationCancelled => 'Navigation cancelled.';
  String get stopImmediately => 'Stop.';

  String sosTriggered(String contact) => contact.isEmpty
      ? 'Emergency SOS triggered. No emergency contact is saved. Opening dialer.'
      : 'Emergency SOS triggered. Sending your live location to $contact.';
}

