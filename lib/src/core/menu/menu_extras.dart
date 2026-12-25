import 'dart:async';

import '../permission/permission_service.dart';
import '../utils/logger.dart';
import 'menu_item.dart';
import 'menu_rights.dart';

/// Answers the menu entries a module adds on top of the active platform's DB
/// menu (`platform_menu_items`) — entries that belong to ANOTHER product and
/// are shown only when the server says the tenant has it. An empty list =
/// nothing to add.
typedef MenuExtraProvider = Future<List<MenuItem>> Function({
  required String platformId,
  required bool forceRefresh,
});

/// Registry of [MenuExtraProvider]s (same idea as `ScreenResolver.addResolver`:
/// the neutral core knows no product; a module registers itself).
///
/// `MobileMenuService.loadMenu` asks every provider and appends what they
/// answer as top-level items — after the role filter and never twice (an item
/// whose key or path is already in the menu is dropped). A provider can never
/// break or hold up the menu: an error or an answer later than [timeout]
/// counts as "nothing to add".
class MenuExtras {
  MenuExtras._();

  static final List<MenuExtraProvider> _providers = [];

  /// How long the menu waits for the providers.
  static const Duration timeout = Duration(seconds: 5);

  /// Registers a provider (registering the same function twice is a no-op).
  static void addProvider(MenuExtraProvider provider) {
    if (!_providers.contains(provider)) _providers.add(provider);
  }

  /// Removes every provider (tests).
  static void reset() => _providers.clear();

  static bool get isEmpty => _providers.isEmpty;

  /// What all providers add for [platformId]. Never throws.
  static Future<List<MenuItem>> collect({
    required String platformId,
    bool forceRefresh = false,
    Duration? within,
  }) async {
    if (_providers.isEmpty) return const [];
    final out = <MenuItem>[];
    final answers = await Future.wait(
      List.of(_providers).map((p) async {
        try {
          return await p(platformId: platformId, forceRefresh: forceRefresh)
              .timeout(within ?? timeout);
        } catch (e) {
          Logger.warning('Menu extra provider failed (entry stays hidden)', e);
          return const <MenuItem>[];
        }
      }),
    );
    for (final items in answers) {
      out.addAll(items);
    }
    return out;
  }

  /// The [extras] this person may see: the rule of the menu ([MenuRights]),
  /// and staff only: there a customer (portal) account and a role that is not
  /// known count as a user, here they get nothing.
  static List<MenuItem> allowed(List<MenuItem> extras, MenuRights rights) =>
      _staff.contains(rights.coarseRole) ? rights.filter(extras) : const [];

  static const _staff = [
    CoarseRoles.admin,
    CoarseRoles.manager,
    CoarseRoles.user,
  ];

  /// [tree] + the [extras], without duplicates (same key, or the same path
  /// anywhere in the tree).
  static List<MenuItem> merge(
    List<MenuItem> tree,
    List<MenuItem> extras,
  ) {
    if (extras.isEmpty) return tree;
    final keys = <String>{};
    final paths = <String>{};
    void walk(List<MenuItem> items) {
      for (final it in items) {
        keys.add(it.itemKey);
        final p = _normalize(it.path);
        if (p.isNotEmpty) paths.add(p);
        walk(it.children);
      }
    }

    walk(tree);
    final added = <MenuItem>[];
    for (final e in extras) {
      final p = _normalize(e.path);
      if (keys.contains(e.itemKey) || (p.isNotEmpty && paths.contains(p))) {
        continue;
      }
      keys.add(e.itemKey);
      if (p.isNotEmpty) paths.add(p);
      added.add(e);
    }
    return added.isEmpty ? tree : [...tree, ...added];
  }

  static String _normalize(String? path) => (path ?? '')
      .split('?')
      .first
      .toLowerCase()
      .replaceAll(RegExp(r'/+$'), '');
}
