import 'package:shared_preferences/shared_preferences.dart';

import '../models/settings_model.dart';

class SettingsRepository {
  static const _kSpeechRate = 'gs_speech_rate';
  static const _kVolume = 'gs_volume';
  static const _kDistanceUnit = 'gs_distance_unit';
  static const _kVerbosity = 'gs_verbosity';
  static const _kCritDist = 'gs_critical_dist_m';
  static const _kHighDist = 'gs_high_dist_m';
  static const _kMedDist = 'gs_medium_dist_m';
  static const _kHaptics = 'gs_haptics';
  static const _kEarcons = 'gs_earcons';
  static const _kSosName = 'gs_sos_name';
  static const _kSosPhone = 'gs_sos_phone';
  static const _kStepLen = 'gs_step_length_m';
  static const _kLocale = 'gs_locale_code';
  static const _kOnboardingDone = 'gs_onboarding_done';
  static const _kShakeSos = 'gs_shake_sos';
  static const _kAvoidSteps = 'gs_avoid_steps';

  Future<UserSettings> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final unitIdx = prefs.getInt(_kDistanceUnit) ?? 0;
      final verbIdx = prefs.getInt(_kVerbosity) ?? 1;
      return UserSettings(
        speechRate: prefs.getDouble(_kSpeechRate) ?? 0.52,
        volume: prefs.getDouble(_kVolume) ?? 1.0,
        distanceUnit: DistanceUnit.values[
            unitIdx.clamp(0, DistanceUnit.values.length - 1)],
        verbosity: VerbosityLevel.values[
            verbIdx.clamp(0, VerbosityLevel.values.length - 1)],
        criticalDistanceM: prefs.getDouble(_kCritDist) ?? 1.0,
        highDistanceM: prefs.getDouble(_kHighDist) ?? 2.0,
        mediumDistanceM: prefs.getDouble(_kMedDist) ?? 5.0,
        hapticsEnabled: prefs.getBool(_kHaptics) ?? true,
        earconsEnabled: prefs.getBool(_kEarcons) ?? true,
        emergencyContactName: prefs.getString(_kSosName) ?? '',
        emergencyContactPhone: prefs.getString(_kSosPhone) ?? '',
        stepLengthM: prefs.getDouble(_kStepLen) ?? 0.7,
        localeCode: prefs.getString(_kLocale) ?? 'en',
        onboardingCompleted: prefs.getBool(_kOnboardingDone) ?? false,
        shakeForSosEnabled: prefs.getBool(_kShakeSos) ?? true,
        avoidSteps: prefs.getBool(_kAvoidSteps) ?? false,
      );
    } catch (_) {
      return const UserSettings();
    }
  }

  Future<void> save(UserSettings settings) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(_kSpeechRate, settings.speechRate);
      await prefs.setDouble(_kVolume, settings.volume);
      await prefs.setInt(_kDistanceUnit, settings.distanceUnit.index);
      await prefs.setInt(_kVerbosity, settings.verbosity.index);
      await prefs.setDouble(_kCritDist, settings.criticalDistanceM);
      await prefs.setDouble(_kHighDist, settings.highDistanceM);
      await prefs.setDouble(_kMedDist, settings.mediumDistanceM);
      await prefs.setBool(_kHaptics, settings.hapticsEnabled);
      await prefs.setBool(_kEarcons, settings.earconsEnabled);
      await prefs.setString(_kSosName, settings.emergencyContactName);
      await prefs.setString(_kSosPhone, settings.emergencyContactPhone);
      await prefs.setDouble(_kStepLen, settings.stepLengthM);
      await prefs.setString(_kLocale, settings.localeCode);
      await prefs.setBool(_kOnboardingDone, settings.onboardingCompleted);
      await prefs.setBool(_kShakeSos, settings.shakeForSosEnabled);
      await prefs.setBool(_kAvoidSteps, settings.avoidSteps);
    } catch (_) {}
  }
}

