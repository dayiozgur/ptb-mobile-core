import 'package:supabase_flutter/supabase_flutter.dart';

import '../di/service_locator.dart';
import 'office_access_service.dart';
import 'office_approval_repository.dart';
import 'office_approval_service.dart';

/// Access to the office services — built lazily from `sl<SupabaseClient>()`
/// on first use, without touching `service_locator.dart` (same pattern as
/// `FixflowServices`). Tests hand in a fake with [override] and clear it with
/// [reset].
class OfficeServices {
  OfficeServices._();

  static OfficeApprovalService? _approvals;
  static OfficeAccessService? _access;

  static OfficeApprovalService get approvals => _approvals ??=
      OfficeApprovalService(
        repository: OfficeApprovalRepository(supabase: sl<SupabaseClient>()),
      );

  /// Whether the tenant has the product at all (gates the menu entry).
  static OfficeAccessService get access =>
      _access ??= OfficeAccessService.supabase(sl<SupabaseClient>());

  /// Replaces services (tests, special set-ups; the ones not given stay).
  static void override({
    OfficeApprovalService? approvals,
    OfficeAccessService? access,
  }) {
    if (approvals != null) _approvals = approvals;
    if (access != null) _access = access;
  }

  /// Drops the instances (sign-out / tenant change, tests).
  static void reset() {
    _approvals = null;
    _access = null;
  }
}
