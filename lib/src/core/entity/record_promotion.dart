import 'package:supabase_flutter/supabase_flutter.dart';

import '../di/service_locator.dart';
import '../errors/access_errors.dart';
import '../errors/exceptions.dart';
import '../localization/localization_service.dart';
import '../utils/logger.dart';
import 'approval_waiting_status.dart';
import 'status_transition_rules.dart';

/// The second step of creating a record.
///
/// `form-submit` stores a form ANSWER (`is_standalone = false`). A record of a
/// standalone type is that same row turned into a record, which the client
/// does itself right after (web `ptb-entity-create` →
/// `promoteToStandaloneEntity`). Without it the row is in no list, has no
/// number and is outside the status rules.
class RecordPromotion {
  /// The row `form-submit` wrote (`data.submissionId`); it becomes the record.
  final String submissionId;
  final String entityType;

  /// The values as they were sent (field code → value).
  final Map<String, dynamic> values;

  /// `form-submit` answered with status `draft`: the record stays a draft.
  final bool isDraft;

  /// `form-submit` answered with status `pending_approval`: the record keeps
  /// waiting for its approval ([approvalWaitingStatus]).
  final bool waitsForApproval;

  /// The organisation that was active when the person saved; null = the row
  /// keeps the one `form-submit` gave it (the person's own).
  final String? organizationId;

  /// The project (or parent record) the new record belongs to; the web writes
  /// it as `parent_entity_id`. Null = none (types without a project).
  final String? parentEntityId;

  const RecordPromotion({
    required this.submissionId,
    required this.entityType,
    required this.values,
    this.isDraft = false,
    this.waitsForApproval = false,
    this.organizationId,
    this.parentEntityId,
  });

  static final RegExp _uuid = RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
      caseSensitive: false);

  String? _text(List<String> codes) {
    for (final code in codes) {
      final v = values[code];
      if (v is String) return v.isEmpty ? null : v;
    }
    return null;
  }

  String? _id(List<String> codes) {
    for (final code in codes) {
      final v = values[code];
      if (v is String && _uuid.hasMatch(v)) return v;
    }
    return null;
  }

  /// The columns the web writes, without the empty ones: the web writes null
  /// there, which is what the new row already holds, and a step that is
  /// repeated later must not wipe what somebody filled in meanwhile.
  /// [status] null = leave it.
  Map<String, dynamic> columns({String? status, String? userId}) {
    final subject = _text(const ['subject', 'title', 'name', 'customer_name']);
    final priority = _text(const ['priority']);
    final dueDate = _text(const ['due_date']);
    final assignedTo = _id(const ['assigned_to', 'assignee']);
    final organization =
        _id(const ['organization_id', 'organization']) ?? organizationId;
    final location = _id(const ['location_id', 'location']);
    return {
      'entity_type': entityType,
      'entity_id': submissionId, // a record refers to itself
      'is_standalone': true,
      if (status != null) 'status': status,
      if (subject != null) 'subject': subject,
      if (priority != null) 'priority': priority,
      if (assignedTo != null) 'assigned_to': assignedTo,
      if (dueDate != null) 'due_date': dueDate,
      if (organization != null) 'organization_id': organization,
      if (location != null) 'location_id': location,
      if (parentEntityId != null && parentEntityId!.isNotEmpty)
        'parent_entity_id': parentEntityId,
      'metadata': values,
      if (userId != null) 'updated_by': userId,
    };
  }
}

/// The form was SAVED, but the row was not (fully) turned into a record.
/// Repeat [promotion] with `EntityDataService.finishEntity`; sending the form
/// again under the same `clientRequestId` is safe too.
class EntityNotFinished implements Exception {
  final RecordPromotion promotion;

  /// What stopped the second step.
  final Object cause;

  const EntityNotFinished(this.promotion, this.cause);

  /// The server does not allow it: repeating cannot help.
  bool get isRefused => AccessErrors.isDenied(cause);

  /// Text for the person, from existing keys: "Saved." + why it is not done.
  String get message {
    final why = AccessErrors.actionMessage(
      cause,
      fallback: _t('sample_data.toast.failed',
          'The action could not be completed. Please try again.'),
    );
    return '${_t('entity.saved', 'Saved')}. $why';
  }

  static String _t(String key, String fallback) {
    if (!sl.isRegistered<LocalizationService>()) return fallback;
    final v = sl<LocalizationService>().translate(key);
    return v == key ? fallback : v;
  }

  @override
  String toString() =>
      'EntityNotFinished(${promotion.entityType}/${promotion.submissionId}: $cause)';
}

/// Carries out a [RecordPromotion] with the signed-in person's own rights
/// (row-level security and the triggers of `form_submissions` decide).
///
/// Safe to repeat: it reads the row first and does only what is missing, so a
/// record that already exists is never written a second time (its status may
/// have moved on since).
class RecordPromoter {
  final SupabaseClient _supabase;

  const RecordPromoter(this._supabase);

  Future<void> run(RecordPromotion p, {String? tenantId}) async {
    try {
      var row = await _read(p);
      if (row['is_standalone'] != true) row = await _promote(p, row, tenantId);
      await _giveCode(p, row, tenantId);
    } catch (e) {
      Logger.error('Record not finished (${p.entityType}/${p.submissionId})', e);
      throw EntityNotFinished(p, e);
    }
  }

  /// A row the person may not see cannot be finished by them.
  Future<Map<String, dynamic>> _read(RecordPromotion p) async {
    final row = await _supabase
        .from('form_submissions')
        .select('id, tenant_id, is_standalone, code, reviewed_at')
        .eq('id', p.submissionId)
        .maybeSingle();
    if (row == null) throw const AuthorizationException();
    return row;
  }

  Future<Map<String, dynamic>> _promote(
    RecordPromotion p,
    Map<String, dynamic> row,
    String? tenantId,
  ) async {
    // A late repeat: somebody already decided on the form. Keep the decision.
    final status =
        row['reviewed_at'] != null ? null : await _firstStatus(p, tenantId);
    final written = await _supabase
        .from('form_submissions')
        .update(p.columns(
          status: status,
          userId: _supabase.auth.currentUser?.id,
        ))
        .eq('id', p.submissionId)
        .not('is_standalone', 'is', true)
        .select('id, tenant_id, is_standalone, code');
    if (written.isNotEmpty) return written.first;
    // No row: another attempt was faster, or row-level security hides the row
    // from this update (PostgREST reports that as success).
    final now = await _read(p);
    if (now['is_standalone'] != true) throw const AuthorizationException();
    return now;
  }

  /// Web `resolveInitialStatus`: the type's first status, the tenant's own
  /// before the system's, else `open`. Unlike the web a failed read is an
  /// error (repeatable), not `open`. A record whose approval waits gets
  /// [approvalWaitingStatus] instead.
  Future<String> _firstStatus(RecordPromotion p, String? tenantId) async {
    if (p.isDraft) return 'draft';
    const system = StatusTransitionRules.systemTenantId;
    if (p.waitsForApproval) {
      final rows = await _supabase
          .from('status_definitions')
          .select('code, is_initial, tenant_id')
          .eq('entity_type', p.entityType)
          .eq('active', true)
          .inFilter('tenant_id', [tenantId ?? system, system]);
      return approvalWaitingStatus(rows, tenantId);
    }
    final row = await _supabase
        .from('status_definitions')
        .select('code')
        .eq('entity_type', p.entityType)
        .eq('is_initial', true)
        .eq('active', true)
        .or('tenant_id.eq.${tenantId ?? system},tenant_id.eq.$system')
        .order('is_system', ascending: true)
        .limit(1)
        .maybeSingle();
    return row?['code'] as String? ?? 'open';
  }

  /// The number: the insert trigger gives none to a form answer. A Studio
  /// number series has already set it in the update above.
  Future<void> _giveCode(
    RecordPromotion p,
    Map<String, dynamic> row,
    String? tenantId,
  ) async {
    final code = row['code'];
    if (code is String && code.isNotEmpty) return;
    await _supabase.rpc('generate_entity_code', params: {
      'p_submission_id': p.submissionId,
      'p_entity_type': p.entityType,
      'p_tenant_id': row['tenant_id'] ?? tenantId,
    });
  }
}
