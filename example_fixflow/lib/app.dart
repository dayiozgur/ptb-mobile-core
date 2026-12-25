import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import 'config/environment.dart';
import 'config/router.dart';

/// FixFlow (Protoolbag Saha & Arıza) uygulama kök widget'ı — paylaşılan çekirdek shell'i
/// FIXFLOW platform bağlamıyla render eder.
class FixflowApp extends ConsumerWidget {
  const FixflowApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);
    final themeService = sl<ThemeService>();

    // Marka tek kaynaktan (platform_app_configs); NULL ise uygulama token'ı.
    final branding = sl<BrandingService>().current;
    final appName = branding?.brandName ?? Environment.appName;
    final brandColor = branding?.primary ?? Environment.brandColor;

    return LocalizationBuilder(
      localizationService: sl<LocalizationService>(),
      builder: (context, locale) {
        return ThemeBuilder(
          themeService: themeService,
          builder: (context, settings) {
            return MaterialApp.router(
              title: appName,
              debugShowCheckedModeBanner: false,
              theme: themeService.lightTheme,
              darkTheme: themeService.darkTheme,
              themeMode: themeService.flutterThemeMode,
              routerConfig: router,
              builder: (context, child) => BrandedSplash(
                color: brandColor,
                appName: appName,
                slogan: Environment.slogan,
                child: BiometricLockGate(
                  brandColor: brandColor,
                  child: child ?? const SizedBox.shrink(),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
