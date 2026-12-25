import 'package:get_it/get_it.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../account/device_registry_service.dart';
import 'core_initializer.dart';
import '../config/supabase_client_key.dart';
import '../security/pinning/certificate_pin_guard.dart';
import '../security/pinning/pin_policy.dart';
import '../security/pinning/pinned_http_client.dart';
import '../security/pinning/pinning_setup.dart';

import '../activity/activity_service.dart';
import '../api/api_client.dart';
import '../integration/microsoft_integration_service.dart';
import '../integration/entity_file_link_service.dart';
import '../ppm/planner_link_service.dart';
import '../ppm/project_create_right_service.dart';
import '../connectivity/connectivity_service.dart';
import '../connectivity/offline_sync_service.dart';
import '../connectivity/queue_owner.dart';
import '../consent/consent_service.dart';
import '../entitlement/entitlement_service.dart';
import '../invitation/invitation_service.dart';
import '../collaboration/comments_service.dart';
import '../observability/error_reporting_service.dart';
import '../announcement/announcement_notifier.dart';
import '../push/apns_registrar.dart';
import '../push/fcm_gateway.dart';
import '../push/fcm_registrar.dart';
import '../push/push_registrar.dart';
import '../announcement/announcement_service.dart';
import '../orgchart/orgchart_service.dart';
import '../notification/local_notification_service.dart';
import '../notification/notification_service.dart';
import '../work/work_inbox_service.dart';
import '../permission/permission_service.dart';
import '../push/push_notification_service.dart';
import '../realtime/realtime_service.dart';
import '../reporting/report_query_service.dart';
import '../reporting/page_service.dart';
import '../reporting/report_service.dart';
import '../search/search_service.dart';
import '../ai/ai_access_service.dart';
import '../ai/ai_assistant_service.dart';
import '../ai/ai_chat_stream_client.dart';
import '../ai/ai_consent_service.dart';
import '../admin/admin_user_service.dart';
import '../admin/admin_staff_service.dart';
import '../admin/admin_rbac_service.dart';
import '../admin/admin_bug_report_service.dart';
import '../admin/admin_integration_service.dart';
import '../admin/admin_audit_service.dart';
import '../admin/admin_notifications_hub_service.dart';
import '../admin/admin_subscription_service.dart';
import '../dashboard/personal_dashboard_service.dart';
import '../theme/theme_service.dart';
import '../branding/branding_service.dart';
import '../localization/language_service.dart';
import '../localization/localization_service.dart';
import '../api/interceptors/auth_interceptor.dart';
import '../api/interceptors/logger_interceptor.dart';
import '../api/interceptors/tenant_interceptor.dart';
import '../auth/auth_service.dart';
import '../auth/biometric_auth.dart';
import '../auth/password_change.dart';
import '../organization/organization_service.dart';
import '../site/site_service.dart';
import '../storage/cache_manager.dart';
import '../storage/file_storage_service.dart';
import '../storage/secure_storage.dart';
import '../storage/supabase_secure_local_storage.dart';
import '../tenant/tenant_service.dart';
import '../unit/unit_service.dart';
import '../utils/logger.dart';
import '../alarm/alarm_service.dart';
import '../controller/controller_service.dart';
import '../iot_log/iot_log_service.dart';
import '../map/map_tile_source.dart';
import '../priority/priority_service.dart';
import '../provider/provider_service.dart';
import '../variable/variable_service.dart';
import '../workflow/workflow_service.dart';
import '../iot_realtime/iot_realtime_service.dart';
import '../calendar/calendar_service.dart';
import '../map/map_service.dart';
import '../user/profile_service.dart';
import '../todo/todo_service.dart';
import '../staff/staff_service.dart';
import '../team/team_service.dart';
import '../menu/mobile_menu_service.dart';
import '../platform/platform_catalog.dart';
import '../platform/platform_context.dart';
import '../entity/entity_config_service.dart';
import '../entity/entity_data_service.dart';
import '../form/field_access.dart';
import '../form/form_template_service.dart';
import '../form/lookup_service.dart';
import '../weather/weather_service.dart';
import '../geofence/geofence_attendance_service.dart';
import '../geofence/work_geo_session_service.dart';
import '../account/account_service.dart';
import '../hr/hr_ess_service.dart';
import '../hr/hr_profile_service.dart';
import '../hr/hr_documents_service.dart';
import '../hr/hr_calendar_review_service.dart';
import '../hr/admin_leave_service.dart';
import '../hr/admin_performance_service.dart';
import '../hr/admin_payroll_service.dart';
import '../hr/admin_payroll_adjustment_service.dart';
import '../hr/admin_org_service.dart';
import '../hr/admin_attendance_service.dart';
import '../hr/admin_recruitment_service.dart';
import '../hr/admin_tesvik_kvkk_service.dart';

/// Service Locator (Dependency Injection)
///
/// get_it kullanarak dependency injection sağlar.
///
/// Örnek kullanım:
/// ```dart
/// // Servis al
/// final authService = sl<AuthService>();
///
/// // Manuel kayıt (test için)
/// sl.registerSingleton<MyService>(MockMyService());
/// ```
final GetIt sl = GetIt.instance;

/// Service Locator kurulumu
///
/// Uygulama başlangıcında çağrılmalıdır.
Future<void> setupServiceLocator({
  required String supabaseUrl,
  required String supabaseAnonKey,
  required String apiBaseUrl,
  bool enableLogging = true,
  PinPolicy? pinPolicy,
}) async {
  Logger.debug('Setting up Service Locator...');

  // MASVS-NETWORK: certificate pinning (CA-level SPKI, report-only by default, expires on
  // kPinsExpireAt). One guard shared by the Supabase http client and the Dio ApiClient.
  // Replace on re-run (tests / hot restart) so the registration is idempotent.
  if (sl.isRegistered<CertificatePinGuard>()) {
    sl.unregister<CertificatePinGuard>();
  }
  final pinGuard = buildCertificatePinGuard(policy: pinPolicy);
  sl.registerSingleton<CertificatePinGuard>(pinGuard);

  // ============================================
  // EXTERNAL SERVICES
  // ============================================

  // Supabase — oturum (access+refresh JWT) ve PKCE verifier güvenli depoda
  // (iOS Keychain / Android Keystore); varsayılan düz-metin SharedPreferences
  // deposu KULLANILMAZ. Eski düz-metin oturum ilk açılışta göç edilir.
  //
  // Anahtar = yayımlanabilir anahtar (`sb_publishable_…`). Legacy anon JWT
  // 2026-11-17'de projede kapatıldı (her istek 401); gizli anahtar pakete
  // asla girmez → ikisi de burada, ağa çıkmadan, açık mesajla reddedilir.
  ensureUsableSupabaseClientKey(supabaseAnonKey);
  await Supabase.initialize(
    url: supabaseUrl,
    // `supabaseAnonKey` adı geriye uyum için kaldı; değer yayımlanabilir
    // anahtardır. supabase_flutter >= 2.18.3 bu anahtarı EF çağrılarında
    // `Authorization: Bearer` olarak göndermez, yalnız `apikey` olarak.
    publishableKey: supabaseAnonKey,
    httpClient: PinnedHttpClient(pinGuard),
    authOptions: FlutterAuthClientOptions(
      authFlowType: AuthFlowType.pkce,
      localStorage: SecureSessionLocalStorage(
        migrationPersistSessionKey: defaultPersistSessionKeyForUrl(supabaseUrl),
      ),
      pkceAsyncStorage: SecurePkceAsyncStorage(),
    ),
  );
  sl.registerSingleton<SupabaseClient>(Supabase.instance.client);

  // ============================================
  // CORE SERVICES
  // ============================================

  // Secure Storage
  sl.registerLazySingleton<SecureStorage>(() => SecureStorage());

  // Cache Manager
  sl.registerLazySingleton<CacheManager>(() => CacheManager());

  // Biometric Auth
  sl.registerLazySingleton<BiometricAuth>(() => BiometricAuth());

  // ============================================
  // INTERCEPTORS
  // ============================================

  sl.registerLazySingleton<AuthInterceptor>(
    () => AuthInterceptor(storage: sl<SecureStorage>()),
  );

  sl.registerLazySingleton<TenantInterceptor>(
    () => TenantInterceptor(storage: sl<SecureStorage>()),
  );

  if (enableLogging) {
    sl.registerLazySingleton<LoggerInterceptor>(() => LoggerInterceptor());
  }

  // ============================================
  // API CLIENT
  // ============================================

  sl.registerLazySingleton<ApiClient>(() {
    final interceptors = [
      CertificatePinInterceptor(sl<CertificatePinGuard>()),
      sl<AuthInterceptor>(),
      sl<TenantInterceptor>(),
      if (enableLogging) sl<LoggerInterceptor>(),
    ];

    return ApiClient(
      baseUrl: apiBaseUrl,
      supabase: sl<SupabaseClient>(),
      interceptors: interceptors,
    );
  });

  // ============================================
  // AUTH SERVICE
  // ============================================

  sl.registerLazySingleton<AuthService>(
    () => AuthService(
      supabase: sl<SupabaseClient>(),
      secureStorage: sl<SecureStorage>(),
      biometricAuth: sl<BiometricAuth>(),
      // Self-servis şifre değişikliğinde mevcut şifreyi ana oturuma
      // dokunmadan doğrular (CRA F-108).
      currentPasswordVerifier: SupabaseCurrentPasswordVerifier.forProject(
        supabaseUrl: supabaseUrl,
        apiKey: supabaseAnonKey,
      ),
    ),
  );

  // ============================================
  // TENANT SERVICE
  // ============================================

  sl.registerLazySingleton<TenantService>(
    () => TenantService(
      supabase: sl<SupabaseClient>(),
      secureStorage: sl<SecureStorage>(),
      cacheManager: sl<CacheManager>(),
    ),
  );

  // ============================================
  // ORGANIZATION SERVICE
  // ============================================

  sl.registerLazySingleton<OrganizationService>(
    () => OrganizationService(
      supabase: sl<SupabaseClient>(),
      cacheManager: sl<CacheManager>(),
      secureStorage: sl<SecureStorage>(),
    ),
  );

  // ============================================
  // SITE SERVICE
  // ============================================

  sl.registerLazySingleton<SiteService>(
    () => SiteService(
      supabase: sl<SupabaseClient>(),
      cacheManager: sl<CacheManager>(),
    ),
  );

  // ============================================
  // UNIT SERVICE
  // ============================================

  sl.registerLazySingleton<UnitService>(
    () => UnitService(
      supabase: sl<SupabaseClient>(),
      cacheManager: sl<CacheManager>(),
    ),
  );

  // ============================================
  // ACTIVITY SERVICE
  // ============================================

  sl.registerLazySingleton<ActivityService>(
    () => ActivityService(
      supabase: sl<SupabaseClient>(),
      cacheManager: sl<CacheManager>(),
    ),
  );

  // Microsoft integration (OAuth connect + graph-proxy) — reuses the web EFs.
  sl.registerLazySingleton<MicrosoftIntegrationService>(
    () => MicrosoftIntegrationService(supabase: sl<SupabaseClient>()),
  );
  sl.registerLazySingleton<EntityFileLinkService>(
    () => EntityFileLinkService(supabase: sl<SupabaseClient>()),
  );
  // PPM ↔ Microsoft Planner link management (link CRUD + graph-proxy plan list + on-demand sync).
  sl.registerLazySingleton<PlannerLinkService>(
    () => PlannerLinkService(
      supabase: sl<SupabaseClient>(),
      ms: sl<MicrosoftIntegrationService>(),
    ),
  );

  // ============================================
  // NOTIFICATION SERVICE
  // ============================================

  sl.registerLazySingleton<NotificationService>(
    () => NotificationService(
      supabase: sl<SupabaseClient>(),
      cacheManager: sl<CacheManager>(),
    ),
  );

  sl.registerLazySingleton<AnnouncementService>(
    () => AnnouncementService(supabase: sl<SupabaseClient>()),
  );

  sl.registerLazySingleton<AnnouncementNotifier>(
    () => AnnouncementNotifier(),
  );

  sl.registerLazySingleton<ApnsRegistrar>(
    () => ApnsRegistrar(supabase: sl<SupabaseClient>()),
  );

  sl.registerLazySingleton<FcmRegistrar>(() {
    final local = sl<LocalNotificationService>();
    final reg = FcmRegistrar(
      gateway: FirebaseFcmGateway(),
      store: SupabaseUserDeviceStore(sl<SupabaseClient>()),
      userId: () => authService.currentUser?.id,
      tenantId: () => sl<TenantService>().currentTenantId,
      onTap: (n) => sl<PushNotificationService>().handleNotificationTap(n),
      ensureChannels: local.ensureChannels,
      showForeground: (m) => local.show(
        title: m.title ?? '',
        body: m.body ?? '',
        id: (m.id ?? DateTime.now().microsecondsSinceEpoch.toString())
                .hashCode &
            0x7fffffff,
        channelId: m.data?['channel_id']?.toString() ?? 'default',
        data: m.data,
      ),
    );
    local.onTap = reg.handleLocalTap;
    return reg;
  });

  sl.registerLazySingleton<PushRegistrar>(
    () => PushRegistrar(
      apns: sl<ApnsRegistrar>(),
      fcm: () => sl<FcmRegistrar>(),
    ),
  );

  // Trusted device registry (account-devices EF, contract v1). Silent until
  // the server side is deployed; a remote sign-out signs out locally.
  sl.registerLazySingleton<DeviceRegistryService>(
    () => DeviceRegistryService(
      api: SupabaseDeviceRegistryApi(sl<SupabaseClient>()),
      keyStore: SecureDeviceKeyStore(),
      info: NativeDeviceInfoSource(),
      userId: () => sl<SupabaseClient>().auth.currentUser?.id,
      accessToken: () => sl<SupabaseClient>().auth.currentSession?.accessToken,
      appCode: () => sl<PlatformContext>().activePlatformCode,
      appVersion: () async => (await PackageInfo.fromPlatform()).version,
      pushToken: () =>
          sl.isRegistered<PushRegistrar>() ? sl<PushRegistrar>().token : null,
      pushTokenChanges: sl.isRegistered<PushRegistrar>()
          ? sl<PushRegistrar>().tokenChanges
          : null,
      signOut: CoreInitializer.signOut,
    ),
  );

  sl.registerLazySingleton<OrgChartService>(
    () => OrgChartService(supabase: sl<SupabaseClient>()),
  );

  // ============================================
  // CONNECTIVITY SERVICE
  // ============================================

  sl.registerLazySingleton<ConnectivityService>(
    () => ConnectivityService(),
  );

  // ============================================
  // OFFLINE SYNC SERVICE
  // ============================================

  // Owned queue: each write carries its creator (user + tenant); another
  // user's writes are held until that user signs in again.
  sl.registerLazySingleton<OfflineSyncService>(
    () => OfflineSyncService(
      connectivityService: sl<ConnectivityService>(),
      currentOwner: () {
        final uid = sl<SupabaseClient>().auth.currentUser?.id;
        if (uid == null || uid.isEmpty) return null;
        return QueueOwner(uid, sl<TenantService>().currentTenantId);
      },
      ownerMemory: SecureQueueOwnerMemory(),
    ),
  );

  // ============================================
  // REPORTING SERVICE
  // ============================================

  // Dinamik report/page widget'ları için tek veri yolu (report-query EF)
  sl.registerLazySingleton<ReportQueryService>(
    () => ReportQueryService(
      sl<SupabaseClient>(),
      // Web WorkspaceService.selectedOrgId semantiği: açık seçim yok = null =
      // "tüm organizasyonlarım" (RLS zaten üye org'larla sınırlar). Mobilde org
      // değiştirici yok; profil org'u varsayılan GÖNDERİLMEZ. İleride bir
      // değiştirici eklenirse bu sağlayıcı seçili id'yi döndürmeli.
      organizationIdProvider: () => null,
    ),
  );

  // Web builder'da tasarlanmış dashboard sayfalarını (pb_page_templates) yükler
  sl.registerLazySingleton<PageService>(
    () => PageService(sl<SupabaseClient>()),
  );

  // Rapor şablonu yükleyici (dr_report_templates + nested dr_report_widgets)
  sl.registerLazySingleton<ReportService>(
    () => ReportService(
      sl<SupabaseClient>(),
      platformContext: sl<PlatformContext>(),
    ),
  );

  // ============================================
  // SEARCH SERVICE
  // ============================================

  sl.registerLazySingleton<SearchService>(
    () => SearchService(
      supabase: sl<SupabaseClient>(),
      cacheManager: sl<CacheManager>(),
    ),
  );

  // AI asistan (web `ai-assistant` EF — provider-agnostik, streaming yok)
  sl.registerLazySingleton<AiConsentService>(
    () => AiConsentService(
      storage: sl<SecureStorage>(),
      userId: () => sl<AuthService>().currentUser?.id,
      tenantId: () => sl<TenantService>().currentTenantId,
    ),
  );
  // Streamed chat turn (protocol v2: steps, sources, stop). `functions.invoke`
  // cannot stream, so the turn is POSTed to the function itself — through the
  // SAME certificate-pinning client and with the signed-in person's token.
  sl.registerLazySingleton<AiChatStreamClient>(
    () => AiChatStreamClient(
      endpoint: AiChatStreamClient.endpointFor(supabaseUrl),
      apiKey: supabaseAnonKey,
      httpClient: PinnedHttpClient(sl<CertificatePinGuard>()),
      accessToken: () async {
        final auth = sl<SupabaseClient>().auth;
        var session = auth.currentSession;
        if (session != null && session.isExpired) {
          try {
            session = (await auth.refreshSession()).session;
          } catch (_) {
            // The function answers 401; the screen says "sign in again".
          }
        }
        return session?.accessToken;
      },
    ),
  );
  sl.registerLazySingleton<AiAssistantService>(
    () => AiAssistantService(
      supabase: sl<SupabaseClient>(),
      consent: sl<AiConsentService>(),
      stream: sl<AiChatStreamClient>(),
    ),
  );
  // Whether the tenant has the assistant at all (gates the entry point).
  sl.registerLazySingleton<AiAccessService>(
    () => AiAccessService.supabase(sl<SupabaseClient>()),
  );

  // Admin (kullanıcı-yönetimi + personel/org roster)
  sl.registerLazySingleton<AdminUserService>(
    () => AdminUserService(supabase: sl<SupabaseClient>()),
  );
  sl.registerLazySingleton<AdminStaffService>(
    () => AdminStaffService(supabase: sl<SupabaseClient>()),
  );
  sl.registerLazySingleton<AdminRbacService>(
    () => AdminRbacService(supabase: sl<SupabaseClient>()),
  );
  sl.registerLazySingleton<AdminBugReportService>(
    () => AdminBugReportService(supabase: sl<SupabaseClient>()),
  );
  sl.registerLazySingleton<AdminIntegrationService>(
    () => AdminIntegrationService(supabase: sl<SupabaseClient>()),
  );
  sl.registerLazySingleton<AdminAuditService>(
    () => AdminAuditService(supabase: sl<SupabaseClient>()),
  );
  sl.registerLazySingleton<AdminNotificationsHubService>(
    () => AdminNotificationsHubService(supabase: sl<SupabaseClient>()),
  );
  sl.registerLazySingleton<AdminSubscriptionService>(
    () => AdminSubscriptionService(supabase: sl<SupabaseClient>()),
  );
  sl.registerLazySingleton<PersonalDashboardService>(
    () => PersonalDashboardService(
      supabase: sl<SupabaseClient>(),
      pageService: sl<PageService>(),
      reportQueryService: sl<ReportQueryService>(),
      platformContext: sl<PlatformContext>(),
      tenantService: sl<TenantService>(),
      cacheManager: sl<CacheManager>(),
    ),
  );

  // ============================================
  // THEME SERVICE
  // ============================================

  sl.registerLazySingleton<ThemeService>(
    () => ThemeService(
      storage: sl<SecureStorage>(),
    ),
  );

  // ============================================
  // BRANDING SERVICE (DB-driven per-platform branding)
  // ============================================

  sl.registerLazySingleton<BrandingService>(
    () => BrandingService(
      supabase: sl<SupabaseClient>(),
    ),
  );

  // ============================================
  // LOCALIZATION SERVICE
  // ============================================

  sl.registerLazySingleton<LocalizationService>(
    () => LocalizationService(
      storage: sl<SecureStorage>(),
      supabase: sl<SupabaseClient>(),
      cacheManager: sl<CacheManager>(),
    ),
  );

  // ============================================
  // LANGUAGE SERVICE (DB-driven picker: languages ∩ platform supported)
  // ============================================

  sl.registerLazySingleton<LanguageService>(
    () => LanguageService(
      supabase: sl<SupabaseClient>(),
      platformContext: sl<PlatformContext>(),
    ),
  );

  // ============================================
  // PERMISSION SERVICE
  // ============================================

  sl.registerLazySingleton<PermissionService>(
    () => PermissionService(
      supabase: sl<SupabaseClient>(),
      cacheManager: sl<CacheManager>(),
      tenantId: () => sl<TenantService>().currentTenantId,
      organizationId: () => sl<OrganizationService>().currentOrganizationId,
    ),
  );

  // ============================================
  // INVITATION SERVICE
  // ============================================

  sl.registerLazySingleton<InvitationService>(
    () => InvitationService(
      supabase: sl<SupabaseClient>(),
    ),
  );

  // ============================================
  // PUSH NOTIFICATION SERVICE
  // ============================================

  sl.registerLazySingleton<PushNotificationService>(
    () => PushNotificationService(
      storage: sl<SecureStorage>(),
    ),
  );

  // ============================================
  // REALTIME SERVICE
  // ============================================

  sl.registerLazySingleton<RealtimeService>(
    () => RealtimeService(
      supabase: sl<SupabaseClient>(),
    ),
  );

  // ============================================
  // IOT SERVICES
  // ============================================

  sl.registerLazySingleton<ControllerService>(
    () => ControllerService(
      supabase: sl<SupabaseClient>(),
      cacheManager: sl<CacheManager>(),
    ),
  );

  sl.registerLazySingleton<DataProviderService>(
    () => DataProviderService(
      supabase: sl<SupabaseClient>(),
      cacheManager: sl<CacheManager>(),
    ),
  );

  sl.registerLazySingleton<VariableService>(
    () => VariableService(
      supabase: sl<SupabaseClient>(),
      cacheManager: sl<CacheManager>(),
    ),
  );

  sl.registerLazySingleton<IoTRealtimeService>(
    () => IoTRealtimeService(
      supabase: sl<SupabaseClient>(),
      cacheManager: sl<CacheManager>(),
    ),
  );

  sl.registerLazySingleton<WorkflowService>(
    () => WorkflowService(
      supabase: sl<SupabaseClient>(),
      cacheManager: sl<CacheManager>(),
    ),
  );

  sl.registerLazySingleton<MapTileSettingsService>(
    () => MapTileSettingsService(sl<SupabaseClient>()),
  );
  sl.registerLazySingleton<PriorityService>(
    () => PriorityService(
      supabase: sl<SupabaseClient>(),
      cacheManager: sl<CacheManager>(),
    ),
  );

  sl.registerLazySingleton<AlarmService>(
    () => AlarmService(
      supabase: sl<SupabaseClient>(),
      cacheManager: sl<CacheManager>(),
    ),
  );

  sl.registerLazySingleton<IoTLogService>(
    () => IoTLogService(
      supabase: sl<SupabaseClient>(),
      cacheManager: sl<CacheManager>(),
    ),
  );

  // ============================================
  // WORK REQUEST SERVICE
  // ============================================

  // ============================================
  // CALENDAR SERVICE
  // ============================================

  sl.registerLazySingleton<CalendarService>(
    () => CalendarService(
      supabase: sl<SupabaseClient>(),
      cacheManager: sl<CacheManager>(),
    ),
  );

  // ============================================
  // MAP SERVICE
  // ============================================

  sl.registerLazySingleton<MapService>(
    () => MapService(
      siteService: sl<SiteService>(),
    ),
  );

  // ============================================
  // PROFILE SERVICE
  // ============================================

  sl.registerLazySingleton<ProfileService>(
    () => ProfileService(
      supabase: sl<SupabaseClient>(),
      cacheManager: sl<CacheManager>(),
    ),
  );

  // ============================================
  // TODO SERVICE
  // ============================================

  sl.registerLazySingleton<TodoService>(
    () => TodoService(
      supabase: sl<SupabaseClient>(),
      cacheManager: sl<CacheManager>(),
    ),
  );

  // ============================================
  // STAFF SERVICE
  // ============================================

  sl.registerLazySingleton<StaffService>(
    () => StaffService(
      supabase: sl<SupabaseClient>(),
      cacheManager: sl<CacheManager>(),
    ),
  );

  // ============================================
  // TEAM SERVICE
  // ============================================

  sl.registerLazySingleton<TeamService>(
    () => TeamService(
      supabase: sl<SupabaseClient>(),
      cacheManager: sl<CacheManager>(),
    ),
  );

  // ============================================
  // MENU SERVICE (M1 — Windows-OS DB menu)
  // ============================================

  sl.registerLazySingleton<MobileMenuService>(
    () => MobileMenuService(
      supabase: sl<SupabaseClient>(),
      cacheManager: sl<CacheManager>(),
    ),
  );

  // ============================================
  // PLATFORM CATALOG + CONTEXT (M1 — platform switch)
  // ============================================

  sl.registerLazySingleton<PlatformCatalogService>(
    () => PlatformCatalogService(
      supabase: sl<SupabaseClient>(),
      cacheManager: sl<CacheManager>(),
    ),
  );

  sl.registerLazySingleton<PlatformContext>(
    () => PlatformContext(),
  );

  // Yasal onay (KVKK) kapısı — web ConsentService eşleniği (platform_consents).
  sl.registerLazySingleton<ConsentService>(
    () => ConsentService(supabase: sl<SupabaseClient>()),
  );

  // Lisans durumu (platform-context `license.accessState`) — WP-A entitlement.
  sl.registerLazySingleton<EntitlementService>(
    () => EntitlementService(
      platformContext: sl<PlatformContext>(),
      supabase: sl<SupabaseClient>(),
      offlineSync: sl<OfflineSyncService>(),
      tenantService: sl<TenantService>(),
    ),
  );

  // ============================================
  // FILE STORAGE SERVICE (storage-reconciliation — 3-bucket web kontratı)
  // ============================================

  sl.registerLazySingleton<FileStorageService>(
    () => FileStorageService(
      supabase: sl<SupabaseClient>(),
      platformContext: sl<PlatformContext>(),
      tenantService: sl<TenantService>(),
      profileService: sl<ProfileService>(),
    ),
  );

  // ============================================
  // DYNAMIC FORM + ENTITY ENGINE
  // (low-code builder artefaktlarını tüketen data layer)
  // ============================================

  sl.registerLazySingleton<EntityConfigService>(
    () => EntityConfigService(
      supabase: sl<SupabaseClient>(),
      cacheManager: sl<CacheManager>(),
    ),
  );

  sl.registerLazySingleton<EntityDataService>(
    () => EntityDataService(
      supabase: sl<SupabaseClient>(),
      cacheManager: sl<CacheManager>(),
    ),
  );

  sl.registerLazySingleton<FormTemplateService>(
    () => FormTemplateService(
      supabase: sl<SupabaseClient>(),
      cacheManager: sl<CacheManager>(),
    ),
  );

  // Field-level permissions + record lock by status (MB-03; server proposals
  // 20261204220001-004). Feature-detected: before they are applied every
  // lookup answers "no rule".
  sl.registerLazySingleton<FieldAccessService>(
    () => FieldAccessService(supabase: sl<SupabaseClient>()),
  );

  // "May this person start a project?" (ppm.project.manage) - asked once per
  // person and tenant; cleared on sign-out and tenant change.
  sl.registerLazySingleton<ProjectCreateRightService>(
    () => ProjectCreateRightService(
      supabase: sl<SupabaseClient>(),
      tenantId: () => sl.isRegistered<TenantService>()
          ? sl<TenantService>().currentTenantId
          : null,
      resetOn: [
        sl<SupabaseClient>()
            .auth
            .onAuthStateChange
            .where((s) => s.event == AuthChangeEvent.signedOut),
        if (sl.isRegistered<TenantService>()) sl<TenantService>().tenantStream,
      ],
    ),
  );

  sl.registerLazySingleton<LookupService>(
    () => LookupService(
      supabase: sl<SupabaseClient>(),
    ),
  );

  // ============================================
  // HR EMPLOYEE-SELF-SERVICE (ESS)
  // ============================================

  sl.registerLazySingleton<WeatherService>(() => WeatherService());
  sl.registerLazySingleton<GeofenceAttendanceService>(
    () => GeofenceAttendanceService(supabase: sl<SupabaseClient>()),
  );
  sl.registerLazySingleton<WorkGeoSessionService>(
    () => WorkGeoSessionService(supabase: sl<SupabaseClient>()),
  );
  sl.registerLazySingleton<LocalNotificationService>(
    () => LocalNotificationService(
      translate: (k) => sl<LocalizationService>().translate(k),
    ),
  );
  sl.registerLazySingleton<CommentsService>(
    () => CommentsService(supabase: sl<SupabaseClient>()),
  );
  sl.registerLazySingleton<ErrorReportingService>(
    () => ErrorReportingService(supabase: sl<SupabaseClient>()),
  );
  sl.registerLazySingleton<WorkInboxService>(
    () => WorkInboxService(supabase: sl<SupabaseClient>()),
  );
  sl.registerLazySingleton<AccountService>(
    () => AccountService(supabase: sl<SupabaseClient>()),
  );
  sl.registerLazySingleton<HrEssService>(
    () => HrEssService(
      supabase: sl<SupabaseClient>(),
    ),
  );
  sl.registerLazySingleton<HrProfileService>(
    () => HrProfileService(
      supabase: sl<SupabaseClient>(),
    ),
  );
  sl.registerLazySingleton<HrDocumentsService>(
    () => HrDocumentsService(
      supabase: sl<SupabaseClient>(),
    ),
  );
  sl.registerLazySingleton<HrCalendarReviewService>(
    () => HrCalendarReviewService(
      supabase: sl<SupabaseClient>(),
    ),
  );
  // PHR admin (yönetim) servisleri
  sl.registerLazySingleton<AdminLeaveService>(
    () => AdminLeaveService(supabase: sl<SupabaseClient>()),
  );
  sl.registerLazySingleton<AdminPerformanceService>(
    () => AdminPerformanceService(supabase: sl<SupabaseClient>()),
  );
  sl.registerLazySingleton<AdminPayrollService>(
    () => AdminPayrollService(supabase: sl<SupabaseClient>()),
  );
  sl.registerLazySingleton<AdminPayrollAdjustmentService>(
    () => AdminPayrollAdjustmentService(supabase: sl<SupabaseClient>()),
  );
  sl.registerLazySingleton<AdminOrgService>(
    () => AdminOrgService(supabase: sl<SupabaseClient>()),
  );
  sl.registerLazySingleton<AdminAttendanceService>(
    () => AdminAttendanceService(supabase: sl<SupabaseClient>()),
  );
  sl.registerLazySingleton<AdminRecruitmentService>(
    () => AdminRecruitmentService(supabase: sl<SupabaseClient>()),
  );
  sl.registerLazySingleton<AdminTesvikKvkkService>(
    () => AdminTesvikKvkkService(supabase: sl<SupabaseClient>()),
  );

  Logger.debug('Service Locator setup complete');
}

/// Service Locator'ı sıfırla (test için)
Future<void> resetServiceLocator() async {
  await sl.reset();
}

/// Lazy singleton olarak kaydet
void registerLazySingleton<T extends Object>(T Function() factory) {
  if (!sl.isRegistered<T>()) {
    sl.registerLazySingleton<T>(factory);
  }
}

/// Factory olarak kaydet
void registerFactory<T extends Object>(T Function() factory) {
  if (!sl.isRegistered<T>()) {
    sl.registerFactory<T>(factory);
  }
}

/// Singleton olarak kaydet
void registerSingleton<T extends Object>(T instance) {
  if (!sl.isRegistered<T>()) {
    sl.registerSingleton<T>(instance);
  }
}

/// Test için mock kaydet
void registerMock<T extends Object>(T instance) {
  if (sl.isRegistered<T>()) {
    sl.unregister<T>();
  }
  sl.registerSingleton<T>(instance);
}

/// Convenience getters
AuthService get authService => sl<AuthService>();
TenantService get tenantService => sl<TenantService>();
OrganizationService get organizationService => sl<OrganizationService>();
SiteService get siteService => sl<SiteService>();
UnitService get unitService => sl<UnitService>();
ActivityService get activityService => sl<ActivityService>();
NotificationService get notificationService => sl<NotificationService>();
ConnectivityService get connectivityService => sl<ConnectivityService>();
OfflineSyncService get offlineSyncService => sl<OfflineSyncService>();
ReportQueryService get reportQueryService => sl<ReportQueryService>();
PageService get pageService => sl<PageService>();
ReportService get reportService => sl<ReportService>();
SearchService get searchService => sl<SearchService>();
ThemeService get themeService => sl<ThemeService>();
BrandingService get brandingService => sl<BrandingService>();
LocalizationService get localizationService => sl<LocalizationService>();
LanguageService get languageService => sl<LanguageService>();
PermissionService get permissionService => sl<PermissionService>();
InvitationService get invitationService => sl<InvitationService>();
PushNotificationService get pushNotificationService =>
    sl<PushNotificationService>();
RealtimeService get realtimeService => sl<RealtimeService>();
ApiClient get apiClient => sl<ApiClient>();
SecureStorage get secureStorage => sl<SecureStorage>();
CacheManager get cacheManager => sl<CacheManager>();
SupabaseClient get supabase => sl<SupabaseClient>();

// IoT Services
ControllerService get controllerService => sl<ControllerService>();
DataProviderService get dataProviderService => sl<DataProviderService>();
VariableService get variableService => sl<VariableService>();
IoTRealtimeService get iotRealtimeService => sl<IoTRealtimeService>();
WorkflowService get workflowService => sl<WorkflowService>();
PriorityService get priorityService => sl<PriorityService>();
AlarmService get alarmService => sl<AlarmService>();
IoTLogService get iotLogService => sl<IoTLogService>();

// Business Services
CalendarService get calendarService => sl<CalendarService>();

// Map Service
MapService get mapService => sl<MapService>();

// Profile, Todo, Staff, Team Services
ProfileService get profileService => sl<ProfileService>();
TodoService get todoService => sl<TodoService>();
StaffService get staffService => sl<StaffService>();
TeamService get teamService => sl<TeamService>();

// Menu & Platform Services (M1 — Windows-OS model)
MobileMenuService get mobileMenuService => sl<MobileMenuService>();
PlatformCatalogService get platformCatalogService =>
    sl<PlatformCatalogService>();
PlatformContext get platformContext => sl<PlatformContext>();

// Storage Service (storage-reconciliation — 3-bucket web kontratı)
FileStorageService get fileStorageService => sl<FileStorageService>();

// Dynamic Form + Entity Engine (low-code builder data layer)
EntityConfigService get entityConfigService => sl<EntityConfigService>();
EntityDataService get entityDataService => sl<EntityDataService>();
FormTemplateService get formTemplateService => sl<FormTemplateService>();
LookupService get lookupService => sl<LookupService>();

// Core - HR (ESS): leave / payroll / attendance (PDKS) / onboarding data layer
HrEssService get hrEssService => sl<HrEssService>();
