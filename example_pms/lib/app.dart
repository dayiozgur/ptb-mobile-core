import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import 'config/environment.dart';
import 'config/router.dart';

/// Main PMS application widget
class PMSApp extends ConsumerWidget {
  const PMSApp({super.key});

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

              // Theme from ThemeService (dynamic)
              theme: themeService.lightTheme,
              darkTheme: themeService.darkTheme,
              themeMode: themeService.flutterThemeMode,

              // Router configuration
              routerConfig: router,
              builder: (context, child) => BrandedSplash(
                color: brandColor,
                appName: appName,
                slogan: Environment.slogan,
                child: BiometricLockGate(
                  brandColor: brandColor,
                  // Saha kullanımı: bağlantı koptuğunda üstte offline banner
                  // (veriler bayat olabilir; aksiyonlar sunucuya ulaşmaz).
                  child: OfflineIndicator(
                    connectivityService: sl<ConnectivityService>(),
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
