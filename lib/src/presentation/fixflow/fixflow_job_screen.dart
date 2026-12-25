import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/collaboration/comments_service.dart';
import '../../core/connectivity/offline_sync_service.dart';
import '../../core/di/service_locator.dart';
import '../../core/entity/entity_data_service.dart';
import '../../core/fixflow/fixflow_job.dart';
import '../../core/fixflow/fixflow_job_service.dart';
import '../../core/fixflow/fixflow_job_writes.dart';
import '../../core/fixflow/fixflow_models.dart';
import '../../core/fixflow/fixflow_services.dart';
import '../../core/form/form_template_service.dart';
import '../../core/realtime/realtime_refresher.dart';
import '../../core/utils/logger.dart';
import '../../core/utils/url_actions.dart';
import '../shell/collaboration/comments_thread.dart';
import '../shell/refused_writes.dart';
import '../widgets/feedback/app_empty_state.dart';
import 'fixflow_checklist_screen.dart';
import 'fixflow_common.dart';
import 'fixflow_job_dialogs.dart';
import 'fixflow_maintenance_plan_screens.dart';
import 'fixflow_work_order_lines_section.dart';

/// **The job of a technician**: a ticket or a maintenance on one page. What is
/// to be done, where and whom to call, the steps the server allows, labour,
/// parts, photos, history, notes.
///
/// Without a connection it shows the last answer with its age; what is entered
/// is kept on the phone and sent later ([FixflowJobWrites]). When somebody else
/// changes the job while it is open, the page says what changed; a step always
/// names the status the person was looking at, so nothing is overwritten.
class FixflowJobScreen extends StatefulWidget {
  const FixflowJobScreen({
    super.key,
    required this.entityType,
    required this.id,
    this.photoPicker,
    this.showComments = true,
  });

  /// [FixflowConstants.ticketEntity] or [FixflowConstants.maintenanceEntity].
  final String entityType;

  /// The id; for a ticket also its code.
  final String id;
  final FixflowPhotoPicker? photoPicker;

  /// Show the notes (hidden anyway when there is no [CommentsService]).
  final bool showComments;

  @override
  State<FixflowJobScreen> createState() => _FixflowJobScreenState();
}

class _FixflowJobScreenState extends State<FixflowJobScreen> {
  FixflowJobDetail? _detail;
  FixflowPlace? _place;
  FixflowStatusCatalog _catalog = FixflowStatusCatalog.empty;

  /// Null = could not be read; that is not "none".
  List<FixflowTransition>? _steps;
  List<FixflowWorklog>? _labour;
  List<FixflowAttachment>? _files;
  List<FixflowStatusChange>? _history;

  /// The filled in checklist; `answer: null` = nobody has filled it in yet.
  ({RecordFormAnswer? answer})? _checklist;

  /// What this phone has not sent yet about this job.
  List<PendingOperation> _statusWaiting = const [];
  List<PendingOperation> _entriesWaiting = const [];

  /// What somebody else changed while the page was open.
  String? _changed;

  bool _loading = true;
  bool _missing = false;
  bool _busy = false;
  int _turn = 0;

  final List<StreamSubscription<Object?>> _queueEvents = [];
  final _live = RealtimeRefresher();
  late final AppLifecycleListener _resumed;

  bool get _isTicket => widget.entityType == FixflowConstants.ticketEntity;

  @override
  void initState() {
    super.initState();
    _load();
    if (sl.isRegistered<OfflineSyncService>()) {
      final sync = sl<OfflineSyncService>();
      void sent(PendingOperation op) {
        if (op.entityId == _detail?.job.id) _load(own: true);
      }

      _queueEvents.addAll([
        sync.operationCompletedStream.listen(sent),
        sync.operationRejectedStream.listen((r) => sent(r.operation)),
      ]);
    }
    // A phone that was in a pocket has heard nothing.
    _resumed = AppLifecycleListener(onResume: _load);
  }

  @override
  void dispose() {
    for (final s in _queueEvents) {
      s.cancel();
    }
    _live.dispose();
    _resumed.dispose();
    super.dispose();
  }

  // ─── Reading ────────────────────────────────────────────────────────────

  /// [own]: the change was made on this phone, nobody has to be told.
  Future<void> _load({bool own = false}) async {
    if (!mounted) return;
    final turn = ++_turn;
    if (_detail == null) setState(() => _loading = true);
    final type = widget.entityType;
    try {
      final catalog = await FixflowServices.status.catalog(type);
      final d = await FixflowServices.jobs.read(type, widget.id);
      if (d == null) {
        if (!mounted || turn != _turn) return;
        setState(() {
          _detail = null;
          _missing = true;
          _loading = false;
        });
        return;
      }
      final id = d.job.id;
      final tickets = FixflowServices.tickets;
      final waiting = await _waitingOf(id);
      final status = _statusAfter(d.job, waiting.$1);
      final here = d.savedAt == null;
      Future<T?> online<T>(Future<T> Function() read) async =>
          here ? _part(read) : null;
      final form = d.maintenance?.checklistTemplateId;
      final (steps, labour, files, history, checklist, place) = await (
        _part(() => FixflowServices.status.availableTransitions(type, status)),
        online(() => _isTicket
            ? tickets.listWorklogs(id)
            : tickets.listWorklogs(id, entityType: type)),
        online(() => _isTicket
            ? tickets.listAttachments(id)
            : tickets.listAttachments(id, entityType: type)),
        online(() => tickets.listStatusHistory(id)),
        online(() async => (
              answer: _isTicket
                  ? null
                  : await sl<EntityDataService>().formAnswerOf(type, id)
            )),
        FixflowServices.jobs.placeOf(d.job.siteId),
      ).wait;
      if (!mounted || turn != _turn) return;
      final before = _detail;
      final changed = before == null || own || _busy
          ? null
          : _whatChanged(
              before, d, _statusAfter(before.job, _statusWaiting), catalog);
      setState(() {
        _detail = d;
        _catalog = catalog;
        _statusWaiting = waiting.$1;
        _entriesWaiting = waiting.$2;
        _steps = steps;
        // Without a connection what was read before stays; it is as old as the
        // rest.
        _labour = labour ?? (here ? null : _labour);
        _files = files ?? (here ? null : _files);
        _history = history ?? (here ? null : _history);
        _checklist = checklist ?? (here ? null : _checklist);
        _place = place ?? _place;
        _changed = changed ?? _changed;
        _missing = false;
        _loading = false;
      });
      _live.start(
        table: _isTicket ? 'tickets' : 'maintenances',
        filter: 'id=eq.$id',
        onChange: _load,
      );
      // Read now, so that it can be filled in where there is no connection.
      if (here && form != null && checklist?.answer == null) {
        unawaited(_part(() => sl<FormTemplateService>().getById(form)));
      }
    } catch (e) {
      Logger.warning('FixFlow job ${widget.id}: $e');
      if (!mounted || turn != _turn) return;
      setState(() => _loading = false);
      if (_detail != null) {
        _say(ffT('fixflow.mobile.job.refresh_failed',
            'The job could not be refreshed. What you see is the answer from before.'));
      }
    }
  }

  /// One part of the page; when it cannot be read the others still work.
  static Future<T?> _part<T>(Future<T> Function() read) async {
    try {
      return await read();
    } catch (e) {
      Logger.warning('FixFlow job, one part: $e');
      return null;
    }
  }

  static const List<PendingOperation> _none = [];

  /// The waiting status changes and the other waiting entries.
  Future<(List<PendingOperation>, List<PendingOperation>)> _waitingOf(
      String id) async {
    if (!FixflowServices.writes.canHold) return (_none, _none);
    final steps =
        await _part(() => FixflowServices.status.pendingTransitions(id));
    final all = await _part(
        () => FixflowServices.writes.waiting(widget.entityType, id));
    return (
      steps ?? _none,
      [
        for (final op in all ?? _none)
          if (op.entityType != kFixflowTransitionOpType) op,
      ],
    );
  }

  Future<void> _readWaiting() async {
    final d = _detail;
    if (d == null) return;
    final waiting = await _waitingOf(d.job.id);
    final steps = await _part(() => FixflowServices.status.availableTransitions(
        widget.entityType, _statusAfter(d.job, waiting.$1)));
    if (!mounted) return;
    setState(() {
      _statusWaiting = waiting.$1;
      _entriesWaiting = waiting.$2;
      _steps = steps;
    });
  }

  /// The status once everything this phone holds has been sent.
  static String _statusAfter(FixflowJob job, List<PendingOperation> waiting) =>
      waiting.isEmpty
          ? job.status
          : waiting.last.data['toStatus']?.toString() ?? job.status;

  static String? _whatChanged(FixflowJobDetail before, FixflowJobDetail now,
      String statusShown, FixflowStatusCatalog catalog) {
    final a = before.job, b = now.job;
    final what = [
      if (b.status != statusShown && b.status != a.status)
        '${catalog.nameOf(a.status)} → ${catalog.nameOf(b.status)}',
      if (before.isMine != now.isMine)
        now.isMine
            ? ffT('fixflow.mobile.job.now_mine', 'it is yours now')
            : ffT('fixflow.mobile.job.not_mine', 'it is not yours any more'),
      if (a.start != b.start || a.end != b.end || a.dueDate != b.dueDate)
        ffT('fixflow.mobile.job.new_time', 'the time'),
      if (a.title != b.title || a.description != b.description)
        ffT('fixflow.mobile.job.new_text', 'the description'),
    ];
    return what.isEmpty
        ? null
        : ffT('fixflow.mobile.job.changed',
            'Somebody else changed this job: {what}.',
            params: {'what': what.join(', ')});
  }

  // ─── Entering ───────────────────────────────────────────────────────────

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  /// No connection and no place to keep the entry: say so before anything is
  /// typed.
  bool _blocked() {
    if ((_detail?.savedAt != null || fixflowIsOffline()) &&
        !FixflowServices.writes.canHold) {
      _say(fixflowOfflineWriteMessage());
      return true;
    }
    return false;
  }

  /// Runs one entry: kept, stored or refused — the person hears which.
  Future<void> _enter(
    Future<bool> Function() write, {
    required String stored,
    required String Function(Object e) refused,
    String? kept,
    String? typed,
  }) async {
    setState(() => _busy = true);
    try {
      if (await write()) {
        _say(kept ??
            ffT('fixflow.mobile.entry_kept',
                'Kept on this phone. It is sent when there is a connection.'));
        await _readWaiting();
      } else {
        _say(stored);
        await _load(own: true);
      }
    } catch (e) {
      Logger.warning('FixFlow job, an entry was refused: $e');
      if (!mounted) return;
      setState(() => _busy = false); // now it is the person's turn
      await showRefusedNow(context, refused(e), typed: typed);
      if (e is FixflowTransitionException) await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<FixflowTransition> get _closing => [
        for (final t in _steps ?? const <FixflowTransition>[])
          if (t.toStatus.isFinal && !t.requiresForm) t,
      ];

  Future<void> _close() async =>
      _closing.length == 1 ? _take(_closing.single) : _choose(_closing);

  Future<void> _choose(List<FixflowTransition> steps) async {
    final step = await pickStep(context, steps);
    if (step != null) await _take(step);
  }

  Future<void> _take(FixflowTransition step) async {
    final job = _detail?.job;
    if (job == null || _busy || _blocked()) return;
    // The status the person decides on, whatever arrives while they type.
    final from = _statusAfter(job, _statusWaiting);
    final comment = await askStepComment(context, step);
    if (comment == null || !mounted) return;
    final name = step.toStatus.name;
    await _enter(
      () => FixflowServices.status.requestTransition(
        entityType: widget.entityType,
        entityId: job.id,
        fromStatus: from,
        toStatus: step.toStatus.code,
        toStatusName: name,
        comment: comment,
        label: job.code,
      ),
      typed: comment,
      stored: ffT('fixflow.mobile.status_changed', 'Status updated: {status}',
          params: {'status': name}),
      kept: ffT('fixflow.mobile.status_queued',
          'Saved on this device. The change to "{status}" will be sent when you are back online.',
          params: {'status': name}),
      refused: _stepRefused,
    );
  }

  static String _stepRefused(Object e) =>
      switch (e is FixflowTransitionException ? e.code : '') {
        'ERR_COMMENT_REQUIRED' => ffT('fixflow.mobile.comment_required',
            'This change requires a comment.'),
        'ERR_FORBIDDEN' => ffT('fixflow.mobile.transition_forbidden',
            'You are not allowed to make this change.'),
        'ERR_PENDING_EXISTS' => ffT('fixflow.mobile.status_pending_exists',
            'A status change for this ticket is already waiting to be sent. Wait until it has been sent.'),
        'ERR_STATUS_CHANGED' => ffT('fixflow.mobile.status_moved',
            'Somebody else changed the status meanwhile. Nothing was overwritten; look at the job and decide again.'),
        'ERR_FORM_REQUIRED' => ffT('fixflow.mobile.step_needs_form',
            'A form has to be filled in for this step. Do it on the web.'),
        'ERR_INVALID_TRANSITION' => ffT('fixflow.mobile.step_gone',
            'This step is not possible from the current status.'),
        'ERR_NOT_FOUND' => ffT('fixflow.mobile.job.gone',
            'The job is not there any more, or it is not yours.'),
        _ => ffT('fixflow.mobile.status_change_failed',
              'Status could not be changed: {error}',
              params: {
                'error': e is FixflowTransitionException ? e.message : e,
              }),
      };

  Future<void> _addLabour() async {
    final job = _detail?.job;
    if (job == null || _busy || _blocked()) return;
    final entry = await askLabour(context);
    if (entry == null || !mounted) return;
    await _enter(
      () => FixflowServices.writes.logWork(
        entityType: widget.entityType,
        id: job.id,
        minutes: entry.minutes,
        day: entry.day,
        description: entry.text,
        code: job.code,
      ),
      typed: [
        fixflowAmount(minutes: entry.minutes),
        if (entry.text.isNotEmpty) entry.text,
      ].join('\n'),
      stored: ffT('fixflow.mobile.worklog_saved', 'Work logged.'),
      refused: (e) => ffT(
          'fixflow.mobile.worklog_failed', 'Work could not be logged: {error}',
          params: {'error': e}),
    );
  }

  Future<void> _addPhoto() async {
    final job = _detail?.job;
    if (job == null || _busy || _blocked()) return;
    final source = await askPhotoSource(context);
    if (source == null) return;
    final FixflowPickedFile? photo;
    try {
      photo = await (widget.photoPicker ?? fixflowPickPhoto)(source);
    } catch (e) {
      _say(ffT('fixflow.mobile.photo_pick_failed',
          'Photo could not be selected: {error}',
          params: {'error': e}));
      return;
    }
    if (photo == null || !mounted) return;
    final (:bytes, :name, :mimeType) = photo;
    await _enter(
      () => FixflowServices.writes.addPhoto(
        entityType: widget.entityType,
        id: job.id,
        bytes: bytes,
        fileName: name,
        mimeType: mimeType,
        code: job.code,
      ),
      stored: ffT('fixflow.mobile.attachment_uploaded', 'Photo attached.'),
      refused: (e) => ffT('fixflow.mobile.attachment_failed',
          'Photo could not be attached: {error}',
          params: {'error': e}),
    );
  }

  Future<void> _openChecklist(
      FixflowJob job, String templateId, RecordFormAnswer? answer) async {
    if (answer == null && (_busy || _blocked())) return;
    final entered = await Navigator.of(context).push(MaterialPageRoute<bool>(
        builder: (_) => FixflowChecklistScreen(
            job: job, templateId: templateId, answer: answer)));
    // Also after a refusal: somebody else may have filled it in.
    if (answer == null) await _load(own: entered ?? false);
  }

  Future<void> _open(Uri? uri) async {
    if (uri == null || await UrlActions.openUri('$uri')) return;
    _say(ffT(
        'fixflow.mobile.no_app', 'There is no app on this phone for that.'));
  }

  Future<void> _openFile(FixflowAttachment a) async {
    final url = await _part(() => FixflowServices.tickets.attachmentUrl(a));
    if (!mounted) return;
    final failed = ffT('fixflow.mobile.attachment_open_failed',
        'Attachment could not be opened.');
    if (url == null) return _say(failed);
    if (!a.isImage) {
      if (!await UrlActions.openUrl(url)) _say(failed);
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        child: InteractiveViewer(
          child: Image.network(
            url,
            semanticLabel: a.fileName,
            errorBuilder: (_, __, ___) => Padding(
              padding: const EdgeInsets.all(24),
              child: Text(failed),
            ),
          ),
        ),
      ),
    );
  }

  // ─── The page ───────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(_detail?.job.displayCode ?? _kind),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: ffT('common.refresh', 'Refresh'),
              onPressed: _load,
            ),
          ],
        ),
        body: _body(),
      );

  String get _kind => _isTicket
      ? ffT('fixflow.mobile.ticket_detail', 'Ticket')
      : ffT('fixflow.mobile.kind_maintenance', 'Maintenance');

  Widget _body() {
    final d = _detail;
    if (d == null) {
      if (_loading) return const Center(child: CircularProgressIndicator());
      return Center(
        child: SingleChildScrollView(
          child: _missing
              ? AppEmptyState(
                  icon: Icons.search_off,
                  title: _isTicket
                      ? ffT(
                          'fixflow.mobile.ticket_not_found', 'Ticket not found')
                      : ffT('fixflow.mobile.maintenance_not_found',
                          'Maintenance not found'),
                  message: ffT('fixflow.mobile.ticket_not_found_hint',
                      'It may have been removed or you may not have access.'),
                )
              : AppEmptyState(
                  icon: Icons.error_outline,
                  title: ffT('fixflow.mobile.load_failed', 'Could not load'),
                  message: ffT('fixflow.mobile.try_again_hint',
                      'Check your connection and try again.'),
                  actionLabel: ffT('fixflow.mobile.retry', 'Retry'),
                  onAction: _load,
                ),
        ),
      );
    }
    return Stack(
      children: [
        Column(
          children: [
            if (d.savedAt case final at?)
              FixflowOfflineBanner(
                  savedAt: at, canWrite: FixflowServices.writes.canHold),
            if (_statusWaiting.isNotEmpty)
              FixflowPendingBanner(
                statusName: [
                  for (final op in _statusWaiting)
                    '${op.data['toStatusName'] ?? op.data['toStatus'] ?? ''}',
                ].join(' → '),
                failed: _statusWaiting.first.retryCount >=
                    OfflineSyncService.maxRetries,
              ),
            if (_changed case final text?)
              MaterialBanner(
                key: const Key('fixflow_job_changed'),
                leading: const Icon(Icons.people_outline),
                content: Semantics(liveRegion: true, child: Text(text)),
                actions: [
                  TextButton(
                    onPressed: () => setState(() => _changed = null),
                    child: Text(ffT('common.ok', 'OK')),
                  ),
                ],
              ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _load,
                // Not a lazy list: a part with something typed in it must not
                // be thrown away because it was scrolled out of sight.
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: _parts(d),
                  ),
                ),
              ),
            ),
          ],
        ),
        if (_busy)
          const Positioned(
              left: 0, right: 0, top: 0, child: LinearProgressIndicator()),
      ],
    );
  }

  List<Widget> _parts(FixflowJobDetail d) {
    final theme = Theme.of(context);
    final job = d.job;
    const gap = Divider(height: 32);
    return [
      Text(job.title, style: theme.textTheme.titleLarge),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          FixflowStatusChip(status: job.status, catalog: _catalog),
          FixflowPriorityChip(
              code: job.priorityCode,
              name: job.priorityName,
              colorHex: job.priorityColor),
        ],
      ),
      const SizedBox(height: 12),
      ..._stepButtons(job),
      if ((job.description ?? '').trim() case final text when text.isNotEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(text, style: theme.textTheme.bodyLarge),
        ),
      ..._placeAndContact(job),
      ..._facts(d),
      ..._checklistPart(d),
      if (d.savedAt == null || FixflowServices.writes.canHold) ...[
        gap,
        FixflowWorkOrderLinesSection(
          key: const Key('fixflow_wo_section'),
          ticketId: job.id,
          entityType: widget.entityType,
          assignedTo: d.ticket?.assignedTo,
          isMine: d.isMine,
          code: job.code,
          saved: d.savedAt != null,
          waiting: [
            for (final op in _entriesWaiting)
              if (op.entityType == kFixflowLineOpType) op,
          ],
          onHeld: _readWaiting,
        ),
      ],
      gap,
      ..._labourPart(d),
      gap,
      ..._photoPart(d),
      gap,
      ..._historyPart(d),
      if (widget.showComments && sl.isRegistered<CommentsService>()) ...[
        gap,
        FixflowSectionHeader(ffT('fixflow.mobile.comments', 'Comments')),
        CommentsThread(entityType: widget.entityType, entityId: job.id),
      ],
    ];
  }

  List<Widget> _stepButtons(FixflowJob job) {
    final steps = _steps;
    if (steps == null) {
      return [
        FixflowNote(ffT('fixflow.mobile.steps_unknown',
            'The possible status changes could not be read.')),
      ];
    }
    if (steps.isEmpty) {
      return [
        if (!_catalog.isFinal(_statusAfter(job, _statusWaiting)))
          FixflowNote(ffT('fixflow.mobile.no_transitions',
              'No status change is available to you.')),
      ];
    }
    return [
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          FilledButton.tonalIcon(
            key: const Key('fixflow_change_status'),
            onPressed: _busy ? null : () => _choose(steps),
            icon: const Icon(Icons.swap_horiz),
            label: Text(ffT('fixflow.mobile.change_status', 'Change status')),
          ),
          if (_closing.isNotEmpty)
            FilledButton.icon(
              key: const Key('fixflow_close_ticket'),
              onPressed: _busy ? null : _close,
              icon: const Icon(Icons.check_circle_outline),
              label: Text(_isTicket
                  ? ffT('fixflow.mobile.close_ticket', 'Close ticket')
                  : ffT('fixflow.mobile.finish_job', 'Finish')),
            ),
        ],
      ),
      const SizedBox(height: 8),
    ];
  }

  List<Widget> _placeAndContact(FixflowJob job) {
    final p = _place;
    final name = p?.name ?? job.siteName;
    final phone = p?.dialNumber;
    final person = [p?.contactName, p?.contactPhone].nonNulls.join(' · ');
    return [
      if (name != null || p?.address != null)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.place_outlined),
          title: Text(name ?? p!.address!),
          subtitle:
              name == null || p?.address == null ? null : Text(p!.address!),
          trailing: p?.mapUri == null
              ? null
              : IconButton.filledTonal(
                  key: const Key('fixflow_open_map'),
                  icon: const Icon(Icons.directions_outlined),
                  tooltip:
                      ffT('fixflow.mobile.open_map', 'Open in the map app'),
                  onPressed: () => _open(p!.mapUri),
                ),
        ),
      if (person.isNotEmpty)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.person_outline),
          title: Text(person),
          trailing: phone == null
              ? null
              : IconButton.filledTonal(
                  key: const Key('fixflow_call'),
                  icon: const Icon(Icons.phone_outlined),
                  tooltip: ffT('fixflow.mobile.call', 'Call {name}',
                      params: {'name': p!.contactName ?? phone}),
                  onPressed: () => _open(Uri(scheme: 'tel', path: phone)),
                ),
        ),
    ];
  }

  List<Widget> _facts(FixflowJobDetail d) {
    final job = d.job, t = d.ticket;
    final planned = [job.start, job.end].nonNulls.map(fixflowDateTime);
    return [
      FixflowFact(ffT('fixflow.mobile.planned', 'Planned'), planned.join(' – ')),
      FixflowFact(ffT('fixflow.mobile.due_date', 'Due date'),
          fixflowDateTime(job.dueDate)),
      FixflowFact(ffT('fixflow.mobile.assignee', 'Assignee'), t?.assignedToName),
      FixflowFact(ffT('fixflow.mobile.location', 'Location'), t?.locationName),
      FixflowFact(ffT('fixflow.mobile.category', 'Category'), t?.categoryName),
      if (d.maintenance?.maintenanceType case final type?)
        FixflowFact(ffT('fixflow.mobile.maintenance_type', 'Type'),
            fixflowMaintenanceType(type)),
      if (d.maintenance?.planId case final plan?)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            key: const Key('fixflow_open_plan'),
            icon: const Icon(Icons.event_repeat_outlined),
            label: Text(ffT('fixflow.mobile.open_plan', 'Maintenance plan')),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => FixflowMaintenancePlanScreen(planId: plan))),
          ),
        ),
      FixflowFact(ffT('fixflow.mobile.created_at', 'Created'),
          fixflowDateTime(job.createdAt)),
      FixflowFact(ffT('fixflow.mobile.resolution_note', 'Resolution'),
          t?.resolutionNote),
    ];
  }

  /// The form a plan has bound to the job, or the one that is stored for it;
  /// nothing when there is neither.
  List<Widget> _checklistPart(FixflowJobDetail d) {
    final answer = _checklist?.answer;
    final form = answer?.templateId ?? d.maintenance?.checklistTemplateId;
    if (form == null) return const [];
    final waiting = _waitingRows(kFixflowFormOpType);
    return [
      const Divider(height: 32),
      FixflowSectionHeader(ffT('fixflow.mobile.checklist', 'Checklist')),
      ...waiting,
      if (answer != null)
        ListTile(
          key: const Key('fixflow_checklist_answer'),
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.checklist_outlined),
          title: Text(ffT('fixflow.mobile.checklist_done', 'Filled in')),
          subtitle: Text(fixflowDateTime(answer.at)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _openChecklist(d.job, form, answer),
        )
      else if (waiting.isEmpty) ...[
        if (_checklist == null && d.savedAt == null)
          FixflowNote(
              ffT('fixflow.mobile.part_failed', 'This could not be read.')),
        FilledButton.tonalIcon(
          key: const Key('fixflow_fill_checklist'),
          onPressed: _busy ? null : () => _openChecklist(d.job, form, null),
          icon: const Icon(Icons.checklist_outlined),
          label: Text(ffT(
              'fixflow.pm.job.fill_checklist', 'Fill in the checklist')),
        ),
      ],
    ];
  }

  /// Why a part of the page is empty: not reachable, not read, or [nothing].
  Widget _empty(FixflowJobDetail d, List<Object>? rows, String nothing) =>
      FixflowNote(rows != null
          ? nothing
          : d.savedAt != null
              ? ffT('fixflow.mobile.needs_connection',
                  'This is shown when there is a connection.')
              : ffT('fixflow.mobile.part_failed', 'This could not be read.'));

  List<Widget> _waitingRows(String kind) => [
        for (final op in _entriesWaiting)
          if (op.entityType == kind) FixflowWaitingRow(op),
      ];

  List<Widget> _labourPart(FixflowJobDetail d) {
    final rows = _labour;
    final waiting = _waitingRows(kFixflowWorklogOpType);
    return [
      FixflowSectionHeader(
        ffT('fixflow.mobile.worklogs', 'Work log'),
        action: TextButton.icon(
          key: const Key('fixflow_log_work'),
          onPressed: _busy ? null : _addLabour,
          icon: const Icon(Icons.timer_outlined),
          label: Text(ffT('fixflow.mobile.log_work', 'Log work')),
        ),
      ),
      if (rows == null || rows.isEmpty && waiting.isEmpty)
        _empty(
            d, rows, ffT('fixflow.mobile.no_worklogs', 'No work logged yet.')),
      ...waiting,
      if (rows != null && rows.isNotEmpty) ...[
        FixflowNote(
            ffT('fixflow.mobile.worklog_total', 'Total: {total}', params: {
          'total': fixflowMinutes(rows.fold<int>(0, (s, w) => s + w.minutes)),
        })),
        for (final w in rows)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.timer_outlined),
            title: Text(fixflowMinutes(w.minutes)),
            subtitle: Text([
              fixflowDate(w.workDate),
              if (w.description case final text?) text,
            ].where((s) => s.isNotEmpty).join(' · ')),
          ),
      ],
    ];
  }

  List<Widget> _photoPart(FixflowJobDetail d) {
    final rows = _files;
    final waiting = _waitingRows(kFixflowPhotoOpType);
    return [
      FixflowSectionHeader(
        ffT('fixflow.mobile.attachments', 'Photos & files'),
        action: TextButton.icon(
          key: const Key('fixflow_add_photo'),
          onPressed: _busy ? null : _addPhoto,
          icon: const Icon(Icons.add_a_photo_outlined),
          label: Text(ffT('fixflow.mobile.add_photo', 'Add photo')),
        ),
      ),
      if (rows == null || rows.isEmpty && waiting.isEmpty)
        _empty(
            d, rows, ffT('fixflow.mobile.no_attachments', 'No attachments.')),
      ...waiting,
      for (final a in rows ?? const <FixflowAttachment>[])
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(a.isImage
              ? Icons.image_outlined
              : Icons.insert_drive_file_outlined),
          title: Text(a.fileName, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text(fixflowDateTime(a.createdAt)),
          onTap: () => _openFile(a),
        ),
    ];
  }

  List<Widget> _historyPart(FixflowJobDetail d) {
    final rows = _history;
    return [
      FixflowSectionHeader(ffT('fixflow.mobile.history', 'Status history')),
      if (rows == null || rows.isEmpty)
        _empty(
            d,
            rows,
            ffT('fixflow.mobile.no_history',
                'The status has not changed yet.')),
      for (final (i, h) in (rows ?? const <FixflowStatusChange>[]).indexed)
        KeyedSubtree(
            key: ValueKey(i),
            child: ListTile(
              key: const Key('fixflow_history_row'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.timeline, size: 20),
              title: Text(h.fromStatus == null
                  ? _catalog.nameOf(h.toStatus)
                  : '${_catalog.nameOf(h.fromStatus)} → ${_catalog.nameOf(h.toStatus)}'),
              subtitle: Text([
                fixflowDateTime(h.at),
                if (h.reason case final text?) text,
              ].where((s) => s.isNotEmpty).join(' · ')),
            )),
    ];
  }
}
