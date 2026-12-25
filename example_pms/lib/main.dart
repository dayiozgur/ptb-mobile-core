import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import 'app.dart';
import 'config/environment.dart';
import 'config/pms_screens.dart';
import 'config/push_routing.dart';
import 'config/router.dart' show rootNavigatorKey;

/// Listener for the Microsoft connect flow's custom-scheme return.
final DeepLinkService _deepLinks = DeepLinkService();
void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Load environment variables
  try {
    await dotenv.load(fileName: '.env');
    Environment.validate();
  } catch (e) {
    // If .env doesn't exist, use demo mode
    Logger.warning('Environment not configured, running in demo mode');
    runApp(const ProviderScope(child: DemoApp()));
    return;
  }

  // Initialize Protoolbag Core
  final result = await CoreInitializer.initialize(
    config: CoreConfig(
      supabaseUrl: Environment.supabaseUrl,
      supabaseAnonKey: Environment.supabaseAnonKey,
      apiBaseUrl: Environment.apiBaseUrl,
      debugMode: Environment.isDebugMode,
      // OAuth return of the Microsoft connect flow: ptbpms://oauth-callback.
      appUrlScheme: 'ptbpms',
    ),
    onProgress: (step) {
      Logger.debug('Initializing: $step');
    },
  );

  if (!result.isSuccess) {
    Logger.error('Core initialization failed: ${result.errorMessage}');
    runApp(ProviderScope(
      child: ErrorApp(message: result.errorMessage ?? 'Baslatilamadi'),
    ));
    return;
  }

  Logger.info('PMS initialized in ${result.duration.inMilliseconds}ms');
  Logger.info('Session restored: ${result.sessionRestored}');
  Logger.info('Tenant restored: ${result.tenantRestored}');

  // Domain ekranlarını çekirdek ScreenResolver'a kaydet (ilk shell'den ÖNCE).
  registerPmsScreens();
  // Mobil ekranı olmayan yolların "web'de aç" hedefi.
  InAppRoute.configure(webOrigin: 'https://app.pms.protoolbag.com');
  // FixFlow teknisyen ekranları (/fixflow/* — platform switch ile FIXFLOW menüsü).
  registerFixflowScreens();
  // Push tap -> in-app route (table: config/push_routing.dart; a tap before
  // sign-in is held until sign-in; unknown type -> notification list).
  PushTapRouter.wire(table: kPmsPushRoutes, navigatorKey: rootNavigatorKey);

  // DB-driven markalama: PMS platform tabanını yükle ve temaya uygula.
  // (Tenant override login sonrası tenant bilindiğinde yeniden yüklenebilir:
  //  sl<BrandingService>().load(pmsPlatformId, tenantId: <tenant>).)

  // CRA A-08: minimum desteklenen sürüm (platform_app_configs.min_mobile_app_version;
  // kolon yoksa no-op, hata olursa fail-open).
  final versionGate =
      await AppVersionGate.check(supabase, PlatformContext.pmsPlatformId);
  if (versionGate.status.updateRequired) {
    final url = versionGate.storeUrl;
    runApp(AppUpdateRequiredApp(
      status: versionGate.status,
      onUpdate: url == null ? null : () => UrlActions.openUrl(url),
    ));
    return;
  }

  await sl<BrandingService>().load(PlatformContext.pmsPlatformId);
  // Marka rengi DB'den; NULL/okunamazsa uygulamanın kendi token'ı.
  sl<ThemeService>().applyBranding(
    sl<BrandingService>().current ?? BrandingConfig.empty,
    fallbackPrimary: Environment.brandColor,
  );

  runApp(const ProviderScope(child: PMSApp()));

  // OAuth-only link listener: the app registers no https links, so only the
  // ptbpms:// return of the Microsoft connect flow arrives here (it finishes
  // the link with the user's session; the integration screen refreshes).
  WidgetsBinding.instance.addPostFrameCallback((_) {
    _deepLinks.init(
      onLink: (uri) => Logger.info('[deeplink] app link ignored: $uri'),
      onOAuthCallback: (uri) =>
          Logger.info('OAuth callback received (screen self-refreshes)'),
      appHosts: const {'app.pms.protoolbag.com'},
    );
  });
}

/// Error app shown when initialization fails
class ErrorApp extends StatelessWidget {
  final String message;

  const ErrorApp({super.key, required this.message});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  Icons.error_outline,
                  size: 64,
                  color: Colors.red,
                ),
                const SizedBox(height: 16),
                const Text(
                  'Baslatma Hatasi',
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.grey),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Demo app shown when no .env is configured
class DemoApp extends StatelessWidget {
  const DemoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Protoolbag PMS Demo',
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: ThemeMode.system,
      home: const DemoHomeScreen(),
    );
  }
}

/// Demo home screen
class DemoHomeScreen extends StatelessWidget {
  const DemoHomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: 'PMS Demo',
      showBackButton: false,
      child: SingleChildScrollView(
        padding: AppSpacing.screenPadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppCard(
              variant: AppCardVariant.filled,
              child: Padding(
                padding: AppSpacing.cardInsets,
                child: Column(
                  children: [
                    Icon(
                      Icons.monitor_heart,
                      size: 48,
                      color: AppColors.primary,
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      'PMS Demo Modu',
                      style: AppTypography.title2,
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      'Supabase yapilandirilmadigi icin demo modunda calisiyor.',
                      textAlign: TextAlign.center,
                      style: AppTypography.footnote.copyWith(
                        color: AppColors.secondaryLabel(context),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            Row(
              children: [
                Expanded(
                  child: MetricCard(
                    title: 'Controllers',
                    value: '12',
                    icon: Icons.developer_board,
                    color: Colors.blue,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: MetricCard(
                    title: 'Alarms',
                    value: '3',
                    icon: Icons.warning_amber_rounded,
                    color: AppColors.error,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            Row(
              children: [
                Expanded(
                  child: MetricCard(
                    title: 'Variables',
                    value: '256',
                    icon: Icons.data_object,
                    color: Colors.orange,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: MetricCard(
                    title: 'Providers',
                    value: '8',
                    icon: Icons.storage,
                    color: Colors.green,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xl),
          ],
        ),
      ),
    );
  }
}
