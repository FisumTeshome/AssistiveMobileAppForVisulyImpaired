import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/constants/app_colors.dart';
import 'presentation/providers/app_providers.dart';
import 'presentation/providers/session_controller.dart';
import 'presentation/screens/home_screen.dart';
import 'presentation/screens/navigation_screen.dart';
import 'presentation/screens/onboarding_screen.dart';

class GuideSightApp extends ConsumerStatefulWidget {
  const GuideSightApp({super.key, this.autoInitialize = true});

  final bool autoInitialize;

  @override
  ConsumerState<GuideSightApp> createState() => _GuideSightAppState();
}

class _GuideSightAppState extends ConsumerState<GuideSightApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.autoInitialize) {
      Future.microtask(() async {
        await ref.read(settingsProvider.notifier).load();
        await ref.read(sessionProvider.notifier).initialize();
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    ref.read(sessionProvider.notifier).onAppLifecycleChanged(state);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final session = ref.watch(sessionProvider);

    return MaterialApp(
      title: 'GuideSight',
      debugShowCheckedModeBanner: false,
      locale: Locale(settings.localeCode),
      supportedLocales: const [
        Locale('en'),
        Locale('am'),
        Locale('es'),
      ],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: AppColors.background,
        colorScheme: const ColorScheme.dark(
          primary: AppColors.primary,
          onPrimary: AppColors.onPrimary,
          secondary: AppColors.secondary,
          onSecondary: AppColors.onSecondary,
          surface: AppColors.surface,
          onSurface: AppColors.textPrimary,
          error: AppColors.dangerCritical,
        ),
        useMaterial3: true,
      ),
      home: _buildCurrentScreen(session.phase),
    );
  }

  Widget _buildCurrentScreen(SessionPhase phase) {
    switch (phase) {
      case SessionPhase.loading:
        return const Scaffold(
          backgroundColor: AppColors.background,
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(color: AppColors.primary),
                SizedBox(height: 16),
                Text(
                  'Starting GuideSight...',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        );
      case SessionPhase.onboarding:
        return const OnboardingScreen();
      case SessionPhase.navigating:
      case SessionPhase.paused:
      case SessionPhase.arrived:
        return const NavigationScreen();
      case SessionPhase.welcome:
      case SessionPhase.listeningDestination:
      case SessionPhase.disambiguating:
      case SessionPhase.confirmingDestination:
      case SessionPhase.listingNearby:
      case SessionPhase.computingRoute:
        return const HomeScreen();
    }
  }
}

