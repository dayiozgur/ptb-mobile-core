import 'menu_item.dart';

/// Outcome of [MenuRouteGuard.prune].
class MenuRouteGuardResult {
  /// The tree with every unroutable branch removed.
  final List<MenuItem> tree;

  /// Paths of the rows that were hidden because the app cannot route them
  /// (one entry per hidden row; rows without a path are not listed).
  final List<String> hiddenPaths;

  const MenuRouteGuardResult(this.tree, this.hiddenPaths);
}

/// Route guard of the mobile menu.
///
/// `platform_menu_items` is shared with the web app, so the web can add rows
/// the app has no screen for. A row is shown only when the app can route its
/// path (`canRoute`, in the app: `ScreenResolver.hasScreen` = the registered
/// product resolvers + the neutral core screens, minus `hideOnMobile`).
///
/// Rules (fail safe):
///  * a row with a path the app cannot route is hidden together with nothing
///    else of its own — its routable children stay (parents are kept while
///    they have at least one visible child);
///  * a row without a path is a pure group: shown only with a visible child;
///  * a row that is routable itself stays even when all its children are hidden.
class MenuRouteGuard {
  MenuRouteGuard._();

  static MenuRouteGuardResult prune(
    List<MenuItem> items,
    bool Function(String? path) canRoute,
  ) {
    final hidden = <String>[];
    final tree = _prune(items, canRoute, hidden);
    return MenuRouteGuardResult(tree, hidden);
  }

  static List<MenuItem> _prune(
    List<MenuItem> items,
    bool Function(String? path) canRoute,
    List<String> hidden,
  ) {
    final out = <MenuItem>[];
    for (final it in items) {
      final kids = _prune(it.children, canRoute, hidden);
      final ownScreen = it.hasPath && canRoute(it.path);
      if (ownScreen || kids.isNotEmpty) {
        out.add(it.copyWith(children: kids));
      } else if (it.hasPath) {
        hidden.add(it.path!);
      }
    }
    return out;
  }
}
