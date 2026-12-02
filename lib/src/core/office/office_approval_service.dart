import 'package:supabase_flutter/supabase_flutter.dart';

import '../connectivity/connectivity_service.dart';
import '../di/service_locator.dart';
import '../storage/cache_manager.dart';
import '../tenant/tenant_service.dart';
import '../utils/logger.dart';
import 'office_approval_repository.dart';
import 'office_models.dart';

/// Protoolbag Ofis — what waits for the signed-in person's decision, and the
/// decision itself. Mobile counterpart of the web pages `/office/approvals`
/// and `/office/review`.
///
/// - **Read:** [inbox] = agents' proposals (`fn_office_approvals`) + results
///   to review and hand-over proposals (`fn_office_review_inbox`). The server
///   decides who sees what (row rules, `SECURITY INVOKER`); nothing is
///   filtered or widened here. A failed read throws — it is never "nothing
///   waits".
/// - **Offline:** the last successful inbox is written to the encrypted
///   [CacheManager] and read ONLY after a failed load ([cachedInbox]). The
///   saved copy holds what the cards show, not the staged parameters.
/// - **Write:** every decision needs a connection (no write queue): offline →
///   [OfficeException] of kind [OfficeErrorKind.offline] before any call.
///   An approved proposal runs with the APPROVER's rights on the server
///   (contract S3), never the agent's.
class OfficeApprovalService {
  final OfficeApprovalRepository _repo;
  final CacheManager? _cache;
  final bool Function()? _isOffline;
  final String Function()? _scope;

  OfficeApprovalService({
    required OfficeApprovalRepository repository,
    CacheManager? cache,
    bool Function()? isOffline,
    String Function()? cacheScope,
  })  : _repo = repository,
        _cache = cache,
        _isOffline = isOffline,
        _scope = cacheScope;

  /// A proposal lives 30 minutes (work a person gave) up to the end of the
  /// next working day (a routine's work); a saved inbox older than this is
  /// not worth showing.
  static const Duration cacheTtl = Duration(days: 2);

  CacheManager? get _cacheOrNull {
    if (_cache != null) return _cache;
    return sl.isRegistered<CacheManager>() ? sl<CacheManager>() : null;
  }

  /// Only an explicit "offline" blocks a write; unknown → the call is tried
  /// and the real network error is shown.
  bool get isOffline {
    if (_isOffline != null) return _isOffline();
    return sl.isRegistered<ConnectivityService>() &&
        sl<ConnectivityService>().isOffline;
  }

  // ── read ───────────────────────────────────────────────────────────────

  /// Everything that waits for the caller. Throws [OfficeException].
  Future<OfficeInbox> inbox() async {
    final proposalsF = _repo.approvals();
    final workF = _loadWork();
    // Both are awaited before either error surfaces (no unhandled future).
    final results = await Future.wait<Object?>([
      proposalsF.then<Object?>((v) => v, onError: (Object e) => e),
      workF.then<Object?>((v) => v, onError: (Object e) => e),
    ]);
    for (final r in results) {
      if (r is OfficeException) throw r;
      if (r is Exception || r is Error) {
        throw OfficeException(OfficeErrorKind.other, r.toString());
      }
    }
    final work = results[1] as _Work;
    final box = OfficeInbox(
      proposals: results[0] as List<OfficeProposal>,
      reviews: work.reviews,
      handovers: work.handovers,
      workReady: work.ready,
      maxRounds: work.maxRounds,
    );
    await _cachePut(box);
    return box;
  }

  Future<_Work> _loadWork() async {
    final state = await _repo.workState();
    if (state == null) return const _Work(ready: false);
    final box = await _repo.reviewInbox();
    return _Work(
      ready: true,
      maxRounds: state.maxRounds,
      reviews: box.reviews,
      handovers: box.handovers,
    );
  }

  /// The last successful [inbox] — call it only after a failed load.
  /// Missing / too old / unreadable → null. Proposals whose time has run out
  /// at [now] are left out (they can no longer be decided).
  Future<OfficeCached<OfficeInbox>?> cachedInbox({DateTime? now}) async {
    final hit = await _cacheGet();
    if (hit == null) return null;
    final at = (now ?? DateTime.now()).toUtc();
    final box = hit.$1;
    return OfficeCached(
      OfficeInbox(
        proposals: box.proposals.where((p) => !p.isExpiredAt(at)).toList(),
        reviews: box.reviews,
        handovers: box.handovers,
        workReady: box.workReady,
        maxRounds: box.maxRounds,
      ),
      hit.$2,
    );
  }

  // ── write ──────────────────────────────────────────────────────────────

  /// Approves or rejects an agent's proposal. A person who is not the
  /// designated approver yet takes the proposal first — the existing confirm
  /// call accepts only the person in `user_id`, and then runs with THAT
  /// person's rights.
  Future<OfficeProposalOutcome> decideProposal(
    OfficeProposal proposal, {
    required bool approve,
  }) async {
    _requireOnline();
    if (proposal.needsTake) await _repo.takeProposal(proposal.id);
    final outcome = await _repo.confirmProposal(proposal.id, approve: approve);
    await _cacheDrop(proposal.id);
    return outcome;
  }

  /// Accepts a result that waits for the caller's review.
  Future<void> acceptReview(OfficeReviewTask task) async {
    _requireOnline();
    await _repo.reviewTask(task.id, accept: true);
    await _cacheDrop(task.id);
  }

  /// Sends a result back to the agent; the note says what should change.
  Future<void> sendBackReview(OfficeReviewTask task, String note) async {
    final n = note.trim();
    if (n.isEmpty) {
      throw const OfficeException(OfficeErrorKind.reviewNote, 'office_review_note');
    }
    _requireOnline();
    await _repo.reviewTask(task.id, accept: false, note: n);
    await _cacheDrop(task.id);
  }

  /// Approves or rejects an agent's hand-over proposal.
  Future<void> decideHandover(OfficeHandover handover, {required bool approve}) async {
    _requireOnline();
    await _repo.decideHandover(handover.id, approve: approve);
    await _cacheDrop(handover.id);
  }

  void _requireOnline() {
    if (isOffline) {
      throw const OfficeException(OfficeErrorKind.offline, 'offline');
    }
  }

  // ── cache ──────────────────────────────────────────────────────────────

  String get _key => 'office.inbox.${(_scope ?? _appScope)()}';

  /// tenant + person: one person's saved inbox is never shown to another.
  static String _appScope() {
    String? tenant;
    String? user;
    try {
      if (sl.isRegistered<TenantService>()) {
        tenant = sl<TenantService>().currentTenantId;
      }
      if (sl.isRegistered<SupabaseClient>()) {
        user = sl<SupabaseClient>().auth.currentUser?.id;
      }
    } catch (_) {}
    return '${tenant ?? '-'}.${user ?? '-'}';
  }

  Future<void> _cachePut(OfficeInbox box) async {
    final c = _cacheOrNull;
    if (c == null) return;
    try {
      await c.set<Map<String, dynamic>>(_key, {
        'v': box.toCacheJson(),
        't': DateTime.now().toUtc().toIso8601String(),
      }, ttl: cacheTtl);
    } catch (e) {
      Logger.warning('Office inbox cache write failed', e);
    }
  }

  Future<(OfficeInbox, DateTime)?> _cacheGet() async {
    final c = _cacheOrNull;
    if (c == null) return null;
    try {
      final m = await c.get<Map<String, dynamic>>(_key);
      final v = m?['v'];
      if (m == null || v is! Map) return null;
      final t = DateTime.tryParse('${m['t']}');
      if (t == null) return null;
      return (OfficeInbox.fromCacheJson(Map<String, dynamic>.from(v)), t);
    } catch (_) {
      return null;
    }
  }

  /// A decided item leaves the saved copy (keeps its saved-at time).
  Future<void> _cacheDrop(String id) async {
    final c = _cacheOrNull;
    if (c == null) return;
    try {
      final hit = await _cacheGet();
      if (hit == null) return;
      await c.set<Map<String, dynamic>>(_key, {
        'v': hit.$1.without(id).toCacheJson(),
        't': hit.$2.toUtc().toIso8601String(),
      }, ttl: cacheTtl);
    } catch (e) {
      Logger.warning('Office inbox cache update failed', e);
    }
  }
}

class _Work {
  final bool ready;
  final int maxRounds;
  final List<OfficeReviewTask> reviews;
  final List<OfficeHandover> handovers;

  const _Work({
    required this.ready,
    this.maxRounds = 3,
    this.reviews = const [],
    this.handovers = const [],
  });
}
