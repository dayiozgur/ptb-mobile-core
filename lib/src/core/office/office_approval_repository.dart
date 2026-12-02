import 'package:supabase_flutter/supabase_flutter.dart';

import 'office_models.dart';

/// The one door from the mobile office inbox to the server — the signed-in
/// person's own client (row rules apply, no service role). Same calls as the
/// web product (`libs/@ptb/office` `OfficeApprovalService` /
/// `OfficeWorkService` + `AiAssistantService.confirmAction`):
///
/// | Call | Server piece |
/// |---|---|
/// | [approvals] | `fn_office_approvals()` |
/// | [takeProposal] | `fn_office_proposal_take(p_request)` |
/// | [confirmProposal] | Edge Function `ai-assistant`, mode `confirm_action` |
/// | [workState] | `fn_office_work_state()` |
/// | [reviewInbox] | `fn_office_review_inbox()` |
/// | [reviewTask] | `fn_office_task_review(p_task, p_decision, p_note, p_points)` |
/// | [decideHandover] | `fn_office_handover_decide(p_handover, p_approve)` |
///
/// Functions only, never tables. Every failure is an [OfficeException].
class OfficeApprovalRepository {
  final SupabaseClient _supabase;

  OfficeApprovalRepository({required SupabaseClient supabase})
      : _supabase = supabase;

  static const String fnApprovals = 'fn_office_approvals';
  static const String fnProposalTake = 'fn_office_proposal_take';
  static const String fnWorkState = 'fn_office_work_state';
  static const String fnReviewInbox = 'fn_office_review_inbox';
  static const String fnTaskReview = 'fn_office_task_review';
  static const String fnHandoverDecide = 'fn_office_handover_decide';

  /// The Edge Function that executes / cancels a staged action.
  static const String confirmFunction = 'ai-assistant';

  /// Open proposals the caller may decide, oldest first.
  Future<List<OfficeProposal>> approvals() async {
    final data = await _guard(() => _supabase.rpc(fnApprovals));
    final list = _rows(data).map(OfficeProposal.fromJson).toList();
    list.sort(_byDate((p) => p.createdAt));
    return list;
  }

  /// Makes the caller the designated approver of a proposal.
  Future<void> takeProposal(String requestId) async {
    await _guard(
      () => _supabase.rpc(fnProposalTake, params: {'p_request': requestId}),
    );
  }

  /// Approves (`approve` = true) or rejects a proposal through the existing
  /// confirm call. The server reads the parameters from the staged row; the
  /// client sends the id and the decision only.
  Future<OfficeProposalOutcome> confirmProposal(
    String requestId, {
    required bool approve,
  }) async {
    final Object? data;
    try {
      final res = await _supabase.functions.invoke(
        confirmFunction,
        body: {
          'mode': 'confirm_action',
          'request_id': requestId,
          'decision': approve ? 'confirm' : 'cancel',
        },
      );
      data = res.data;
    } on FunctionException catch (e) {
      throw _fromFunction(e);
    } catch (e) {
      throw OfficeException(OfficeErrorKind.network, e.toString());
    }
    final body = data is Map ? Map<String, dynamic>.from(data) : const <String, dynamic>{};
    if (body['ok'] == true) {
      return approve ? OfficeProposalOutcome.applied : OfficeProposalOutcome.rejected;
    }
    throw _fromActionError(body['error']?.toString());
  }

  /// `{ ready, max_rounds }` of "work for agents", or null when those
  /// functions do not exist in this environment.
  Future<({bool ready, int maxRounds})?> workState() async {
    try {
      final data = await _guard(() => _supabase.rpc(fnWorkState));
      if (data is! Map || data['ready'] != true) return null;
      final max = data['max_rounds'];
      return (ready: true, maxRounds: max is num && max > 0 ? max.toInt() : 3);
    } on OfficeException catch (e) {
      if (e.kind == OfficeErrorKind.notReady) return null;
      rethrow;
    }
  }

  /// Results that wait for the caller's review + hand-over proposals the
  /// caller may decide.
  Future<({List<OfficeReviewTask> reviews, List<OfficeHandover> handovers})>
      reviewInbox() async {
    final data = await _guard(() => _supabase.rpc(fnReviewInbox));
    final map = data is Map ? data : const {};
    final reviews = _rows(map['reviews']).map(OfficeReviewTask.fromJson).toList()
      ..sort(_byDate((r) => r.updatedAt));
    final handovers = _rows(map['handovers']).map(OfficeHandover.fromJson).toList()
      ..sort(_byDate((h) => h.createdAt));
    return (reviews: reviews, handovers: handovers);
  }

  /// Accepts a result (`accept`) or sends it back with a note (`send_back`).
  /// No acceptance points are sent (the web board does the same; the points
  /// are ticked on the web task page).
  Future<void> reviewTask(
    String taskId, {
    required bool accept,
    String? note,
  }) async {
    await _guard(
      () => _supabase.rpc(fnTaskReview, params: {
        'p_task': taskId,
        'p_decision': accept ? 'accept' : 'send_back',
        'p_note': note,
        'p_points': null,
      }),
    );
  }

  /// Approves or rejects an agent's hand-over proposal.
  Future<void> decideHandover(String handoverId, {required bool approve}) async {
    await _guard(
      () => _supabase.rpc(fnHandoverDecide, params: {
        'p_handover': handoverId,
        'p_approve': approve,
      }),
    );
  }

  // ── helpers ────────────────────────────────────────────────────────────

  Future<Object?> _guard(Future<dynamic> Function() call) async {
    try {
      return await call() as Object?;
    } on PostgrestException catch (e) {
      throw officeErrorFromPostgrest(e.message, e.code);
    } on OfficeException {
      rethrow;
    } catch (e) {
      throw OfficeException(OfficeErrorKind.network, e.toString());
    }
  }

  static List<Map<String, dynamic>> _rows(Object? data) => data is List
      ? data.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList()
      : const [];

  static int Function(T, T) _byDate<T>(DateTime? Function(T) at) => (a, b) {
        final x = at(a), y = at(b);
        if (x == null || y == null) return x == null ? (y == null ? 0 : 1) : -1;
        return x.compareTo(y);
      };

  OfficeException _fromFunction(FunctionException e) {
    final d = e.details;
    final code = d is Map && d['code'] is String ? d['code'] as String : null;
    final msg = d is Map
        ? (d['error'] ?? d['message'])?.toString()
        : (d is String && d.isNotEmpty ? d : null);
    if (e.status == 402 || code == 'ERR_ENTITLEMENT') {
      return OfficeException(OfficeErrorKind.license, msg ?? 'license', code: code);
    }
    if (e.status == 401 || e.status == 403) {
      return OfficeException(OfficeErrorKind.forbidden, msg ?? 'HTTP ${e.status}', code: code);
    }
    // 502 = the action itself failed in the database: its message is the
    // answer the web card shows.
    final known = msg == null ? null : _kindByMessage[msg.trim()];
    if (known != null) return OfficeException(known, msg!, code: code);
    return OfficeException(
      OfficeErrorKind.other,
      msg ?? 'HTTP ${e.status}',
      code: code,
      detail: e.status == 502 ? msg : null,
    );
  }

  /// `{ ok: false, error }` of the confirm call.
  OfficeException _fromActionError(String? error) {
    final e = error?.trim() ?? '';
    if (e == 'expired' || e == 'not_pending' || e == 'not_found') {
      return OfficeException(OfficeErrorKind.proposalGone, e);
    }
    final known = _kindByMessage[e];
    if (known != null) return OfficeException(known, e);
    return OfficeException(
      OfficeErrorKind.other,
      e.isEmpty ? 'action failed' : e,
      detail: e.isEmpty ? null : e,
    );
  }
}

/// Error codes the office functions raise as their MESSAGE — matched first,
/// because the SQLSTATE alone is ambiguous (55000 is "office switched off",
/// "agents switched off", "not pending" …).
const Map<String, OfficeErrorKind> _kindByMessage = {
  'office_disabled': OfficeErrorKind.productOff,
  'office_agents_disabled': OfficeErrorKind.agentsOff,
  'office_proposal_not_pending': OfficeErrorKind.proposalGone,
  'office_review_note': OfficeErrorKind.reviewNote,
  'office_review_rounds': OfficeErrorKind.reviewRounds,
  'office_task_not_in_review': OfficeErrorKind.notInReview,
  'office_handover_not_pending': OfficeErrorKind.handoverGone,
  'office_task_busy': OfficeErrorKind.taskBusy,
};

const Map<String, OfficeErrorKind> _kindByCode = {
  'PGRST202': OfficeErrorKind.notReady,
  '42883': OfficeErrorKind.notReady,
  '42P01': OfficeErrorKind.notReady,
  '42501': OfficeErrorKind.forbidden,
  'PGRST301': OfficeErrorKind.forbidden,
  'PGRST116': OfficeErrorKind.notFound,
};

/// Turns a PostgREST / Postgres error into an [OfficeException] (web
/// `toOfficeError`).
OfficeException officeErrorFromPostgrest(String message, String? code) {
  final kind = _kindByMessage[message.trim()] ??
      (code == null ? null : _kindByCode[code]) ??
      OfficeErrorKind.other;
  return OfficeException(kind, message, code: code);
}
