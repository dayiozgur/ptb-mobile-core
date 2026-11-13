import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../errors/access_errors.dart';
import '../errors/write_outcome.dart';
import '../utils/logger.dart';

/// A delivery channel of a notification category.
enum NotificationPrefChannel {
  inApp('in_app'),
  email('email'),
  push('push');

  final String code;
  const NotificationPrefChannel(this.code);

  static NotificationPrefChannel? fromCode(String? code) {
    for (final c in values) {
      if (c.code == code) return c;
    }
    return null;
  }

  /// Keyword key of the channel label (live keywords table).
  String get labelKey => 'settings.notifications.channel.$code';
}

/// One row of `notification_categories` (reference data, read-only).
@immutable
class NotificationPrefCategory {
  final String code;
  final int sortOrder;

  /// Cannot be switched off (account / security, approvals).
  final bool locked;

  /// Channels a producer uses for this category; only these get a toggle.
  final Set<NotificationPrefChannel> channels;

  const NotificationPrefCategory({
    required this.code,
    required this.sortOrder,
    required this.locked,
    required this.channels,
  });

  factory NotificationPrefCategory.fromJson(Map<String, dynamic> j) {
    final raw = j['channels'];
    final channels = <NotificationPrefChannel>{};
    if (raw is List) {
      for (final c in raw) {
        final ch = NotificationPrefChannel.fromCode(c?.toString());
        if (ch != null) channels.add(ch);
      }
    }
    return NotificationPrefCategory(
      code: j['code']?.toString() ?? '',
      sortOrder: (j['sort_order'] as num?)?.toInt() ?? 0,
      locked: j['locked'] == true,
      channels: channels,
    );
  }

  String get titleKey => 'settings.notifications.category.$code.title';
  String get descKey => 'settings.notifications.category.$code.desc';
}

/// How far the preference tables are available on this server.
enum NotificationPrefsAvailability {
  /// Tables exist and were read.
  available,

  /// The migration is not applied yet (`PGRST205` / `42P01`): every
  /// notification is on; nothing can be configured.
  notDeployed,

  /// The read failed (network, server) — show "could not load", not "on".
  failed,
}

/// Category × channel state as the server rules define it
/// (design §7: missing row = on; locked = on and read-only; push only while
/// in-app is on).
@immutable
class NotificationPreferenceMatrix {
  final List<NotificationPrefCategory> categories;

  /// Stored rows: category code → channel → enabled.
  final Map<String, Map<NotificationPrefChannel, bool>> stored;

  const NotificationPreferenceMatrix({
    required this.categories,
    required this.stored,
  });

  static const NotificationPreferenceMatrix empty =
      NotificationPreferenceMatrix(categories: [], stored: {});

  NotificationPrefCategory? category(String code) {
    for (final c in categories) {
      if (c.code == code) return c;
    }
    return null;
  }

  /// The stored choice (missing row = on), ignoring locks and dependencies.
  bool storedValue(String code, NotificationPrefChannel channel) =>
      stored[code]?[channel] ?? true;

  bool isOffered(String code, NotificationPrefChannel channel) =>
      category(code)?.channels.contains(channel) ?? false;

  /// Push is sent only while in-app is on for the category.
  bool _pushBlocked(
          NotificationPrefCategory c, NotificationPrefChannel channel) =>
      channel == NotificationPrefChannel.push &&
      c.channels.contains(NotificationPrefChannel.inApp) &&
      !storedValue(c.code, NotificationPrefChannel.inApp);

  /// What the user actually gets on [channel] for category [code].
  bool effective(String code, NotificationPrefChannel channel) {
    final c = category(code);
    if (c == null || !c.channels.contains(channel)) return false;
    if (c.locked) return true;
    if (_pushBlocked(c, channel)) return false;
    return storedValue(code, channel);
  }

  /// Can the user change this cell right now?
  bool isEditable(String code, NotificationPrefChannel channel) {
    final c = category(code);
    if (c == null || c.locked || !c.channels.contains(channel)) return false;
    return !_pushBlocked(c, channel);
  }

  NotificationPreferenceMatrix withValue(
      String code, NotificationPrefChannel channel, bool enabled) {
    final next = <String, Map<NotificationPrefChannel, bool>>{
      for (final e in stored.entries)
        e.key: Map<NotificationPrefChannel, bool>.of(e.value),
    };
    (next[code] ??= <NotificationPrefChannel, bool>{})[channel] = enabled;
    return NotificationPreferenceMatrix(categories: categories, stored: next);
  }
}

/// Result of [NotificationPreferencesService.load].
@immutable
class NotificationPrefsLoad {
  final NotificationPrefsAvailability availability;
  final NotificationPreferenceMatrix matrix;
  const NotificationPrefsLoad(this.availability, this.matrix);
}

/// Per-user notification preferences — `notification_categories` (catalog)
/// and `notification_preferences` (own opt-outs, RLS: own rows only).
///
/// Contract: web `docs/product/NOTIFICATION-PREFERENCES-DESIGN.md` §7. The
/// server enforces the choices (notification / mail triggers, push function);
/// this class only reads and writes the user's rows.
class NotificationPreferencesService {
  final SupabaseClient _supabase;

  NotificationPreferencesService({required SupabaseClient supabase})
      : _supabase = supabase;

  /// `PGRST205` (table not in the schema cache) / `42P01` (undefined table).
  static bool isMissingTable(Object? e) =>
      e is PostgrestException && (e.code == 'PGRST205' || e.code == '42P01');

  /// Catalog + own rows. Never throws.
  Future<NotificationPrefsLoad> load() async {
    try {
      final cats = await _supabase
          .from('notification_categories')
          .select('code,sort_order,locked,channels')
          .order('sort_order');
      final rows = await _supabase
          .from('notification_preferences')
          .select('category,channel,enabled');

      final categories = (cats as List)
          .cast<Map<String, dynamic>>()
          .map(NotificationPrefCategory.fromJson)
          .where((c) => c.code.isNotEmpty)
          .toList()
        ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
      final stored = <String, Map<NotificationPrefChannel, bool>>{};
      for (final r in (rows as List).cast<Map<String, dynamic>>()) {
        final cat = r['category']?.toString();
        final ch = NotificationPrefChannel.fromCode(r['channel']?.toString());
        if (cat == null || ch == null) continue;
        (stored[cat] ??= <NotificationPrefChannel, bool>{})[ch] =
            r['enabled'] != false;
      }
      return NotificationPrefsLoad(
        NotificationPrefsAvailability.available,
        NotificationPreferenceMatrix(categories: categories, stored: stored),
      );
    } catch (e) {
      if (isMissingTable(e)) {
        return const NotificationPrefsLoad(
            NotificationPrefsAvailability.notDeployed,
            NotificationPreferenceMatrix.empty);
      }
      Logger.error('NotificationPreferencesService.load: $e');
      return const NotificationPrefsLoad(NotificationPrefsAvailability.failed,
          NotificationPreferenceMatrix.empty);
    }
  }

  /// Store one choice: `upsert({category, channel, enabled},
  /// onConflict: 'user_id,category,channel')` — `user_id` / `tenant_id` come
  /// from the column defaults. A refused write (locked, channel not offered)
  /// is `42501` → [WriteOutcome.denied]. Never throws.
  Future<WriteOutcome> save(
      String category, NotificationPrefChannel channel, bool enabled) async {
    try {
      await _supabase.from('notification_preferences').upsert(
        {'category': category, 'channel': channel.code, 'enabled': enabled},
        onConflict: 'user_id,category,channel',
      );
      return WriteOutcome.ok;
    } catch (e) {
      Logger.error('NotificationPreferencesService.save: $e');
      return AccessErrors.isDenied(e)
          ? WriteOutcome.denied
          : WriteOutcome.failed;
    }
  }
}

/// Screen state with optimistic save and rollback.
class NotificationPreferencesController extends ChangeNotifier {
  final NotificationPreferencesService _service;

  NotificationPreferencesController(this._service);

  bool _loading = true;
  NotificationPrefsAvailability _availability =
      NotificationPrefsAvailability.available;
  NotificationPreferenceMatrix _matrix = NotificationPreferenceMatrix.empty;
  final Set<String> _saving = {};

  bool get loading => _loading;
  NotificationPrefsAvailability get availability => _availability;
  NotificationPreferenceMatrix get matrix => _matrix;

  bool isSaving(String category, NotificationPrefChannel channel) =>
      _saving.contains('$category/${channel.code}');

  Future<void> load() async {
    _loading = true;
    notifyListeners();
    final r = await _service.load();
    _availability = r.availability;
    _matrix = r.matrix;
    _loading = false;
    notifyListeners();
  }

  /// Flip one cell. The new value shows at once; a refused or failed save
  /// restores the previous value. Returns the outcome (`denied` without a
  /// call for a cell that is not editable).
  Future<WriteOutcome> toggle(
      String category, NotificationPrefChannel channel, bool enabled) async {
    final key = '$category/${channel.code}';
    if (_availability != NotificationPrefsAvailability.available ||
        !_matrix.isEditable(category, channel) ||
        _saving.contains(key)) {
      return WriteOutcome.denied;
    }
    final before = _matrix;
    _matrix = _matrix.withValue(category, channel, enabled);
    _saving.add(key);
    notifyListeners();

    final outcome = await _service.save(category, channel, enabled);
    _saving.remove(key);
    if (!outcome.isOk) _matrix = before;
    notifyListeners();
    return outcome;
  }
}
