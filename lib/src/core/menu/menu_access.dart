import 'menu_item.dart';
import 'menu_rights.dart';

/// The menu's answer for an address: may this person open it? Built from the
/// whole menu and the part of it that [MenuRights] leaves, so a link, a push,
/// a search result and the menu itself never disagree.
class MenuAccess {
  final MenuRights rights;

  /// Address / entity type of every row -> is a row with it shown?
  final Map<String, bool> _byPath = {};
  final Map<String, bool> _byEntity = {};

  /// [all] = the whole menu tree, [shown] = what [rights] leaves of it.
  MenuAccess(
      {required this.rights,
      required List<MenuItem> all,
      required List<MenuItem> shown}) {
    final shownKeys = {for (final item in _flat(shown)) item.itemKey};
    for (final item in _flat(all)) {
      if (!item.hasPath) continue;
      final isShown = shownKeys.contains(item.itemKey);
      void add(Map<String, bool> map, String key) =>
          map[key] = isShown || (map[key] ?? false);
      final path = _address(item.path!);
      if (path.isNotEmpty) add(_byPath, path);
      final entity = entityCodeOf(item.path);
      if (entity != null) add(_byEntity, entity.toLowerCase());
    }
  }

  /// true = shown, false = refused, null = no row of the menu has this
  /// address.
  ///
  /// The page of one record (`/crm/deals/<id>`) belongs to the nearest row
  /// above it. The list of an entity type is one screen under several
  /// addresses (`/crm/entities/deal`, `/entities/deal`): one shown row opens it
  /// under each of them. A `?type=` can refuse an address, never open one.
  bool? allows(String location) {
    var path = _address(location);
    if (_byPath[path] == true) return true;
    final list = _byEntity[entityCodeOf(location)?.toLowerCase()];
    if (list != null && path.contains(_entities)) return list;
    while (path.isNotEmpty) {
      final answer = _byPath[path];
      if (answer != null) return answer;
      final cut = path.lastIndexOf('/');
      path = cut < 0 ? '' : path.substring(0, cut);
    }
    return list == false ? false : null;
  }

  static const String _entities = '/entities/';

  /// Lower case: the screens of the app are found without regard to case.
  static String _address(String path) =>
      MenuRights.plainPath(path).toLowerCase();

  static Iterable<MenuItem> _flat(List<MenuItem> items) sync* {
    for (final item in items) {
      yield item;
      yield* _flat(item.children);
    }
  }

  /// Entity type of an address (`.../entities/<type>` or `?type=<type>`), read
  /// as the screen resolver does; null when it has none.
  static String? entityCodeOf(String? path) {
    if (path == null || path.isEmpty) return null;
    final queryType = Uri.tryParse(path)?.queryParameters['type'];
    if (queryType != null && queryType.isNotEmpty) return queryType;

    final noQuery = path.split('?').first;
    final at = noQuery.toLowerCase().indexOf(_entities);
    if (at < 0) return null;
    for (final segment in noQuery.substring(at + _entities.length).split('/')) {
      if (segment.isNotEmpty) return segment;
    }
    return null;
  }
}
