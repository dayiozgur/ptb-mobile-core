import 'package:protoolbag_core/protoolbag_core.dart';

/// Push tap -> in-app route table of this app (web `notifications` parity:
/// `action_url` first, then `entity_type` + `entity_id`, then the type).
/// The resolution rules are shared in core ([PushRouting]); only the table
/// lives here. Unknown types open the notification list.
final PushRouteTable kPemPushRoutes = PushRouteTable(
  appHosts: const {'app.pem.protoolbag.com'},
  entityRoutes: {
    ...PushRouteTable.commonEntityRoutes,
  },
  listRoutes: const {
    ...PushRouteTable.commonListRoutes,
    'alarm': '/admin/energy/alarms',
    'anomaly': '/admin/energy/anomalies',
    'bill': '/admin/energy/bills',
    'meter': '/admin/energy/meters',
    'report': '/admin/energy/reports',
    'action_plan': '/admin/energy/action-plans',
  },
);

/// Payload -> in-app route (never null; unknown -> notification list).
String pemNotificationRoute(Map<String, dynamic>? data, {bool Function(String route)? canOpen}) =>
    PushRouting.resolve(data, kPemPushRoutes, canOpen: canOpen);
