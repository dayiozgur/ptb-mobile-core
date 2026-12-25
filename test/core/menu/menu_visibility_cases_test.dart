import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import '../../helpers/sha256.dart';
import '../../helpers/supabase_fakes.dart';

/// The menu rule of the web, as a table of cases (rows + person -> what this
/// person sees), run through the phone's own menu service.
///
/// `test/fixtures/menu-visibility-cases.json` is a byte copy of
/// `libs/core/services/src/menu/menu-visibility-cases.json` in the platform
/// repo, written there by `menu-visibility-cases.spec.ts` with the real web
/// code. Never edit it here. The web rule changed? Copy the new file, put its
/// checksum below AND into that spec, and make this test green again by
/// changing `MenuRights`.
const _checksum =
    '8fac94afd3d302f5596a2dc7b61572ee76312ba83b58718b69e374e74fc60a00';

class _NoCache extends Mock implements CacheManager {
  @override
  Future<T?> get<T>(String key) async => null;
  @override
  Future<void> set<T>(String key, T value, {Duration? ttl}) async {}
}

List<String> _places(List<MenuItem> items, [String above = '']) => [
      for (final item in items) ...[
        '$above${item.itemKey.split('/').last}',
        ..._places(item.children, '$above${item.itemKey.split('/').last} > '),
      ],
    ];

void main() {
  final bytes =
      File('test/fixtures/menu-visibility-cases.json').readAsBytesSync();
  final table = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
  final menus = table['menus'] as Map<String, dynamic>;
  final cases = (table['cases'] as List).cast<Map<String, dynamic>>();

  tearDown(sl.reset);

  test('the copy is the file the platform repo wrote', () {
    // The helper itself, on the two examples of the standard.
    expect(sha256Hex(utf8.encode('abc')),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
    expect(
        sha256Hex(utf8.encode(
            'abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq')),
        '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1');
    expect(sha256Hex(bytes), _checksum);
    expect(cases, hasLength(102));
  });

  test('the lists and the role tiers are those of the web', () {
    expect(MenuRights.permissionDecidedAreas, table['permissionDecidedAreas']);
    expect(
        MenuRights.permissionDecidedExcept, table['permissionDecidedExcept']);
    (table['roleSets'] as Map<String, dynamic>).forEach((role, set) {
      expect(MenuRights.roleSetOf(role.isEmpty ? null : role), set,
          reason: role);
    });
  });

  group('the same rows for the same person:', () {
    for (final c in cases) {
      test(c['name'], () async {
        final rows = <Map<String, dynamic>>[
          for (final Map<String, dynamic> row in menus[c['menu']] as List)
            {'title': row['item_key'], 'active': true, ...row},
        ];
        final h = SupabaseHarness();
        h.stubFrom('platform_menu_items', result: rows);
        h.stubFrom('entity_type_configs', result: <Map<String, dynamic>>[]);
        final codes = (c['codes'] as List?)?.cast<String>().toSet();
        final menu = await MobileMenuService(
          supabase: h.client,
          cacheManager: _NoCache(),
          canRoute: (_) => true,
        ).loadMenu(platformId: 'p-1', coarseRole: c['role'], codes: codes);
        expect(_places(menu), c['shown']);

        // An address gets the answer of its row (one shown row is enough).
        final all = [
          for (final row in MobileMenuService.visibleRows(rows))
            MenuItem.fromJson(row),
        ];
        final access = MenuAccess(
            rights: MenuRights(coarseRole: c['role'], codes: codes),
            all: all,
            shown: menu);
        Iterable<MenuItem> flat(List<MenuItem> items) => items
            .expand((item) => [item, ...flat(item.children)]);
        final open = {
          for (final item in flat(menu))
            if (item.hasPath) MenuRights.plainPath(item.path!),
        };
        for (final item in all.where((item) => item.hasPath)) {
          final path = MenuRights.plainPath(item.path!);
          expect(access.allows(item.path!), open.contains(path), reason: path);
        }
      });
    }
  });
}
