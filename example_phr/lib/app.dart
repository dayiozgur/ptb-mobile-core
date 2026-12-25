import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import 'config/environment.dart';
import 'config/router.dart';

/// PHR (Protoolbag HR) uygulama kök widget'ı — paylaşılan çekirdek shell'i
/// PHR platform bağlamıyla render eder.
class PHRApp extends ConsumerWidget {
  const PHRApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);
    final themeService = sl<ThemeService>();

    // Marka tek kaynaktan (platform_app_configs); NULL ise uygulama token'ı.
    final branding = sl<BrandingService>().current;
    final appName = branding?.brandName ?? Environment.appName;
    final brandColor = branding?.primary ?? Environment.brandColor;

    // LocalizationBuilder: dil değişince (setLocale → localeStream) tüm ağaç
    // yeniden çizilir → translate() yeni locale'i canlı yansıtır.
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
              // Markalı açılış (splash) + biyometrik uygulama kilidi tüm
              // rotaların üstünde.
              // MASVS-STORAGE: PHR shows payroll / personal HR data on most screens ->
              // FLAG_SECURE (Android) for the whole app; the iOS app-switcher blur is
              // installed for every app by CoreInitializer.
              builder: (context, child) => SecureScreenGuard(
                child: BrandedSplash(
                  color: brandColor,
                  appName: appName,
                  slogan: Environment.slogan,
                  child: BiometricLockGate(
                    brandColor: brandColor,
                    child: child ?? const SizedBox.shrink(),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
