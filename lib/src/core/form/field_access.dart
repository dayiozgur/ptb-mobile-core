import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../connectivity/connectivity_service.dart';
import '../di/service_locator.dart';
import '../storage/cache_manager.dart';
import '../tenant/tenant_scope.dart';
import '../utils/logger.dart';

/// Field-level permissions and record lock by status — client side (server
/// proposals `20261204220001`–`220004`, web `libs/@ptb/forms/.../field-access.ts`).
///
/// The SERVER is the authority: a hidden field's value never leaves the
/// database for a role that may not read it, and writes of hidden / read-only
/// fields and edits of locked records are refused by triggers (42501
/// `field_write_forbidden:` / `record_locked:`, mapped by
/// `AccessErrors.refusalOf`). This file only shapes the UI so a person is not
/// offered what the server will refuse:
///  * [FieldAccessRules]: which fields are hidden / read-only for the caller;
///  * [RecordLockState]: is the record locked, and may the caller unlock it;
///  * [FieldAccessService]: reads both, feature-detected (before the server
///    part exists every lookup is "no rule" — exactly the old UI), cached in
///    memory and as last-known values for offline use.

/// A restriction of one field for the current user; absent = editable.
enum FieldAccessLevel { hidden, readonly }

/// field code → restriction, for one record type (web `FieldAccessRules`).
class FieldAccessRules {
  final Map<String, FieldAccessLevel> byCode;

  const FieldAccessRules([this.byCode = const {}]);

  /// No rule: every field as defined by the form.
  static const FieldAccessRules none = FieldAccessRules();

  /// The rules of [entityType] out of `fn_my_field_rules()`
  /// (`{type: {code: 'hidden'|'readonly'}}`). Anything that is not that shape
  /// yields no rule (web `parseFieldRules`).
  factory FieldAccessRules.parse(Object? raw, String entityType) {
    if (raw is! Map) return none;
    final perType = raw[entityType];
    if (perType is! Map) return none;
    final out = <String, FieldAccessLevel>{};
    perType.forEach((code, level) {
      if (code is! String) return;
      if (level == 'hidden') out[code] = FieldAccessLevel.hidden;
      if (level == 'readonly') out[code] = FieldAccessLevel.readonly;
    });
    return out.isEmpty ? none : FieldAccessRules(Map.unmodifiable(out));
  }

  bool get isEmpty => byCode.isEmpty;

  bool isHidden(String code) => byCode[code] == FieldAccessLevel.hidden;

  bool isReadonly(String code) => byCode[code] == FieldAccessLevel.readonly;

  /// Hidden or read-only: the person may not change it.
  bool isRestricted(String code) => byCode.containsKey(code);

  /// The values without the codes the person may not change (hidden and
  /// read-only) — web `stripNonEditable`. The SAME map when there is no rule.
  Map<String, dynamic> stripNonEditable(Map<String, dynamic> values) {
    if (isEmpty) return values;
    return {
      for (final e in values.entries)
        if (!byCode.containsKey(e.key)) e.key: e.value,
    };
  }

  /// The values without hidden codes (defence in depth for anything cached
  /// before a rule was set) — web `withoutHidden`.
  Map<String, dynamic> withoutHidden(Map<String, dynamic> values) {
    if (isEmpty) return values;
    return {
      for (final e in values.entries)
        if (!isHidden(e.key)) e.key: e.value,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! FieldAccessRules || other.byCode.length != byCode.length) {
      return false;
    }
    for (final e in byCode.entries) {
      if (other.byCode[e.key] != e.value) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAllUnordered(
      byCode.entries.map((e) => Object.hash(e.key, e.value)));
}

/// Lock state of one record for the current user.
class RecordLockState {
  /// The record's status is a locked status (`status_definitions.metadata.locked`).
  final bool locked;

  /// The person may edit locked records (admin / `lowcode.record.unlock`).
  final bool canUnlock;

  const RecordLockState({this.locked = false, this.canUnlock = false});

  /// Not locked (also: unknown, before the server part exists).
  static const RecordLockState open = RecordLockState();

  /// Editing is offered: not locked, or the person may unlock (web
  /// `editAllowed`). A status change stays allowed either way.
  bool get editAllowed => !locked || canUnlock;
}

/// Keyword keys of the runtime texts (shared with the web, proposal
/// `20261204220004`; built-in fallbacks in `app_localizations.dart`).
abstract final class FieldAccessKeys {
  static const lockBadge = 'record.lock.badge';
  static const lockHint = 'record.lock.hint';
  static const unlockHint = 'record.lock.unlock_hint';
  static const readonly = 'record.field_access.readonly';
}

/// Last-known answers, kept for offline use.
abstract class FieldAccessStore {
  Future<Object?> read(String key);
  Future<void> write(String key, Object value);
}

/// In-memory store (tests, or when no [CacheManager] is available).
class MemoryFieldAccessStore implements FieldAccessStore {
  final Map<String, Object> values = {};

  @override
  Future<Object?> read(String key) async => values[key];

  @override
  Future<void> write(String key, Object value) async => values[key] = value;
}

/// [CacheManager]-backed store (encrypted Hive; wiped on sign-out). Never
/// throws: a cache problem only means "no last-known answer".
class CacheManagerFieldAccessStore implements FieldAccessStore {
  static const Duration keepFor = Duration(days: 30);

  CacheManager? get _cache =>
      sl.isRegistered<CacheManager>() ? sl<CacheManager>() : null;

  @override
  Future<Object?> read(String key) async {
    try {
      return await _cache?.get<Object?>(key);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String key, Object value) async {
    try {
      await _cache?.set<Object>(key, value, ttl: keepFor);
    } catch (_) {
      // last-known answers are a convenience; the server enforces anyway
    }
  }
}

class _Memo<T> {
  final DateTime at;
  final Future<T> value;
  _Memo(this.at, this.value);
}

/// Reads the current user's field rules, the unlock right and status locks
/// (server RPCs of proposal `20261204220001`).
///
/// * Feature detection: `PGRST202` / `42883` (function not there yet) = the
///   server does not enforce either → no rule, not locked, no unlock right.
/// * Cache: answers are kept in memory for [ttl] (web: 60 s) per tenant and
///   user — the user's roles decide the answer, so the user is the role key —
///   and written to [FieldAccessStore] as last-known values.
/// * Offline (or a transient error / time-out): the last-known value; when
///   there is none, no restriction (the server still enforces on sync).
/// * Never throws and never waits longer than [timeout]: the form is never
///   blocked by this lookup.
class FieldAccessService {
  final SupabaseClient _supabase;
  final FieldAccessStore _store;
  final bool Function() _isOffline;
  final String? Function() _userId;
  final TenantScope _tenantScope;
  final DateTime Function() _now;
  final Duration ttl;
  final Duration timeout;

  _Memo<Object?>? _rules;
  String? _rulesScope;
  _Memo<bool>? _unlock;
  String? _unlockScope;
  final Map<String, _Memo<bool>> _locks = {};

  FieldAccessService({
    required SupabaseClient supabase,
    FieldAccessStore? store,
    bool Function()? isOffline,
    String? Function()? userId,
    String? Function()? tenantId,
    DateTime Function()? now,
    this.ttl = const Duration(seconds: 60),
    this.timeout = const Duration(seconds: 6),
  })  : _supabase = supabase,
        _store = store ?? CacheManagerFieldAccessStore(),
        _isOffline = isOffline ?? _offlineFromLocator,
        _userId = userId ?? (() => _currentUserId(supabase)),
        _tenantScope = TenantScope(activeTenantId: tenantId),
        _now = now ?? DateTime.now;

  static bool _offlineFromLocator() => sl.isRegistered<ConnectivityService>()
      ? sl<ConnectivityService>().isOffline
      : false;

  static String? _currentUserId(SupabaseClient supabase) {
    try {
      return supabase.auth.currentUser?.id;
    } catch (_) {
      return null;
    }
  }

  /// The PostgREST / Postgres codes of "this function does not exist".
  static bool isMissingFunction(Object error) =>
      error is PostgrestException &&
      (error.code == 'PGRST202' || error.code == '42883');

  String get _scope => '${_tenantScope.tenantId ?? '-'}_${_userId() ?? '-'}';

  bool _fresh(_Memo<Object?>? m) =>
      m != null && _now().difference(m.at) < ttl;

  // ---------------------------------------------------------------------------
  // Field rules
  // ---------------------------------------------------------------------------

  /// The rules of one record type for the current user; [FieldAccessRules.none]
  /// when there are none, before the server part exists, or offline without a
  /// last-known answer.
  Future<FieldAccessRules> rulesFor(String? entityType) async {
    final type = entityType?.trim() ?? '';
    if (type.isEmpty) return FieldAccessRules.none;
    final scope = _scope;
    var memo = _rules;
    if (_rulesScope != scope || !_fresh(memo)) {
      memo = _Memo(_now(), _fetchRules(scope));
      _rules = memo;
      _rulesScope = scope;
    }
    try {
      return FieldAccessRules.parse(await memo!.value, type);
    } catch (_) {
      return FieldAccessRules.none;
    }
  }

  Future<Object?> _fetchRules(String scope) async {
    final key = 'field_access_rules_$scope';
    if (_isOffline()) return _store.read(key);
    try {
      final data =
          await _supabase.rpc<dynamic>('fn_my_field_rules').timeout(timeout);
      final value = data is Map ? data : const <String, dynamic>{};
      await _store.write(key, value);
      return value;
    } catch (e) {
      if (isMissingFunction(e)) {
        await _store.write(key, const <String, dynamic>{});
        return const <String, dynamic>{};
      }
      Logger.warning('Field rules could not be read; using last-known');
      return _store.read(key);
    }
  }

  // ---------------------------------------------------------------------------
  // Unlock right
  // ---------------------------------------------------------------------------

  /// May the current user edit records in a locked status? `false` before
  /// the server part exists and offline without a last-known answer.
  Future<bool> canUnlock() async {
    final scope = _scope;
    var memo = _unlock;
    if (_unlockScope != scope || !_fresh(memo)) {
      memo = _Memo(_now(), _fetchCanUnlock(scope));
      _unlock = memo;
      _unlockScope = scope;
    }
    return memo!.value;
  }

  Future<bool> _fetchCanUnlock(String scope) => _fetchBool(
        key: 'field_access_unlock_$scope',
        call: () => _supabase.rpc<dynamic>('fn_can_unlock_records'),
      );

  // ---------------------------------------------------------------------------
  // Status lock
  // ---------------------------------------------------------------------------

  /// Is [status] a locked status of [entityType] in the current tenant
  /// (`fn_status_is_locked`)? `false` when unknown.
  Future<bool> isStatusLocked({
    required String entityType,
    required String? status,
  }) async {
    final tenant = _tenantScope.tenantId;
    final s = status?.trim() ?? '';
    if (tenant == null || tenant.isEmpty || entityType.isEmpty || s.isEmpty) {
      return false;
    }
    final memoKey = '${tenant}_${entityType}_$s';
    var memo = _locks[memoKey];
    if (!_fresh(memo)) {
      memo = _Memo(
        _now(),
        _fetchBool(
          key: 'field_access_lock_$memoKey',
          call: () => _supabase.rpc<dynamic>('fn_status_is_locked', params: {
            'p_tenant': tenant,
            'p_entity_type': entityType,
            'p_status': s,
          }),
        ),
      );
      _locks[memoKey] = memo;
    }
    return memo!.value;
  }

  /// Lock state of a record of [entityType] in [status]. Only standalone
  /// records (`form_submissions`) can be locked — the server rule
  /// (`fn_submission_locked_for_me`). The unlock right is asked only for a
  /// locked record.
  Future<RecordLockState> lockStateFor({
    required String entityType,
    required String? status,
    bool isStandalone = true,
  }) async {
    if (!isStandalone) return RecordLockState.open;
    final locked = await isStatusLocked(entityType: entityType, status: status);
    if (!locked) return RecordLockState.open;
    return RecordLockState(locked: true, canUnlock: await canUnlock());
  }

  Future<bool> _fetchBool({
    required String key,
    required Future<dynamic> Function() call,
  }) async {
    if (_isOffline()) return (await _store.read(key)) == true;
    try {
      final data = await call().timeout(timeout);
      final value = data == true;
      await _store.write(key, value);
      return value;
    } catch (e) {
      if (isMissingFunction(e)) {
        await _store.write(key, false);
        return false;
      }
      Logger.warning('Field access lookup failed; using last-known ($key)');
      return (await _store.read(key)) == true;
    }
  }

  /// Forget the in-memory answers (after a refusal showed they were stale, on
  /// a tenant switch or sign-out). Last-known values stay for offline use.
  void invalidate() {
    _rules = null;
    _rulesScope = null;
    _unlock = null;
    _unlockScope = null;
    _locks.clear();
  }
}
