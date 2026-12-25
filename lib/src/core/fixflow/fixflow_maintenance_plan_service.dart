import 'package:supabase_flutter/supabase_flutter.dart';

import '../connectivity/connection_error.dart';
import '../di/service_locator.dart';
import '../storage/cache_manager.dart';
import '../storage/last_known.dart';
import '../utils/logger.dart';
import 'fixflow_session.dart';

/// State of a maintenance plan, in the words of the web (`pm-plan.model.ts`
/// `planState`). An error beats everything; a paused plan stays paused.
enum FixflowPlanState { active, paused, ended, error }

/// A job a plan has opened.
typedef FixflowPlanJob = ({
  String id,
  String code,
  String name,
  String status,
  DateTime? on,
});

/// A preventive maintenance plan (`fixflow_pm_plans`). Its dates are never
/// worked out here: they come from `fn_fixflow_pm_preview`.
class FixflowMaintenancePlan {
  FixflowMaintenancePlan(this._row);

  final Map<String, dynamic> _row;

  String get id => '${_row['id']}';
  String get name => '${_row['name'] ?? ''}';
  String? get description => _text('description');
  String? get priority => _text('priority');
  String get freq => '${_row['freq']}';
  int get interval => (_row['interval_count'] as num?)?.toInt() ?? 1;

  /// ISO weekdays (1 = Monday) in the order of the week, each once.
  List<int> get weekdays {
    final days = {
      for (final d in (_row['by_weekday'] as List?) ?? const []) (d as num).toInt(),
    };
    return [
      for (var d = 1; d <= 7; d++)
        if (days.contains(d)) d,
    ];
  }

  /// The day of a monthly rule: the chosen one, or the day of the start date.
  int get monthday =>
      (_row['by_monthday'] as num?)?.toInt() ??
      DateTime.tryParse('${_row['start_date']}')?.day ??
      1;

  /// "09:00:00" of the database as "09:00".
  String? get startTime => _text('start_time')?.split(':').take(2).join(':');
  num? get durationHours => _row['estimated_duration_hours'] as num?;
  int? get leadTimeDays => (_row['lead_time_days'] as num?)?.toInt();
  int? get completeWithinDays =>
      (_row['complete_within_days'] as num?)?.toInt();
  DateTime? get startDate => DateTime.tryParse('${_row['start_date']}');
  DateTime? get endDate => DateTime.tryParse('${_row['end_date']}');
  String? get lastError => _text('last_error');
  bool get paused => _row['paused'] == true;

  /// Asset, area, location or site: the narrowest one that is set.
  String? get targetName => _text('_target');
  String? get siteName => _text('_site');
  String? get assigneeName => _text('_assignee');
  String? get checklistName => _text('_checklist');

  /// The next dates; null = they could not be read (which is not "none").
  List<DateTime>? get nextDates => switch (_row['_next']) {
        final List<dynamic> dates => [
            for (final d in dates)
              if (DateTime.tryParse('$d') case final date?) date,
          ],
        _ => null,
      };

  FixflowPlanState get state {
    if (lastError != null) return FixflowPlanState.error;
    if (paused) return FixflowPlanState.paused;
    if (endDate != null && (nextDates?.isEmpty ?? false)) {
      return FixflowPlanState.ended;
    }
    return FixflowPlanState.active;
  }

  String? _text(String key) {
    final v = _row[key];
    return v is String && v.trim().isNotEmpty ? v.trim() : null;
  }
}

/// Reads the maintenance plans of the workspace (web `PmPlanService.list`,
/// `get`, `preview`, `jobs`). The database decides who sees which plan. The
/// last answer is kept for a phone without a connection.
class FixflowMaintenancePlanService {
  FixflowMaintenancePlanService({
    SupabaseClient? supabase,
    FixflowSession? session,
    LastKnown? lastKnown,
  })  : _supabase = supabase,
        _ownSession = session,
        _lastKnown = lastKnown;

  final SupabaseClient? _supabase;
  final FixflowSession? _ownSession;
  final LastKnown? _lastKnown;

  static const int limit = 500;

  /// How many next dates the page of a plan shows (web `PM_PREVIEW_COUNT`).
  static const int previewCount = 8;

  /// Questions to the server at the same time: a phone has a thin line.
  static const int _atOnce = 8;

  SupabaseClient get _db => _supabase ?? sl<SupabaseClient>();
  FixflowSession get _session => _ownSession ?? AppFixflowSession(_db);
  LastKnown get _store => _lastKnown ?? LastKnown(sl<CacheManager>());

  String _key(String what) =>
      'fixflow.pm.${_session.tenantId ?? '-'}.${_session.userId ?? '-'}.$what';

  /// The active plans by name, each with its next date.
  Future<({List<FixflowMaintenancePlan> plans, DateTime? savedAt})>
      list() async {
    final answer = await _store.ask(_key('list'), () async {
      final rows = await _db
          .from('fixflow_pm_plans')
          .select('*')
          .eq('active', true)
          .order('name', ascending: true)
          .limit(limit);
      return _complete(rows, dates: 1);
    });
    return (
      plans: [
        for (final r in answer.value as List)
          FixflowMaintenancePlan(Map<String, dynamic>.from(r as Map)),
      ],
      savedAt: answer.savedAt,
    );
  }

  /// One plan with its next dates and the jobs it has opened; null = it is not
  /// there, or not for this person.
  Future<
      ({
        FixflowMaintenancePlan plan,
        List<FixflowPlanJob>? jobs,
        DateTime? savedAt
      })?> read(String id) async {
    final answer = await _store.ask(_key(id), () async {
      final row = await _db
          .from('fixflow_pm_plans')
          .select('*')
          .eq('id', id)
          .maybeSingle();
      if (row == null) return const <String, dynamic>{};
      final full = await _complete([row], dates: previewCount);
      return {
        'plan': full.single,
        'jobs': await _extra(
            'jobs',
            () async => await _db
                .from('maintenances')
                .select('id, code, name, status, pm_due_on')
                .eq('pm_plan_id', id)
                .eq('active', true)
                .order('pm_due_on', ascending: false)
                .limit(50)),
      };
    });
    final value = answer.value as Map;
    if (value['plan'] == null) return null;
    return (
      plan: FixflowMaintenancePlan(
          Map<String, dynamic>.from(value['plan'] as Map)),
      jobs: switch (value['jobs']) {
        final List<dynamic> rows => [
            for (final r in rows)
              (
                id: '${r['id']}',
                code: '${r['code'] ?? ''}',
                name: '${r['name'] ?? ''}',
                status: '${r['status'] ?? ''}',
                on: DateTime.tryParse('${r['pm_due_on']}'),
              ),
          ],
        _ => null,
      },
      savedAt: answer.savedAt,
    );
  }

  /// Plans whose unit of repetition is known, with the names and next dates.
  Future<List<Map<String, dynamic>>> _complete(
      List<Map<String, dynamic>> rows,
      {required int dates}) async {
    final plans = [
      for (final r in rows)
        if (const {'day', 'week', 'month'}.contains(r['freq'])) {...r},
    ];
    Set<String> ids(String column) => {
          for (final p in plans)
            if (p[column] case final String id) id,
        };
    final names = await Future.wait([
      for (final (table, column) in const [
        ('items', 'item_id'),
        ('units', 'unit_id'),
        ('locations', 'location_id'),
        ('sites', 'site_id'),
        ('form_templates', 'checklist_template_id'),
      ])
        _names(table, ids(column)),
      _staffNames(ids('assigned_staff_id')),
    ]);
    for (final p in plans) {
      String? name(int i, String column) => names[i][p[column]];
      p['_target'] = name(0, 'item_id') ??
          name(1, 'unit_id') ??
          name(2, 'location_id') ??
          name(3, 'site_id');
      p['_site'] = name(3, 'site_id');
      p['_checklist'] = name(4, 'checklist_template_id');
      p['_assignee'] = name(5, 'assigned_staff_id');
    }
    // A paused plan opens nothing: the web shows no date for it.
    final running = [
      for (final p in plans)
        if (p['paused'] != true) p,
    ];
    for (var i = 0; i < running.length; i += _atOnce) {
      await Future.wait([
        for (final p in running.skip(i).take(_atOnce))
          _next(p, dates).then((d) => p['_next'] = d),
      ]);
    }
    return plans;
  }

  /// `fn_fixflow_pm_preview` with exactly what the web sends.
  Future<List<dynamic>?> _next(Map<String, dynamic> row, int count) {
    final plan = FixflowMaintenancePlan(row);
    return _extra('next dates', () async {
      final res =
          await _db.rpc<dynamic>('fn_fixflow_pm_preview', params: {
        'p_freq': plan.freq,
        'p_interval': plan.interval,
        'p_start': row['start_date'],
        if (plan.freq == 'week') 'p_weekdays': plan.weekdays,
        if (plan.freq == 'month' && row['by_monthday'] != null)
          'p_monthday': row['by_monthday'],
        if (row['end_date'] != null) 'p_end': row['end_date'],
        'p_count': count,
      });
      return res is List ? res : const <dynamic>[];
    });
  }

  Future<Map<String, String>> _names(String table, Set<String> ids) async {
    if (ids.isEmpty) return const {};
    final rows = await _extra(
        table,
        () async => await _db
            .from(table)
            .select('id, name')
            .inFilter('id', ids.toList()));
    return {
      for (final r in rows ?? const [])
        if (_first([r['name']]) case final name?) '${r['id']}': name,
    };
  }

  /// Name of a staff member as the web gives it: profile (full name, user
  /// name, e-mail), then the staff row.
  Future<Map<String, String>> _staffNames(Set<String> ids) async {
    if (ids.isEmpty) return const {};
    final staff = await _extra(
            'staffs',
            () async => await _db
                .from('staffs')
                .select('id, profile_id, name')
                .inFilter('id', ids.toList())) ??
        const [];
    final profileIds = {
      for (final s in staff)
        if (s['profile_id'] case final String id) id,
    };
    final profiles = {
      for (final p in profileIds.isEmpty
          ? const <dynamic>[]
          : await _extra(
                  'profiles',
                  () async => await _db
                      .from('profiles')
                      .select('id, full_name, username, email')
                      .inFilter('id', profileIds.toList())) ??
              const <dynamic>[])
        p['id']: p as Map,
    };
    return {
      for (final s in staff)
        if (_first([
          profiles[s['profile_id']]?['full_name'],
          profiles[s['profile_id']]?['username'],
          profiles[s['profile_id']]?['email'],
          s['name'],
        ])
            case final name?)
          '${s['id']}': name,
    };
  }

  static String? _first(List<Object?> candidates) {
    for (final c in candidates) {
      if (c is String && c.trim().isNotEmpty) return c.trim();
    }
    return null;
  }

  /// What the page can do without; null = it could not be read. A lost
  /// connection is not caught: half an answer is not kept as a whole one.
  Future<List<dynamic>?> _extra(
      String what, Future<List<dynamic>> Function() read) async {
    try {
      return await read();
    } catch (e) {
      if (isConnectionError(e)) rethrow;
      Logger.warning('FixFlow maintenance plans: $what not read: $e');
      return null;
    }
  }
}
