import 'status_transition_rules.dart';

/// The status a new record gets while its approval waits.
///
/// `form-submit` stores an answer that needs an approval as
/// `pending_approval`. Turning it into a record must not write the type's
/// first status over that: the database knows no way from there to
/// approved / rejected (proposal `draft`, hr_expense `open`).
///
/// [statuses] = the active `status_definitions` rows of the type (tenant and
/// system). In this order: `pending_approval`, `submitted`, the first status
/// (the tenant's own before the system's), `open`.
/// Same rule and same table of cases as the web (`approval-waiting-status.ts`).
String approvalWaitingStatus(
  Iterable<Map<String, dynamic>> statuses,
  String? tenantId,
) {
  for (final waiting in const ['pending_approval', 'submitted']) {
    if (statuses.any((s) => s['code'] == waiting)) return waiting;
  }
  final first = statuses.where((s) => s['is_initial'] == true);
  for (final owner in [tenantId, StatusTransitionRules.systemTenantId]) {
    for (final s in first) {
      if (s['tenant_id'] == owner) return s['code'] as String;
    }
  }
  return 'open';
}
