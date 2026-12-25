import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

MenuItem _item(
  String key, {
  String? parent,
  String? path,
  List<MenuItem> children = const [],
}) =>
    MenuItem(
        itemKey: key,
        parentItemKey: parent,
        title: key,
        path: path,
        children: children);

/// `group/group/page` for every page, in order.
List<String> _pages(List<MenuItem> tree) => [
      for (final p in MenuWalk.pages(tree))
        [...p.groups, p.item].map((m) => m.itemKey).join(' > '),
    ];

void main() {
  setUp(() {
    ScreenResolver.reset();
    ScreenResolver.addResolver((item) =>
        (item.path ?? '').startsWith('/t/') ? const SizedBox() : null);
  });
  tearDown(ScreenResolver.reset);

  test('pages of every level, with their groups, in menu order', () {
    expect(
        _pages([
          _item('home', path: '/t/home'),
          _item('g1', children: [
            _item('g2', children: [
              _item('g3', children: [_item('deep', path: '/t/deep')]),
              _item('mid', path: '/t/mid'),
            ]),
            _item('both', path: '/t/both', children: [
              _item('kid', path: '/t/kid'),
            ]),
          ]),
        ]),
        [
          'home',
          'g1 > g2 > g3 > deep',
          'g1 > g2 > mid',
          'g1 > both',
          'g1 > both > kid',
        ]);
  });

  test('entries without a screen go, and the groups they leave empty', () {
    final tree = [
      _item('empty', children: [
        _item('sub', children: [_item('web', path: '/web')]),
      ]),
      _item('web-both', path: '/web', children: [
        _item('kid', path: '/t/kid'),
      ]),
      _item('own', path: '/t/own', children: [_item('web2', path: '/web')]),
    ];
    final drawn = MenuWalk.drawable(tree);
    expect(drawn.map((m) => m.itemKey), ['web-both', 'own']);
    expect(drawn.last.hasChildren, isFalse);
    // Its own address has no screen: a group, not a page.
    expect(_pages(tree), ['web-both > kid', 'own']);
  });

  test('a disabled group is one at every level, also by key alone', () {
    expect(
        _pages([
          _item('admin', children: [_item('admin/a', path: '/t/a')]),
          _item('g', children: [
            _item('g/admin', children: [_item('g/admin/b', path: '/t/b')]),
            _item('g/administer', path: '/t/c'),
          ]),
          // Moved up because the role filter took the rows above.
          _item('admin/people/users', parent: 'admin/people', path: '/t/d'),
          _item('entity/x', parent: 'admin', path: '/t/e'),
        ]),
        ['g > g/administer']);
  });

  group('pages the one administration tree took over (20261225130002)', () {
    // Their own key says where they come from: it did not change.
    final moved = _item('hr/departments',
        parent: 'admin/company', path: '/t/dep', children: [
      _item('hr/departments/plan', parent: 'hr/departments', path: '/t/plan'),
    ]);

    test('stay on the phone, below the names of the web', () {
      final tree = [
        _item('admin', path: '/t/admin', children: [
          _item('admin/company', parent: 'admin', path: '/t/comp', children: [
            moved,
            _item('admin/company/tax', parent: 'admin/company', path: '/t/tax'),
            _item('hr/web', parent: 'admin/company', path: '/web'),
          ]),
          _item('admin/log', parent: 'admin', children: [
            _item('admin/log/audit', parent: 'admin/log', path: '/t/audit'),
          ]),
          _item('entity/x', parent: 'admin', path: '/t/e'),
        ]),
      ];
      expect(_pages(tree), [
        'admin > admin/company > hr/departments',
        'admin > admin/company > hr/departments > hr/departments/plan',
      ]);
      // The console groups are names only: they open nothing.
      final drawn = MenuWalk.drawable(tree).single;
      expect(drawn.path, isNull);
      expect(drawn.children.single.path, isNull);
    });

    test('also when the role filter took the groups above', () {
      expect(_pages([moved, _item('admin/x/y', parent: 'admin/x', path: '/t/y')]),
          ['hr/departments', 'hr/departments > hr/departments/plan']);
    });

    test('a loop below the administration ends', () {
      final kids = <MenuItem>[];
      final loop = _item('admin', children: kids);
      kids.addAll([loop, moved]);
      expect(_pages([loop, moved]), [
        'admin > hr/departments',
        'admin > hr/departments > hr/departments/plan',
      ]);
    });
  });

  test('a loop and a double key end', () {
    final kids = <MenuItem>[];
    final loop = _item('loop', path: '/t/loop', children: kids);
    kids.addAll([
      _item('kid', path: '/t/kid', children: [loop]),
      loop
    ]);
    expect(
        _pages([loop, _item('kid', path: '/t/kid')]), ['loop', 'loop > kid']);
  });
}
