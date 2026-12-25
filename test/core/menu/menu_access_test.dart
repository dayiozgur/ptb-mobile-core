import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

/// The menu's answer for an address (deep link, push, search, tile).
MenuItem _row(String key, String? path,
        {List<String> roles = const [],
        List<String> codes = const [],
        List<MenuItem> children = const []}) =>
    MenuItem(
        itemKey: key,
        title: key,
        path: path,
        roles: roles,
        permission: codes,
        children: children);

MenuAccess _access(List<MenuItem> all,
    {String? role = 'ROLE_USER', Set<String>? codes = const {'crm.view'}}) {
  final rights = MenuRights(coarseRole: role, codes: codes);
  return MenuAccess(rights: rights, all: all, shown: rights.filter(all));
}

void main() {
  const admin = ['ROLE_ADMIN'];
  final access = _access([
    _row('deals', '/crm/deals', codes: ['crm.view']),
    _row('deals-admin', '/crm/deals/settings', roles: admin),
    _row('group', null, children: [
      _row('group/costs', '/costs?tab=1', codes: ['costs.view']),
    ]),
    _row('shut', null, roles: admin, children: [
      _row('shut/open', '/below-a-refused-group'),
    ]),
    _row('twice-a', '/twice', roles: admin),
    _row('twice-b', '/twice'),
    _row('lead', '/crm/entities/lead', roles: admin),
    _row('deal-a', '/crm/entities/deal'),
    _row('deal-b', '/entities/deal', roles: admin),
    _row('note', '/notes?type=note', roles: admin),
  ]);

  final cases = <(String, bool?)>[
    // a row, however the address is written
    ('/crm/deals', true),
    ('/CRM/Deals/', true),
    ('/crm/deals?view=mine#top', true),
    ('/costs', false),
    ('/costs?tab=2', false),
    // the page of one record: the nearest row above
    ('/crm/deals/42', true),
    ('/crm/deals/settings/42', false),
    ('/costs/42/edit', false),
    ('/crm/dealsettings', null),
    ('/crm', null),
    // a refused group takes its rows along
    ('/below-a-refused-group', false),
    // two rows with one address: one shown row is enough
    ('/twice', true),
    // an entity list, under each of its addresses
    ('/crm/entities/lead', false),
    ('/entities/lead', false),
    ('/entities/lead/42', false),
    ('/entities/Lead', false),
    ('/entities/deal', true),
    ('/entities/deal/create', true),
    ('/entities/unlisted', null),
    // `?type=` refuses, it never opens a refused address
    ('/list?type=lead', false),
    ('/list?type=deal', null),
    ('/costs?type=deal', false),
    ('/crm/deals?type=lead', true),
    ('/entities/note', false),
  ];
  for (final (location, answer) in cases) {
    test('$location -> $answer', () {
      expect(access.allows(location), answer);
    });
  }

  test('a group that is left without rows goes, a page stays', () {
    final tree = [
      _row('by-role', null, children: [_row('by-role/a', '/a', roles: admin)]),
      _row('by-code', null, children: [
        _row('by-code/b', '/b', codes: ['costs.view']),
      ]),
      _row('page', '/page', children: [_row('page/c', '/c', roles: admin)]),
    ];
    for (final codes in [const <String>{}, null]) {
      final left =
          MenuRights(coarseRole: 'ROLE_USER', codes: codes).filter(tree);
      expect(left.map((i) => i.itemKey), ['page']);
      expect(left.single.children, isEmpty);
    }
    // Refused by its role only: the group goes with the first rule already.
    expect(
        const MenuRights(coarseRole: 'ROLE_USER', codes: {'costs.view'})
            .filter(tree)
            .map((i) => i.itemKey),
        ['by-code', 'page']);
  });
}
