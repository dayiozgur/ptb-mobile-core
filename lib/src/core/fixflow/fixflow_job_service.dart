import 'package:supabase_flutter/supabase_flutter.dart';

import '../connectivity/connection_error.dart';
import '../di/service_locator.dart';
import '../storage/cache_manager.dart';
import '../storage/last_known.dart';
import '../utils/logger.dart';
import 'fixflow_job.dart';
import 'fixflow_models.dart';
import 'fixflow_services.dart';
import 'fixflow_session.dart';

/// One job as its page shows it: a ticket or a maintenance, and how old the
/// answer is.
class FixflowJobDetail {
  const FixflowJobDetail({
    required this.job,
    this.ticket,
    this.maintenance,
    this.isMine = false,
    this.savedAt,
  });

  final FixflowJob job;

  /// Exactly one of the two, unless only the row of the plan is known.
  final FixflowTicket? ticket;
  final FixflowMaintenance? maintenance;

  /// The signed-in person does this job (the rule of the database for who may
  /// add parts and labour without `fixflow.workorder.manage`).
  final bool isMine;

  /// The answer is an old one, read at this time; null = the server's now.
  final DateTime? savedAt;
}

/// Reads one job, its place and its contact. Without a connection: the last
/// answer, then what the plan of the day knows of it.
class FixflowJobService {
  FixflowJobService({
    SupabaseClient? supabase,
    FixflowSession? session,
    LastKnown? lastKnown,
    DateTime Function()? clock,
  })  : _supabase = supabase,
        _ownSession = session,
        _lastKnown = lastKnown,
        _clock = clock ?? DateTime.now;

  final SupabaseClient? _supabase;
  final FixflowSession? _ownSession;
  final LastKnown? _lastKnown;
  final DateTime Function() _clock;

  SupabaseClient get _db => _supabase ?? sl<SupabaseClient>();
  FixflowSession get _session => _ownSession ?? AppFixflowSession(_db);

  LastKnown? get _store =>
      _lastKnown ??
      (sl.isRegistered<CacheManager>() ? LastKnown(sl<CacheManager>()) : null);

  String _key(String what, String id) =>
      'fixflow.$what.${_session.tenantId ?? '-'}.${_session.userId ?? '-'}.$id';

  /// The job; null = it is not there, or not for this person. Throws when it
  /// cannot be read and nothing is known of it.
  Future<FixflowJobDetail?> read(String entityType, String id) =>
      entityType == FixflowConstants.maintenanceEntity
          ? _readMaintenance(id)
          : _readTicket(id);

  Future<FixflowJobDetail?> _readTicket(String id) async {
    try {
      final t = await FixflowServices.tickets.getTicket(id);
      return t == null ? null : _ofTicket(t, null);
    } catch (e) {
      final kept = await FixflowServices.tickets.cachedTicket(id);
      if (kept != null) return _ofTicket(kept.value, kept.savedAt);
      final known = await _fromPlan(FixflowConstants.ticketEntity, id, e);
      if (known == null) rethrow;
      return known;
    }
  }

  FixflowJobDetail _ofTicket(FixflowTicket t, DateTime? savedAt) =>
      FixflowJobDetail(
        job: FixflowJob.ofTicket(t),
        ticket: t,
        isMine: t.assignedTo != null && t.assignedTo == _userId,
        savedAt: savedAt,
      );

  String? get _userId {
    if (_ownSession == null && _supabase == null &&
        !sl.isRegistered<SupabaseClient>()) {
      return null;
    }
    return _session.userId;
  }

  Future<FixflowJobDetail?> _readMaintenance(String id) async {
    final key = _key('maintenance', id);
    try {
      final row = await _db
          .from('maintenances')
          .select('*')
          .eq('active', true)
          .eq('id', id)
          .maybeSingle();
      if (row == null) return null;
      final mine = await _isMyStaff(row['assigned_staff_id'] as String?);
      final kept = {...row, 'mine': mine};
      await _store?.write(key, kept);
      return _ofMaintenance(kept, null);
    } catch (e) {
      if (!isConnectionError(e)) rethrow;
      final hit = await _store?.read(key);
      if (hit?.value case final Map<dynamic, dynamic> row) {
        return _ofMaintenance(
            Map<String, dynamic>.from(row), _clock().subtract(hit!.age));
      }
      final known = await _fromPlan(FixflowConstants.maintenanceEntity, id, e);
      if (known == null) rethrow;
      return known;
    }
  }

  FixflowJobDetail _ofMaintenance(
      Map<String, dynamic> row, DateTime? savedAt) {
    final m = FixflowMaintenance.fromJson(row);
    return FixflowJobDetail(
      job: FixflowJob.ofMaintenance(m),
      maintenance: m,
      isMine: row['mine'] == true,
      savedAt: savedAt,
    );
  }

  /// A maintenance belongs to a staff member (`assigned_staff_id`), and a
  /// person may be more than one.
  Future<bool> _isMyStaff(String? staffId) async {
    final uid = _session.userId;
    if (staffId == null || uid == null) return false;
    final rows = await _db
        .from('staffs')
        .select('id')
        .eq('profile_id', uid)
        .eq('active', true);
    return rows.any((r) => r['id'] == staffId);
  }

  /// A job that was never opened on this phone still stands in the plan.
  Future<FixflowJobDetail?> _fromPlan(
      String entityType, String id, Object error) async {
    if (!isConnectionError(error)) return null;
    final plan = await FixflowServices.plan.lastKnown();
    for (final j in plan?.jobs ?? const <FixflowJob>[]) {
      if (j.entityType == entityType && (j.id == id || j.code == id)) {
        return FixflowJobDetail(job: j, isMine: true, savedAt: plan!.savedAt);
      }
    }
    return null;
  }

  /// Where the job is and whom to call; null = not known. An extra: the page
  /// works without it.
  Future<FixflowPlace?> placeOf(String? siteId) async {
    if (siteId == null) return null;
    try {
      final key = _key('place', siteId);
      try {
        final row = await _db
            .from('sites')
            .select(FixflowPlace.columns)
            .eq('id', siteId)
            .maybeSingle();
        if (row == null) return null;
        await _store?.write(key, row);
        return FixflowPlace.fromJson(row);
      } catch (e) {
        if (!isConnectionError(e)) rethrow;
        final kept = (await _store?.read(key))?.value;
        if (kept is Map) {
          return FixflowPlace.fromJson(Map<String, dynamic>.from(kept));
        }
        return (await FixflowServices.plan.lastKnown())?.places[siteId];
      }
    } catch (e) {
      Logger.warning('FixFlow: the place of a job could not be read: $e');
      return null;
    }
  }
}
