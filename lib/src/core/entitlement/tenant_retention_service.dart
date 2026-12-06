import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// What `fn_my_tenant_retention()` says about a lapsed tenant's data:
/// `{locked_on, delete_on, held, requested}`.
@immutable
class TenantRetention {
  final DateTime? lockedOn;
  final DateTime? deleteOn;

  /// An operator holds the deletion (legal hold etc.): show no date.
  final bool held;

  /// The tenant (or its admin) asked for the data to be deleted.
  final bool requested;

  const TenantRetention({
    this.lockedOn,
    this.deleteOn,
    this.held = false,
    this.requested = false,
  });

  /// Null when the payload is not a map (NULL from the server, wrong shape).
  static TenantRetention? fromJson(Object? json) {
    if (json is! Map) return null;
    DateTime? d(String key) {
      final v = json[key];
      return v is String ? DateTime.tryParse(v) : null;
    }

    return TenantRetention(
      lockedOn: d('locked_on'),
      deleteOn: d('delete_on'),
      held: json['held'] == true,
      requested: json['requested'] == true,
    );
  }

  /// The date to announce: none while the deletion is held.
  DateTime? get visibleDeleteOn => held ? null : deleteOn;

  /// The "deletion requested" line is shown; never while held.
  bool get showRequested => requested && !held;
}

typedef RetentionRpc = Future<Object?> Function();

/// Reads `fn_my_tenant_retention` once per tenant per session.
///
/// Feature detect: when the function is missing or the call fails the result is
/// null and the UI shows no line. A missing function or a NULL answer is
/// remembered for the session; a transient failure is not (the next licence
/// change may try again).
class TenantRetentionService {
  final RetentionRpc _call;
  final Map<String, TenantRetention?> _cache = {};
  final Map<String, Future<TenantRetention?>> _inFlight = {};

  TenantRetentionService({SupabaseClient? supabase, RetentionRpc? rpc})
      : _call = rpc ??
            (() => (supabase ?? Supabase.instance.client)
                .rpc('fn_my_tenant_retention'));

  static bool isMissingFunction(Object error) =>
      error is PostgrestException &&
      (error.code == 'PGRST202' || error.code == '42883');

  /// Cached value, or null when not fetched (yet).
  TenantRetention? cached(String tenantId) => _cache[tenantId];

  Future<TenantRetention?> load(String tenantId) {
    if (_cache.containsKey(tenantId)) return Future.value(_cache[tenantId]);
    return _inFlight[tenantId] ??= _fetch(tenantId).whenComplete(() {
      _inFlight.remove(tenantId);
    });
  }

  Future<TenantRetention?> _fetch(String tenantId) async {
    try {
      final result = TenantRetention.fromJson(await _call());
      _cache[tenantId] = result;
      return result;
    } catch (e) {
      if (isMissingFunction(e)) _cache[tenantId] = null;
      return null;
    }
  }

  void clear() {
    _cache.clear();
  }
}
