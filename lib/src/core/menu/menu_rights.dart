import '../permission/permission_service.dart';
import 'menu_item.dart';

/// Which rows of the menu a person sees: the rule of the web's sidebar, on the
/// menu TREE.
///
/// Web counterparts (platform repo): `menuRoleSetOf` (team-role-options.ts),
/// `isPermissionDecidedRow` + `filterByRolesRecursive` (ptb-menu.service.ts),
/// `filterItem` (menu.service.ts), `ADMIN_AREA_PATHS` +
/// `ADMIN_AREA_ROLE_ONLY_PATHS` (admin-area-paths.ts). Both sides are held to
/// one table of cases, `test/fixtures/menu-visibility-cases.json`.
class MenuRights {
  /// Coarse role of the person; null = not known (then: any signed-in user).
  final String? coarseRole;

  /// Permission codes of the person; null = not loaded. Then the rows that ask
  /// for a code stay hidden, the others are shown.
  final Set<String>? codes;

  const MenuRights({required this.coarseRole, required this.codes});

  /// Nothing missing? (else a refusal may be "not known" instead of "no")
  bool get isComplete => coarseRole != null && codes != null;

  /// The administration areas: a row here that asks for a code is decided by
  /// the code alone, not by the coarse role of the row or of its groups.
  static const List<String> permissionDecidedAreas = [
    '/admin',
    '/management',
    '/mail-system',
    '/hierarchy-health',
    '/crm/settings/inbound-mailboxes',
  ];

  /// Exact paths inside the areas whose page asks for no code on the web: the
  /// role keeps deciding their rows.
  static const List<String> permissionDecidedExcept = [
    '/admin',
    '/admin/contractors',
    '/admin/sites',
    '/management/cost-dashboard',
    '/admin/audit-logs',
  ];

  /// The role tiers: a manager is a user too, an administrator is all three.
  static List<String> roleSetOf(String? coarseRole) => switch (coarseRole) {
        CoarseRoles.admin => const [
            CoarseRoles.user,
            CoarseRoles.manager,
            CoarseRoles.admin,
          ],
        CoarseRoles.manager => const [CoarseRoles.user, CoarseRoles.manager],
        _ => const [CoarseRoles.user],
      };

  /// Is this row decided by its permission code alone?
  static bool isPermissionDecided(MenuItem item) {
    if (!item.hasPath || item.permission.isEmpty) return false;
    final path = plainPath(item.path!);
    return !permissionDecidedExcept.contains(path) &&
        permissionDecidedAreas
            .any((area) => path == area || path.startsWith('$area/'));
  }

  /// [path] without query, fragment and trailing slashes.
  static String plainPath(String path) =>
      path.split(RegExp('[?#]')).first.replaceFirst(RegExp(r'/+$'), '');

  /// The part of [tree] this person sees. [tree] is the whole menu: a refused
  /// group takes the rows below it along.
  List<MenuItem> filter(List<MenuItem> tree) =>
      _byCodes(_byRoles(tree, roleSetOf(coarseRole)));

  static List<MenuItem> _byRoles(List<MenuItem> items, List<String> roles,
      {bool aboveRefused = false}) {
    final out = <MenuItem>[];
    for (final item in items) {
      final refused = aboveRefused ||
          (item.roles.isNotEmpty && !item.roles.any(roles.contains));
      if (refused && !isPermissionDecided(item)) {
        // Only a group without an address of its own may stay, holding nothing
        // but rows that their code decides.
        if (item.hasPath) continue;
        final kept = _byRoles(item.children, roles, aboveRefused: true);
        if (kept.isNotEmpty) out.add(item.copyWith(children: kept));
        continue;
      }
      final children = _byRoles(item.children, roles, aboveRefused: refused);
      if (item.hasChildren && children.isEmpty && !item.hasPath) continue;
      out.add(item.copyWith(children: children));
    }
    return out;
  }

  List<MenuItem> _byCodes(List<MenuItem> items) {
    final held = codes ?? const <String>{};
    final out = <MenuItem>[];
    for (final item in items) {
      if (item.permission.isNotEmpty && !item.permission.any(held.contains)) {
        continue;
      }
      final children = _byCodes(item.children);
      if (item.hasChildren && children.isEmpty && !item.hasPath) continue;
      out.add(item.copyWith(children: children));
    }
    return out;
  }
}
