import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/constants/app_colors.dart';
import '../../core/l10n/app_strings.dart';
import '../../data/models/detection.dart';
import '../../data/models/hazard_models.dart';
import '../../data/models/navigation_models.dart';
import '../providers/app_providers.dart';
import '../providers/session_controller.dart';
import '../widgets/accessible_action_button.dart';
import '../widgets/hazard_banner.dart';
import '../widgets/route_map_view.dart';

class NavigationScreen extends ConsumerWidget {
  const NavigationScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider);
    final settings = ref.watch(settingsProvider);
    final controller = ref.read(sessionProvider.notifier);
    final cameraSvc = ref.watch(cameraFrameServiceProvider);
    final strings = AppStrings(settings.localeCode);

    final plan = session.activePlan;
    final nav = session.navUpdate;
    final graph = session.graph;
    final isPaused = session.phase == SessionPhase.paused;
    final isArrived = session.phase == SessionPhase.arrived;

    final remainingM = nav?.distanceRemainingM ?? plan?.totalDistanceM ?? 0.0;
    final distText = strings.formatDistance(
      remainingM,
      settings.distanceUnit,
      settings.stepLengthM,
    );
    final memCount = session.activeTracks
        .where((t) => t.isPredictedFromMemory)
        .length;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.surface,
        foregroundColor: AppColors.textPrimary,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              plan?.destination.name ?? 'Navigating',
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900),
            ),
            Text(
              '$distText left • ${session.currentFps.toStringAsFixed(1)} FPS • ${session.averageLatencyMs.round()} ms',
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.secondary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        actions: [
          if (session.isDemoMode)
            Container(
              margin: const EdgeInsets.only(right: 10),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: AppColors.primary,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Text(
                'DEMO',
                style: TextStyle(
                  color: Colors.black,
                  fontWeight: FontWeight.w900,
                  fontSize: 12,
                ),
              ),
            ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 1. Live Hazard & Clear-Path Banner
              HazardBanner(
                alerts: session.activeAlerts,
                gapGuidance: session.gapGuidance,
                memoryTrackCount: memCount,
                isOfflineFallback: session.isOfflineFallback,
              ),
              const SizedBox(height: 8),

              if (session.isDemoMode && session.demoCaption.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  margin: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.primary),
                  ),
                  child: Text(
                    'Demo: ${session.demoCaption}',
                    style: const TextStyle(
                      color: AppColors.primary,
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                    ),
                  ),
                ),

              // 2. Split Vision (Camera/Demo Overlay) + Offline Map
              Expanded(
                flex: 4,
                child: Row(
                  children: [
                    // Vision / Detection Viewport
                    Expanded(
                      flex: 5,
                      child: _VisionViewport(
                        cameraController:
                            session.isDemoMode ? null : cameraSvc.controller,
                        detections: session.latestDetections,
                        tracks: session.activeTracks,
                        isDemo: session.isDemoMode,
                      ),
                    ),
                    const SizedBox(width: 8),
                    // High-Contrast Map Viewport
                    Expanded(
                      flex: 6,
                      child: graph != null
                          ? RouteMapView(
                              graph: graph,
                              routePlan: plan,
                              navUpdate: nav,
                              enableOnlineTiles: !session.isOfflineFallback,
                            )
                          : const SizedBox.shrink(),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),

              // 3. Turn-by-turn status strip
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.border, width: 1.5),
                ),
                child: Row(
                  children: [
                    Icon(
                      _gpsIcon(nav?.gpsQuality),
                      color: _gpsColor(nav?.gpsQuality),
                      size: 24,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        nav?.lastKnownInstruction.isNotEmpty == true
                            ? nav!.lastKnownInstruction
                            : session.lastSpokenPrompt,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),

              // 4. Giant Accessible Controls
              if (isArrived) ...[
                AccessibleActionButton(
                  label: 'Destination Reached — Return Home',
                  icon: Icons.home,
                  backgroundColor: AppColors.safeGreen,
                  foregroundColor: Colors.black,
                  onPressed: () => controller.cancelNavigation(),
                ),
              ] else ...[
                AccessibleActionButton(
                  label: session.isListening
                      ? 'Listening for Command...'
                      : 'Voice Command',
                  subtitle: '"stop", "repeat", "where am I", "how far", "cancel"',
                  icon: Icons.mic,
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.black,
                  minHeight: 70,
                  onPressed: session.isListening
                      ? null
                      : () => controller.listenForUtterance(),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: AccessibleActionButton(
                        label: isPaused ? 'Resume' : 'Pause',
                        icon: isPaused ? Icons.play_arrow : Icons.pause,
                        backgroundColor: AppColors.surfaceElevated,
                        foregroundColor: AppColors.primary,
                        minHeight: 64,
                        onPressed: isPaused
                            ? () => controller.resumeNavigation()
                            : () => controller.pauseNavigation(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: AccessibleActionButton(
                        label: 'Repeat',
                        icon: Icons.replay,
                        backgroundColor: AppColors.surfaceElevated,
                        foregroundColor: AppColors.textPrimary,
                        minHeight: 64,
                        onPressed: () => controller.repeatLastInstruction(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: AccessibleActionButton(
                        label: 'Cancel',
                        icon: Icons.close,
                        backgroundColor: AppColors.dangerHigh,
                        foregroundColor: Colors.black,
                        minHeight: 64,
                        onPressed: () => controller.cancelNavigation(),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 8),
              AccessibleActionButton(
                label: 'HOLD FOR SOS',
                icon: Icons.sos,
                backgroundColor: AppColors.dangerCritical,
                foregroundColor: Colors.white,
                minHeight: 58,
                onPressed: () {},
                onLongPress: () => controller.triggerSos(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static IconData _gpsIcon(GpsQuality? q) {
    return switch (q) {
      GpsQuality.poor => Icons.gps_off,
      GpsQuality.degraded => Icons.gps_not_fixed,
      _ => Icons.gps_fixed,
    };
  }

  static Color _gpsColor(GpsQuality? q) {
    return switch (q) {
      GpsQuality.poor => AppColors.dangerCritical,
      GpsQuality.degraded => AppColors.dangerMedium,
      _ => AppColors.safeGreen,
    };
  }
}

class _VisionViewport extends StatelessWidget {
  const _VisionViewport({
    required this.cameraController,
    required this.detections,
    required this.tracks,
    required this.isDemo,
  });

  final CameraController? cameraController;
  final List<Detection> detections;
  final List<TrackedObstacle> tracks;
  final bool isDemo;

  @override
  Widget build(BuildContext context) {
    final hasCamera =
        cameraController != null && cameraController!.value.isInitialized;

    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFF0E141C),
          border: Border.all(color: AppColors.border, width: 2),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (hasCamera)
              CameraPreview(cameraController!)
            else
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isDemo ? Icons.videocam : Icons.videocam_off,
                      color: AppColors.textSecondary,
                      size: 38,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      isDemo ? 'Simulated\nVision Feed' : 'Camera\nStarting',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            CustomPaint(
              painter: _DetectionOverlayPainter(
                detections: detections,
                tracks: tracks,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DetectionOverlayPainter extends CustomPainter {
  _DetectionOverlayPainter({
    required this.detections,
    required this.tracks,
  });

  final List<Detection> detections;
  final List<TrackedObstacle> tracks;

  @override
  void paint(Canvas canvas, Size size) {
    // Draw subtle walking corridor guides
    final corridorPaint = Paint()
      ..color = AppColors.secondary.withValues(alpha: 0.25)
      ..strokeWidth = 1.5;
    canvas.drawLine(
      Offset(size.width * 0.35, 0),
      Offset(size.width * 0.35, size.height),
      corridorPaint,
    );
    canvas.drawLine(
      Offset(size.width * 0.65, 0),
      Offset(size.width * 0.65, size.height),
      corridorPaint,
    );

    for (final det in detections) {
      final rect = Rect.fromLTRB(
        det.bbox.x1 * size.width,
        det.bbox.y1 * size.height,
        det.bbox.x2 * size.width,
        det.bbox.y2 * size.height,
      );
      final dist = det.distanceM ?? 5.0;
      final color = dist < 1.0
          ? AppColors.dangerCritical
          : dist < 2.0
              ? AppColors.dangerHigh
              : AppColors.primary;

      final paint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0;
      canvas.drawRect(rect, paint);

      final tp = TextPainter(
        text: TextSpan(
          text: ' ${det.label} ${det.distanceM?.toStringAsFixed(1) ?? "?"}m ',
          style: TextStyle(
            color: Colors.black,
            backgroundColor: color,
            fontSize: 11,
            fontWeight: FontWeight.w900,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(rect.left, (rect.top - 16).clamp(0.0, size.height - 16)));
    }

    // Draw memory-predicted obstacles at bottom strip so helpers see Near-Object Memory in action
    final ghosts = tracks.where((t) => t.isPredictedFromMemory).toList();
    for (var i = 0; i < ghosts.length; i++) {
      final g = ghosts[i];
      final tp = TextPainter(
        text: TextSpan(
          text: ' MEM: ${g.label} ${g.distanceM.toStringAsFixed(1)}m ',
          style: const TextStyle(
            color: Colors.white,
            backgroundColor: AppColors.dangerCritical,
            fontSize: 11,
            fontWeight: FontWeight.w900,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(6, size.height - 22.0 * (i + 1)));
    }
  }

  @override
  bool shouldRepaint(covariant _DetectionOverlayPainter oldDelegate) {
    return oldDelegate.detections != detections || oldDelegate.tracks != tracks;
  }
}

