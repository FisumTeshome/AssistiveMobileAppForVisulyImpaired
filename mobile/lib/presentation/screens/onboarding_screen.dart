import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_colors.dart';
import '../../core/l10n/app_strings.dart';
import '../providers/app_providers.dart';
import '../widgets/accessible_action_button.dart';

class OnboardingScreen extends ConsumerWidget {
  const OnboardingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final strings = AppStrings(settings.localeCode);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('GuideSight Safety Setup'),
        backgroundColor: AppColors.surface,
        foregroundColor: AppColors.textPrimary,
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _InfoCard(
                icon: Icons.health_and_safety,
                accent: AppColors.dangerHigh,
                title: 'Important Safety Notice',
                body: strings.safetyDisclaimer,
              ),
              const SizedBox(height: 16),
              _InfoCard(
                icon: Icons.stay_current_portrait,
                accent: AppColors.primary,
                title: 'How to Hold Your Phone',
                body:
                    '${strings.phoneHoldingTip}\n\nKeep the camera lens uncovered and point it straight ahead along your walking direction.',
              ),
              const SizedBox(height: 16),
              const _InfoCard(
                icon: Icons.record_voice_over,
                accent: AppColors.secondary,
                title: 'Hands-Free Voice & Volume Keys',
                body:
                    'Speak your destination when prompted. Say "yes" or press Volume Up to confirm, "no" or Volume Down to retry.\n\nAlways-on commands: "stop", "repeat", "where am I", "how far", "pause", "resume", "cancel navigation".',
              ),
              const SizedBox(height: 24),
              AccessibleActionButton(
                label: 'I Understand & Start GuideSight',
                subtitle: 'Grants camera, microphone, and location permissions',
                icon: Icons.check_circle,
                backgroundColor: AppColors.primary,
                foregroundColor: AppColors.onPrimary,
                onPressed: () async {
                  await ref
                      .read(settingsProvider.notifier)
                      .update((s) => s.copyWith(onboardingCompleted: true));
                  await ref.read(sessionProvider.notifier).completeOnboarding();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({
    required this.icon,
    required this.accent,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final Color accent;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: '$title. $body',
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: accent, width: 2.5),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: accent, size: 32),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w900,
                      color: accent,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              body,
              style: const TextStyle(
                fontSize: 16,
                height: 1.45,
                color: AppColors.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

