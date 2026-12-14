import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:protoolbag_crm/config/crm_screens.dart';

/// Menu route guard (2026-12-14) over the routes this app registers: nothing
/// the app can route is hidden, and the web-only rows added on 2026-12-14
/// (dispatch / catalog / work-orders / kb / timesheet / capacity) are.
/// Paths are taken from the app's own resolver + live-menu tests (no DB read).

class _FakeLocalization implements LocalizationService {
  @override
  String translate(String key, {Map<String, dynamic>? params}) => key;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

const _routable = <String>[
  '/crm/contacts',
  '/contacts',
  '/crm/my-work',
  '/crm/tasks',
  '/crm/dashboard',
  '/crm/calendar',
  '/crm/agenda',
  '/crm/forecast',
  '/crm/duplicates',
  '/crm/pipeline',
  '/crm/leads',
  '/crm/companies',
  '/crm/companies/7d3c1b52-2f4e-4c55-9a51-0d6c9a1f2e10',
  '/crm/web-leads',
  '/crm/sequences',
  '/workflow/approvals',
  '/entities/deal',
  '/settings',
];

const _hidden = <String>[
  '/catalog',
  '/crm/mailbox',
  '/crm/catalog',
];

MenuItem _m(String p) => MenuItem(itemKey: p, title: p, path: p);

void main() {
  setUp(() {
    ScreenResolver.reset();
    if (sl.isRegistered<LocalizationService>()) sl.unregister<LocalizationService>();
    sl.registerSingleton<LocalizationService>(_FakeLocalization());
    ScreenResolver.addResolver(crmResolve);
  });
  tearDown(ScreenResolver.reset);

  test('guard hides nothing this app can route', () {
    final r = MenuRouteGuard.prune(
        [for (final p in _routable) _m(p)], ScreenResolver.hasScreen);
    expect(r.hiddenPaths, isEmpty, reason: '${r.hiddenPaths}');
    expect(r.tree.length, _routable.length);
  });

  test('guard hides the paths this app has no screen for', () {
    final r = MenuRouteGuard.prune(
        [for (final p in _hidden) _m(p)], ScreenResolver.hasScreen);
    expect(r.tree, isEmpty);
    expect(r.hiddenPaths, _hidden);
  });
}
