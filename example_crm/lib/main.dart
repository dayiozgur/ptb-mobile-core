import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import 'app.dart';
import 'config/environment.dart';
import 'config/crm_screens.dart';
import 'config/push_routing.dart';
import 'config/router.dart';

/// CRM platform kimliği (canlı DB). Bu app DAİMA CRM platformunda açılır —
/// menü + entity'ler bu platformdan yüklenir (WindowsOS: core + platform-app).
const String kCrmPlatformId = 'f8a415b2-ba45-4246-98f5-b406b0c8b860';

/// Bu app'in sahibi olduğu universal-link host'u (assetlinks / AASA bu host'ta
/// barındırılır). `https://app.crm.protoolbag.com/<path…>` → uygulama-içi ekran.
const String kCrmAppLinkHost = 'app.crm.protoolbag.com';

/// Deep / universal link host servisi (STORY-0083). Uygulama ömrü boyunca tekil;
/// `runApp` sonrası ilk frame'de [DeepLinkService.init] ile bağlanır.
final DeepLinkService _deepLinks = DeepLinkService();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  try {
    await dotenv.load(fileName: '.env');
    Environment.validate();
  } catch (e) {
    Logger.warning('Environment not configured');
    runApp(ProviderScope(
      child: _CrmErrorApp(message: tOr('mobile.crm.configuration_is_missing_env', 'Configuration is missing (.env)')),
    ));
    return;
  }

  final result = await CoreInitializer.initialize(
    config: CoreConfig(
      supabaseUrl: Environment.supabaseUrl,
      supabaseAnonKey: Environment.supabaseAnonKey,
      apiBaseUrl: Environment.apiBaseUrl,
      debugMode: Environment.isDebugMode,
      // AndroidManifest intent-filter + Info.plist CFBundleURLSchemes ile aynı.
      appUrlScheme: 'ptbcrm',
    ),
    onProgress: (step) => Logger.debug('Initializing: $step'),
  );

  if (!result.isSuccess) {
    runApp(ProviderScope(
      child: _CrmErrorApp(message: result.errorMessage ?? tOr('mobile.crm.could_not_start', 'Could not start')),
    ));
    return;
  }

  // Bu app CRM platformudur — çekirdek shell menü/entity'leri CRM'dan yükler.
  sl<PlatformContext>().setActivePlatform(kCrmPlatformId, code: 'CRM');

  // CRM domain ekranlarını çekirdek ScreenResolver'a kaydet (ilk render'dan ÖNCE).
  registerCrmScreens();

  // DB-driven markalama: CRM platform tabanını yükle ve temaya uygula.

  // CRA A-08: minimum desteklenen sürüm (platform_app_configs.min_mobile_app_version;
  // kolon yoksa no-op, hata olursa fail-open).
  final versionGate = await AppVersionGate.check(supabase, kCrmPlatformId);
  if (versionGate.status.updateRequired) {
    final url = versionGate.storeUrl;
    runApp(AppUpdateRequiredApp(
      status: versionGate.status,
      onUpdate: url == null ? null : () => UrlActions.openUrl(url),
    ));
    return;
  }

  await sl<BrandingService>().load(kCrmPlatformId);
  // Marka rengi DB'den; NULL/okunamazsa uygulamanın kendi token'ı.
  sl<ThemeService>().applyBranding(
    sl<BrandingService>().current ?? BrandingConfig.empty,
    fallbackPrimary: Environment.brandColor,
  );

  _wirePushDeepLinking();

  Logger.info('CRM initialized in ${result.duration.inMilliseconds}ms');
  Logger.info('Session restored: ${result.sessionRestored}');

  runApp(const ProviderScope(child: CRMApp()));

  // Deep / universal link köprüsünü ilk frame'den SONRA bağla (navigator hazır
  // olsun). Host'umuz: https://app.crm.protoolbag.com/<path…>. Custom-scheme
  // ptbcrm://oauth-callback → OAuth dönüşü (MS entegrasyon ekranı resume'da
  // kendini tazeler; bu servis o app_links dinleyicisini SAĞLAR).
  WidgetsBinding.instance.addPostFrameCallback((_) {
    _deepLinks.init(
      navigatorKey: rootNavigatorKey,
      appHosts: const {kCrmAppLinkHost},
      shellRoutes: _kShellRoutes,
      onOAuthCallback: (uri) =>
          Logger.info('OAuth callback received (screen self-refreshes): $uri'),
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

/// Push-bildirim tap → navigasyon köprüsünü kur (additive).
void _wirePushDeepLinking() {
  // Rota tablosu `config/push_routing.dart`; çözümleme + oturum-öncesi tap
  // bekletme çekirdek [PushTapRouter]'da (bilinmeyen tür → bildirim listesi).
  PushTapRouter.wire(table: kCrmPushRoutes, navigatorKey: rootNavigatorKey);
}

/// Başlatma/yapılandırma hatasında gösterilen basit ekran.
class _CrmErrorApp extends StatelessWidget {
  final String message;
  const _CrmErrorApp({required this.message});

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
                Text(tOr('mobile.crm.startup_error', 'Startup error'),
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
