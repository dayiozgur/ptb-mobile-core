import 'package:protoolbag_core/protoolbag_core.dart';

/// Push tap -> in-app route table of this app (web `notifications` parity:
/// `action_url` first, then `entity_type` + `entity_id`, then the type).
/// The resolution rules are shared in core ([PushRouting]); only the table
/// lives here. Unknown types open the notification list.
final PushRouteTable kPhrPushRoutes = PushRouteTable(
  appHosts: const {'app.phr.protoolbag.com'},
  entityRoutes: {
    ...PushRouteTable.commonEntityRoutes,
  },
  listRoutes: const {
    ...PushRouteTable.commonListRoutes,
    'leave_request': '/hr/leave/my-requests',
    'leave': '/hr/leave/my-requests',
    'leave_approval': '/hr/leave/approvals',
    'payslip': '/hr/payroll/my-payslips',
    'payroll': '/hr/payroll/my-payslips',
    'puantaj_sheet': '/hr/pdks',
    'attendance': '/hr/pdks',
    'performance_review': '/hr/performance/my-reviews',
    'document': '/hr/my-documents',
    'onboarding': '/my-onboarding',
  },
);

/// Payload -> in-app route (never null; unknown -> notification list).
String phrNotificationRoute(Map<String, dynamic>? data, {bool Function(String route)? canOpen}) =>
    PushRouting.resolve(data, kPhrPushRoutes, canOpen: canOpen);
