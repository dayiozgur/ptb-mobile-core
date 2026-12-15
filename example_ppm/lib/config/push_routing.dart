import 'package:protoolbag_core/protoolbag_core.dart';

/// Push tap -> in-app route table of this app (web `notifications` parity:
/// `action_url` first, then `entity_type` + `entity_id`, then the type).
/// The resolution rules are shared in core ([PushRouting]); only the table
/// lives here. Unknown types open the notification list.
final PushRouteTable kPpmPushRoutes = PushRouteTable(
  appHosts: const {'app.ppm.protoolbag.com'},
  entityRoutes: {
    ...PushRouteTable.commonEntityRoutes,
  },
  listRoutes: const {
    ...PushRouteTable.commonListRoutes,
    'project': '/projects',
    'epic': '/projects/my-work',
    'story': '/projects/my-work',
    'task': '/projects/my-work',
    'sub_task': '/projects/my-work',
    'issue': '/projects/my-work',
    'sprint': '/projects/sprints',
  },
);

/// Payload -> in-app route (never null; unknown -> notification list).
String ppmNotificationRoute(Map<String, dynamic>? data, {bool Function(String route)? canOpen}) =>
    PushRouting.resolve(data, kPpmPushRoutes, canOpen: canOpen);
