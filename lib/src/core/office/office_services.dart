import 'package:supabase_flutter/supabase_flutter.dart';

import '../di/service_locator.dart';
import 'office_approval_repository.dart';
import 'office_approval_service.dart';

/// Access to the office services — built lazily from `sl<SupabaseClient>()`
/// on first use, without touching `service_locator.dart` (same pattern as
/// `FixflowServices`). Tests hand in a fake with [override] and clear it with
/// [reset].
class OfficeServices {
  OfficeServices._();

  static OfficeApprovalService? _approvals;

  static OfficeApprovalService get approvals => _approvals ??=
      OfficeApprovalService(
        repository: OfficeApprovalRepository(supabase: sl<SupabaseClient>()),
      );

  /// Replaces the service (tests, special set-ups).
  static void override({OfficeApprovalService? approvals}) {
    if (approvals != null) _approvals = approvals;
  }

  /// Drops the instance (sign-out / tenant change, tests).
  static void reset() {
    _approvals = null;
  }
}
