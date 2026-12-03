import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/config/app_config.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Load mobile/.env endpoint configuration before validating API_BASE_URL
  await AppConfig.load();

  // Fail fast in release builds if API_BASE_URL is not HTTPS
  AppConfig.validatedApiBaseUrl;

  // Lock upright portrait orientation to match chest-height holding guidance
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
  ]);

  runApp(
    const ProviderScope(
      child: GuideSightApp(),
    ),
  );
}
