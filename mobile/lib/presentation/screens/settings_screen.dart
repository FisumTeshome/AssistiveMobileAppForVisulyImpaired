import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_colors.dart';
import '../../core/l10n/app_strings.dart';
import '../../data/models/settings_model.dart';
import '../providers/app_providers.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  late final TextEditingController _nameController;
  late final TextEditingController _phoneController;

  @override
  void initState() {
    super.initState();
    final s = ref.read(settingsProvider);
    _nameController = TextEditingController(text: s.emergencyContactName);
    _phoneController = TextEditingController(text: s.emergencyContactPhone);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('GuideSight Settings'),
        backgroundColor: AppColors.surface,
        foregroundColor: AppColors.primary,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _SectionTitle('Speech & Language'),
          _SliderTile(
            label: 'Speech Rate',
            valueLabel: '${(settings.speechRate * 100).round()}%',
            value: settings.speechRate,
            min: 0.3,
            max: 0.8,
            onChanged: (v) => notifier.update((s) => s.copyWith(speechRate: v)),
          ),
          _SliderTile(
            label: 'Speech Volume',
            valueLabel: '${(settings.volume * 100).round()}%',
            value: settings.volume,
            min: 0.2,
            max: 1.0,
            onChanged: (v) => notifier.update((s) => s.copyWith(volume: v)),
          ),
          _CardWrap(
            child: DropdownButtonFormField<String>(
              initialValue: settings.localeCode,
              dropdownColor: AppColors.surfaceElevated,
              style: const TextStyle(color: AppColors.textPrimary, fontSize: 16),
              decoration: const InputDecoration(
                labelText: 'Voice Language',
                labelStyle: TextStyle(color: AppColors.primary),
                border: InputBorder.none,
              ),
              items: AppStrings.supportedLocales
                  .map((l) => DropdownMenuItem(value: l.code, child: Text(l.label)))
                  .toList(),
              onChanged: (v) {
                if (v != null) {
                  notifier.update((s) => s.copyWith(localeCode: v));
                }
              },
            ),
          ),
          const SizedBox(height: 12),

          _SectionTitle('Units & Verbosity'),
          _CardWrap(
            child: SegmentedButton<DistanceUnit>(
              segments: const [
                ButtonSegment(value: DistanceUnit.meters, label: Text('Meters')),
                ButtonSegment(value: DistanceUnit.steps, label: Text('Steps')),
              ],
              selected: {settings.distanceUnit},
              onSelectionChanged: (set) =>
                  notifier.update((s) => s.copyWith(distanceUnit: set.first)),
            ),
          ),
          const SizedBox(height: 8),
          _CardWrap(
            child: SegmentedButton<VerbosityLevel>(
              segments: const [
                ButtonSegment(value: VerbosityLevel.minimal, label: Text('Minimal')),
                ButtonSegment(value: VerbosityLevel.standard, label: Text('Standard')),
                ButtonSegment(value: VerbosityLevel.detailed, label: Text('Detailed')),
              ],
              selected: {settings.verbosity},
              onSelectionChanged: (set) =>
                  notifier.update((s) => s.copyWith(verbosity: set.first)),
            ),
          ),
          const SizedBox(height: 12),

          _SectionTitle('Alert Distances & Dead Reckoning'),
          _SliderTile(
            label: 'Critical Alert Distance',
            valueLabel: '${settings.criticalDistanceM.toStringAsFixed(1)} m',
            value: settings.criticalDistanceM,
            min: 0.7,
            max: 1.5,
            onChanged: (v) =>
                notifier.update((s) => s.copyWith(criticalDistanceM: v)),
          ),
          _SliderTile(
            label: 'High Alert Distance',
            valueLabel: '${settings.highDistanceM.toStringAsFixed(1)} m',
            value: settings.highDistanceM,
            min: 1.6,
            max: 3.0,
            onChanged: (v) =>
                notifier.update((s) => s.copyWith(highDistanceM: v)),
          ),
          _SliderTile(
            label: 'Step Length Calibration',
            valueLabel: '${settings.stepLengthM.toStringAsFixed(2)} m/step',
            value: settings.stepLengthM,
            min: 0.5,
            max: 1.0,
            onChanged: (v) =>
                notifier.update((s) => s.copyWith(stepLengthM: v)),
          ),

          _SectionTitle('Audio, Haptics & Routing'),
          _SwitchTile(
            title: 'Vibration / Haptic Feedback',
            subtitle: 'Parking-sensor pulses intensify near obstacles',
            value: settings.hapticsEnabled,
            onChanged: (v) =>
                notifier.update((s) => s.copyWith(hapticsEnabled: v)),
          ),
          _SwitchTile(
            title: 'Stereo-Panned Earcons',
            subtitle: 'Left/right spatial audio beeps for obstacle direction',
            value: settings.earconsEnabled,
            onChanged: (v) =>
                notifier.update((s) => s.copyWith(earconsEnabled: v)),
          ),
          _SwitchTile(
            title: 'Prefer Step-Free Routes',
            subtitle: 'Penalize stair edges during A* route planning',
            value: settings.avoidSteps,
            onChanged: (v) => notifier.update((s) => s.copyWith(avoidSteps: v)),
          ),
          _SwitchTile(
            title: 'Shake Phone for Emergency SOS',
            subtitle: 'Vigorous shake alerts your emergency contact',
            value: settings.shakeForSosEnabled,
            onChanged: (v) =>
                notifier.update((s) => s.copyWith(shakeForSosEnabled: v)),
          ),

          _SectionTitle('Emergency SOS Contact'),
          _CardWrap(
            child: Column(
              children: [
                TextField(
                  controller: _nameController,
                  style: const TextStyle(color: AppColors.textPrimary),
                  decoration: const InputDecoration(
                    labelText: 'Contact Name',
                    labelStyle: TextStyle(color: AppColors.primary),
                  ),
                  onChanged: (v) => notifier
                      .update((s) => s.copyWith(emergencyContactName: v)),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _phoneController,
                  keyboardType: TextInputType.phone,
                  style: const TextStyle(color: AppColors.textPrimary),
                  decoration: const InputDecoration(
                    labelText: 'Phone Number (with country code)',
                    labelStyle: TextStyle(color: AppColors.primary),
                  ),
                  onChanged: (v) => notifier
                      .update((s) => s.copyWith(emergencyContactPhone: v)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 8),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w900,
          color: AppColors.primary,
        ),
      ),
    );
  }
}

class _CardWrap extends StatelessWidget {
  const _CardWrap({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: child,
    );
  }
}

class _SliderTile extends StatelessWidget {
  const _SliderTile({
    required this.label,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final String label;
  final String valueLabel;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return _CardWrap(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                label,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontWeight: FontWeight.w700,
                  fontSize: 16,
                ),
              ),
              Text(
                valueLabel,
                style: const TextStyle(
                  color: AppColors.secondary,
                  fontWeight: FontWeight.w800,
                  fontSize: 15,
                ),
              ),
            ],
          ),
          Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            activeColor: AppColors.primary,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

class _SwitchTile extends StatelessWidget {
  const _SwitchTile({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return _CardWrap(
      child: SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(
          title,
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontWeight: FontWeight.w800,
          ),
        ),
        subtitle: Text(
          subtitle,
          style: const TextStyle(color: AppColors.textSecondary),
        ),
        activeThumbColor: AppColors.primary,
        value: value,
        onChanged: onChanged,
      ),
    );
  }
}

