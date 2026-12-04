import 'package:flutter/material.dart';

/// WCAG AAA high-contrast dark palette designed for low-vision users,
/// TalkBack focus clarity, and bright outdoor readability.
class AppColors {
  const AppColors._();

  static const Color background = Color(0xFF0A0D12);
  static const Color surface = Color(0xFF151C26);
  static const Color surfaceElevated = Color(0xFF1E2938);
  static const Color border = Color(0xFF4B5E78);

  static const Color primary = Color(0xFFFFD600); // High-visibility safety yellow
  static const Color onPrimary = Color(0xFF000000);

  static const Color secondary = Color(0xFF40E0FF); // Vivid cyan for routes/links
  static const Color onSecondary = Color(0xFF000000);

  static const Color textPrimary = Color(0xFFFFFFFF);
  static const Color textSecondary = Color(0xFFD6E0EC);

  static const Color dangerCritical = Color(0xFFFF2E4C);
  static const Color dangerHigh = Color(0xFFFF7A00);
  static const Color dangerMedium = Color(0xFFFFC400);
  static const Color safeGreen = Color(0xFF00E676);
}

