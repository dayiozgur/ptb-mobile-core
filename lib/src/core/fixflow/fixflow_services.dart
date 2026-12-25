import 'package:supabase_flutter/supabase_flutter.dart';

import '../di/service_locator.dart';
import 'fixflow_job_service.dart';
import 'fixflow_job_writes.dart';
import 'fixflow_kb_service.dart';
import 'fixflow_maintenance_plan_service.dart';
import 'fixflow_plan_service.dart';
import 'fixflow_status_service.dart';
import 'fixflow_ticket_service.dart';
import 'fixflow_work_order_service.dart';
import 'fixflow_work_request_service.dart';

/// FixFlow servis erişimi — `service_locator.dart`'a dokunmadan, ilk
/// kullanımda `sl<SupabaseClient>()` ile tembel kurulur. Testler [override]
/// ile sahte servis verir; [reset] ile temizler.
class FixflowServices {
  FixflowServices._();

  static FixflowStatusService? _status;
  static FixflowTicketService? _tickets;
  static FixflowWorkRequestService? _workRequests;
  static FixflowWorkOrderService? _workOrders;
  static FixflowPlanService? _plan;
  static FixflowJobService? _jobs;
  static FixflowJobWrites? _writes;
  static FixflowMaintenancePlanService? _maintenancePlans;
  static FixflowKbService? _kb;

  static SupabaseClient get _client => sl<SupabaseClient>();

  static FixflowStatusService get status =>
      _status ??= FixflowStatusService(supabase: _client);

  static FixflowTicketService get tickets =>
      _tickets ??= FixflowTicketService(supabase: _client);

  static FixflowWorkRequestService get workRequests =>
      _workRequests ??= FixflowWorkRequestService(supabase: _client);

  static FixflowWorkOrderService get workOrders =>
      _workOrders ??= FixflowWorkOrderService(supabase: _client);

  static FixflowPlanService get plan =>
      _plan ??= FixflowPlanService(supabase: _client);

  static FixflowJobService get jobs => _jobs ??= FixflowJobService();

  static FixflowJobWrites get writes => _writes ??= FixflowJobWrites();

  static FixflowMaintenancePlanService get maintenancePlans =>
      _maintenancePlans ??= FixflowMaintenancePlanService();

  static FixflowKbService get kb => _kb ??= FixflowKbService();

  /// Test/özel kurulum için servisleri değiştir (verilmeyenler korunur).
  static void override({
    FixflowStatusService? status,
    FixflowTicketService? tickets,
    FixflowWorkRequestService? workRequests,
    FixflowWorkOrderService? workOrders,
    FixflowPlanService? plan,
    FixflowJobService? jobs,
    FixflowJobWrites? writes,
    FixflowMaintenancePlanService? maintenancePlans,
    FixflowKbService? kb,
  }) {
    if (status != null) _status = status;
    if (tickets != null) _tickets = tickets;
    if (workRequests != null) _workRequests = workRequests;
    if (workOrders != null) _workOrders = workOrders;
    if (plan != null) _plan = plan;
    if (jobs != null) _jobs = jobs;
    if (writes != null) _writes = writes;
    if (maintenancePlans != null) _maintenancePlans = maintenancePlans;
    if (kb != null) _kb = kb;
  }

  /// Tüm örnekleri bırak (oturum/tenant değişimi, testler).
  static void reset() {
    _status = null;
    _tickets = null;
    _workRequests = null;
    _workOrders = null;
    _plan = null;
    _jobs = null;
    _writes = null;
    _maintenancePlans = null;
    _kb = null;
  }
}
