import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../di/service_locator.dart';
import '../tenant/tenant_service.dart';
import '../utils/logger.dart';

/// Does the signed-in person's tenant have the AI assistant — the check
/// behind the assistant's entry point in every app.
///
/// Source: `fn_ai_credit_status(p_tenant)` (SECURITY INVOKER; answers only
/// for the caller's own tenant). The web launcher shows the assistant
/// wherever the plan carries an AI allowance (`ai_credits_monthly` ≥ 1,
/// purchased credits included); this reads the same thing from the one
/// server function that already resolves plan, override, trial and purchased
/// credits: open when `monthly_allowance` ≥ 1 or `topup_balance` ≥ 1.
///
/// What this does NOT decide: balance, daily limits, the licence state and
/// the "complex" tier. Those are enforced per turn by the function's credit
/// gate, and the chat screen shows the refusal it sends
/// (`ERR_AI_CREDITS_EXHAUSTED`, `ERR_AI_DAILY_CAP`, `ERR_ENTITLEMENT` …).
///
/// Fail-closed, like the web launcher: only an explicit positive answer
/// opens; no tenant, an error, a time-out or an unknown answer read "closed"
/// (a failed question is not remembered — the next one asks again).
class AiAccessService {
  final Future<Object?> Function(String tenantId) _fetchStatus;
  final String? Function() _tenantId;
  final String? Function() _userId;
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

  AiAccessService({
    required Future<Object?> Function(String tenantId) fetchStatus,
    required String? Function() tenantId,
    String? Function()? userId,
    DateTime Function()? clock,
    this.ttl = const Duration(minutes: 5),
    this.timeout = const Duration(seconds: 4),
  })  : _fetchStatus = fetchStatus,
        _tenantId = tenantId,
        _userId = userId ?? (() => null),
        _clock = clock ?? DateTime.now;

  static const String fnStatus = 'fn_ai_credit_status';

  /// The service over the app's own client (row rules of the signed-in
  /// person).
  factory AiAccessService.supabase(SupabaseClient supabase) => AiAccessService(
        fetchStatus: (tenantId) async =>
            await supabase.rpc(fnStatus, params: {'p_tenant': tenantId})
                as Object?,
        tenantId: () => sl.isRegistered<TenantService>()
            ? sl<TenantService>().currentTenantId
            : null,
        userId: () => supabase.auth.currentUser?.id,
      );

  /// The answer remembered for the running tenant + person, or null when
  /// there is none (yet / any more). Lets a widget paint without a flicker.
  bool? get known {
    final at = _cachedAt;
    if (_cached == null || at == null) return null;
    if (_cachedScope != _scope() || _clock().difference(at) >= ttl) return null;
    return _cached;
  }

  String _scope() => '${_tenantId() ?? '-'}.${_userId() ?? '-'}';

  /// True only when the server says the tenant has an AI allowance. Never
  /// throws.
  Future<bool> isOpen({bool forceRefresh = false}) {
    final tenant = _tenantId();
    if (tenant == null || tenant.isEmpty) return Future.value(false);
    final scope = _scope();
    if (!forceRefresh) {
      final k = known;
      if (k != null) return Future.value(k);
    }
    final pending = _inFlight;
    if (pending != null && _inFlightScope == scope) return pending;

    late final Future<bool> future;
    future = _ask(tenant, scope).whenComplete(() {
      if (identical(_inFlight, future)) {
        _inFlight = null;
        _inFlightScope = null;
      }
    });
    _inFlight = future;
    _inFlightScope = scope;
    return future;
  }

  Future<bool> _ask(String tenant, String scope) async {
    try {
      final data = await _fetchStatus(tenant).timeout(timeout);
      final open = data is Map &&
          (_atLeastOne(data['monthly_allowance']) ||
              _atLeastOne(data['topup_balance']));
      _cachedScope = scope;
      _cached = open;
      _cachedAt = _clock();
      return open;
    } catch (e) {
      Logger.debug('AI access unknown (entry stays hidden): $e');
      return false;
    }
  }

  static bool _atLeastOne(Object? v) => v is num && v >= 1;

  /// Forgets the remembered answer (sign-out / tenant change, tests).
  void reset() {
    _cached = null;
    _cachedAt = null;
    _cachedScope = null;
  }
}
