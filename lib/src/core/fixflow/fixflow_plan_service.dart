import 'package:supabase_flutter/supabase_flutter.dart';

import '../connectivity/connection_error.dart';
import '../di/service_locator.dart';
import '../sla/sla_clock.dart';
import '../storage/cache_manager.dart';
import '../storage/last_known.dart';
import '../time/app_clock.dart';
import '../utils/logger.dart';
import 'fixflow_job.dart';
import 'fixflow_models.dart';
import 'fixflow_session.dart';

/// Where a job stands in the day of a technician, in the order it is shown.
enum FixflowJobGroup { running, late, today, later }

/// The jobs of the signed-in person.
class FixflowPlan {
  const FixflowPlan({
    required this.jobs,
    required this.places,
    required this.slaDefinitions,
    required this.tenantId,
    this.savedAt,
  });

  final List<FixflowJob> jobs;

  /// Site id -> place and contact.
  final Map<String, FixflowPlace> places;
  final List<SlaDefinition> slaDefinitions;
  final String? tenantId;

  /// The answer is an old one, read at this time; null = it is the answer of
  /// the server now.
  final DateTime? savedAt;

  /// Work that has begun (web `maintenance.service.ts`: "in progress =
  /// 'in_progress'").
  static const String runningStatus = 'in_progress';

  SlaStatus? slaOf(FixflowJob job, DateTime now) =>
      job.slaAt(now, slaDefinitions, tenantId: tenantId);

  FixflowJobGroup groupOf(FixflowJob job, DateTime now) {
    if (job.status == runningStatus) return FixflowJobGroup.running;
    final today = AppClock.ymd(now);
    final start = job.start, due = job.dueDate;
    if ((due != null && due.isBefore(now)) ||
        (start != null && AppClock.ymd(start).compareTo(today) < 0) ||
        slaOf(job, now)?.level == SlaLevel.breached) {
      return FixflowJobGroup.late;
    }
    final day = start ?? due;
    return day != null && AppClock.ymd(day) == today
        ? FixflowJobGroup.today
        : FixflowJobGroup.later;
  }

  /// Running, late, today by hour, then the rest by day; a job without a date
  /// comes last. Empty groups are left out.
  List<(FixflowJobGroup, List<FixflowJob>)> groupsAt(DateTime now) {
    final by = <FixflowJobGroup, List<FixflowJob>>{};
    for (final j in jobs) {
      (by[groupOf(j, now)] ??= []).add(j);
    }
    int compare(DateTime? a, DateTime? b) => a == null || b == null
        ? (a == null ? 1 : 0) - (b == null ? 1 : 0)
        : a.compareTo(b);
    for (final MapEntry(key: group, value: list) in by.entries) {
      // Late: what should have been done first. Otherwise: by the plan.
      DateTime? when(FixflowJob j) => group == FixflowJobGroup.late
          ? (j.dueDate ?? j.start ?? j.createdAt)
          : (j.start ?? j.dueDate);
      list.sort((a, b) {
        final c = compare(when(a), when(b));
        return c != 0 ? c : a.displayCode.compareTo(b.displayCode);
      });
    }
    return [
      for (final g in FixflowJobGroup.values)
        if (by[g] case final list?) (g, list),
    ];
  }
}

/// **My plan**: the open tickets and maintenances of the signed-in person, from
/// the source of the web's planning board (`dispatch.service.ts` `jobs()`):
/// the same tables, `active`, not in a final status of the catalogue, at most
/// 500 a kind. A ticket belongs to a profile (`assigned_to`), a maintenance to
/// a staff member (`assigned_staff_id`).
///
/// Every answer is kept on the device (encrypted). Without a connection the
/// last one is given with its age ([FixflowPlan.savedAt]).
class FixflowPlanService {
  FixflowPlanService({
    required SupabaseClient supabase,
    FixflowSession? session,
    LastKnown? lastKnown,
    DateTime Function()? clock,
  })  : _supabase = supabase,
        _session = session ?? AppFixflowSession(supabase),
        _lastKnown = lastKnown,
        _clock = clock ?? DateTime.now;

  final SupabaseClient _supabase;
  final FixflowSession _session;
  final LastKnown? _lastKnown;
  final DateTime Function() _clock;

  static const int limit = 500;

  LastKnown? get _store =>
      _lastKnown ??
      (sl.isRegistered<CacheManager>() ? LastKnown(sl<CacheManager>()) : null);

  /// The person and the workspace: never somebody else's plan.
  String get _key =>
      'fixflow.plan.${_session.tenantId ?? '-'}.${_session.userId ?? '-'}';

  /// The plan of now, or the last known one when the server does not answer.
  /// Throws when there is neither, and when the server refuses.
  Future<FixflowPlan> load() async {
    try {
      final raw = await _read();
      await _store?.write(_key, raw);
      return _plan(raw, null);
    } catch (e) {
      if (!isConnectionError(e)) rethrow;
      final last = await lastKnown();
      if (last == null) rethrow;
      return last;
    }
  }

  /// The last answer of the server, with the time it was read.
  Future<FixflowPlan?> lastKnown() async {
    final hit = await _store?.read(_key);
    final value = hit?.value;
    if (hit == null || value is! Map) return null;
    try {
      return _plan(
          Map<String, dynamic>.from(value), _clock().subtract(hit.age));
    } catch (e) {
      Logger.warning('FixFlow plan: the kept answer is not readable: $e');
      return null;
    }
  }

  Future<Map<String, dynamic>> _read() async {
    final uid = _session.userId;
    if (uid == null) throw StateError('nobody is signed in');
    final closed = await Future.wait([
      _finalCodes(FixflowConstants.ticketEntity),
      _finalCodes(FixflowConstants.maintenanceEntity),
    ]);
    final staff = await _supabase
        .from('staffs')
        .select('id')
        .eq('profile_id', uid)
        .eq('active', true);
    final staffIds = [for (final r in staff) '${r['id']}'];
    final rows = await Future.wait<List<Map<String, dynamic>>>([
      _open('tickets', '*, priorities!priority_id(code, name, color)',
          closed[0], (q) => q.eq('assigned_to', uid)),
      if (staffIds.isNotEmpty)
        _open('maintenances', '*', closed[1],
            (q) => q.inFilter('assigned_staff_id', staffIds)),
    ]);
    final jobs = rows.expand((r) => r);
    final siteIds = {
      for (final r in jobs)
        if (r['site_id'] != null) '${r['site_id']}',
    };
    return {
      'tickets': rows[0],
      'maintenances': rows.length > 1 ? rows[1] : const [],
      'sites': await _sites(siteIds),
      'sla': await _definitions(),
    };
  }

  /// Whether work is open is the word of the server, never a guess: when it
  /// cannot be asked there is no plan.
  Future<List<String>> _finalCodes(String entityType) async {
    final res = await _supabase.rpc<dynamic>('fn_status_final_codes', params: {
      'p_entity_type': entityType,
      'p_tenant': _session.tenantId,
    });
    return [for (final code in res as List) '$code'];
  }

  Future<List<Map<String, dynamic>>> _open(
    String table,
    String columns,
    List<String> closed,
    PostgrestFilterBuilder<PostgrestList> Function(
            PostgrestFilterBuilder<PostgrestList>)
        mine,
  ) async {
    var q = mine(_supabase.from(table).select(columns).eq('active', true));
    if (_session.tenantId case final tenant?) q = q.eq('tenant_id', tenant);
    if (closed.isNotEmpty) q = q.not('status', 'in', '(${closed.join(',')})');
    final res =
        await q.order('due_date', ascending: true, nullsFirst: false).limit(limit);
    return [for (final r in res) Map<String, dynamic>.from(r)];
  }

  /// Names and contacts are an extra: without them the plan still works.
  Future<List<Map<String, dynamic>>> _sites(Set<String> ids) => _extra(
      'sites',
      ids.isEmpty
          ? null
          : () => _supabase
              .from('sites')
              .select(FixflowPlace.columns)
              .inFilter('id', ids.toList()));

  Future<List<Map<String, dynamic>>> _definitions() {
    final tenant = _session.tenantId;
    return _extra(
      'sla_definitions',
      tenant == null
          ? null
          : () => _supabase
              .from('sla_definitions')
              .select('*')
              .inFilter('entity_type', [
                FixflowConstants.ticketEntity,
                FixflowConstants.maintenanceEntity,
              ])
              .eq('active', true)
              .inFilter('tenant_id', [tenant, kSlaSystemTenantId]),
    );
  }

  Future<List<Map<String, dynamic>>> _extra(
      String what, Future<List<dynamic>> Function()? read) async {
    if (read == null) return const [];
    try {
      return [
        for (final r in await read()) Map<String, dynamic>.from(r as Map),
      ];
    } catch (e) {
      if (isConnectionError(e)) rethrow; // half a plan is not kept as a whole
      Logger.warning('FixFlow plan: $what could not be read: $e');
      return const [];
    }
  }

  FixflowPlan _plan(Map<String, dynamic> raw, DateTime? savedAt) {
    List<Map<String, dynamic>> rows(String k) => [
          for (final r in (raw[k] as List?) ?? const [])
            Map<String, dynamic>.from(r as Map),
        ];
    final places = {
      for (final r in rows('sites')) '${r['id']}': FixflowPlace.fromJson(r),
    };
    Map<String, dynamic> named(Map<String, dynamic> r) => {
          ...r,
          'sites': {'name': places['${r['site_id']}']?.name},
        };
    return FixflowPlan(
      jobs: [
        for (final r in rows('tickets'))
          FixflowJob.ofTicket(FixflowTicket.fromJson(named(r))),
        for (final r in rows('maintenances'))
          FixflowJob.ofMaintenance(FixflowMaintenance.fromJson(named(r))),
      ],
      places: places,
      slaDefinitions: rows('sla').map(SlaDefinition.fromJson).toList(),
      tenantId: _session.tenantId,
      savedAt: savedAt,
    );
  }
}
