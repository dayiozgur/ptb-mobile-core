import 'package:flutter/material.dart';

import '../../core/office/office_menu.dart';
import '../../core/office/office_models.dart';
import '../../core/office/office_services.dart';
import '../widgets/feedback/app_badge.dart';
import '../widgets/feedback/app_empty_state.dart';
import 'office_common.dart';

/// **Onaylar** — the office approvals inbox: everything of Protoolbag Ofis
/// that waits for the signed-in person's decision. Mobile counterpart of the
/// web pages `/office/approvals` and `/office/review`.
///
/// Three kinds of rows, each decided here:
///  * an agent's **proposal** (a write the agent may not do itself) —
///    approve = it runs with the approver's rights, reject = nothing is
///    written;
///  * a **result to review** — accept, or send back with a note;
///  * a **hand-over proposal** between agents — approve or reject.
///
/// The server decides who sees and may decide what. A failed load is shown as
/// a failure, never as "nothing waits"; when a saved copy exists it is shown
/// read-only instead. Every decision asks once before it is sent. No Realtime
/// (contract S8): refresh by button or pull.
class OfficeApprovalsInboxScreen extends StatefulWidget {
  /// Fixed "now" for tests (expiry of saved proposals).
  final DateTime Function()? clock;

  const OfficeApprovalsInboxScreen({super.key, this.clock});

  @override
  State<OfficeApprovalsInboxScreen> createState() =>
      _OfficeApprovalsInboxScreenState();
}

class _OfficeApprovalsInboxScreenState
    extends State<OfficeApprovalsInboxScreen> {
  OfficeInbox _inbox = OfficeInbox.empty;
  bool _loading = true;
  Object? _error;
  DateTime? _cachedAt; // != null → the list comes from the saved copy

  /// Id of the row whose decision is on its way (one decision at a time).
  String? _busyId;

  bool get _readOnly => _cachedAt != null;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final box = await OfficeServices.approvals.inbox();
      if (!mounted) return;
      setState(() {
        _inbox = box;
        _cachedAt = null;
        _loading = false;
      });
    } catch (e) {
      // Not loaded: show the last saved list read-only when there is one.
      OfficeCached<OfficeInbox>? cached;
      if (_fallsBackToCache(e)) {
        try {
          cached = await OfficeServices.approvals.cachedInbox(
            now: widget.clock?.call(),
          );
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        if (cached != null) {
          _inbox = cached.value;
          _cachedAt = cached.savedAt;
          _error = null;
        } else {
          _inbox = OfficeInbox.empty;
          _cachedAt = null;
          _error = e;
        }
        _loading = false;
      });
    }
  }

  /// A refusal by the server (no permission, product off, not set up) is an
  /// answer, not a missing connection: the saved list must not cover it.
  bool _fallsBackToCache(Object e) =>
      e is! OfficeException ||
      e.kind == OfficeErrorKind.network ||
      e.kind == OfficeErrorKind.offline ||
      e.kind == OfficeErrorKind.other;

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  /// Runs one decision: busy mark, success text, reload; a failure is said
  /// and the list is read again when the row is no longer what it was.
  Future<void> _run(String id, Future<String> Function() action) async {
    if (_busyId != null) return;
    setState(() => _busyId = id);
    String? done;
    Object? failure;
    try {
      done = await action();
    } catch (e) {
      failure = e;
    }
    if (!mounted) return;
    setState(() => _busyId = null);
    if (failure != null) {
      _say(officeErrorText(failure));
      final kind = failure is OfficeException ? failure.kind : null;
      if (kind != OfficeErrorKind.offline && kind != OfficeErrorKind.network) {
        await _load();
      }
      return;
    }
    _say(done!);
    await _load();
  }

  /// Offline → say so BEFORE asking (there is no write queue). The service
  /// guards the call again.
  bool _blockedOffline() {
    if (_busyId != null) return true;
    if (!OfficeServices.approvals.isOffline) return false;
    _say(officeOfflineWriteMessage());
    return true;
  }

  Future<bool> _confirm({
    required String title,
    required List<String> lines,
    required String confirmLabel,
    bool destructive = false,
  }) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (i, line) in lines.where((l) => l.isNotEmpty).indexed)
                Padding(
                  padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
                  child: Text(line),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(officeT('office.common.cancel', 'Cancel')),
          ),
          FilledButton(
            key: const Key('office_confirm_ok'),
            style: destructive
                ? FilledButton.styleFrom(
                    backgroundColor: Theme.of(ctx).colorScheme.error,
                    foregroundColor: Theme.of(ctx).colorScheme.onError,
                  )
                : null,
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    return ok == true;
  }

  // ── proposals ──────────────────────────────────────────────────────────

  Future<void> _decideProposal(OfficeProposal p, bool approve) async {
    if (_blockedOffline()) return;
    final ok = await _confirm(
      title: approve
          ? officeT('ai.action.confirm_title', 'Action requires confirmation')
          : officeT('office.mobile.reject_title', 'Reject this proposal?'),
      lines: [
        p.summary,
        approve
            ? officeT(
                'office.mobile.approve_note',
                'The change is made with your own rights.',
              )
            : officeT('office.mobile.reject_note', 'Nothing will be written.'),
        if (p.needsTake)
          officeT(
            'office.approvals.take_note',
            'If you decide, the proposal is first taken over by you; the action then runs with your rights.',
          ),
      ],
      confirmLabel: approve
          ? officeT('ai.action.confirm_apply', 'Confirm and apply')
          : officeT('office.mobile.reject', 'Reject'),
      destructive: !approve,
    );
    if (!ok) return;
    await _run(p.id, () async {
      final outcome = await OfficeServices.approvals.decideProposal(
        p,
        approve: approve,
      );
      return outcome == OfficeProposalOutcome.applied
          ? officeT('office.mobile.proposal_applied', 'Approved and applied.')
          : officeT('office.mobile.proposal_rejected', 'Proposal rejected.');
    });
  }

  // ── reviews ────────────────────────────────────────────────────────────

  Future<void> _acceptReview(OfficeReviewTask t) async {
    if (_blockedOffline()) return;
    final ok = await _confirm(
      title: officeT('office.mobile.accept_title', 'Accept this result?'),
      lines: [
        t.title,
        if (t.checklistCount > 0)
          officeT(
            'office.mobile.accept_points_note',
            'This task has {{n}} acceptance points. They can be ticked one by one on the web task page; here the result is accepted as a whole.',
            params: {'n': t.checklistCount},
          ),
      ],
      confirmLabel: officeT('office.work.accept', 'Accept'),
    );
    if (!ok) return;
    await _run(t.id, () async {
      await OfficeServices.approvals.acceptReview(t);
      return officeT('office.work.accepted', 'Result accepted.');
    });
  }

  Future<void> _sendBackReview(OfficeReviewTask t) async {
    if (_blockedOffline()) return;
    final note = await showDialog<String>(
      context: context,
      builder: (_) => _SendBackDialog(taskTitle: t.title),
    );
    if (note == null || note.trim().isEmpty) return;
    await _run(t.id, () async {
      await OfficeServices.approvals.sendBackReview(t, note);
      return officeT('office.work.sent_back', 'The task went back to the agent.');
    });
  }

  // ── hand-overs ─────────────────────────────────────────────────────────

  String _handoverText(OfficeHandover h) => officeT(
        'office.work.handover_text',
        '{{from}} suggests giving this task to {{to}}.',
        params: {'from': h.fromAgentName ?? '—', 'to': h.toAgentName ?? '—'},
      );

  Future<void> _decideHandover(OfficeHandover h, bool approve) async {
    if (_blockedOffline()) return;
    final ok = await _confirm(
      title: approve
          ? officeT('office.work.handover_title', 'Hand-over proposal')
          : officeT('office.mobile.handover_reject_title', 'Reject this hand-over?'),
      lines: [h.taskTitle ?? '', _handoverText(h)],
      confirmLabel: approve
          ? officeT('office.work.handover_approve', 'Approve hand-over')
          : officeT('office.work.handover_reject', 'Reject'),
      destructive: !approve,
    );
    if (!ok) return;
    await _run(h.id, () async {
      await OfficeServices.approvals.decideHandover(h, approve: approve);
      return officeT('office.work.handover_done', 'Hand-over decision saved.');
    });
  }

  // ── build ──────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(officeT(kOfficeApprovalsTitleKey, 'Office approvals')),
        actions: [
          IconButton(
            key: const Key('office_inbox_refresh'),
            icon: const Icon(Icons.refresh),
            tooltip: officeT('office.common.refresh', 'Refresh'),
            onPressed: _loading ? null : _load,
          ),
        ],
      ),
      body: Column(
        children: [
          if (_readOnly) OfficeOfflineBanner(savedAt: _cachedAt),
          Expanded(child: _body()),
        ],
      ),
    );
  }

  Widget _body() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    final error = _error;
    if (error != null) {
      final refused = !_fallsBackToCache(error);
      return Center(
        child: AppEmptyState(
          icon: Icons.error_outline,
          title: officeT('office.mobile.load_failed', 'The approvals could not be loaded'),
          message: refused
              ? officeErrorText(error)
              : officeT(
                  'office.mobile.load_failed_hint',
                  'This does not mean that nothing is waiting. Check your connection and try again.',
                ),
          actionLabel: officeT('office.common.retry', 'Retry'),
          onAction: _load,
        ),
      );
    }
    if (_inbox.isEmpty) {
      return RefreshIndicator(
        onRefresh: _load,
        child: LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: box.maxHeight),
              child: Center(
                child: AppEmptyState(
                  icon: Icons.task_alt,
                  title: officeT(
                    'office.mobile.empty_title',
                    'Nothing waits for your decision',
                  ),
                  message: officeT(
                    'office.mobile.empty_text',
                    'Proposals of agents, results to review and hand-over proposals appear here.',
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
    final box = _inbox;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          if (box.proposals.isNotEmpty) ...[
            _SectionTitle(
              officeT('office.mobile.section_proposals', 'Proposals'),
              box.proposals.length,
            ),
            for (final p in box.proposals) _proposalCard(p),
          ],
          if (box.reviews.isNotEmpty) ...[
            _SectionTitle(
              officeT('office.work.col_waiting_review', 'Needs review'),
              box.reviews.length,
            ),
            for (final t in box.reviews) _reviewCard(t, box.maxRounds),
          ],
          if (box.handovers.isNotEmpty) ...[
            _SectionTitle(
              officeT('office.work.handover_title', 'Hand-over proposal'),
              box.handovers.length,
            ),
            for (final h in box.handovers) _handoverCard(h),
          ],
        ],
      ),
    );
  }

  Widget _proposalCard(OfficeProposal p) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.outline,
    );
    return _InboxCard(
      key: Key('office_proposal_${p.id}'),
      children: [
        Text(
          officeT(
            'office.approvals.from',
            '{{agent}} · task: {{task}}',
            params: {'agent': p.agentName ?? '—', 'task': p.taskTitle ?? '—'},
          ),
          style: theme.textTheme.labelMedium,
        ),
        const SizedBox(height: 6),
        Text(p.summary, style: theme.textTheme.bodyMedium),
        const SizedBox(height: 6),
        Text(
          [
            p.needsTake
                ? officeT(
                    'office.approvals.approver_other',
                    'The responsible person is the approver.',
                  )
                : officeT('office.approvals.approver_you', 'You are the approver.'),
            if (p.expiresAt != null)
              officeT(
                'office.approvals.expires',
                'Valid until {{time}}',
                params: {'time': officeDateTime(p.expiresAt)},
              ),
          ].join(' · '),
          style: muted,
        ),
        if (!_readOnly)
          _Actions(
            busy: _busyId == p.id,
            disabled: _busyId != null,
            secondaryKey: Key('office_proposal_reject_${p.id}'),
            secondaryLabel: officeT('office.mobile.reject', 'Reject'),
            onSecondary: () => _decideProposal(p, false),
            primaryKey: Key('office_proposal_approve_${p.id}'),
            primaryLabel: officeT('office.mobile.approve', 'Approve'),
            onPrimary: () => _decideProposal(p, true),
          ),
      ],
    );
  }

  Widget _reviewCard(OfficeReviewTask t, int maxRounds) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.outline,
    );
    final meta = [
      t.agentName ?? '—',
      if (t.dutyTitle != null) t.dutyTitle!,
      if (t.updatedAt != null) officeDateTime(t.updatedAt),
    ].join(' · ');
    return _InboxCard(
      key: Key('office_review_${t.id}'),
      children: [
        Text(t.title, style: theme.textTheme.titleSmall),
        const SizedBox(height: 2),
        Text(meta, style: muted),
        if (t.resultSummary != null) ...[
          const SizedBox(height: 6),
          Text(t.resultSummary!, style: theme.textTheme.bodyMedium),
        ],
        if (t.reviewRound > 0 || t.reviewerActive == false) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              if (t.reviewRound > 0)
                IntrinsicWidth(
                  child: AppBadge(
                    label: officeT(
                      'office.work.round',
                      'Round {{n}} of {{max}}',
                      params: {'n': t.reviewRound, 'max': maxRounds},
                    ),
                    variant: AppBadgeVariant.warning,
                    size: AppBadgeSize.small,
                  ),
                ),
              if (t.reviewerActive == false)
                IntrinsicWidth(
                  child: AppBadge(
                    label: officeT(
                      'office.work.reviewer_inactive',
                      'The reviewer is no longer active',
                    ),
                    variant: AppBadgeVariant.warning,
                    size: AppBadgeSize.small,
                  ),
                ),
            ],
          ),
        ],
        if (!_readOnly && (t.canReview || t.canSendBack))
          _Actions(
            busy: _busyId == t.id,
            disabled: _busyId != null,
            secondaryKey: Key('office_review_send_back_${t.id}'),
            secondaryLabel: t.canSendBack
                ? officeT('office.work.send_back', 'Send back')
                : null,
            onSecondary: () => _sendBackReview(t),
            primaryKey: Key('office_review_accept_${t.id}'),
            primaryLabel:
                t.canReview ? officeT('office.work.accept', 'Accept') : null,
            onPrimary: () => _acceptReview(t),
          ),
      ],
    );
  }

  Widget _handoverCard(OfficeHandover h) {
    final theme = Theme.of(context);
    return _InboxCard(
      key: Key('office_handover_${h.id}'),
      children: [
        if (h.taskTitle != null)
          Text(h.taskTitle!, style: theme.textTheme.titleSmall),
        const SizedBox(height: 2),
        Text(_handoverText(h), style: theme.textTheme.bodyMedium),
        if (h.reason != null) ...[
          const SizedBox(height: 6),
          Text(
            h.reason!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.outline,
            ),
          ),
        ],
        if (!_readOnly)
          _Actions(
            busy: _busyId == h.id,
            disabled: _busyId != null,
            secondaryKey: Key('office_handover_reject_${h.id}'),
            secondaryLabel: officeT('office.work.handover_reject', 'Reject'),
            onSecondary: () => _decideHandover(h, false),
            primaryKey: Key('office_handover_approve_${h.id}'),
            primaryLabel:
                officeT('office.work.handover_approve', 'Approve hand-over'),
            onPrimary: () => _decideHandover(h, true),
          ),
      ],
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final String text;
  final int count;

  const _SectionTitle(this.text, this.count);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
      child: Semantics(
        header: true,
        child: Text(
          '$text ($count)',
          style: Theme.of(context).textTheme.titleMedium,
        ),
      ),
    );
  }
}

class _InboxCard extends StatelessWidget {
  final List<Widget> children;

  const _InboxCard({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: children,
        ),
      ),
    );
  }
}

/// The two decision buttons of a card (a null label hides that button).
class _Actions extends StatelessWidget {
  final bool busy;
  final bool disabled;
  final Key secondaryKey;
  final String? secondaryLabel;
  final VoidCallback onSecondary;
  final Key primaryKey;
  final String? primaryLabel;
  final VoidCallback onPrimary;

  const _Actions({
    required this.busy,
    required this.disabled,
    required this.secondaryKey,
    required this.secondaryLabel,
    required this.onSecondary,
    required this.primaryKey,
    required this.primaryLabel,
    required this.onPrimary,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: busy
          ? const Align(
              alignment: Alignment.centerRight,
              child: SizedBox(
                height: 24,
                width: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          : Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 4,
              children: [
                if (secondaryLabel != null)
                  OutlinedButton(
                    key: secondaryKey,
                    onPressed: disabled ? null : onSecondary,
                    child: Text(secondaryLabel!),
                  ),
                if (primaryLabel != null)
                  FilledButton(
                    key: primaryKey,
                    onPressed: disabled ? null : onPrimary,
                    child: Text(primaryLabel!),
                  ),
              ],
            ),
    );
  }
}

/// Asks what should change before a result goes back (the note is required).
class _SendBackDialog extends StatefulWidget {
  final String taskTitle;

  const _SendBackDialog({required this.taskTitle});

  @override
  State<_SendBackDialog> createState() => _SendBackDialogState();
}

class _SendBackDialogState extends State<_SendBackDialog> {
  final _note = TextEditingController();
  bool _missing = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _note.text.trim();
    if (text.isEmpty) {
      setState(() => _missing = true);
      return;
    }
    Navigator.of(context).pop(text);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(officeT('office.work.send_back', 'Send back')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.taskTitle),
            const SizedBox(height: 12),
            TextField(
              key: const Key('office_send_back_note'),
              controller: _note,
              autofocus: true,
              minLines: 2,
              maxLines: 5,
              maxLength: 2000,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: officeT('office.work.send_back_note', 'What should change?'),
                errorText: _missing
                    ? officeT('office.work.err_review_note', 'Write a note to send it back.')
                    : null,
                border: const OutlineInputBorder(),
              ),
              onChanged: (_) {
                if (_missing) setState(() => _missing = false);
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(officeT('office.common.cancel', 'Cancel')),
        ),
        FilledButton(
          key: const Key('office_send_back_ok'),
          onPressed: _submit,
          child: Text(officeT('office.work.send_back', 'Send back')),
        ),
      ],
    );
  }
}
