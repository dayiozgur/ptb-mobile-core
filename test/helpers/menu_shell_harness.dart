import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import 'supabase_fakes.dart';
import 'widget_test_helpers.dart';

/// Runs the REAL app shell (drawer, modules page, My Space) on made-up
/// `platform_menu_items` rows: rows -> [MobileMenuService] -> tree -> screen.
/// No network and no waiting for the clock.

class _Permission extends Mock implements PermissionService {}

class _Tenants extends Mock implements TenantService {}

class _Orgs extends Mock implements OrganizationService {}

class _Dashboard extends Mock implements PersonalDashboardService {}

class _Consent extends Mock implements ConsentService {}

class _Announcements extends Mock implements AnnouncementNotifier {}

class _Theme extends Mock implements ThemeService {}

class _Cache extends Mock implements CacheManager {
  _Cache(this.cached);

  /// What the device kept from an earlier start (cache key prefix -> rows).
  final Map<String, List<Map<String, dynamic>>> cached;

  @override
  Future<T?> get<T>(String key) async {
    for (final e in cached.entries) {
      if (key.startsWith(e.key)) return e.value as T;
    }
    return null;
  }

  @override
  Future<void> set<T>(String key, T value, {Duration? ttl}) async {}
}

/// One `platform_menu_items` row. The title is what the screen shows (the
/// fake translation echoes the key).
Map<String, dynamic> menuRow(
  String key, {
  String? parent,
  String? path,
  String? title,
  List<String>? roles,
  bool disabled = false,
  int sort = 0,
}) =>
    {
      'item_key': key,
      'parent_item_key': parent,
      'title': title ?? key,
      'path': path,
      'roles': roles,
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

/// Registers the fakes. [rows] = the live table, [cached] = the rows kept on
/// the device (then the table is not asked).
void setUpMenuShell(
  List<Map<String, dynamic>> rows, {
  List<Map<String, dynamic>>? cached,
  String role = 'ROLE_ADMIN',
}) {
  final h = SupabaseHarness();
  h.stubFrom('platform_menu_items', result: rows);
  h.stubFrom('entity_type_configs', result: <Map<String, dynamic>>[]);

  final permission = _Permission();
  when(() => permission.getCoarseRole()).thenAnswer((_) async => role);
  final tenants = _Tenants();
  when(() => tenants.tenantStream).thenAnswer((_) => const Stream.empty());
  final orgs = _Orgs();
  when(() => orgs.organizationStream).thenAnswer((_) => const Stream.empty());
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
  registerFake<PermissionService>(permission);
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
  registerFake<MobileMenuService>(MobileMenuService(
    supabase: h.client,
    cacheManager: _Cache({if (cached != null) 'menu_flat_': cached}),
  ));

  ScreenResolver.reset();
  ScreenResolver.addResolver((item) {
    final p = item.path ?? '';
    return p.startsWith('/t/') ? TestPage(p) : null;
  });
}

Future<void> tearDownMenuShell() async {
  ScreenResolver.reset();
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
