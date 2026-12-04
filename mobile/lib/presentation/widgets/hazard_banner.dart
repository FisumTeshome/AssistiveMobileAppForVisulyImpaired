import 'package:flutter/material.dart';

import '../../core/constants/app_colors.dart';
import '../../data/models/hazard_models.dart';

/// Visual high-contrast HUD banner mirroring the top active hazard alert and
/// clear-path steering guidance for low-vision users, sighted helpers, and demos.
class HazardBanner extends StatelessWidget {
  const HazardBanner({
    super.key,
    required this.alerts,
    required this.gapGuidance,
    required this.memoryTrackCount,
    this.isOfflineFallback = false,
  });

  final List<HazardAlert> alerts;
  final GapGuidance? gapGuidance;
  final int memoryTrackCount;
  final bool isOfflineFallback;

  @override
  Widget build(BuildContext context) {
    final topAlert = alerts.isNotEmpty ? alerts.first : null;
    final blocked = gapGuidance?.blocked ?? false;

    final Color bgColor;
    final Color fgColor;
    final IconData icon;
    final String headline;
    final String detail;

    if (blocked || topAlert?.tier == HazardTier.critical) {
      bgColor = AppColors.dangerCritical;
      fgColor = Colors.white;
      icon = Icons.dangerous;
      headline = topAlert != null
          ? 'CRITICAL: ${topAlert.label.toUpperCase()} (${topAlert.distanceM.toStringAsFixed(1)} m)'
          : 'STOP — PATH BLOCKED';
      detail = gapGuidance?.reason ?? 'Stop immediately.';
    } else if (topAlert?.tier == HazardTier.high) {
      bgColor = AppColors.dangerHigh;
      fgColor = Colors.black;
      icon = Icons.warning_amber_rounded;
      headline =
          'HIGH: ${topAlert!.label.toUpperCase()} (${topAlert.distanceM.toStringAsFixed(1)} m)';
      detail = gapGuidance?.reason ?? topAlert.suggestedAction;
    } else if (topAlert?.tier == HazardTier.medium) {
      bgColor = AppColors.dangerMedium;
      fgColor = Colors.black;
      icon = Icons.info_outline;
      headline =
          'CAUTION: ${topAlert!.label.toUpperCase()} (${topAlert.distanceM.toStringAsFixed(1)} m)';
      detail = gapGuidance?.reason ?? topAlert.suggestedAction;
    } else {
      bgColor = AppColors.surfaceElevated;
      fgColor = AppColors.safeGreen;
      icon = _steeringIcon(gapGuidance?.hint);
      headline = 'PATH CLEAR';
      detail = gapGuidance?.reason ?? 'Continue straight carefully.';
    }

    return Semantics(
      liveRegion: true,
      label: '$headline. $detail',
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: fgColor.withValues(alpha: 0.4), width: 2),
        ),
        child: Row(
          children: [
            Icon(icon, size: 36, color: fgColor),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    headline,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                      color: fgColor,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    detail,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: fgColor.withValues(alpha: 0.92),
                    ),
                  ),
                  if (memoryTrackCount > 0 || isOfflineFallback) ...[
                    const SizedBox(height: 4),
                    Text(
                      [
                        if (memoryTrackCount > 0)
                          'Near-object memory: $memoryTrackCount tracked',
                        if (isOfflineFallback) 'OFFLINE FALLBACK',
                      ].join(' • '),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: fgColor.withValues(alpha: 0.85),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static IconData _steeringIcon(SteeringHint? hint) {
    return switch (hint) {
      SteeringHint.slightlyLeft => Icons.turn_slight_left,
      SteeringHint.slightlyRight => Icons.turn_slight_right,
      SteeringHint.stop => Icons.pan_tool,
      _ => Icons.arrow_upward,
    };
  }
}

