import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import '../../helpers/supabase_fakes.dart';

class _MockCache extends Mock implements CacheManager {
  @override
  Future<T?> get<T>(String key) async => null;
  @override
  Future<void> set<T>(String key, T value, {Duration? ttl}) async {}
}

Map<String, dynamic> _row(
  String key, {
  String? parent,
  String? path,
  bool active = true,
}) =>
    {
      'item_key': key,
      'parent_item_key': parent,
      'title': key,
      'path': path,
      'active': active,
    };

void main() {
  test('inactive parent hides the subtree; a true orphan stays', () {
    final out = MobileMenuService.visibleRows([
      _row('off', active: false),
      _row('off/child', parent: 'off'),
      _row('off/child/grand', parent: 'off/child'),
      _row('on'),
      _row('on/child', parent: 'on'),
      _row('on/dead', parent: 'on', active: false),
      _row('orphan', parent: 'missing'),
    ]);
    expect(out.map((r) => r['item_key']), ['on', 'on/child', 'orphan']);
  });

  test('loadMenu: hidden group stays hidden, entity items do not revive it',
      () async {
    final h = SupabaseHarness();
    h.stubFrom('platform_menu_items', result: [
      _row('home', path: '/a'),
      _row('grp', active: false),
      _row('grp/child', parent: 'grp', path: '/b'),
      _row('ent', path: '/entities/seeded', active: false),
    ]);
    h.stubFrom('entity_type_configs', result: <Map<String, dynamic>>[
      {'id': 'seeded', 'code': 'seeded', 'name': 'Seeded'},
      {'id': 'under', 'code': 'under', 'name': 'Under', 'menu_parent': 'grp'},
      {'id': 'free', 'code': 'free', 'name': 'Free'},
    ]);
    final service = MobileMenuService(
      supabase: h.client,
      cacheManager: _MockCache(),
      canRoute: (_) => true,
    );
    final tree =
        await service.loadMenu(platformId: 'p', coarseRole: 'ROLE_USER');
    expect(tree.map((m) => m.itemKey), ['home', 'entity/free']);
    final eqs = h.queryByTable['platform_menu_items']!.calls
        .where((c) => c.memberName == #eq)
        .map((c) => c.positionalArguments);
    expect(eqs, contains(equals(['app_code', ''])));
    expect(eqs, isNot(contains(equals(['active', true]))));
  });
}
