import 'package:protoolbag_core/protoolbag_core.dart';

/// Push tap -> in-app route table of this app (web `notifications` parity:
/// `action_url` first, then `entity_type` + `entity_id`, then the type).
/// The resolution rules are shared in core ([PushRouting]); only the table
/// lives here. Unknown types open the notification list.
final PushRouteTable kPmsPushRoutes = PushRouteTable(
  appHosts: const {'app.pms.protoolbag.com'},
  entityRoutes: {
    ...PushRouteTable.commonEntityRoutes,
    'ticket': (id) => '/fixflow/tickets/$id',
    'tickets': (id) => '/fixflow/tickets/$id',
  },
  listRoutes: const {
    ...PushRouteTable.commonListRoutes,
    'alarm': '/alarms',
    'site': '/sites',
    'controller': '/controllers',
    'variable': '/variables',
    'ticket': '/fixflow/tickets',
    'kpi': '/kpi',
  },
);

/// Payload -> in-app route (never null; unknown -> notification list).
String pmsNotificationRoute(Map<String, dynamic>? data, {bool Function(String route)? canOpen}) =>
    PushRouting.resolve(data, kPmsPushRoutes, canOpen: canOpen);
