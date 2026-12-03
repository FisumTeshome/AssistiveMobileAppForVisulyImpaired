enum DistanceUnit { meters, steps }

enum VerbosityLevel { minimal, standard, detailed }

class UserSettings {
  const UserSettings({
    this.speechRate = 0.52,
    this.volume = 1.0,
    this.distanceUnit = DistanceUnit.meters,
    this.verbosity = VerbosityLevel.standard,
    this.criticalDistanceM = 1.0,
    this.highDistanceM = 2.0,
    this.mediumDistanceM = 5.0,
    this.hapticsEnabled = true,
    this.earconsEnabled = true,
    this.emergencyContactName = '',
    this.emergencyContactPhone = '',
    this.stepLengthM = 0.7,
    this.localeCode = 'en',
    this.onboardingCompleted = false,
    this.shakeForSosEnabled = true,
    this.avoidSteps = false,
  });

  final double speechRate;
  final double volume;
  final DistanceUnit distanceUnit;
  final VerbosityLevel verbosity;
  final double criticalDistanceM;
  final double highDistanceM;
  final double mediumDistanceM;
  final bool hapticsEnabled;
  final bool earconsEnabled;
  final String emergencyContactName;
  final String emergencyContactPhone;
  final double stepLengthM;
  final String localeCode;
  final bool onboardingCompleted;
  final bool shakeForSosEnabled;
  final bool avoidSteps;

  UserSettings copyWith({
    double? speechRate,
    double? volume,
    DistanceUnit? distanceUnit,
    VerbosityLevel? verbosity,
    double? criticalDistanceM,
    double? highDistanceM,
    double? mediumDistanceM,
    bool? hapticsEnabled,
    bool? earconsEnabled,
    String? emergencyContactName,
    String? emergencyContactPhone,
    double? stepLengthM,
    String? localeCode,
    bool? onboardingCompleted,
    bool? shakeForSosEnabled,
    bool? avoidSteps,
  }) {
    return UserSettings(
      speechRate: speechRate ?? this.speechRate,
      volume: volume ?? this.volume,
      distanceUnit: distanceUnit ?? this.distanceUnit,
      verbosity: verbosity ?? this.verbosity,
      criticalDistanceM: criticalDistanceM ?? this.criticalDistanceM,
      highDistanceM: highDistanceM ?? this.highDistanceM,
      mediumDistanceM: mediumDistanceM ?? this.mediumDistanceM,
      hapticsEnabled: hapticsEnabled ?? this.hapticsEnabled,
      earconsEnabled: earconsEnabled ?? this.earconsEnabled,
      emergencyContactName: emergencyContactName ?? this.emergencyContactName,
      emergencyContactPhone:
          emergencyContactPhone ?? this.emergencyContactPhone,
      stepLengthM: stepLengthM ?? this.stepLengthM,
      localeCode: localeCode ?? this.localeCode,
      onboardingCompleted: onboardingCompleted ?? this.onboardingCompleted,
      shakeForSosEnabled: shakeForSosEnabled ?? this.shakeForSosEnabled,
      avoidSteps: avoidSteps ?? this.avoidSteps,
    );
  }
}

