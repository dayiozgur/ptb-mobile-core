import 'package:flutter/material.dart';

import '../../core/menu/menu_extras.dart';
import '../../core/menu/menu_item.dart';
import '../../core/office/office_menu.dart';
import '../shell/screen_resolver.dart';
import 'office_approvals_inbox_screen.dart';

/// Protoolbag Ofis screen resolver — binds the `platform_menu_items` paths of
/// the OFFICE product (menu_source='db', shared with the web) to mobile
/// screens.
///
/// Exact matches only. `/office/approvals` (agents' proposals) and
/// `/office/review` (results to review, hand-overs) both open the ONE mobile
/// inbox, which lists all three. Every other office path (`/office`,
/// `/office/agents`, `/office/design` …) answers null → no mobile screen yet.
Widget? officeResolve(MenuItem item) {
  final path = item.path;
  if (path == null || path.isEmpty) return null;
  final p = path.split('?').first.toLowerCase().replaceAll(RegExp(r'/+$'), '');

  switch (p) {
    case '/office/approvals':
    case '/office/review':
      return const OfficeApprovalsInboxScreen();
  }
  return null;
}

bool _registered = false;

/// Registers the office screens with the core [ScreenResolver] and the
/// "Ofis onayları" entry with [MenuExtras] (once, idempotent). Call it in
/// `main()` BEFORE the first shell render. The paths carry the `/office/`
/// prefix, so they never collide with another product's resolver.
///
/// The entry is added to the active platform's menu (drawer, modules, my
/// space) only while the server says the tenant has Protoolbag Ofis
/// ([officeMenuExtras]); otherwise the menu is exactly the DB menu.
void registerOfficeScreens() {
  if (_registered) return;
  ScreenResolver.addResolver(officeResolve);
  MenuExtras.addProvider(officeMenuExtras);
  _registered = true;
}
