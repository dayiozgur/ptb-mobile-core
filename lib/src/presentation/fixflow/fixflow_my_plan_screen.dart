import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/fixflow/fixflow_job.dart';
import '../../core/fixflow/fixflow_models.dart';
import '../../core/fixflow/fixflow_plan_service.dart';
import '../../core/fixflow/fixflow_services.dart';
import '../../core/realtime/realtime_refresher.dart';
import '../../core/sla/sla_clock.dart';
import '../../core/theme/app_colors.dart';
import '../../core/time/app_clock.dart';
import '../widgets/feedback/app_empty_state.dart';
import '../widgets/feedback/saved_answer_banner.dart';
import 'fixflow_common.dart';
import 'fixflow_job_screen.dart';

/// **My plan** (`/fixflow/my-plan`): the open tickets and maintenances of the
/// signed-in person in the order of the day ([FixflowPlan.groupsAt]). Each row
/// says what, where, when, how urgent, and how long is left until the SLA is
/// broken.
class FixflowMyPlanScreen extends StatefulWidget {
  const FixflowMyPlanScreen({super.key, this.clock});

  final DateTime Function()? clock;

  @override
  State<FixflowMyPlanScreen> createState() => _FixflowMyPlanScreenState();
}

class _FixflowMyPlanScreenState extends State<FixflowMyPlanScreen> {
  FixflowPlan? _plan;
  Map<String, FixflowStatusCatalog> _statuses = const {};
  bool _loading = true;
  bool _failed = false;

  /// The time left runs on while the page is open.
  Timer? _tick;
  final List<RealtimeRefresher> _live = [];

  DateTime get _now => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _load();
    _tick = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
    for (final table in const ['tickets', 'maintenances']) {
      _live.add(RealtimeRefresher()
        ..start(table: table, onChange: () => _load(quiet: true)));
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    for (final r in _live) {
      r.dispose();
    }
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    if (!mounted) return;
    if (!quiet && _plan == null) {
      setState(() {
        _loading = true;
        _failed = false;
      });
    }
    try {
      final plan = await FixflowServices.plan.load();
      final status = FixflowServices.status;
      final names = await Future.wait([
        status.catalog(FixflowConstants.ticketEntity),
        status.catalog(FixflowConstants.maintenanceEntity),
      ]);
      if (!mounted) return;
      setState(() {
        _plan = plan;
        _statuses = {
          FixflowConstants.ticketEntity: names[0],
          FixflowConstants.maintenanceEntity: names[1],
        };
        _loading = false;
        _failed = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        // A plan that is shown stays; a refresh that failed is said.
        _failed = true;
      });
    }
  }

  Future<void> _open(FixflowJob job) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) =>
            FixflowJobScreen(entityType: job.entityType, id: job.id)));
    await _load(quiet: true);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(ffT('fixflow.mobile.plan.title', 'My plan')),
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

  Widget _body() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    final plan = _plan;
    if (plan == null) {
      return Center(
        child: SingleChildScrollView(
          child: AppEmptyState(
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
    final now = _now;
    final groups = plan.groupsAt(now);
    return Column(
      children: [
        if (plan.savedAt case final at?) SavedAnswerBanner(savedAt: at, now: now),
        if (_failed)
          MaterialBanner(
            key: const Key('fixflow_plan_refresh_failed'),
            content: Text(ffT('fixflow.mobile.plan.refresh_failed',
                'The plan could not be refreshed. What you see is the answer from before.')),
            actions: [
              TextButton(
                onPressed: _load,
                child: Text(ffT('fixflow.mobile.retry', 'Retry')),
              ),
            ],
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            child: groups.isEmpty
                ? ListView(children: [
                    const SizedBox(height: 48),
                    AppEmptyState(
                      icon: Icons.event_available_outlined,
                      title: ffT('fixflow.mobile.plan.empty_title',
                          'No open jobs'),
                      message: ffT('fixflow.mobile.plan.empty_message',
                          'No open ticket or maintenance is assigned to you.'),
                    ),
                  ])
                : ListView(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                    children: [
                      for (final (group, jobs) in groups) ...[
                        _GroupHeader(group: group, count: jobs.length),
                        for (final job in jobs)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: FixflowPlanRow(
                              job: job,
                              group: group,
                              now: now,
                              sla: plan.slaOf(job, now),
                              catalog: _statuses[job.entityType] ??
                                  FixflowStatusCatalog.empty,
                              onTap: () => _open(job),
                            ),
                          ),
                      ],
                    ],
                  ),
          ),
        ),
      ],
    );
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({required this.group, required this.count});

  final FixflowJobGroup group;
  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final label = switch (group) {
      FixflowJobGroup.running =>
        ffT('fixflow.mobile.plan.running', 'In progress'),
      FixflowJobGroup.late => ffT('fixflow.mobile.plan.late', 'Late'),
      FixflowJobGroup.today => ffT('fixflow.mobile.plan.today', 'Today'),
      FixflowJobGroup.later => ffT('fixflow.mobile.plan.later', 'Next'),
    };
    return Semantics(
      header: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
        child: Text(
          '$label ($count)',
          key: ValueKey('fixflow_plan_group_${group.name}'),
          style: theme.textTheme.titleMedium?.copyWith(
            color:
                group == FixflowJobGroup.late ? theme.colorScheme.error : null,
          ),
        ),
      ),
    );
  }
}

/// One job of the plan.
class FixflowPlanRow extends StatelessWidget {
  const FixflowPlanRow({
    super.key,
    required this.job,
    required this.group,
    required this.now,
    required this.catalog,
    this.sla,
    this.onTap,
  });

  final FixflowJob job;
  final FixflowJobGroup group;
  final DateTime now;
  final SlaStatus? sla;
  final FixflowStatusCatalog catalog;
  final VoidCallback? onTap;

  /// "14:00" today, "Fri, 26 Dec 14:00" on another day.
  static String _at(DateTime d, DateTime now) =>
      AppClock.ymd(d) == AppClock.ymd(now)
          ? AppClock.hm(d)
          : '${AppClock.dayLabel(d)} ${AppClock.hm(d)}';

  /// The planned time, and the due date where it matters: when there is no
  /// planned time, or when it has passed.
  static List<String> when(FixflowJob job, DateTime now) {
    final start = job.start, end = job.end, due = job.dueDate;
    final late = due != null && due.isBefore(now);
    return [
      if (start != null)
        end == null
            ? _at(start, now)
            : '${_at(start, now)} – ${AppClock.ymd(start) == AppClock.ymd(end) ? AppClock.hm(end) : _at(end, now)}',
      if (due != null && (start == null || late))
        late
            ? ffT('fixflow.mobile.plan.was_due', 'Was due {time}',
                params: {'time': _at(due, now)})
            : ffT('fixflow.mobile.plan.due', 'Due {time}',
                params: {'time': _at(due, now)}),
      if (start == null && due == null)
        ffT('fixflow.mobile.plan.no_date', 'No date planned'),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final late = job.dueDate?.isBefore(now) ?? false;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('fixflow_plan_${job.entityType}_${job.id}'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    job.isMaintenance
                        ? Icons.build_outlined
                        : Icons.confirmation_number_outlined,
                    size: 20,
                    color: colors.primary,
                    semanticLabel: job.isMaintenance
                        ? ffT('fixflow.mobile.kind_maintenance', 'Maintenance')
                        : ffT('fixflow.mobile.ticket_detail', 'Ticket'),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(job.title,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              if (job.siteName case final site?)
                _line(theme, Icons.place_outlined, site),
              _line(theme, Icons.event_outlined, when(job, now).join(' · '),
                  color: late ? colors.error : null),
              if (sla case final s?)
                _line(theme, Icons.timer_outlined, 'SLA: ${s.text}',
                    color: s.level == SlaLevel.breached ? colors.error : null,
                    // Amber is too light for text; the words stay readable.
                    iconColor: s.level == SlaLevel.warning
                        ? AppColors.warning
                        : null,
                    strong: s.level != SlaLevel.onTrack),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FixflowPriorityChip(
                      code: job.priorityCode,
                      name: job.priorityName,
                      colorHex: job.priorityColor),
                  FixflowStatusChip(status: job.status, catalog: catalog),
                  Text(job.displayCode,
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: colors.onSurfaceVariant)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _line(ThemeData theme, IconData icon, String text,
          {Color? color, Color? iconColor, bool strong = false}) =>
      Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Icon(icon,
                  size: 16,
                  color: iconColor ??
                      color ??
                      theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(text,
                  style: theme.textTheme.bodyMedium?.copyWith(
                      color: color,
                      fontWeight: strong ? FontWeight.w600 : null)),
            ),
          ],
        ),
      );
}
