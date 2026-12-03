import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_colors.dart';
import '../../data/services/demo_replay_service.dart';
import '../providers/app_providers.dart';
import '../widgets/accessible_action_button.dart';

/// Indoor Demo & Replay Mode launcher so clients, evaluators, and sighted
/// helpers can test GuideSight end-to-end without walking outdoors.
class DemoScreen extends ConsumerWidget {
  const DemoScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Demo & Replay Mode'),
        backgroundColor: AppColors.surface,
        foregroundColor: AppColors.primary,
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            margin: const EdgeInsets.only(bottom: 16),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.secondary, width: 2),
            ),
            child: const Text(
              'Demo Mode feeds simulated GPS waypoints, compass headings, walking steps, and scripted obstacle detections through the exact live Navigation, Dead-Reckoning Memory, Hazard, Clear-Path, and Speech Scheduler engines.',
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 15,
                height: 1.4,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          for (final scenario in DemoScenario.all) ...[
            Container(
              padding: const EdgeInsets.all(16),
              margin: const EdgeInsets.only(bottom: 14),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.border, width: 2),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    scenario.title,
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w900,
                      color: AppColors.primary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    scenario.subtitle,
                    style: const TextStyle(
                      fontSize: 15,
                      color: AppColors.textSecondary,
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 14),
                  AccessibleActionButton(
                    label: 'Run Scenario',
                    icon: Icons.play_arrow,
                    backgroundColor: AppColors.secondary,
                    foregroundColor: Colors.black,
                    minHeight: 62,
                    onPressed: () async {
                      Navigator.of(context).pop();
                      await ref
                          .read(sessionProvider.notifier)
                          .startDemoScenario(scenario);
                    },
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

