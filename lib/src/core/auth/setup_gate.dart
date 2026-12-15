import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../utils/logger.dart';
import '../permission/permission_service.dart';

/// Reads the tenant's setup state. Production reads `tenants.onboarding_completed`
/// (the same column the web `OnboardingService` reads); tests pass a fake.
abstract class SetupGateBackend {
  /// `true` = setup finished, `false` = not finished, `null` = row not readable.
  /// Must THROW when the lookup fails.
  Future<bool?> onboardingCompleted(String tenantId);
}

class _SupabaseSetupGateBackend implements SetupGateBackend {
  const _SupabaseSetupGateBackend();

  @override
  Future<bool?> onboardingCompleted(String tenantId) async {
    final row = await Supabase.instance.client
        .from('tenants')
        .select('onboarding_completed')
        .eq('id', tenantId)
        .maybeSingle();
    if (row == null) return null;
    return row['onboarding_completed'] == true;
  }
}

/// "Setup not finished" gate — mobile mirror of the web first-setup gate
/// (`libs/core/guards/src/onboarding-gate.ts`, rule `main_onboarding`).
///
/// Web rule: a tenant whose onboarding is not complete lets only the tenant
/// administrator (`ROLE_ADMIN`, who runs the wizard) in; every other member
/// waits on `/onboarding/waiting`; a customer goes to the portal. The mobile
/// apps have no set-up wizard, so the administrator is NOT held back here
/// (the wizard is on the web) and every other non-customer role is sent to
/// [waitingPath] until `tenants.onboarding_completed` is true.
///
/// Failure direction: unknown state (not loaded yet, unreadable row, lookup
/// error) FAILS OPEN — a hiccup never locks a technician out of a finished
/// tenant. The router asks [redirectFor] synchronously; when the tenant's
/// state is not known yet this starts a background [evaluate] and bumps
/// [revision] (merge it into the router's `refreshListenable`) when done.
class SetupGate {
  SetupGate._();
  static final SetupGate instance = SetupGate._();

  static const String waitingPath = '/setup-waiting';

  /// How long an "incomplete" answer is trusted before the router re-reads it.
  static const Duration incompleteTtl = Duration(seconds: 60);

  static const Duration lookupTimeout = Duration(seconds: 8);

  @visibleForTesting
  SetupGateBackend backend = const _SupabaseSetupGateBackend();

  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  String? _tenantId;
  bool? _completed;
  DateTime? _checkedAt;
  bool _inFlight = false;

  /// Injectable clock for tests.
  @visibleForTesting
  DateTime Function() now = DateTime.now;

  /// Last known state for the evaluated tenant (null = unknown).
  bool? get completed => _completed;

  /// Pure decision: should [role] wait, given the tenant's [completed] state?
  /// `completed == null` (unknown) never blocks.
  static bool mustWait({required String? role, required bool? completed}) {
    if (completed != false) return false;
    if (role == null) return false;
    if (role == CoarseRoles.admin) return false;
    if (role == CoarseRoles.customer) return false;
    return true;
  }

  /// Reads the setup state of [tenantId]. Never throws.
  Future<void> evaluate(String tenantId, {SetupGateBackend? backend}) async {
    if (_inFlight) return;
    _inFlight = true;
    try {
      final b = backend ?? this.backend;
      bool? result;
      try {
        result = await b.onboardingCompleted(tenantId).timeout(lookupTimeout);
      } catch (e) {
        Logger.warning('SetupGate: state unavailable (fail-open): $e');
        result = null;
      }
      _tenantId = tenantId;
      _completed = result;
      _checkedAt = now();
      revision.value++;
    } finally {
      _inFlight = false;
    }
  }

  /// Synchronous router decision. Returns [waitingPath] when [role] must wait,
  /// null otherwise (also null when already on [waitingPath]'s sibling checks
  /// are not needed: the waiting route itself returns null while waiting and
  /// '/main' once the setup is complete).
  String? redirectFor({
    required String loc,
    required String? role,
    required String? tenantId,
  }) {
    if (tenantId == null) return null;
    if (role == CoarseRoles.customer || role == CoarseRoles.admin) {
      return loc.startsWith(waitingPath) ? '/main' : null;
    }

    final stale = _tenantId != tenantId ||
        _checkedAt == null ||
        (_completed != true && now().difference(_checkedAt!) > incompleteTtl);
    if (stale && !_inFlight) {
      // Fire and forget: bumps [revision] → the router asks again.
      evaluate(tenantId);
    }

    final known = _tenantId == tenantId ? _completed : null;
    final wait = mustWait(role: role, completed: known);
    if (wait) return loc.startsWith(waitingPath) ? null : waitingPath;
    return loc.startsWith(waitingPath) ? '/main' : null;
  }

  /// Forget the cached state (sign-out / tenant switch).
  void clear() {
    _tenantId = null;
    _completed = null;
    _checkedAt = null;
    revision.value++;
  }
}
