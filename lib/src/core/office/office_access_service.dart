import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../di/service_locator.dart';
import '../tenant/tenant_service.dart';
import '../utils/logger.dart';

/// tenant + person of the running session (`-` when unknown): what one
/// person's office state is remembered under, so it never shows for another.
String officeSessionScope() {
  String? tenant;
  String? user;
  try {
    if (sl.isRegistered<TenantService>()) {
      tenant = sl<TenantService>().currentTenantId;
    }
    if (sl.isRegistered<SupabaseClient>()) {
      user = sl<SupabaseClient>().auth.currentUser?.id;
    }
  } catch (_) {}
  return '${tenant ?? '-'}.${user ?? '-'}';
}

/// Does the signed-in person's tenant have Protoolbag Ofis — asked from an
/// app of ANOTHER product (PMS, CRM, FixFlow …), where the app's own licence
/// context (`platform-context`, [EntitlementService]) is about that product
/// and says nothing about Ofis.
///
/// Source: `fn_office_switches()` → `enabled`. On the server that is
/// `fn_office_enabled()` = the platform switch `office.enabled` AND
/// `fn_office_entitled()` (an OFFICE row in `platform_tenants` with
/// `active = true` and status `active` / `trial`) — the same two conditions
/// as the web guard (`officeAccess`: switch on AND entitled). One cheap
/// `SECURITY INVOKER` call, no table read from the client.
///
/// Fail-closed for what it gates (a menu entry): only an explicit `true`
/// opens; switched off, not entitled, an error, a time-out or an unknown
/// answer all read "closed". The server refuses the rest anyway.
class OfficeAccessService {
  final Future<Object?> Function() _fetchSwitches;
  final String Function() _scope;
  final DateTime Function() _clock;

  /// How long an answer is kept (same as the licence context's cache).
  final Duration ttl;

  /// How long one question may take before it counts as "closed".
  final Duration timeout;

  String? _cachedScope;
  bool? _cached;
  DateTime? _cachedAt;
  Future<bool>? _inFlight;
  String? _inFlightScope;

  OfficeAccessService({
    required Future<Object?> Function() fetchSwitches,
    String Function()? scope,
    DateTime Function()? clock,
    this.ttl = const Duration(minutes: 5),
    this.timeout = const Duration(seconds: 4),
  })  : _fetchSwitches = fetchSwitches,
        _scope = scope ?? officeSessionScope,
        _clock = clock ?? DateTime.now;

  /// The service over the app's own client (row rules of the signed-in
  /// person).
  factory OfficeAccessService.supabase(SupabaseClient supabase) =>
      OfficeAccessService(
        fetchSwitches: () async => await supabase.rpc(fnSwitches) as Object?,
      );

  static const String fnSwitches = 'fn_office_switches';

  /// True only when the server says the product is open for this tenant.
  /// Never throws. A failed question is not remembered (the next one asks
  /// again); an answer is remembered for [ttl] per tenant + person.
  Future<bool> isOpen({bool forceRefresh = false}) {
    final scope = _scope();
    final at = _cachedAt;
    if (!forceRefresh &&
        _cached != null &&
        _cachedScope == scope &&
        at != null &&
        _clock().difference(at) < ttl) {
      return Future.value(_cached);
    }
    final pending = _inFlight;
    if (pending != null && _inFlightScope == scope) return pending;

    late final Future<bool> future;
    future = _ask(scope).whenComplete(() {
      if (identical(_inFlight, future)) {
        _inFlight = null;
        _inFlightScope = null;
      }
    });
    _inFlight = future;
    _inFlightScope = scope;
    return future;
  }

  Future<bool> _ask(String scope) async {
    try {
      final data = await _fetchSwitches().timeout(timeout);
      final open = data is Map && data['enabled'] == true;
      _cachedScope = scope;
      _cached = open;
      _cachedAt = _clock();
      return open;
    } catch (e) {
      // office_disabled, no permission, no connection, time-out: closed.
      Logger.debug('Office access unknown (entry stays hidden): $e');
      return false;
    }
  }

  /// Forgets the remembered answer (sign-out / tenant change, tests).
  void reset() {
    _cached = null;
    _cachedAt = null;
    _cachedScope = null;
  }
}
