import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import 'app.dart';
import 'config/environment.dart';
import 'config/ppm_screens.dart';
import 'config/push_routing.dart';
import 'config/router.dart';

/// PPM (Proje Yönetimi) platform kimliği (canlı DB, code=PMP). Bu app DAİMA PPM
/// platformunda açılır — menü + entity'ler bu platformdan yüklenir.
const String kPpmPlatformId = '491ba5ba-7aee-4d19-8bca-b655e3010f83';

/// Listener for the Microsoft connect flow's custom-scheme return.
final DeepLinkService _deepLinks = DeepLinkService();
void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  try {
    await dotenv.load(fileName: '.env');
    Environment.validate();
  } catch (e) {
    Logger.warning('Environment not configured');
    runApp(ProviderScope(
      child: _PpmErrorApp(message: tOr('mobile.ppm.configuration_is_missing_env', 'Configuration is missing (.env)')),
    ));
    return;
  }

  final result = await CoreInitializer.initialize(
    config: CoreConfig(
      supabaseUrl: Environment.supabaseUrl,
      supabaseAnonKey: Environment.supabaseAnonKey,
      apiBaseUrl: Environment.apiBaseUrl,
      debugMode: Environment.isDebugMode,
      // OAuth return of the Microsoft connect flow: ptbppm://oauth-callback.
      appUrlScheme: 'ptbppm',
    ),
    onProgress: (step) => Logger.debug('Initializing: $step'),
  );

  if (!result.isSuccess) {
    runApp(ProviderScope(
      child: _PpmErrorApp(message: result.errorMessage ?? tOr('mobile.ppm.could_not_start', 'Could not start')),
    ));
    return;
  }

  // Bu app PPM platformudur (code=PMP) — shell menü/entity'leri PMP'den yükler.
  sl<PlatformContext>().setActivePlatform(kPpmPlatformId, code: 'PMP');

  registerPpmScreens();

  // CRA A-08: minimum desteklenen sürüm (platform_app_configs.min_mobile_app_version;
  // kolon yoksa no-op, hata olursa fail-open).
  final versionGate = await AppVersionGate.check(supabase, kPpmPlatformId);
  if (versionGate.status.updateRequired) {
    final url = versionGate.storeUrl;
    runApp(AppUpdateRequiredApp(
      status: versionGate.status,
      onUpdate: url == null ? null : () => UrlActions.openUrl(url),
    ));
    return;
  }

  await sl<BrandingService>().load(kPpmPlatformId);
  // Marka rengi DB'den; NULL/okunamazsa uygulamanın kendi token'ı.
  sl<ThemeService>().applyBranding(
    sl<BrandingService>().current ?? BrandingConfig.empty,
    fallbackPrimary: Environment.brandColor,
  );

  // Bu app DeepLinkService kullanmıyor → shell rotalarını doğrudan kaydet.
  // webOrigin: mobil ekranı olmayan yolların "web'de aç" hedefi.
  InAppRoute.configure(
    shellRoutes: _kShellRoutes,
    webOrigin: 'https://app.ppm.protoolbag.com',
  );
  _wirePushDeepLinking();

  Logger.info('PPM initialized in ${result.duration.inMilliseconds}ms');

  runApp(const ProviderScope(child: PPMApp()));

  // OAuth-only link listener: the app registers no https links, so only the
  // ptbppm:// return of the Microsoft connect flow arrives here (it finishes
  // the link with the user's session; the integration screen refreshes).
  WidgetsBinding.instance.addPostFrameCallback((_) {
    _deepLinks.init(
      onLink: (uri) => Logger.info('[deeplink] app link ignored: $uri'),
      onOAuthCallback: (uri) =>
          Logger.info('OAuth callback received (screen self-refreshes)'),
      appHosts: const {'app.ppm.protoolbag.com'},
      shellRoutes: _kShellRoutes,
    );
  });
}

const Set<String> _kShellRoutes = {
  '/login',
  '/request-access',
  '/tenant-select',
  '/organizations',
  '/main',
  '/dashboard',
  '/portal',
  '/settings',
};

void _wirePushDeepLinking() {
  // Rota tablosu `config/push_routing.dart`; çözümleme + oturum-öncesi tap
  // bekletme çekirdek [PushTapRouter]'da (bilinmeyen tür → bildirim listesi).
  PushTapRouter.wire(table: kPpmPushRoutes, navigatorKey: rootNavigatorKey);
}

class _PpmErrorApp extends StatelessWidget {
  final String message;
  const _PpmErrorApp({required this.message});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.error_outline, size: 64, color: Colors.red),
                const SizedBox(height: 16),
                Text(tOr('mobile.ppm.startup_error', 'Startup error'),
                    style:
                        const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Text(message,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.grey)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
