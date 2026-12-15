import 'package:protoolbag_core/protoolbag_core.dart';

/// Push tap -> in-app route table of this app (web `notifications` parity:
/// `action_url` first, then `entity_type` + `entity_id`, then the type).
/// The resolution rules are shared in core ([PushRouting]); only the table
/// lives here. Unknown types open the notification list.
final PushRouteTable kCrmPushRoutes = PushRouteTable(
  appHosts: const {'app.crm.protoolbag.com'},
  entityRoutes: {
    ...PushRouteTable.commonEntityRoutes,
    'company': (id) => '/crm/companies/$id',
  },
  listRoutes: const {
    ...PushRouteTable.commonListRoutes,
    'company': '/crm/companies',
    'deal': '/crm/pipeline',
    'opportunity': '/crm/pipeline',
    'lead': '/crm/leads',
    'contact': '/crm/contacts',
    'task': '/crm/tasks',
    'web_lead': '/crm/web-leads',
    'sequence': '/crm/sequences',
  },
);

/// Payload -> in-app route (never null; unknown -> notification list).
String crmNotificationRoute(Map<String, dynamic>? data, {bool Function(String route)? canOpen}) =>
    PushRouting.resolve(data, kCrmPushRoutes, canOpen: canOpen);
