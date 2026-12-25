import '../../presentation/shell/screen_resolver.dart';
import 'menu_item.dart';

/// A page of the menu and the groups it sits in, outermost first (empty for a
/// top-level page).
class MenuPage {
  final MenuItem item;
  final List<MenuItem> groups;

  const MenuPage(this.item, this.groups);
}

/// The one walk over the menu tree, at any depth. The drawer draws
/// [drawable]; the modules page and My Space list [pages].
class MenuWalk {
  MenuWalk._();

  /// Groups the phone does not show (id = last part of `item_key`). `admin` =
  /// "Yönetim": console work (page / report / workflow designers, roles,
  /// integrations, audit), done on the web.
  static const Set<String> _mobileDisabledGroups = {'admin'};

  /// Is [item] a disabled group, or a row below one, at any level?
  ///
  /// `item_key` is a path (`admin/admin-roles`). The keys are asked, not only
  /// the place in the tree: a row whose group row is missing in the table sits
  /// at the top level.
  static bool isMobileDisabled(MenuItem item) =>
      (_isDisabledKey(item.itemKey) || _isDisabledKey(item.parentItemKey)) &&
      !_isTakenOver(item);

  static bool _isDisabledKey(String? key) =>
      key != null && key.split('/').any(_mobileDisabledGroups.contains);

  /// A page of another group that now hangs in a group of the one
  /// administration tree (`admin/admin-content`, 20261225130002): staff,
  /// departments, organisation chart. Its key did not change, so the phone
  /// goes on showing it, with the server before the move and after it.
  static bool _isTakenOver(MenuItem item) =>
      !_isDisabledKey(item.itemKey) &&
      _isDisabledKey(item.parentItemKey) &&
      item.parentItemKey!.contains('/');

  /// Does [item] itself open a screen of this app?
  static bool isPage(MenuItem item) => ScreenResolver.hasScreen(item.path);

  /// [items] without the disabled groups and without entries that lead to no
  /// screen: a group stays only while a page is left below it. A key is taken
  /// once, so a double row or a loop ends here. Of a disabled group only the
  /// name stays, and only above a page it took over.
  static List<MenuItem> drawable(List<MenuItem> items) =>
      _drawable(items, <String>{}, disabled: false);

  static List<MenuItem> _drawable(List<MenuItem> items, Set<String> seen,
      {required bool disabled}) {
    final out = <MenuItem>[];
    for (final item in items) {
      final off = disabled ? !_isTakenOver(item) : isMobileDisabled(item);
      if (!seen.add(off ? 'off ${item.itemKey}' : item.itemKey)) continue;
      final children = _drawable(item.children, seen, disabled: off);
      if (off) {
        if (children.isNotEmpty) out.add(item.asHeading(children));
      } else if (children.isNotEmpty || isPage(item)) {
        out.add(item.copyWith(children: children));
      }
    }
    return out;
  }

  /// Every page of [items] in menu order. An entry with an address and
  /// children is a page itself and a group of the pages below it.
  static List<MenuPage> pages(List<MenuItem> items) {
    final out = <MenuPage>[];
    void walk(List<MenuItem> level, List<MenuItem> groups) {
      for (final item in level) {
        if (isPage(item)) out.add(MenuPage(item, groups));
        walk(item.children, [...groups, item]);
      }
    }

    walk(drawable(items), const []);
    return out;
  }
}
