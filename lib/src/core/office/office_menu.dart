import '../menu/menu_item.dart';
import '../permission/permission_service.dart';
import 'office_services.dart';

/// Menu path of the office approvals inbox (the web's own path).
const String kOfficeApprovalsPath = '/office/approvals';

/// Text key of the entry: "Ofis onayları". Its own key on purpose — inside
/// the Ofis product the web calls the page `office.nav.approvals`
/// ("Onaylar"), which in another product's menu would read like that
/// product's own approvals.
const String kOfficeApprovalsTitleKey = 'office.mobile.nav_approvals';

/// The one office entry the other products' apps show. Staff only: a
/// customer (portal) account never sees it.
const MenuItem kOfficeApprovalsMenuItem = MenuItem(
  itemKey: 'office-mobile-approvals',
  title: kOfficeApprovalsTitleKey,
  icon: 'bi-check2-square',
  path: kOfficeApprovalsPath,
  roles: [CoarseRoles.admin, CoarseRoles.manager, CoarseRoles.user],
  sortOrder: 9000,
);

/// [MenuExtraProvider] of Protoolbag Ofis: the approvals entry, ONLY when the
/// server says the tenant has the product
/// ([OfficeAccessService.isOpen] → `fn_office_switches().enabled`). Not
/// entitled, switched off, an error or no answer → no entry.
Future<List<MenuItem>> officeMenuExtras({
  required String platformId,
  required bool forceRefresh,
}) async {
  final open = await OfficeServices.access.isOpen(forceRefresh: forceRefresh);
  return open ? const [kOfficeApprovalsMenuItem] : const [];
}
