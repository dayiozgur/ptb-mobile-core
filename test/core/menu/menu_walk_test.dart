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
