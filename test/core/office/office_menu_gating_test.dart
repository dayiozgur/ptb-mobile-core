import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../helpers/supabase_fakes.dart';

class _NoCache extends Fake implements CacheManager {
  @override
  Future<T?> get<T>(String key) async => null;

  @override
  Future<void> set<T>(String key, T value,
      {Duration ttl = const Duration(hours: 1)}) async {}

  @override
  Future<void> delete(String key) async {}
}

Map<String, dynamic> _row(String key, {String? parent, String? path, int sort = 0}) => {
      'item_key': key,
      'parent_item_key': parent,
      'title': key,
      'path': path,
      'sort_order': sort,
      'active': true,
    };

/// "Ofis onayları" is shown ONLY when the server says the tenant has
/// Protoolbag Ofis (`fn_office_switches().enabled`): entitled → entry visible;
/// not entitled / switched off / error / no answer → hidden. Test data only.
void main() {
  const fn = OfficeAccessService.fnSwitches;

  group('OfficeAccessService (fn_office_switches)', () {
    late int asked;
    late Object? Function() answer;
    late DateTime now;
    late String scope;
    late OfficeAccessService svc;

    setUp(() {
      asked = 0;
      answer = () => {'enabled': true, 'agents_enabled': false};
      now = DateTime.utc(2026, 12, 2, 9);
      scope = 'tenant-x.person-x';
      svc = OfficeAccessService(
        fetchSwitches: () async {
          asked++;
          return answer();
        },
        scope: () => scope,
        clock: () => now,
        timeout: const Duration(milliseconds: 50),
      );
    });

    test('enabled = true → open', () async {
      expect(await svc.isOpen(), isTrue);
    });

    test('switched off or not entitled (enabled = false) → closed', () async {
      answer = () => {
            'enabled': false,
            'agents_enabled': true,
            'tenant_agents_enabled': true,
          };
      expect(await svc.isOpen(), isFalse);
    });

    test('only an explicit true opens', () async {
      for (final a in <Object?>[
        null,
        const <String, dynamic>{},
        {'enabled': 'true'},
        {'enabled': 1},
        true,
        [true],
      ]) {
        answer = () => a;
        expect(await svc.isOpen(forceRefresh: true), isFalse, reason: '$a');
      }
    });

    test('the server refuses (office_disabled / no permission) → closed',
        () async {
      answer = () => throw const PostgrestException(
          message: 'office_disabled', code: '55000');
      expect(await svc.isOpen(), isFalse);
      answer = () => throw const PostgrestException(
          message: 'permission denied for function', code: '42501');
      expect(await svc.isOpen(), isFalse);
      answer = () => throw const PostgrestException(
          message: 'Could not find the function', code: 'PGRST202');
      expect(await svc.isOpen(), isFalse);
    });

    test('no connection → closed, and the next question asks again', () async {
      answer = () => throw Exception('socket closed');
      expect(await svc.isOpen(), isFalse);
      expect(asked, 1);

      answer = () => {'enabled': true};
      expect(await svc.isOpen(), isTrue);
      expect(asked, 2);
    });

    test('no answer in time → closed', () async {
      final never = Completer<Object?>();
      final slow = OfficeAccessService(
        fetchSwitches: () => never.future,
        scope: () => scope,
        timeout: const Duration(milliseconds: 20),
      );
      expect(await slow.isOpen(), isFalse);
    });

    test('an answer is kept for the cache time, per tenant + person',
        () async {
      expect(await svc.isOpen(), isTrue);
      expect(await svc.isOpen(), isTrue);
      expect(asked, 1);

      // The tenant loses the product: the kept answer ends with its time …
      answer = () => {'enabled': false};
      now = now.add(const Duration(minutes: 4));
      expect(await svc.isOpen(), isTrue);
      now = now.add(const Duration(minutes: 2));
      expect(await svc.isOpen(), isFalse);
      expect(asked, 2);

      // … a forced refresh asks at once …
      answer = () => {'enabled': true};
      expect(await svc.isOpen(), isFalse);
      expect(await svc.isOpen(forceRefresh: true), isTrue);
      expect(asked, 3);

      // … and another person / tenant never gets this one's answer.
      answer = () => {'enabled': false};
      scope = 'tenant-y.person-y';
      expect(await svc.isOpen(), isFalse);
      expect(asked, 4);

      svc.reset();
      await svc.isOpen();
      expect(asked, 5);
    });

    test('questions asked at the same moment share one call', () async {
      final gate = Completer<Object?>();
      var calls = 0;
      final shared = OfficeAccessService(
        fetchSwitches: () {
          calls++;
          return gate.future;
        },
        scope: () => scope,
      );
      final a = shared.isOpen();
      final b = shared.isOpen();
      gate.complete({'enabled': true});
      expect(await a, isTrue);
      expect(await b, isTrue);
      expect(calls, 1);
    });

    test('over the app client: one fn_office_switches call', () async {
      final h = SupabaseHarness();
      h.stubRpc(fn, result: {'enabled': true});
      final real = OfficeAccessService.supabase(h.client);
      expect(await real.isOpen(), isTrue);
      verify(() => h.client.rpc<dynamic>(fn)).called(1);

      h.stubRpc(fn,
          error: const PostgrestException(
              message: 'office_disabled', code: '55000'));
      expect(await real.isOpen(forceRefresh: true), isFalse);
    });
  });

  group('menu entry (MobileMenuService + MenuExtras)', () {
    late SupabaseHarness h;
    late MobileMenuService menu;
    late bool Function() open;

    List<String> paths(List<MenuItem> tree) => [
          for (final t in tree) ...[
            if (t.path != null) t.path!,
            ...t.children.map((c) => c.path).whereType<String>(),
          ],
        ];

    void stubMenu(List<Map<String, dynamic>> rows) {
      h.stubFrom('platform_menu_items', result: rows);
      h.stubFrom('entity_type_configs', result: <Map<String, dynamic>>[]);
    }

    Future<List<MenuItem>> load({String? role = CoarseRoles.user}) =>
        menu.loadMenu(platformId: 'platform-x', coarseRole: role);

    setUp(() {
      h = SupabaseHarness();
      menu = MobileMenuService(
        supabase: h.client,
        cacheManager: _NoCache(),
        // this test is about the Ofis entry, not about which screens an app
        // registers (route guard has its own test) — every path is routable.
        canRoute: (_) => true,
      );
      open = () => true;
      OfficeServices.override(
        access: OfficeAccessService(
          fetchSwitches: () async => {'enabled': open()},
          scope: () => 'tenant-x.person-x',
          ttl: Duration.zero,
        ),
      );
      MenuExtras.reset();
      MenuExtras.addProvider(officeMenuExtras);
      stubMenu([
        _row('alarms', path: '/alarms', sort: 1),
        _row('group', sort: 2),
        _row('sites', parent: 'group', path: '/sites', sort: 1),
      ]);
    });

    tearDown(() {
      MenuExtras.reset();
      OfficeServices.reset();
    });

    test('entitled → the entry is there, last, with its own text key',
        () async {
      final tree = await load();
      expect(paths(tree), ['/alarms', '/sites', '/office/approvals']);
      final entry = tree.last;
      expect(entry.itemKey, kOfficeApprovalsMenuItem.itemKey);
      expect(entry.title, 'office.mobile.nav_approvals');
      expect(entry.isTopLevel, isTrue);
      expect(entry.disabled, isFalse);
    });

    test('not entitled → hidden; the DB menu is untouched', () async {
      open = () => false;
      expect(paths(await load()), ['/alarms', '/sites']);
    });

    test('the server refuses or cannot be reached → hidden', () async {
      open = () => throw const PostgrestException(
          message: 'office_disabled', code: '55000');
      expect(paths(await load()), ['/alarms', '/sites']);

      open = () => throw Exception('socket closed');
      expect(paths(await load()), ['/alarms', '/sites']);
    });

    test('the entry follows the server from one load to the next', () async {
      expect(paths(await load()), contains('/office/approvals'));
      open = () => false;
      expect(paths(await load()), isNot(contains('/office/approvals')));
      open = () => true;
      expect(paths(await load()), contains('/office/approvals'));
    });

    test('staff only: a customer or an unknown role never sees it', () async {
      expect(paths(await load(role: CoarseRoles.admin)),
          contains('/office/approvals'));
      expect(paths(await load(role: CoarseRoles.manager)),
          contains('/office/approvals'));
      expect(paths(await load(role: CoarseRoles.customer)),
          isNot(contains('/office/approvals')));
      expect(paths(await load(role: null)),
          isNot(contains('/office/approvals')));
    });

    test('a DB menu that already has the page is not given a second entry',
        () async {
      stubMenu([
        _row('office-approvals', path: '/office/approvals/', sort: 1),
      ]);
      final tree = await load();
      expect(tree, hasLength(1));
      expect(tree.single.itemKey, 'office-approvals');
    });

    test('a provider that throws or never answers cannot break the menu',
        () async {
      MenuExtras.reset();
      MenuExtras.addProvider(({required platformId, required forceRefresh}) =>
          throw StateError('boom'));
      expect(paths(await load()), ['/alarms', '/sites']);

      final never = Completer<List<MenuItem>>();
      MenuExtras.reset();
      MenuExtras.addProvider(
          ({required platformId, required forceRefresh}) => never.future);
      expect(
        await MenuExtras.collect(
            platformId: 'platform-x',
            within: const Duration(milliseconds: 20)),
        isEmpty,
      );
    });

    test('no provider registered → exactly the DB menu', () async {
      MenuExtras.reset();
      expect(paths(await load()), ['/alarms', '/sites']);
    });
  });

  group('registerOfficeScreens', () {
    tearDown(() {
      MenuExtras.reset();
      OfficeServices.reset();
    });

    test('binds the screen and the gated entry (idempotent)', () async {
      MenuExtras.reset();
      var asked = 0;
      OfficeServices.override(
        access: OfficeAccessService(
          fetchSwitches: () async {
            asked++;
            return {'enabled': true};
          },
          scope: () => 'tenant-x.person-x',
          ttl: Duration.zero,
        ),
      );
      registerOfficeScreens();
      registerOfficeScreens();
      // The registration is once per process; the provider is added again
      // here because another test may have cleared the registry.
      MenuExtras.addProvider(officeMenuExtras);
      MenuExtras.addProvider(officeMenuExtras);

      expect(ScreenResolver.hasScreen(kOfficeApprovalsPath), isTrue);
      expect(
        ScreenResolver.resolve(
            const MenuItem(itemKey: 'k', title: 't', path: kOfficeApprovalsPath)),
        isA<OfficeApprovalsInboxScreen>(),
      );
      final extras = await MenuExtras.collect(platformId: 'platform-x');
      expect(extras, [kOfficeApprovalsMenuItem]);
      expect(asked, 1);
    });
  });
}
