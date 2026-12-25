import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:protoolbag_core/src/presentation/dyn_widgets/dashboard_hr_widgets.dart';

import '../../helpers/menu_shell_harness.dart';
import '../../helpers/widget_test_helpers.dart';

class _Search extends Mock implements SearchService {}

/// The phone shows what this person may open, and opens nothing else: the
/// drawer, the modules page, My Space, links, pushes, search and tiles.
///
/// Real services on made-up rows; four people: administrator, manager, user,
/// and a user who holds a role of the tenant's own that gives `iot.view`.
final _rows = [
  menuRow('home', path: '/t/home', title: 'Home'),
  menuRow('work', title: 'Work', roles: ['ROLE_USER', 'ROLE_ADMIN'], sort: 1),
  menuRow('work/deals',
      parent: 'work', path: '/t/deals', title: 'Deals', permission: ['crm.view']),
  menuRow('work/live',
      parent: 'work',
      path: '/t/live',
      title: 'Live values',
      permission: ['iot.view'],
      sort: 1),
  menuRow('setup', title: 'Setup', roles: ['ROLE_ADMIN', 'ROLE_MANAGER'], sort: 2),
  menuRow('setup/sites', parent: 'setup', path: '/t/sites', title: 'Sites'),
  menuRow('office', title: 'Office', roles: ['ROLE_ADMIN'], sort: 3),
  menuRow('office/plain', parent: 'office', path: '/t/plain', title: 'Plain'),
  menuRow('office/payroll',
      parent: 'office',
      path: '/admin/payroll',
      title: 'Payroll',
      permission: ['hr.payroll.view'],
      sort: 1),
];
const _titles = {
  'Home': '/t/home',
  'Deals': '/t/deals',
  'Live values': '/t/live',
  'Sites': '/t/sites',
  'Plain': '/t/plain',
  'Payroll': '/admin/payroll',
};

const _people = <String, (String, Set<String>, Set<String>)>{
  'administrator': (
    'ROLE_ADMIN',
    {'crm.view', 'iot.view'},
    {'Home', 'Deals', 'Live values', 'Sites', 'Plain'}
  ),
  'manager': (
    'ROLE_MANAGER',
    {'crm.view', 'hr.payroll.view'},
    {'Home', 'Deals', 'Sites', 'Payroll'}
  ),
  'user': ('ROLE_USER', {'crm.view'}, {'Home', 'Deals'}),
  'user with a role of the tenant (iot.view)': (
    'ROLE_USER',
    {'iot.view'},
    {'Home', 'Live values'}
  ),
};

void main() {
  tearDown(tearDownMenuShell);

  final noAccess = find.byType(NoAccessScreen);
  final navigator = GlobalKey<NavigatorState>();

  Future<void> pumpApp(WidgetTester tester, Widget home) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester
        .pumpWidget(MaterialApp(navigatorKey: navigator, home: home));
    await tester.pumpAndSettle();
  }

  Future<void> unfold(WidgetTester tester) async {
    for (final group in ['Work', 'Setup', 'Office']) {
      if (inDrawer(group).evaluate().isNotEmpty) {
        await tapVisible(tester, inDrawer(group));
      }
    }
  }

  Set<String> shownIn(Finder Function(String) find) =>
      {for (final t in _titles.keys) if (find(t).evaluate().isNotEmpty) t};

  MenuShell start(
      {String role = 'ROLE_USER',
      Set<String> codes = const {'crm.view'},
      List<Map<String, dynamic>>? rows}) {
    final shell = setUpMenuShell(rows ?? _rows, role: role, codes: codes);
    ScreenResolver.addResolver((item) => item.path == '/admin/payroll'
        ? const TestPage('/admin/payroll')
        : null);
    return shell;
  }

  group('four people', () {
    for (final MapEntry(key: who, value: (role, codes, sees))
        in _people.entries) {
      testWidgets('$who: drawer, modules page and My Space', (tester) async {
        start(role: role, codes: codes);
        await pumpApp(tester, const MainShellScreen());
        expect(sessionCoarseRole.value, role);
        await openDrawer(tester);
        await unfold(tester);
        expect(shownIn(inDrawer), sees);
        navigator.currentState!.pop();
        await tester.pumpAndSettle();

        await pumpApp(tester, const ModulesScreen(key: ValueKey('modules')));
        expect(shownIn(find.text), sees);
        await pumpApp(tester, const MySpaceScreen(key: ValueKey('space')));
        expect(shownIn(find.text), sees);
      });

      testWidgets('$who: a link and a push open the same pages', (tester) async {
        start(role: role, codes: codes);
        await pumpApp(tester, const MainShellScreen());
        for (final MapEntry(key: title, value: path) in _titles.entries) {
          for (final address in [path, '$path/42', '$path?from=push']) {
            expect(InAppRoute.open(address, navigatorKey: navigator), isTrue);
            await tester.pumpAndSettle();
            expect(noAccess, sees.contains(title) ? findsNothing : findsOneWidget,
                reason: address);
            navigator.currentState!.pop();
            await tester.pumpAndSettle();
          }
          expect(RouteAccess.canAccess(role, path), sees.contains(title),
              reason: path);
        }
      });
    }

    testWidgets('a customer has the portal only', (tester) async {
      start(role: 'ROLE_CUSTOMER', codes: {});
      await pumpApp(tester, const MainShellScreen());
      InAppRoute.open('/t/home', navigatorKey: navigator);
      await tester.pumpAndSettle();
      expect(noAccess, findsOneWidget);
      expect(RouteAccess.allows('/portal/tickets'), isTrue);
      expect(RouteAccess.canAccess('ROLE_CUSTOMER', '/t/home'), isFalse);
    });
  });

  group('addresses', () {
    testWidgets('without a row: administration for the administrator only',
        (tester) async {
      start();
      await pumpApp(tester, const MainShellScreen());
      for (final (location, open) in [
        ('/admin/other', false),
        ('/Admin/Other', false),
        ('/system/logs', false),
        ('/administration', true),
        ('/t/unlisted', true),
        ('/settings', true),
        ('/main', true),
      ]) {
        expect(RouteAccess.allows(location), open, reason: location);
        expect(RouteAccess.canAccess('ROLE_USER', location), open,
            reason: location);
      }
      start(role: 'ROLE_ADMIN');
      await sl<MobileMenuService>().loadActive();
      expect(RouteAccess.canAccess('ROLE_ADMIN', '/admin/other'), isTrue);
    });

    testWidgets('a row for everybody inside an administration prefix is open',
        (tester) async {
      start(rows: [menuRow('bugs', path: '/system/bug-reports')]);
      await sl<MobileMenuService>().loadActive();
      expect(RouteAccess.canAccess('ROLE_USER', '/system/bug-reports'), isTrue);
      expect(RouteAccess.canAccess('ROLE_USER', '/system/other'), isFalse);
    });

    testWidgets("one's own reports, below a refused row", (tester) async {
      start(rows: [
        menuRow('reports', path: '/report', permission: ['reports.view']),
      ]);
      await sl<MobileMenuService>().loadActive();
      expect(RouteAccess.allows('/report/monthly'), isFalse);
      expect(RouteAccess.allows('/report/my/new'), isTrue);
      expect(RouteAccess.allows('/report/mystery'), isFalse);
    });

    testWidgets('a link to a page of the web only', (tester) async {
      start();
      await pumpApp(tester, const MainShellScreen());
      InAppRoute.openWebOnly('/t/sites', navigatorKey: navigator);
      await tester.pumpAndSettle();
      expect(noAccess, findsOneWidget);
      navigator.currentState!.pop();
      InAppRoute.openWebOnly('/t/deals', navigatorKey: navigator);
      await tester.pumpAndSettle();
      expect(find.byType(ComingSoonScreen), findsOneWidget);
    });

    testWidgets('a tile of the dashboard', (tester) async {
      start();
      for (final (route, open) in [('/t/deals', true), ('/t/sites', false)]) {
        await pumpApp(
            tester,
            Scaffold(
                key: ValueKey(route),
                body: LinkCardTile(
                    descriptor: DashboardWidgetDescriptor(
                        id: 'w-1',
                        type: 'link_card',
                        title: 'Tile',
                        config: {
                      'route': route,
                      'description': 'Open it',
                    }))));
        await tester.tap(find.text('Open it'));
        await tester.pumpAndSettle();
        expect(find.text('page $route'), open ? findsOneWidget : findsNothing);
        expect(noAccess, open ? findsNothing : findsOneWidget);
        navigator.currentState!.pop();
        await tester.pumpAndSettle();
      }
    });
  });

  group('the router', () {
    GoRouter router(String start) => GoRouter(
          initialLocation: start,
          refreshListenable: sessionCoarseRole,
          // As in the six apps.
          redirect: (context, state) {
            final role = sessionCoarseRole.value;
            return RouteAccess.canAccess(role, state.matchedLocation)
                ? null
                : RouteAccess.deniedRedirect(role);
          },
          routes: [
            GoRoute(path: '/main', builder: (_, __) => const MainShellScreen()),
            for (final path in ['/t/:page', '/t/:page/:id'])
              GoRoute(path: path, builder: (_, s) => TestPage(s.uri.path)),
          ],
        );

    Future<GoRouter> pumpRouter(WidgetTester tester, String start) async {
      final r = router(start);
      addTearDown(r.dispose);
      await tester.pumpWidget(MaterialApp.router(routerConfig: r));
      await tester.pumpAndSettle();
      return r;
    }

    testWidgets('a refused address: home with "no access" on top, once',
        (tester) async {
      start();
      final r = await pumpRouter(tester, '/main');
      r.go('/t/sites/1');
      await tester.pumpAndSettle();
      expect(noAccess, findsOneWidget);
      await tester.tap(find.descendant(
          of: noAccess, matching: find.byIcon(Icons.arrow_back_ios)));
      await tester.pumpAndSettle();
      expect(noAccess, findsNothing);
      expect(find.byType(MainShellScreen), findsOneWidget);
      r.go('/t/deals/1');
      await tester.pumpAndSettle();
      expect(find.text('page /t/deals/1'), findsOneWidget);
    });

    testWidgets('a cold start from a refused link, before the role is known',
        (tester) async {
      start();
      await pumpRouter(tester, '/t/sites/1');
      expect(find.text('page /t/sites/1'), findsNothing);
      expect(noAccess, findsOneWidget);
    });

    testWidgets('the same when the role is known and the menu is not',
        (tester) async {
      start();
      sessionCoarseRole.value = 'ROLE_USER';
      await pumpRouter(tester, '/t/sites/1');
      expect(find.text('page /t/sites/1'), findsNothing);
      expect(noAccess, findsOneWidget);
    });

    testWidgets('a cold start without network asks once and stays',
        (tester) async {
      final shell = start()..goOffline();
      await pumpRouter(tester, '/t/deals/1');
      expect(find.text('page /t/deals/1'), findsOneWidget);
      verify(() => shell.server.client.from('platform_menu_items')).called(1);
    });

    testWidgets('a cold start from an open link stays there', (tester) async {
      start();
      await pumpRouter(tester, '/t/deals/1');
      expect(find.text('page /t/deals/1'), findsOneWidget);
    });

    testWidgets('a right taken away refuses the address from then on', (tester) async {
      final shell = start();
      final r = await pumpRouter(tester, '/main');
      r.push('/t/deals/1');
      await tester.pumpAndSettle();
      expect(find.text('page /t/deals/1'), findsOneWidget);
      shell.serve(codes: {});
      await sl<MobileMenuService>().loadActive(forceRefresh: true);
      await tester.pumpAndSettle();
      expect(RouteAccess.canAccess('ROLE_USER', '/t/deals/1'), isFalse);
      r.go('/t/deals/1');
      await tester.pumpAndSettle();
      expect(find.text('page /t/deals/1'), findsNothing);
      expect(noAccess, findsOneWidget);
    });
  });

  group('not known yet', () {
    testWidgets('a push before the menu is read waits for the answer',
        (tester) async {
      start();
      await pumpApp(tester, const Scaffold());
      for (final (path, open) in [('/t/deals', true), ('/t/sites', false)]) {
        final shell = sl<MobileMenuService>();
        InAppRoute.open(path, navigatorKey: navigator);
        await tester.pumpAndSettle();
        expect(shell.access, isNotNull);
        expect(find.text('page $path'), open ? findsOneWidget : findsNothing);
        expect(noAccess, open ? findsNothing : findsOneWidget);
        navigator.currentState!.pop();
        await tester.pumpAndSettle();
        await sl.reset();
        start();
      }
    });

    testWidgets('a page that is open stays when the right goes', (tester) async {
      final shell = start();
      await pumpApp(tester, const Scaffold());
      InAppRoute.open('/t/deals', navigatorKey: navigator);
      await tester.pumpAndSettle();
      expect(find.text('page /t/deals'), findsOneWidget);
      shell.serve(codes: {});
      await sl<MobileMenuService>().loadActive(forceRefresh: true);
      expect(RouteAccess.allows('/t/deals'), isFalse);
      // Built again under the user's hands, as a theme or a rotation does.
      tester.element(find.byType(RouteGate)).markNeedsBuild();
      await tester.pumpAndSettle();
      expect(find.text('page /t/deals'), findsOneWidget);
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      InAppRoute.open('/t/deals', navigatorKey: navigator);
      await tester.pumpAndSettle();
      expect(noAccess, findsOneWidget);
    });

    testWidgets('without network: could not load, then retry', (tester) async {
      final shell = start()..goOffline();
      await pumpApp(tester, const Scaffold());
      InAppRoute.open('/t/deals', navigatorKey: navigator);
      await tester.pumpAndSettle();
      expect(find.byType(AppLoadFailedView), findsOneWidget);
      expect(find.text('page /t/deals'), findsNothing);
      shell.serve(
          rows: _rows, entities: const [], role: 'ROLE_USER', codes: {'crm.view'});
      await tester.tap(find.descendant(
          of: find.byType(AppLoadFailedView),
          matching: find.byWidgetPredicate((w) => w is AppButton)));
      await tester.pumpAndSettle();
      expect(find.text('page /t/deals'), findsOneWidget);
    });

    testWidgets('codes not loaded: coded rows hidden, their links "not known"',
        (tester) async {
      start(role: 'ROLE_ADMIN')
          .goOffline(['rbac_user_roles', 'rbac_role_permissions']);
      await pumpApp(tester, const MainShellScreen());
      await openDrawer(tester);
      await unfold(tester);
      expect(shownIn(inDrawer), {'Home', 'Sites', 'Plain'});
      expect(RouteAccess.allows('/t/deals'), isNull);
      expect(RouteAccess.canAccess('ROLE_ADMIN', '/t/deals'), isFalse);
      expect(RouteAccess.allows('/t/plain'), isTrue);
    });
  });

  group('renewed', () {
    testWidgets('by pull-to-refresh, on every screen at once', (tester) async {
      final shell = start();
      await pumpApp(tester, const MainShellScreen());
      shell.serve(role: 'ROLE_MANAGER', codes: {'iot.view'});
      navigator.currentState!.push(
          MaterialPageRoute<void>(builder: (_) => const ModulesScreen()));
      await tester.pumpAndSettle();
      expect(shownIn(find.text), {'Home', 'Deals'});
      await tester.fling(
          find.byType(SingleChildScrollView).last, const Offset(0, 400), 1000);
      await tester.pumpAndSettle();
      expect(shownIn(find.text), {'Home', 'Live values', 'Sites'});
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      await openDrawer(tester);
      await unfold(tester);
      expect(shownIn(inDrawer), {'Home', 'Live values', 'Sites'});
    });

    testWidgets('read by somebody else, the open modules page follows',
        (tester) async {
      final shell = start();
      await pumpApp(tester, const ModulesScreen());
      expect(shownIn(find.text), {'Home', 'Deals'});
      shell.serve(role: 'ROLE_MANAGER', codes: {'iot.view'});
      await sl<MobileMenuService>().loadActive(forceRefresh: true);
      await tester.pumpAndSettle();
      expect(shownIn(find.text), {'Home', 'Live values', 'Sites'});
    });

    for (final (what, change) in <(String, void Function(MenuShell))>[
      ('tenant', (s) => s.switchTenant('tenant-b')),
      ('organisation', (s) => s.switchOrganization('org-2')),
    ]) {
      testWidgets('with the $what', (tester) async {
        final shell = start();
        await pumpApp(tester, const MainShellScreen());
        shell.serve(role: 'ROLE_USER', codes: {'iot.view'});
        change(shell);
        await tester.pumpAndSettle();
        await openDrawer(tester);
        await unfold(tester);
        expect(shownIn(inDrawer), {'Home', 'Live values'});
      });
    }

    testWidgets('one load for the shell, its tabs and the modules page',
        (tester) async {
      final shell = start();
      await pumpApp(tester, const MainShellScreen());
      verify(() => shell.server.client.from('platform_menu_items')).called(1);
      verify(() => shell.server.client.from('rbac_user_roles')).called(1);
    });
  });

  group('without network', () {
    final entity = {
      'id': 'type-1',
      'code': 'secret_a',
      'name': 'Type of tenant A',
      'show_in_menu': true,
      'active': true,
      'menu_order': 1,
      'tenant_id': 'tenant-a',
    };

    testWidgets('the last known rows and codes, days later', (tester) async {
      final shell = start();
      await sl<MobileMenuService>().loadActive();
      shell
        ..goOffline()
        ..now = shell.now.add(const Duration(days: 2));
      await pumpApp(tester, const MainShellScreen());
      await openDrawer(tester);
      await unfold(tester);
      expect(shownIn(inDrawer), {'Home', 'Deals'});
    });

    testWidgets('another tenant never shows the rows of the old one',
        (tester) async {
      final shell = start(role: 'ROLE_ADMIN', codes: {'crm.view', 'iot.view'})
        ..serve(entities: [entity]);
      await pumpApp(tester, const MainShellScreen());
      await openDrawer(tester);
      await unfold(tester);
      expect(shownIn(inDrawer),
          {'Home', 'Deals', 'Live values', 'Sites', 'Plain'});
      await tester.scrollUntilVisible(inDrawer('Type of tenant A'), 100,
          scrollable: find
              .descendant(of: drawerFinder, matching: find.byType(Scrollable))
              .first);
      navigator.currentState!.pop();
      await tester.pumpAndSettle();

      shell
        ..goOffline()
        ..switchTenant('tenant-b');
      await tester.pumpAndSettle();
      await openDrawer(tester);
      await unfold(tester);
      // Rows for everybody only: neither role nor codes are known here.
      expect(shownIn(inDrawer), {'Home'});
      expect(inDrawer('Type of tenant A'), findsNothing);
      expect(RouteAccess.allows('/t/deals'), isNull);

      // Back in the old tenant: what was known there.
      shell.switchTenant('tenant-a', organization: 'org-1');
      await tester.pumpAndSettle();
      expect(RouteAccess.allows('/t/deals'), isTrue);
    });

    testWidgets('the old rows are gone while the new tenant is still loading',
        (tester) async {
      final shell = start();
      await pumpApp(tester, const MainShellScreen());
      final seen = <List<MenuItem>>[];
      addTearDown(shell.menu.menuStream.listen(seen.add).cancel);
      shell.switchTenant('tenant-b');
      expect(shell.menu.access, isNull);
      await tester.pumpAndSettle();
      expect(seen.first, isEmpty);
      expect(seen.last, isNotEmpty);
    });

    testWidgets('an answer that comes after the change of tenant is not used',
        (tester) async {
      final shell = start();
      final load = shell.menu.loadActive();
      shell.serve(codes: {'iot.view'});
      shell.tenantId = 'tenant-b';
      final tree = await load;
      expect(MenuWalk.pages(tree).map((p) => p.item.title),
          ['Home', 'Live values']);
      expect(shell.menu.access!.allows('/t/deals'), isFalse);
    });
  });

  testWidgets('search: a hit of a type the menu refuses', (tester) async {
    start(rows: [
      ..._rows,
      menuRow('lead', path: '/crm/entities/lead', roles: ['ROLE_ADMIN']),
    ]);
    final search = _Search();
    when(() => search.globalSearch(any()))
        .thenAnswer((_) async => [
              GlobalSearchHit.fromJson(const {
                'source': 'form',
                'id': 'f-1',
                'title': 'Hit',
                'entity_type': 'lead',
              }),
            ]);
    registerFake<SearchService>(search);
    await pumpApp(tester, const GlobalSearchScreen());
    await tester.enterText(find.byType(TextField), 'hit');
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hit'));
    await tester.pumpAndSettle();
    expect(noAccess, findsOneWidget);
  });
}
