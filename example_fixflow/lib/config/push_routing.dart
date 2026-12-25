import 'package:flutter/material.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import 'fixflow_app_screens.dart';

/// go_router'ın sahip olduğu üst-seviye shell rotaları — bunlar `context.go`
/// ile, diğer tüm yollar [ScreenResolver] + kök Navigator push ile açılır.
/// (Çekirdek varsayılanı ile aynı; [DeepLinkService.init] ile [InAppRoute]'a
/// kaydedilir.)
const Set<String> kFixflowShellRoutes = InAppRoute.kDefaultShellRoutes;

/// Push tap -> in-app route table (web `notifications` parity). Resolution
/// rules are shared in core ([PushRouting]); only the table lives here.
/// `action_url` (e.g. `/fixflow/tickets/<id>`) is the primary link; then
/// `entity_type` + `entity_id`; then the type. Unknown -> notification list.
final PushRouteTable kFixflowPushRoutes = PushRouteTable(
  appHosts: const {kFixflowAppLinkHost},
  entityRoutes: {
    ...PushRouteTable.commonEntityRoutes,
    'ticket': (id) => '/fixflow/tickets/$id',
    'tickets': (id) => '/fixflow/tickets/$id',
    'work_request': (id) => '/fixflow/tickets/$id',
    'maintenance': (id) => '/fixflow/maintenance/$id',
  },
  // ignore: prefer_const_literals_to_create_immutables
  listRoutes: {
    ...PushRouteTable.commonListRoutes,
    'ticket': '/fixflow/tickets',
    'tickets': '/fixflow/tickets',
    'work_request': '/fixflow/work-requests',
    'maintenance': '/fixflow/maintenance',
    'sla': '/fixflow/sla',
    'approval': '/fixflow/approvals',
    'approval_request': '/fixflow/approvals',
    'action_required': '/fixflow/approvals',
    'portal_status_update': '/fixflow/tickets',
  },
);

/// Payload -> in-app route (never null; unknown -> notification list).
String fixflowNotificationRoute(Map<String, dynamic>? data,
        {bool Function(String route)? canOpen}) =>
    PushRouting.resolve(data, kFixflowPushRoutes, canOpen: canOpen);

/// Ham bağlantıyı uygulama-içi yola çevir.
String? normalizeFixflowRoute(String raw) =>
    InAppRoute.normalize(raw, appHosts: const {kFixflowAppLinkHost});

/// Yol bir go_router shell rotası mı (query hariç)?
bool isFixflowShellRoute(String route) =>
    kFixflowShellRoutes.contains(route.split('?').first);

/// Shell dışı bir yolun ekranı (domain → nötr çekirdek → ComingSoon).
Widget fixflowScreenForRoute(String route) => InAppRoute.screenFor(route);
