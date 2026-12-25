import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import 'supabase_fakes.dart';
import 'widget_test_helpers.dart';

/// Runs the REAL app shell (drawer, modules page, My Space) on made-up
/// `platform_menu_items` rows: rows + role + permission codes -> the real
/// [PermissionService] and [MobileMenuService] -> tree -> screen.
/// No network and no waiting for the clock.

class _Tenants extends Mock implements TenantService {}

class _Orgs extends Mock implements OrganizationService {}

class _Dashboard extends Mock implements PersonalDashboardService {}

class _Consent extends Mock implements ConsentService {}

class _Announcements extends Mock implements AnnouncementNotifier {}

class _Theme extends Mock implements ThemeService {}

/// What the device keeps. Nothing expires by itself: the services look at the
/// age ([MenuShell.now]).
class MemoryCache extends Mock implements CacheManager {
  final Map<String, Object?> kept = {};

  @override
  Future<T?> get<T>(String key) async => kept[key] as T?;

  @override
  Future<void> set<T>(String key, T value, {Duration? ttl}) async =>
      kept[key] = value;

  @override
  Future<void> delete(String key) async => kept.remove(key);
}

/// One `platform_menu_items` row. The title is what the screen shows (the
/// fake translation echoes the key).
Map<String, dynamic> menuRow(
  String key, {
  String? parent,
  String? path,
  String? title,
  List<String>? roles,
  List<String>? permission,
  bool disabled = false,
  int sort = 0,
}) =>
    {
      'item_key': key,
      'parent_item_key': parent,
      'title': title ?? key,
      'path': path,
      'roles': roles,
      'permission': permission,
      'disabled': disabled,
      'sort_order': sort,
      'active': true,
    };

/// The screen every `/t/...` path of a test menu opens.
class TestPage extends StatelessWidget {
  const TestPage(this.path, {super.key});
  final String path;

  @override
  Widget build(BuildContext context) =>
      Scaffold(appBar: AppBar(), body: Text('page $path'));
}

/// The server and the device behind a test, both can change under way.
class MenuShell {
  final SupabaseHarness server = SupabaseHarness();
  final MemoryCache cache = MemoryCache();
  DateTime now = DateTime(2026, 1, 5, 12);

  String? tenantId = 'tenant-a';
  String? organizationId = 'org-1';
  final _tenantEvents = StreamController<Tenant?>.broadcast();
  final _orgEvents = StreamController<Organization?>.broadcast();

  late final PermissionService permissions = PermissionService(
    supabase: server.client,
    cacheManager: cache,
    tenantId: () => tenantId,
    organizationId: () => organizationId,
    now: () => now,
  );
  late final MobileMenuService menu = MobileMenuService(
    supabase: server.client,
    cacheManager: cache,
    now: () => now,
  );

  /// The answers of the server. [codes] = what the roles of the person give.
  void serve({
    List<Map<String, dynamic>>? rows,
    List<Map<String, dynamic>>? entities,
    String? role,
    Set<String>? codes,
  }) {
    if (rows != null) server.stubFrom('platform_menu_items', result: rows);
    if (entities != null) {
      server.stubFrom('entity_type_configs', result: entities);
    }
    if (role != null) server.stubRpc('fn_my_coarse_role', result: role);
    if (codes != null) {
      server.stubFrom('rbac_user_roles', result: <Map<String, dynamic>>[
        {
          'role_id': 'role-1',
          'role': {'active': true},
        },
      ]);
      server.stubFrom('rbac_role_permissions', result: <Map<String, dynamic>>[
        for (final code in codes)
          {
            'permission': {'code': code},
          },
      ]);
    }
  }

  /// Every question fails; [tables] = only these.
  void goOffline([List<String>? tables]) {
    const error = 'no network';
    for (final table in tables ??
        const [
          'platform_menu_items',
          'entity_type_configs',
          'rbac_user_roles',
          'rbac_role_permissions',
          'integration_connections',
        ]) {
      server.stubFrom(table, error: Exception(error));
    }
    if (tables == null) {
      server.stubRpc('fn_my_coarse_role', error: Exception(error));
    }
  }

  void switchTenant(String id, {String? organization}) {
    tenantId = id;
    organizationId = organization;
    _tenantEvents.add(null);
  }

  void switchOrganization(String id) {
    organizationId = id;
    _orgEvents.add(null);
  }
}

/// Registers the fakes. [rows] = the live table, [cached] = the rows kept on
/// the device (then the table is not asked), [role] and [codes] = what the
/// server answers for the signed-in person.
MenuShell setUpMenuShell(
  List<Map<String, dynamic>> rows, {
  List<Map<String, dynamic>>? cached,
  String role = 'ROLE_ADMIN',
  Set<String> codes = const {},
}) {
  final shell = MenuShell()
    ..serve(rows: rows, entities: const [], role: role, codes: codes)
    ..server.stubCurrentUser(id: 'u-1');
  if (cached != null) {
    shell.cache.kept['menu_flat_v4_p-test'] = {
      'at': shell.now.toUtc().toIso8601String(),
      'value': cached,
    };
  }

  final tenants = _Tenants();
  when(() => tenants.tenantStream)
      .thenAnswer((_) => shell._tenantEvents.stream);
  final orgs = _Orgs();
  when(() => orgs.organizationStream)
      .thenAnswer((_) => shell._orgEvents.stream);
  final dashboard = _Dashboard();
  when(() => dashboard.loadLayout()).thenAnswer((_) async => []);
  final auth = MockAuthService();
  when(() => auth.isBiometricLoginEnabled()).thenAnswer((_) async => false);
  when(() => auth.isBiometricAvailable()).thenAnswer((_) async => false);
  final theme = _Theme();
  when(() => theme.themeMode).thenReturn(AppThemeMode.light);
  final profile = MockProfileService();
  when(() => profile.getProfileBundle(forceRefresh: any(named: 'forceRefresh')))
      .thenAnswer((_) async => null);
  final files = MockFileStorageService();
  when(() => files.getAvatarUrl(any())).thenAnswer((_) async => null);

  registerFake<LocalizationService>(buildFakeLocalization());
  registerFake<PermissionService>(shell.permissions);
  registerFake<PlatformContext>(
      PlatformContext(initialPlatformId: 'p-test', initialPlatformCode: 'TST'));
  registerFake<TenantService>(tenants);
  registerFake<OrganizationService>(orgs);
  registerFake<AuthService>(auth);
  registerFake<ProfileService>(profile);
  registerFake<FileStorageService>(files);
  registerFake<ThemeService>(theme);
  registerFake<PersonalDashboardService>(dashboard);
  registerFake<ConsentService>(_Consent());
  registerFake<AnnouncementNotifier>(_Announcements());
  registerFake<MobileMenuService>(shell.menu);

  ScreenResolver.reset();
  ScreenResolver.addResolver((item) {
    final p = item.path ?? '';
    return p.startsWith('/t/') ? TestPage(p) : null;
  });
  return shell;
}

Future<void> tearDownMenuShell() async {
  ScreenResolver.reset();
  InAppRoute.resetConfig();
  RouteAccess.takeRefused();
  sessionCoarseRole.value = null;
  await sl.reset();
}

/// Pumps [home] on a narrow phone (360 x 800 dp).
Future<void> pumpPhone(
  WidgetTester tester,
  Widget home, {
  double textScale = 1.0,
}) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: home,
  ));
  await tester.pumpAndSettle();
}

final Finder drawerFinder = find.byType(Drawer);

/// A text inside the open drawer.
Finder inDrawer(String text) =>
    find.descendant(of: drawerFinder, matching: find.text(text));

Future<void> openDrawer(WidgetTester tester) async {
  final shell = find
      .byWidgetPredicate((w) => w is Scaffold && w.drawer != null)
      .evaluate()
      .single as StatefulElement;
  (shell.state as ScaffoldState).openDrawer();
  await tester.pumpAndSettle();
}

/// Taps [finder] after scrolling it into view.
Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}
