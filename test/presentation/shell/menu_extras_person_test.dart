// ignore_for_file: depend_on_referenced_packages
import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import '../../helpers/menu_shell_harness.dart';

/// The entry a module adds ("Ofis onayları") in the menu of the signed-in
/// person ([MobileMenuService.loadActive]): who sees it, what its address
/// answers, what a change of tenant does to it, and how long a server that
/// says nothing may hold the menu.
///
/// The real menu, rights and Ofis services on made-up rows. No real clock:
/// waiting is simulated.
const _path = kOfficeApprovalsPath;

void main() {
  late MenuShell shell;

  /// Tenants with Protoolbag Ofis; the question itself can be replaced.
  late Set<String> withOffice;
  late Future<Object?> Function() switches;

  setUp(() {
    withOffice = {'tenant-a'};
    switches = () async => {'enabled': withOffice.contains(shell.tenantId)};
    OfficeServices.override(
      access: OfficeAccessService(
        fetchSwitches: () => switches(),
        scope: () => shell.tenantId ?? '-',
      ),
    );
    MenuExtras.reset();
    MenuExtras.addProvider(officeMenuExtras);
  });

  tearDown(() async {
    MenuExtras.reset();
    OfficeServices.reset();
    await tearDownMenuShell();
  });

  MenuShell start({String role = 'ROLE_USER', Set<String> codes = const {}}) {
    shell = setUpMenuShell(
      [
        menuRow('home', path: '/t/home'),
        menuRow('deals', path: '/t/deals', sort: 1),
      ],
      role: role,
      codes: codes,
    );
    ScreenResolver.addResolver((item) => switch (item.path) {
          _path || '/modules/ledger' => TestPage(item.path!),
          _ => null,
        });
    return shell;
  }

  Future<List<String?>> paths({bool forceRefresh = false}) async => [
        for (final item
            in await shell.menu.loadActive(forceRefresh: forceRefresh))
          item.path,
      ];

  group('who sees it, in the menu and at the address', () {
    for (final role in ['ROLE_ADMIN', 'ROLE_MANAGER', 'ROLE_USER']) {
      test('$role: entry and address', () async {
        start(role: role);
        expect(await paths(), ['/t/home', '/t/deals', _path]);
        expect(RouteAccess.allows(_path), isTrue);
        expect(RouteAccess.canAccess(role, _path), isTrue);
      });
    }

    test('a customer: neither', () async {
      start(role: 'ROLE_CUSTOMER');
      expect(await paths(), isNot(contains(_path)));
      expect(RouteAccess.allows(_path), isFalse);
      expect(RouteAccess.canAccess('ROLE_CUSTOMER', _path), isFalse);
    });

    test('a role that is not known: no entry, and the address waits', () async {
      start();
      shell.server.stubRpc('fn_my_coarse_role', result: null);
      expect(await paths(), ['/t/home', '/t/deals']);
      expect(RouteAccess.allows(_path), isNull,
          reason: 'not known is not a yes and not a no');
      expect(RouteAccess.canAccess(null, _path), isTrue,
          reason: 'the router waits for the role, as for every address');
      expect(RouteAccess.canAccess('ROLE_USER', _path), isFalse);
    });

    test('an entry with a permission code asks the person for the code',
        () async {
      MenuExtras.addProvider(({required platformId, required forceRefresh}) =>
          Future.value(const [
            MenuItem(
              itemKey: 'module-ledger',
              title: 'Ledger',
              path: '/modules/ledger',
              permission: ['ledger.view'],
            ),
          ]));
      start(role: 'ROLE_ADMIN', codes: {'crm.view'});
      expect(await paths(), isNot(contains('/modules/ledger')));
      expect(RouteAccess.allows('/modules/ledger'), isFalse);

      shell.serve(codes: {'ledger.view'});
      expect(await paths(forceRefresh: true), contains('/modules/ledger'));
      expect(RouteAccess.allows('/modules/ledger'), isTrue);
    });

    test(
        'a tenant without Ofis: no entry; the address is not about rights, the '
        'page itself says that the product is off', () async {
      withOffice = {};
      start();
      expect(await paths(), ['/t/home', '/t/deals']);
      expect(RouteAccess.allows(_path), isTrue);
    });
  });

  group('the entry belongs to the tenant', () {
    test('it is gone at the switch and does not come back with the new menu',
        () async {
      start();
      final published = <List<String?>>[];
      final sub = shell.menu.menuStream
          .listen((tree) => published.add([for (final i in tree) i.path]));
      expect(await paths(), contains(_path));

      shell.switchTenant('tenant-b');
      expect(shell.menu.access, isNull,
          reason: 'the answers of the previous tenant are not used');
      expect(RouteAccess.allows(_path), isNull);
      expect(await paths(), ['/t/home', '/t/deals']);
      await pumpEventQueue();
      expect(published, [
        ['/t/home', '/t/deals', _path],
        <String?>[],
        ['/t/home', '/t/deals'],
      ]);

      shell.switchTenant('tenant-a');
      expect(await paths(), contains(_path));
      await sub.cancel();
    });

    test('an answer for the previous tenant that comes late is not used',
        () async {
      start();
      final late = Completer<Object?>();
      final answers = {'tenant-a': late.future};
      switches = () =>
          answers[shell.tenantId] ?? Future.value(const {'enabled': false});
      final first = shell.menu.loadActive();
      await pumpEventQueue();

      shell.switchTenant('tenant-b');
      final second = shell.menu.loadActive();
      await pumpEventQueue(); // tenant-b has asked its own question by now
      late.complete(const {'enabled': true});
      for (final tree in [await first, await second]) {
        expect([for (final i in tree) i.path], ['/t/home', '/t/deals']);
      }
      expect(await paths(), ['/t/home', '/t/deals']);
    });
  });

  group('a server that says nothing', () {
    /// Simulated time until the menu of a fresh start is there.
    (Duration, List<String?>) wait(FakeAsync async) {
      final began = async.elapsed;
      Duration? done;
      List<String?>? got;
      paths().then((p) {
        got = p;
        done = async.elapsed - began;
      });
      for (var i = 0; i < 120 && done == null; i++) {
        async.elapse(const Duration(milliseconds: 250));
      }
      return (done!, got!);
    }

    test('the Ofis question ends with its own limit', () {
      fakeAsync((async) {
        switches = () => Completer<Object?>().future;
        start();
        final (waited, menu) = wait(async);
        expect(waited, OfficeServices.access.timeout);
        expect(menu, ['/t/home', '/t/deals']);
        expect(RouteAccess.allows('/t/deals'), isTrue);
      });
    });

    test('any other module: the menu waits for its limit and no longer', () {
      fakeAsync((async) {
        MenuExtras.addProvider(({required platformId, required forceRefresh}) =>
            Completer<List<MenuItem>>().future);
        start();
        final (waited, menu) = wait(async);
        expect(waited, MenuExtras.timeout);
        expect(menu, ['/t/home', '/t/deals', _path],
            reason: 'the module that did answer is there');
      });
    });
  });

  testWidgets('a link to the page: open for staff, "no access" for a customer',
      (tester) async {
    for (final (role, page) in [
      ('ROLE_USER', find.text('page $_path')),
      ('ROLE_CUSTOMER', find.byType(NoAccessScreen)),
    ]) {
      start(role: role);
      await pumpPhone(
        tester,
        KeyedSubtree(
          key: ValueKey(role),
          child: RouteGate.guard(_path, () => const TestPage(_path)),
        ),
      );
      expect(page, findsOneWidget, reason: role);
      await tearDownMenuShell();
    }
    start();
  });
}
