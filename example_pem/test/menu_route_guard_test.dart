import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:protoolbag_pem/config/pem_screens.dart';
import 'helpers/fake_pem.dart';

/// Menu route guard (2026-12-14) over the routes this app registers: nothing
/// the app can route is hidden, and the web-only rows added on 2026-12-14
/// (dispatch / catalog / work-orders / kb / timesheet / capacity) are.
/// Paths are taken from the app's own resolver + live-menu tests (no DB read).

const _routable = <String>[
  '/admin/energy',
  '/admin/energy/dashboard',
  '/admin/energy/cockpit',
  '/admin/energy/benchmarking',
  '/admin/energy/consumption',
  '/admin/energy/alarms',
  '/admin/energy/anomalies',
  '/admin/energy/load-profile',
  '/admin/energy/meters',
  '/admin/energy/reports',
  '/settings',
];

const _hidden = <String>[
  '/fixflow/dispatch',
  '/catalog',
  '/projects/timesheet',
  '/projects/capacity',
  '/admin/energy/tariffs',
  '/admin/energy/setup',
];

MenuItem _m(String p) => MenuItem(itemKey: p, title: p, path: p);

void main() {
  setUp(() {
    ScreenResolver.reset();
    registerFakeLocalization();
    ScreenResolver.addResolver(pemResolve);
    ScreenResolver.hideOnMobile(kPemWebOnlyPaths);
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
