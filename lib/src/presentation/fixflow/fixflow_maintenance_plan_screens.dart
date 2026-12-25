import 'package:flutter/material.dart';

import '../../core/fixflow/fixflow_maintenance_plan_service.dart';
import '../../core/fixflow/fixflow_models.dart';
import '../../core/fixflow/fixflow_services.dart';
import '../../core/localization/translate_or.dart';
import '../../core/time/app_clock.dart';
import '../widgets/feedback/answer_view.dart';
import '../widgets/feedback/app_empty_state.dart';
import '../widgets/feedback/app_badge.dart';
import 'fixflow_common.dart';
import 'fixflow_job_screen.dart';

/// "Every 2 week(s): Mon, Thu": the rule of a plan in words, the texts of the
/// web (`pmRuleSummary`). Day 31 says "month end": a shorter month uses its
/// last day.
String fixflowPlanRule(FixflowMaintenancePlan plan) {
  final n = plan.interval;
  switch (plan.freq) {
    case 'day':
      return tOr('fixflow.pm.rule.every_day', 'Every {{n}} day(s)',
          params: {'n': n});
    case 'week':
      const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
      return tOr('fixflow.pm.rule.every_week', 'Every {{n}} week(s): {{days}}',
          params: {
            'n': n,
            'days': [
              for (final d in plan.weekdays)
                tOr('fixflow.pm.weekday.$d', names[d - 1]),
            ].join(', '),
          });
    default:
      final text = tOr('fixflow.pm.rule.every_month',
          'Every {{n}} month(s) on day {{day}}',
          params: {'n': n, 'day': plan.monthday});
      return plan.monthday == 31
          ? '$text (${tOr('fixflow.pm.rule.month_end', 'month end')})'
          : text;
  }
}

String _stateText(FixflowPlanState state) => switch (state) {
      FixflowPlanState.active => tOr('fixflow.pm.state.active', 'Active'),
      FixflowPlanState.paused => tOr('fixflow.pm.state.paused', 'Paused'),
      FixflowPlanState.ended => tOr('fixflow.pm.state.ended', 'Ended'),
      FixflowPlanState.error => tOr('fixflow.pm.state.error', 'Error'),
    };

Widget _stateBadge(FixflowPlanState state) => IntrinsicWidth(
      child: AppBadge(
        label: _stateText(state),
        size: AppBadgeSize.small,
        variant: switch (state) {
          FixflowPlanState.active => AppBadgeVariant.success,
          FixflowPlanState.paused => AppBadgeVariant.warning,
          FixflowPlanState.ended => AppBadgeVariant.neutral,
          FixflowPlanState.error => AppBadgeVariant.error,
        },
      ),
    );

/// The next date in words; a date that could not be read is said, not left out.
String _nextText(FixflowMaintenancePlan plan) {
  if (plan.paused) return '-';
  final dates = plan.nextDates;
  if (dates == null) {
    return tOr('fixflow.pm.preview.error', 'The dates could not be calculated.');
  }
  return dates.isEmpty
      ? tOr('fixflow.pm.preview.empty', 'There is no next date for this rule.')
      : _day(dates.first);
}

/// "Mon, 28 Dec 2026"
String _day(DateTime d) => '${AppClock.dayLabel(d)} ${d.year}';

/// **Maintenance plans** (`/fixflow/maintenance/plans`), to read: what is done
/// again and again, where, how often, and when next.
class FixflowMaintenancePlansScreen extends StatefulWidget {
  const FixflowMaintenancePlansScreen({super.key, this.clock});

  final DateTime Function()? clock;

  @override
  State<FixflowMaintenancePlansScreen> createState() =>
      _FixflowMaintenancePlansScreenState();
}

class _FixflowMaintenancePlansScreenState
    extends State<FixflowMaintenancePlansScreen> {
  final _view = GlobalKey<AnswerViewState<List<FixflowMaintenancePlan>>>();
  String _words = '';

  Future<({List<FixflowMaintenancePlan> value, DateTime? savedAt})>
      _read() async {
    final answer = await FixflowServices.maintenancePlans.list();
    return (value: answer.plans, savedAt: answer.savedAt);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(
              tOr('fixflow.pm.list.title', 'Preventive maintenance plans')),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: tOr('common.refresh', 'Refresh'),
              onPressed: () => _view.currentState?.refresh(),
            ),
          ],
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
              child: TextField(
                key: const Key('fixflow_plans_search'),
                onChanged: (v) => setState(() => _words = v),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  labelText: tOr('fixflow.pm.list.search', 'Search plans'),
                ),
              ),
            ),
            Expanded(
              child: AnswerView<List<FixflowMaintenancePlan>>(
                key: _view,
                clock: widget.clock,
                read: _read,
                builder: _rows,
              ),
            ),
          ],
        ),
      );

  List<Widget> _rows(BuildContext context, List<FixflowMaintenancePlan> all) {
    final words = _words.trim().toLowerCase();
    final shown = [
      for (final p in all)
        if ('${p.name} ${p.targetName ?? ''} ${p.siteName ?? ''}'
            .toLowerCase()
            .contains(words))
          p,
    ];
    if (shown.isEmpty) {
      return [
        AppEmptyState(
          icon: Icons.event_repeat_outlined,
          title: words.isEmpty
              ? tOr('fixflow.pm.list.empty_title', 'No maintenance plans yet')
              : tOr('fixflow.pm.list.empty_search',
                  'No plan matches your search'),
        ),
      ];
    }
    return [
      for (final plan in shown)
        Card(
          margin: const EdgeInsets.only(bottom: 8),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey('fixflow_plan_row_${plan.id}'),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => FixflowMaintenancePlanScreen(
                    planId: plan.id, clock: widget.clock))),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(plan.name,
                          style: Theme.of(context).textTheme.titleSmall),
                      _stateBadge(plan.state),
                    ],
                  ),
                  const SizedBox(height: 4),
                  FixflowFact(tOr('fixflow.pm.list.col_target', 'Target'),
                      plan.targetName),
                  FixflowFact(tOr('fixflow.pm.list.col_rule', 'Recurrence'),
                      fixflowPlanRule(plan)),
                  FixflowFact(tOr('fixflow.pm.list.col_next', 'Next date'),
                      _nextText(plan)),
                  FixflowFact(tOr('fixflow.pm.list.col_assignee', 'Assignee'),
                      plan.assigneeName),
                ],
              ),
            ),
          ),
        ),
    ];
  }
}

typedef _PlanPage = ({
  FixflowMaintenancePlan plan,
  List<FixflowPlanJob>? jobs,
  FixflowStatusCatalog statuses,
});

/// One maintenance plan (`/fixflow/maintenance/plans/<id>`), to read: the
/// rule, the next dates, and the jobs it has opened.
class FixflowMaintenancePlanScreen extends StatefulWidget {
  const FixflowMaintenancePlanScreen(
      {super.key, required this.planId, this.clock});

  final String planId;
  final DateTime Function()? clock;

  @override
  State<FixflowMaintenancePlanScreen> createState() =>
      _FixflowMaintenancePlanScreenState();
}

class _FixflowMaintenancePlanScreenState
    extends State<FixflowMaintenancePlanScreen> {
  final _view = GlobalKey<AnswerViewState<_PlanPage?>>();

  Future<({_PlanPage? value, DateTime? savedAt})> _read() async {
    final answer = await FixflowServices.maintenancePlans.read(widget.planId);
    if (answer == null) return (value: null, savedAt: null);
    final statuses = await FixflowServices.status
        .catalog(FixflowConstants.maintenanceEntity);
    return (
      value: (plan: answer.plan, jobs: answer.jobs, statuses: statuses),
      savedAt: answer.savedAt,
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(
              tOr('breadcrumb.fixflow_pm_plan_edit', 'Maintenance plan')),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: tOr('common.refresh', 'Refresh'),
              onPressed: () => _view.currentState?.refresh(),
            ),
          ],
        ),
        body: AnswerView<_PlanPage?>(
          key: _view,
          clock: widget.clock,
          read: _read,
          builder: _page,
        ),
      );

  List<Widget> _page(BuildContext context, _PlanPage? page) {
    if (page == null) {
      return [
        AppEmptyState(
          icon: Icons.event_busy_outlined,
          title: tOr('fixflow.mobile.plan_not_found',
              'This plan is not there, or you may not see it.'),
        ),
      ];
    }
    final plan = page.plan, jobs = page.jobs, dates = plan.nextDates;
    final theme = Theme.of(context);
    String? days(int? n) => n == null ? null : '$n';
    return [
      Text(plan.name, style: theme.textTheme.titleLarge),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 4, children: [
        _stateBadge(plan.state),
        FixflowPriorityChip(code: plan.priority),
      ]),
      if (plan.lastError != null)
        FixflowNote(tOr('fixflow.pm.error.last_error_title',
            'The last run failed')),
      if (plan.description case final text?) ...[
        const SizedBox(height: 12),
        Text(text),
      ],
      const SizedBox(height: 12),
      FixflowFact(tOr('fixflow.pm.list.col_rule', 'Recurrence'),
          fixflowPlanRule(plan)),
      FixflowFact(tOr('fixflow.pm.field.start_time', 'Start time'),
          plan.startTime),
      FixflowFact(
          tOr('fixflow.pm.list.col_target', 'Target'), plan.targetName),
      if (plan.siteName != plan.targetName)
        FixflowFact(tOr('fixflow.pm.field.site', 'Site'), plan.siteName),
      FixflowFact(tOr('fixflow.pm.list.col_assignee', 'Assignee'),
          plan.assigneeName),
      FixflowFact(
          tOr('fixflow.pm.field.duration', 'Estimated duration (hours)'),
          plan.durationHours?.toString()),
      FixflowFact(tOr('fixflow.pm.field.checklist', 'Checklist form'),
          plan.checklistName),
      FixflowFact(
          tOr('fixflow.pm.field.lead_time', 'Open how many days ahead'),
          days(plan.leadTimeDays)),
      FixflowFact(
          tOr('fixflow.pm.field.complete_within', 'Complete within (days)'),
          days(plan.completeWithinDays)),
      FixflowFact(tOr('fixflow.pm.field.start_date', 'Start'),
          fixflowDate(plan.startDate)),
      FixflowFact(tOr('fixflow.mobile.plan_end', 'End'),
          fixflowDate(plan.endDate)),
      const SizedBox(height: 20),
      FixflowSectionHeader(tOr('fixflow.pm.preview.title', 'Next dates')),
      if (plan.paused)
        FixflowNote(tOr('fixflow.mobile.plan_paused',
            'The plan is paused; it opens no jobs.'))
      else if (dates == null || dates.isEmpty)
        FixflowNote(_nextText(plan))
      else
        for (final d in dates)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(_day(d)),
          ),
      const SizedBox(height: 20),
      FixflowSectionHeader(tOr('fixflow.mobile.plan_jobs', 'Jobs of this plan')),
      if (jobs == null)
        FixflowNote(
            tOr('fixflow.mobile.part_failed', 'This could not be read.'))
      else if (jobs.isEmpty)
        FixflowNote(tOr('fixflow.pm.jobs.empty',
            'No job has been opened by this plan')),
      for (final j in jobs ?? const <FixflowPlanJob>[])
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(j.name),
          subtitle: Text([
            j.code,
            fixflowDate(j.on),
            page.statuses.nameOf(j.status),
          ].where((s) => s.isNotEmpty).join(' · ')),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => FixflowJobScreen(
                  entityType: FixflowConstants.maintenanceEntity, id: j.id))),
        ),
    ];
  }
}
