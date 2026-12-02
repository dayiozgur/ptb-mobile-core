/// Protoolbag Ofis — models of the mobile approvals inbox.
///
/// They mirror what the web product reads (`libs/@ptb/office`,
/// `office-api.types.ts` / `office-work.types.ts`): rows of
/// `fn_office_approvals()` and `fn_office_review_inbox()`. Every `fromJson`
/// tolerates missing keys (a function that does not build a key yet never
/// crashes the screen). Person ids are NOT kept: the inbox does not need them.
library;

DateTime? _date(Object? v) =>
    v == null ? null : DateTime.tryParse(v.toString())?.toUtc();

String? _text(Object? v) {
  final s = v?.toString().trim();
  return (s == null || s.isEmpty) ? null : s;
}

int _int(Object? v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse(v?.toString() ?? '') ?? 0;
}

/// An open proposal of an agent the signed-in person may decide
/// (`fn_office_approvals()` row = a pending `ai_action_requests` row with an
/// `agent_id`). [id] is what the existing confirm / reject call takes.
class OfficeProposal {
  final String id;

  /// `ai_action_requests.action_key` (never shown raw; the summary is shown).
  final String actionKey;

  /// Human-readable description of what will be written.
  final String summary;
  final String? agentName;
  final String? taskId;
  final String? taskTitle;
  final String? platformCode;
  final DateTime? createdAt;

  /// The proposal can be decided until then.
  final DateTime? expiresAt;

  /// The caller IS the designated approver: the confirm / reject call works
  /// directly.
  final bool canConfirm;

  /// The caller may decide but is not the designated approver (a tenant admin,
  /// or the responsible person after an admin took it): the proposal is first
  /// taken (`fn_office_proposal_take`), then decided with the caller's rights.
  final bool needsTake;

  const OfficeProposal({
    required this.id,
    this.actionKey = '',
    this.summary = '',
    this.agentName,
    this.taskId,
    this.taskTitle,
    this.platformCode,
    this.createdAt,
    this.expiresAt,
    this.canConfirm = false,
    this.needsTake = false,
  });

  factory OfficeProposal.fromJson(Map<String, dynamic> j) {
    final key = _text(j['action_key']) ??
        (_text(j['name'])?.replaceFirst(RegExp(r'^action_'), '') ?? '');
    return OfficeProposal(
      id: (j['id'] ?? j['request_id'] ?? '').toString(),
      actionKey: key,
      summary: (j['summary'] ?? '').toString(),
      agentName: _text(j['agent_name']),
      taskId: _text(j['office_task_id']),
      taskTitle: _text(j['task_title']),
      platformCode: _text(j['platform_code']),
      createdAt: _date(j['created_at']),
      expiresAt: _date(j['expires_at']),
      canConfirm: j['can_confirm'] == true,
      needsTake: j['needs_take'] == true,
    );
  }

  /// What the offline cache keeps: only what the card shows. The staged
  /// `params` (record content) and the approver's id are left out on purpose.
  Map<String, dynamic> toCacheJson() => {
        'id': id,
        'action_key': actionKey,
        'summary': summary,
        'agent_name': agentName,
        'office_task_id': taskId,
        'task_title': taskTitle,
        'platform_code': platformCode,
        'created_at': createdAt?.toIso8601String(),
        'expires_at': expiresAt?.toIso8601String(),
        'can_confirm': canConfirm,
        'needs_take': needsTake,
      };

  bool isExpiredAt(DateTime now) =>
      expiresAt != null && !expiresAt!.isAfter(now.toUtc());
}

/// A finished task whose result waits for the caller's review
/// (`fn_office_review_inbox().reviews[]`, status `waiting_review`).
class OfficeReviewTask {
  final String id;
  final String title;
  final String? agentName;
  final String? dutyTitle;

  /// The agent's result (at most 500 characters on the server).
  final String? resultSummary;
  final DateTime? updatedAt;
  final DateTime? dueAt;

  /// How many times the result was already sent back.
  final int reviewRound;

  /// Number of acceptance points of the task (ticked on the web task page).
  final int checklistCount;

  /// The caller may accept the result (reviewer or tenant admin).
  final bool canReview;

  /// The caller may send it back (false once the rounds are used up).
  final bool canSendBack;

  /// False when the named reviewer is no longer an active person of the
  /// tenant (an admin sees the task with a mark). Null = not told.
  final bool? reviewerActive;

  const OfficeReviewTask({
    required this.id,
    this.title = '',
    this.agentName,
    this.dutyTitle,
    this.resultSummary,
    this.updatedAt,
    this.dueAt,
    this.reviewRound = 0,
    this.checklistCount = 0,
    this.canReview = false,
    this.canSendBack = false,
    this.reviewerActive,
  });

  factory OfficeReviewTask.fromJson(Map<String, dynamic> j) {
    final checklist = j['checklist'];
    return OfficeReviewTask(
      id: (j['id'] ?? '').toString(),
      title: (j['title'] ?? '').toString(),
      agentName: _text(j['agent_name']),
      dutyTitle: _text(j['duty_title']),
      resultSummary: _text(j['result_summary']),
      updatedAt: _date(j['updated_at']),
      dueAt: _date(j['due_at']),
      reviewRound: _int(j['review_round']),
      checklistCount: checklist is List ? checklist.length : _int(j['checklist_count']),
      canReview: j['can_review'] == true,
      canSendBack: j['can_send_back'] == true,
      reviewerActive: j['reviewer_active'] is bool ? j['reviewer_active'] as bool : null,
    );
  }

  Map<String, dynamic> toCacheJson() => {
        'id': id,
        'title': title,
        'agent_name': agentName,
        'duty_title': dutyTitle,
        'result_summary': resultSummary,
        'updated_at': updatedAt?.toIso8601String(),
        'due_at': dueAt?.toIso8601String(),
        'review_round': reviewRound,
        'checklist_count': checklistCount,
        'can_review': canReview,
        'can_send_back': canSendBack,
        'reviewer_active': reviewerActive,
      };
}

/// An agent's proposal to hand a task over to another agent
/// (`fn_office_review_inbox().handovers[]`, status `pending`).
class OfficeHandover {
  final String id;
  final String taskId;
  final String? taskTitle;
  final String? fromAgentName;
  final String? toAgentName;
  final String? reason;
  final DateTime? createdAt;

  const OfficeHandover({
    required this.id,
    this.taskId = '',
    this.taskTitle,
    this.fromAgentName,
    this.toAgentName,
    this.reason,
    this.createdAt,
  });

  factory OfficeHandover.fromJson(Map<String, dynamic> j) => OfficeHandover(
        id: (j['id'] ?? '').toString(),
        taskId: (j['task_id'] ?? '').toString(),
        taskTitle: _text(j['task_title']),
        fromAgentName: _text(j['from_agent_name']),
        toAgentName: _text(j['to_agent_name']),
        reason: _text(j['reason']),
        createdAt: _date(j['created_at']),
      );

  Map<String, dynamic> toCacheJson() => {
        'id': id,
        'task_id': taskId,
        'task_title': taskTitle,
        'from_agent_name': fromAgentName,
        'to_agent_name': toAgentName,
        'reason': reason,
        'created_at': createdAt?.toIso8601String(),
      };
}

/// Everything that waits for the signed-in person's decision.
class OfficeInbox {
  /// Agents' write proposals (oldest first).
  final List<OfficeProposal> proposals;

  /// Results that wait for a review (oldest first).
  final List<OfficeReviewTask> reviews;

  /// Hand-over proposals (oldest first).
  final List<OfficeHandover> handovers;

  /// False when "work for agents" (reviews, hand-overs) does not exist in
  /// this environment — then [reviews] and [handovers] are empty by
  /// definition, not by a failed read.
  final bool workReady;

  /// `fn_office_work_state().max_rounds` (how often a result may go back).
  final int maxRounds;

  const OfficeInbox({
    this.proposals = const [],
    this.reviews = const [],
    this.handovers = const [],
    this.workReady = true,
    this.maxRounds = 3,
  });

  static const OfficeInbox empty = OfficeInbox();

  int get total => proposals.length + reviews.length + handovers.length;
  bool get isEmpty => total == 0;

  Map<String, dynamic> toCacheJson() => {
        'proposals': proposals.map((p) => p.toCacheJson()).toList(),
        'reviews': reviews.map((r) => r.toCacheJson()).toList(),
        'handovers': handovers.map((h) => h.toCacheJson()).toList(),
        'work_ready': workReady,
        'max_rounds': maxRounds,
      };

  factory OfficeInbox.fromCacheJson(Map<String, dynamic> j) {
    List<T> rows<T>(Object? v, T Function(Map<String, dynamic>) f) =>
        v is List
            ? v
                .whereType<Map>()
                .map((m) => f(Map<String, dynamic>.from(m)))
                .toList()
            : <T>[];
    final max = _int(j['max_rounds']);
    return OfficeInbox(
      proposals: rows(j['proposals'], OfficeProposal.fromJson),
      reviews: rows(j['reviews'], OfficeReviewTask.fromJson),
      handovers: rows(j['handovers'], OfficeHandover.fromJson),
      workReady: j['work_ready'] != false,
      maxRounds: max > 0 ? max : 3,
    );
  }

  /// The same inbox without one decided item (the saved copy must not offer
  /// it again).
  OfficeInbox without(String id) => OfficeInbox(
        proposals: proposals.where((p) => p.id != id).toList(),
        reviews: reviews.where((r) => r.id != id).toList(),
        handovers: handovers.where((h) => h.id != id).toList(),
        workReady: workReady,
        maxRounds: maxRounds,
      );
}

/// A value read from the offline cache + the moment it was saved.
class OfficeCached<T> {
  final T value;
  final DateTime savedAt;

  const OfficeCached(this.value, this.savedAt);
}

/// What became of a decided proposal.
enum OfficeProposalOutcome {
  /// Approved: the action ran with the approver's rights.
  applied,

  /// Rejected: nothing was written.
  rejected,
}

/// Reason classes the screen tells apart (web `OfficeErrorKind` + the work
/// error codes + the two mobile ones: [offline], [network]).
enum OfficeErrorKind {
  /// The device is offline: a decision needs a connection (no write queue).
  offline,

  /// The server could not be reached (not a server answer).
  network,

  /// The function does not exist in this environment.
  notReady,

  /// The database refused (row rules / permission).
  forbidden,
  notFound,
  productOff,
  agentsOff,

  /// The proposal no longer waits (expired, or decided by someone else).
  proposalGone,

  /// Sending back needs a note.
  reviewNote,

  /// The result was sent back the maximum number of times.
  reviewRounds,

  /// The task no longer waits for a review.
  notInReview,

  /// The hand-over was already decided.
  handoverGone,

  /// The task is running or waits for an approval.
  taskBusy,

  /// The licence of the product has ended (confirm call, HTTP 402).
  license,
  other,
}

/// A failed office call. A failed read is never turned into "nothing waits".
class OfficeException implements Exception {
  final OfficeErrorKind kind;

  /// Technical message (logs).
  final String message;

  /// Postgres / PostgREST / Edge Function code, when there is one.
  final String? code;

  /// The executing action's own answer (confirm call), shown as it is —
  /// the same text the web card shows. Null for every other failure.
  final String? detail;

  const OfficeException(this.kind, this.message, {this.code, this.detail});

  @override
  String toString() =>
      'OfficeException(${kind.name}${code == null ? '' : ', $code'}): $message';
}
