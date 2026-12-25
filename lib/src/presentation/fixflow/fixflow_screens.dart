import 'package:flutter/material.dart';

import '../../core/fixflow/fixflow_models.dart';
import '../../core/menu/menu_item.dart';
import '../shell/screen_resolver.dart';
import '../shell/workflow/approvals_inbox_screen.dart';
import 'fixflow_dashboard_screen.dart';
import 'fixflow_job_screen.dart';
import 'fixflow_kb_screens.dart';
import 'fixflow_maintenance_list_screen.dart';
import 'fixflow_maintenance_plan_screens.dart';
import 'fixflow_my_plan_screen.dart';
import 'fixflow_ticket_detail_screen.dart';
import 'fixflow_ticket_list_screen.dart';
import 'fixflow_work_request_screens.dart';

/// FixFlow domain ekran çözümleyicisi — `platform_menu_items`
/// (menu_source='db', FIXFLOW platformu) yollarını mobil ekranlara bağlar.
///
/// YALNIZ tam eşleşmeler: `/fixflow/entities/<tip>` gibi yollar çekirdek
/// entity-engine'de kalır; tanınmayan alt yollar (`/fixflow/reports`,
/// `/fixflow/service-customers` …) null döner → menüde budanır.
Widget? fixflowResolve(MenuItem item) {
  final path = item.path;
  if (path == null || path.isEmpty) return null;
  final p = path.split('?').first.toLowerCase().replaceAll(RegExp(r'/+$'), '');

  switch (p) {
    case '/fixflow':
    case '/fixflow/dashboard':
      return const FixflowDashboardScreen();
    case '/fixflow/my-plan':
      // The phone's own page: the web has no row for it in the menu.
      return const FixflowMyPlanScreen();
    case '/fixflow/tickets':
    case '/fixflow/my-tickets':
      return const FixflowTicketListScreen();
    case '/fixflow/work-requests':
      return const FixflowWorkRequestListScreen();
    case '/fixflow/work-requests/new':
      return const FixflowWorkRequestCreateScreen();
    case '/fixflow/maintenance':
      return const FixflowMaintenanceListScreen();
    case '/fixflow/maintenance/plans':
      return const FixflowMaintenancePlansScreen();
    case '/fixflow/kb':
      return const FixflowKbScreen();
    case '/fixflow/sla':
      return const FixflowTicketListScreen(slaMode: true);
    case '/fixflow/approvals':
      // Alias → mevcut jenerik workflow onay gelen-kutusu.
      return const ApprovalsInboxScreen();
  }

  // A notification or a link to one record.
  if (_idAfter('/fixflow/tickets/', path) case final id?) {
    return FixflowTicketDetailScreen(ticketId: id);
  }
  if (_idAfter('/fixflow/maintenance/plans/', path) case final id?) {
    return FixflowMaintenancePlanScreen(planId: id);
  }
  if (_idAfter('/fixflow/kb/', path) case final id?) {
    return FixflowKbArticleScreen(articleId: id);
  }
  if (_idAfter('/fixflow/maintenance/', path) case final id?) {
    return FixflowJobScreen(
        entityType: FixflowConstants.maintenanceEntity, id: id);
  }
  return null;
}

/// The id (or code) in [path] behind [prefix]; null = none, or one of the
/// web's own pages there (`create`, `plans`, ...).
String? _idAfter(String prefix, String path) {
  final p = path.split('?').first;
  if (!p.toLowerCase().startsWith(prefix)) return null;
  final id = p
      .substring(prefix.length)
      .split('/')
      .firstWhere((s) => s.isNotEmpty, orElse: () => '');
  return const {'', 'new', 'create', 'plans'}.contains(id.toLowerCase()) ? null : id;
}

bool _registered = false;

/// FixFlow ekranlarını çekirdek [ScreenResolver]'a kaydet (bir kez, idempotent).
/// İlk shell render'ından ÖNCE `main()` içinde çağrılmalı. Yollar
/// `/fixflow/*` önekli olduğundan diğer domain resolver'larla çakışmaz.
void registerFixflowScreens() {
  if (_registered) return;
  ScreenResolver.addResolver(fixflowResolve);
  _registered = true;
}
