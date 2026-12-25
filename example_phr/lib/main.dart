import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import 'app.dart';
import 'config/environment.dart';
import 'config/phr_screens.dart';
import 'config/push_routing.dart';
import 'config/router.dart';

/// PHR platform kimliği (canlı DB). Bu app DAİMA PHR platformunda açılır —
/// menü + entity'ler bu platformdan yüklenir (WindowsOS: core + platform-app).
const String kPhrPlatformId = 'c1a1a1a1-0000-4000-8000-000000000001';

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
      child: _PhrErrorApp(message: tOr('mobile.phr.configuration_is_missing_env', 'Configuration is missing (.env)')),
    ));
    return;
  }

  final result = await CoreInitializer.initialize(
    config: CoreConfig(
      supabaseUrl: Environment.supabaseUrl,
      supabaseAnonKey: Environment.supabaseAnonKey,
      apiBaseUrl: Environment.apiBaseUrl,
      debugMode: Environment.isDebugMode,
      // OAuth return of the Microsoft connect flow: ptbphr://oauth-callback.
      appUrlScheme: 'ptbphr',
    ),
    onProgress: (step) => Logger.debug('Initializing: $step'),
  );

  if (!result.isSuccess) {
    runApp(ProviderScope(
      child: _PhrErrorApp(message: result.errorMessage ?? tOr('mobile.phr.could_not_start', 'Could not start')),
    ));
    return;
  }

  // Bu app PHR platformudur — çekirdek shell menü/entity'leri PHR'dan yükler.
  sl<PlatformContext>().setActivePlatform(kPhrPlatformId, code: 'PHR');

  // PHR domain (ESS) ekranlarını çekirdek ScreenResolver'a kaydet
  // (ilk shell render'ından ÖNCE).
  registerPhrScreens();

  // DB-driven markalama: PHR platform tabanını yükle ve temaya uygula.
  // (Tenant override login sonrası tenant bilindiğinde yeniden yüklenebilir:
  //  sl<BrandingService>().load(kPhrPlatformId, tenantId: <tenant>).)

  // CRA A-08: minimum desteklenen sürüm (platform_app_configs.min_mobile_app_version;
  // kolon yoksa no-op, hata olursa fail-open).
  final versionGate = await AppVersionGate.check(supabase, kPhrPlatformId);
  if (versionGate.status.updateRequired) {
    final url = versionGate.storeUrl;
    runApp(AppUpdateRequiredApp(
      status: versionGate.status,
      onUpdate: url == null ? null : () => UrlActions.openUrl(url),
    ));
    return;
  }

  await sl<BrandingService>().load(kPhrPlatformId);
  // Marka rengi DB'den; NULL/okunamazsa uygulamanın kendi token'ı.
  sl<ThemeService>().applyBranding(
    sl<BrandingService>().current ?? BrandingConfig.empty,
    fallbackPrimary: Environment.brandColor,
  );

  // Push-bildirim deep-link: bir bildirime dokunulduğunda payload'daki
  // `route`/`screen` yoluna git. DI (sl) hazır olduğu için tap handler'ı
  // burada, ilk render'dan önce kaydediyoruz (yalnız additive — mevcut
  // rotalar/davranış değişmez). Navigasyon `rootNavigatorKey` üzerinden yapılır.
  // Bu app DeepLinkService kullanmıyor → shell rotalarını doğrudan kaydet.
  // webOrigin: mobil ekranı olmayan yolların "web'de aç" hedefi.
  InAppRoute.configure(
    shellRoutes: _kShellRoutes,
    webOrigin: 'https://app.phr.protoolbag.com',
  );
  _wirePushDeepLinking();

  Logger.info('PHR initialized in ${result.duration.inMilliseconds}ms');
  Logger.info('Session restored: ${result.sessionRestored}');

  runApp(const ProviderScope(child: PHRApp()));

  // OAuth-only link listener: the app registers no https links, so only the
  // ptbphr:// return of the Microsoft connect flow arrives here (it finishes
  // the link with the user's session; the integration screen refreshes).
  WidgetsBinding.instance.addPostFrameCallback((_) {
    _deepLinks.init(
      onLink: (uri) => Logger.info('[deeplink] app link ignored: $uri'),
      onOAuthCallback: (uri) =>
          Logger.info('OAuth callback received (screen self-refreshes)'),
      appHosts: const {'app.phr.protoolbag.com'},
      shellRoutes: _kShellRoutes,
    );
  });
}

/// Bilinen shell (go_router) rotaları — bunlar router ile (`context.go`)
/// açılır; diğer DB-menü yolları (`/hr/…`, `/admin/…`, `/entities/…`,
/// `/report/…`) ScreenResolver ile çözülüp kök navigator'a push edilir.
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

/// Push-bildirim tap → navigasyon köprüsünü kur (additive).
void _wirePushDeepLinking() {
  // Rota tablosu `config/push_routing.dart`; çözümleme + oturum-öncesi tap
  // bekletme çekirdek [PushTapRouter]'da (bilinmeyen tür → bildirim listesi).
  PushTapRouter.wire(table: kPhrPushRoutes, navigatorKey: rootNavigatorKey);
}

/// Başlatma/yapılandırma hatasında gösterilen basit ekran.
class _PhrErrorApp extends StatelessWidget {
  final String message;
  const _PhrErrorApp({required this.message});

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
                Text(tOr('mobile.phr.startup_error', 'Startup error'),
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
