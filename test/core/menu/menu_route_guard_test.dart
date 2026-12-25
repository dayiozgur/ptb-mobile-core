import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import '../../helpers/supabase_fakes.dart';

class _MockCache extends Fake implements CacheManager {
  @override
  Future<T?> get<T>(String key) async => null;

  @override
  Future<void> set<T>(String key, T value,
      {Duration ttl = const Duration(hours: 1)}) async {}

  @override
  Future<void> delete(String key) async {}
}

MenuItem _m(String key, {String? parent, String? path, int sort = 0}) =>
    MenuItem(
        itemKey: key,
        parentItemKey: parent,
        title: key,
        path: path,
        sortOrder: sort);

Map<String, dynamic> _row(String key,
        {String? parent, String? path, int sort = 0}) =>
    {
      'item_key': key,
      'parent_item_key': parent,
      'title': key,
      'path': path,
      'sort_order': sort,
      'active': true,
    };

/// Paths the web lanes add on 2026-12-14 that the mobile app has no screen for.
const _newWebOnlyPaths = <String>[
  '/fixflow/dispatch',
  '/catalog',
  '/fixflow/work-orders',
  '/projects/timesheet',
  '/projects/timesheet/team',
  '/projects/capacity',
];

/// Shape of today's live menus, built from the paths the repo's own tests and
/// resolvers use (no live DB read). Each one is routable by core + the
/// FixFlow resolver, which is what the core package can register by itself.
const _coreRoutable = <String>[
  '/fixflow',
  '/fixflow/tickets',
  '/fixflow/my-tickets',
  '/fixflow/work-requests',
  '/fixflow/work-requests/new',
  '/fixflow/maintenance',
  '/fixflow/maintenance/plans',
  '/fixflow/kb', // a page since 2026-12-26
  '/fixflow/sla',
  '/fixflow/approvals',
  '/workflow/approvals',
  '/settings',
  '/organizations',
  '/report/pmp-overview',
  '/page/home',
  '/announcements',
  '/notifications',
  '/entities/ticket',
  '/fixflow/entities/asset',
  '/admin/user-management',
  '/admin/roles',
  '/admin/menu-builder',
  '/admin/integrations',
  '/admin/audit-log',
  '/admin/some-future-admin-page', // /admin* neutral fallback stays visible
  '/account/subscription',
  '/dashboard/personal',
];

void main() {
  setUp(() {
    ScreenResolver.reset();
    ScreenResolver.addResolver(fixflowResolve);
  });
  tearDown(ScreenResolver.reset);

  group('MenuRouteGuard.prune', () {
    bool only(Set<String> ok, String? p) => p != null && ok.contains(p);

    test('unroutable leaf hidden, routable kept, hidden paths reported', () {
      final r = MenuRouteGuard.prune([
        _m('a', path: '/a'),
        _m('b', path: '/b'),
      ], (p) => only({'/a'}, p));
      expect(r.tree.map((e) => e.itemKey), ['a']);
      expect(r.hiddenPaths, ['/b']);
    });

    test('group without path needs a visible child; empty group is hidden', () {
      final r = MenuRouteGuard.prune([
        _m('g'),
        _m('g/x', parent: 'g', path: '/x'),
        _m('h'),
        _m('h/y', parent: 'h', path: '/y'),
      ].let(_nest), (p) => only({'/x'}, p));
      expect(r.tree.map((e) => e.itemKey), ['g']);
      expect(r.tree.single.children.map((e) => e.itemKey), ['g/x']);
      expect(r.hiddenPaths, ['/y']);
    });

    test('routable parent stays when all children are hidden', () {
      final parent = _m('p', path: '/p').copyWith(children: [
        _m('p/c', parent: 'p', path: '/c'),
      ]);
      final r = MenuRouteGuard.prune([parent], (p) => p == '/p');
      expect(r.tree.single.itemKey, 'p');
      expect(r.tree.single.children, isEmpty);
    });

    test('unroutable parent with a routable child stays (child reachable)', () {
      final parent = _m('p', path: '/nope').copyWith(children: [
        _m('p/c', parent: 'p', path: '/c'),
      ]);
      final r = MenuRouteGuard.prune([parent], (p) => p == '/c');
      expect(r.tree.single.children.single.itemKey, 'p/c');
    });

    test('row with null / empty path and no children is hidden', () {
      final r = MenuRouteGuard.prune(
          [_m('x'), _m('y', path: '')], (_) => true);
      expect(r.tree, isEmpty);
      expect(r.hiddenPaths, isEmpty);
    });
  });

  group('guard with the core resolvers (ScreenResolver.hasScreen)', () {
    test('the new 2026-12-14 web-only paths are hidden', () {
      for (final p in _newWebOnlyPaths) {
        expect(ScreenResolver.hasScreen(p), isFalse, reason: p);
      }
    });

    test('nothing routable today is hidden (core fixture)', () {
      final items = [
        for (final p in _coreRoutable) _m(p, path: p),
      ];
      final r = MenuRouteGuard.prune(items, ScreenResolver.hasScreen);
      expect(r.hiddenPaths, isEmpty,
          reason: 'routable paths must never be hidden: ${r.hiddenPaths}');
      expect(r.tree.length, items.length);
    });

    test('ppm-work group with only timesheet/capacity children disappears', () {
      final tree = _nest([
        _m('ppm-work', path: null),
        _m('ppm-work/ppm-timesheet',
            parent: 'ppm-work', path: '/projects/timesheet'),
        _m('ppm-work/ppm-timesheet-team',
            parent: 'ppm-work', path: '/projects/timesheet/team'),
        _m('ppm-work/ppm-capacity',
            parent: 'ppm-work', path: '/projects/capacity'),
      ]);
      final r = MenuRouteGuard.prune(tree, ScreenResolver.hasScreen);
      expect(r.tree, isEmpty);
      expect(r.hiddenPaths, hasLength(3));
    });

    test('a domain resolver that learns a path makes the row appear', () {
      ScreenResolver.addResolver(
          (i) => i.path == '/catalog' ? const SizedBox() : null);
      expect(ScreenResolver.hasScreen('/catalog'), isTrue);
      final r = MenuRouteGuard.prune(
          [_m('c', path: '/catalog')], ScreenResolver.hasScreen);
      expect(r.tree, hasLength(1));
    });
  });

  group('MobileMenuService.loadMenu applies the guard', () {
    test('default guard = ScreenResolver; new rows hidden, live rows kept',
        () async {
      final h = SupabaseHarness();
      h.stubFrom('entity_type_configs', result: <Map<String, dynamic>>[]);
      h.stubFrom('platform_menu_items', result: [
        _row('tickets', path: '/fixflow/tickets', sort: 1),
        _row('dispatch', path: '/fixflow/dispatch', sort: 2),
        _row('catalog', path: '/catalog', sort: 3),
        _row('work-orders', path: '/fixflow/work-orders', sort: 4),
        _row('kb', path: '/fixflow/kb', sort: 5),
        _row('ppm-work', sort: 6),
        _row('ppm-work/ppm-timesheet',
            parent: 'ppm-work', path: '/projects/timesheet'),
        _row('ppm-work/ppm-timesheet-team',
            parent: 'ppm-work', path: '/projects/timesheet/team'),
        _row('ppm-work/ppm-capacity',
            parent: 'ppm-work', path: '/projects/capacity'),
      ]);
      final svc =
          MobileMenuService(supabase: h.client, cacheManager: _MockCache());
      final emitted = <List<MenuItem>>[];
      final sub = svc.menuStream.listen(emitted.add);
      final tree =
          await svc.loadMenu(platformId: 'p', coarseRole: 'ROLE_USER');
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();

      expect(tree.map((e) => e.itemKey), ['tickets', 'kb']);
      expect(emitted.single.map((e) => e.itemKey), ['tickets', 'kb'],
          reason: 'the stream carries the guarded tree too');
    });

    test('an empty guarded tree stays empty (fail safe, no unguarded fallback)',
        () async {
      final h = SupabaseHarness();
      h.stubFrom('entity_type_configs', result: <Map<String, dynamic>>[]);
      h.stubFrom('platform_menu_items',
          result: [_row('only', path: '/fixflow/dispatch')]);
      final svc =
          MobileMenuService(supabase: h.client, cacheManager: _MockCache());
      expect(await svc.loadMenu(platformId: 'p', coarseRole: null), isEmpty);
    });
  });
}

/// Build the parent/children tree from a flat list (test helper).
List<MenuItem> _nest(List<MenuItem> flat) {
  final roots = <MenuItem>[];
  for (final it in flat) {
    if (it.parentItemKey == null) {
      roots.add(it);
    }
  }
  return [
    for (final r in roots)
      r.copyWith(
          children: flat.where((c) => c.parentItemKey == r.itemKey).toList()),
  ];
}

extension _Let<T> on T {
  R let<R>(R Function(T) f) => f(this);
}
