import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:protoolbag_pms/config/pms_screens.dart';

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
  '/dashboard',
  '/main',
  '/monitoring',
  '/globalmap',
  '/map',
  '/sites',
  '/site',
  '/supervisor',
  '/providers',
  '/alarms',
  '/alarm',
  '/logs',
  '/system/logs',
  '/kpi',
  '/controllers',
  '/variables',
  '/workflow/approvals',
  '/settings',
  '/entities/site',
];

const _hidden = <String>[
  '/fixflow/dispatch',
  '/catalog',
  '/fixflow/work-orders',
  '/fixflow/kb',
  '/projects/timesheet',
  '/projects/timesheet/team',
  '/projects/capacity',
  '/alarm-ml',
];

MenuItem _m(String p) => MenuItem(itemKey: p, title: p, path: p);

void main() {
  setUp(() {
    ScreenResolver.reset();
    if (sl.isRegistered<LocalizationService>()) sl.unregister<LocalizationService>();
    sl.registerSingleton<LocalizationService>(_FakeLocalization());
    ScreenResolver.addResolver(pmsResolve);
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
