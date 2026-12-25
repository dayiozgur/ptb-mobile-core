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
  /// the place in the tree: when the role filter takes the group row itself,
  /// `MobileMenuService` moves its rows to the top level.
  static bool isMobileDisabled(MenuItem item) => [
        ...item.itemKey.split('/'),
        ...?item.parentItemKey?.split('/'),
      ].any(_mobileDisabledGroups.contains);

  /// Does [item] itself open a screen of this app?
  static bool isPage(MenuItem item) => ScreenResolver.hasScreen(item.path);

  /// [items] without the disabled groups and without entries that lead to no
  /// screen: a group stays only while a page is left below it. A key is taken
  /// once, so a double row or a loop ends here.
  static List<MenuItem> drawable(List<MenuItem> items) =>
      _drawable(items, <String>{});

  static List<MenuItem> _drawable(List<MenuItem> items, Set<String> seen) {
    final out = <MenuItem>[];
    for (final item in items) {
      if (isMobileDisabled(item) || !seen.add(item.itemKey)) continue;
      final children = _drawable(item.children, seen);
      if (children.isNotEmpty || isPage(item)) {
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
