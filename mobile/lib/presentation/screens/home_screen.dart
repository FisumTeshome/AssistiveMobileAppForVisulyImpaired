import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_colors.dart';
import '../providers/app_providers.dart';
import '../providers/session_controller.dart';
import '../widgets/accessible_action_button.dart';
import 'demo_screen.dart';
import 'settings_screen.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final controller = ref.read(sessionProvider.notifier);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text(
          'GuideSight',
          style: TextStyle(fontWeight: FontWeight.w900, fontSize: 22),
        ),
        backgroundColor: AppColors.surface,
        foregroundColor: AppColors.primary,
        actions: [
          Semantics(
            button: true,
            label: 'Open Demo and Replay Mode',
            child: IconButton(
              icon: const Icon(Icons.play_circle_fill, size: 30),
              tooltip: 'Demo / Replay Mode',
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const DemoScreen()),
                );
              },
            ),
          ),
          Semantics(
            button: true,
            label: 'Open Settings',
            child: IconButton(
              icon: const Icon(Icons.settings, size: 30),
              tooltip: 'Settings',
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const SettingsScreen()),
                );
              },
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Live voice status card
              Semantics(
                liveRegion: true,
                label:
                    'Status: ${session.statusMessage}. Last spoken: ${session.lastSpokenPrompt}',
                child: Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: session.isListening
                          ? AppColors.safeGreen
                          : AppColors.primary,
                      width: 2.5,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            session.isListening
                                ? Icons.mic
                                : Icons.record_voice_over,
                            color: session.isListening
                                ? AppColors.safeGreen
                                : AppColors.primary,
                            size: 30,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              session.statusMessage,
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w900,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (session.lastRecognizedSpeech.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          'Heard: "${session.lastRecognizedSpeech}"',
                          style: const TextStyle(
                            fontSize: 15,
                            color: AppColors.secondary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                      if (session.lastSpokenPrompt.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          session.lastSpokenPrompt,
                          style: const TextStyle(
                            fontSize: 15,
                            color: AppColors.textSecondary,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),

              // Phase-specific large accessible actions
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (session.phase ==
                              SessionPhase.confirmingDestination &&
                          session.pendingDestination != null) ...[
                        AccessibleActionButton(
                          label:
                              'YES — Go to ${session.pendingDestination!.name}',
                          subtitle: 'Or say "yes" / press Volume Up',
                          icon: Icons.check_circle,
                          backgroundColor: AppColors.safeGreen,
                          foregroundColor: Colors.black,
                          minHeight: 84,
                          onPressed: () =>
                              controller.confirmPendingDestination(),
                        ),
                        const SizedBox(height: 12),
                        AccessibleActionButton(
                          label: 'NO — Try Again',
                          subtitle: 'Or say "no" / press Volume Down',
                          icon: Icons.cancel,
                          backgroundColor: AppColors.dangerHigh,
                          foregroundColor: Colors.black,
                          minHeight: 76,
                          onPressed: () =>
                              controller.rejectPendingDestination(),
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (session.phase == SessionPhase.disambiguating &&
                          session.disambiguationOptions.isNotEmpty) ...[
                        for (final poi in session.disambiguationOptions) ...[
                          AccessibleActionButton(
                            label: poi.name,
                            subtitle: 'Tap or say "${poi.name}"',
                            icon: Icons.place,
                            backgroundColor: AppColors.secondary,
                            foregroundColor: Colors.black,
                            onPressed: () =>
                                controller.selectDestinationCandidate(poi),
                          ),
                          const SizedBox(height: 10),
                        ],
                      ],
                      if (session.phase == SessionPhase.listingNearby) ...[
                        const Padding(
                          padding: EdgeInsets.only(bottom: 8),
                          child: Text(
                            'Nearby Destinations',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: AppColors.primary,
                            ),
                          ),
                        ),
                        for (final poi in session.nearbyDestinations) ...[
                          AccessibleActionButton(
                            label: poi.name,
                            subtitle: poi.category.toUpperCase(),
                            icon: Icons.directions_walk,
                            backgroundColor: AppColors.surfaceElevated,
                            foregroundColor: AppColors.textPrimary,
                            onPressed: () =>
                                controller.selectDestinationCandidate(poi),
                          ),
                          const SizedBox(height: 10),
                        ],
                      ],

                      // Primary Speak Destination button
                      AccessibleActionButton(
                        label: session.isListening
                            ? 'Listening... Speak Now'
                            : 'Speak Destination or Command',
                        subtitle: 'Ask for any campus destination by voice',
                        icon: session.isListening
                            ? Icons.hearing
                            : Icons.mic,
                        backgroundColor: session.isListening
                            ? AppColors.safeGreen
                            : AppColors.primary,
                        foregroundColor: Colors.black,
                        minHeight: 86,
                        onPressed: session.isListening
                            ? null
                            : () => controller.listenForUtterance(),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: AccessibleActionButton(
                              label: 'Demo Replay',
                              icon: Icons.play_arrow,
                              backgroundColor: AppColors.surfaceElevated,
                              foregroundColor: AppColors.secondary,
                              minHeight: 68,
                              onPressed: () {
                                Navigator.of(context).push(
                                  MaterialPageRoute(
                                    builder: (_) => const DemoScreen(),
                                  ),
                                );
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: AccessibleActionButton(
                              label: 'Repeat',
                              icon: Icons.replay,
                              backgroundColor: AppColors.surfaceElevated,
                              foregroundColor: AppColors.textPrimary,
                              minHeight: 68,
                              onPressed: () =>
                                  controller.repeatLastInstruction(),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),

              // Persistent Long-Press Emergency SOS bar
              AccessibleActionButton(
                label: 'HOLD FOR EMERGENCY SOS',
                subtitle: 'Long-press or shake phone to alert emergency contact',
                icon: Icons.sos,
                backgroundColor: AppColors.dangerCritical,
                foregroundColor: Colors.white,
                minHeight: 68,
                semanticHint: 'Long press to send emergency SOS with your live location',
                onPressed: () {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Long-press the SOS button to send emergency alert.'),
                    ),
                  );
                },
                onLongPress: () => controller.triggerSos(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

