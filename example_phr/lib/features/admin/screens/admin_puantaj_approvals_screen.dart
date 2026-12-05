import 'package:flutter/material.dart' hide FormField;
import 'package:go_router/go_router.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import '../../ess/ess_common.dart';
import 'admin_attendance_common.dart';

/// Puantaj Onayları — `/admin/puantaj/approvals`. Son dönemlerin puantaj-kilit
/// (onay) durumu. Onaysız dönemler "Onayla" ile kilitlenir (web
/// `PdksService.lockMonth` ile aynı sözleşme). Kilitli dönemler "Onaylandı"
/// rozeti ve "Yeniden aç" düğmesi gösterir: gerekçe sorulur ve
/// `fn_pdks_unlock_month` çağrılır (tenant admin; denetim kaydı).
class AdminPuantajApprovalsScreen extends StatefulWidget {
  const AdminPuantajApprovalsScreen({super.key});

  @override
  State<AdminPuantajApprovalsScreen> createState() =>
      _AdminPuantajApprovalsScreenState();
}

class _AdminPuantajApprovalsScreenState
    extends State<AdminPuantajApprovalsScreen> {
  final _ctrl = AsyncViewController();
  final Set<String> _busy = {};

  Future<void> _approve(AttendanceLockRow row) async {
    final key = '${row.periodYear}-${row.periodMonth}';
    final label = essMonthYear(row.periodYear, row.periodMonth);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(essT('hr.puantaj.approve_title', 'Approve timesheet')),
        content: Text(
          '$label ${essT('hr.puantaj.approve_confirm', 'dönemini onaylamak (kilitlemek) istiyor musunuz?')}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(essT('common.cancel', 'Cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(essT('common.approve', 'Approve')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _busy.add(key));
    try {
      await adminAttendanceService.approvePeriod(
          row.periodYear, row.periodMonth);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(essT('hr.puantaj.approved_ok', 'Timesheet approved')),
            backgroundColor: AppColors.success,
          ),
        );
      }
      _ctrl.reload();
    } catch (e) {
      Logger.error('Failed to approve puantaj period', e);
      if (mounted) {
        setState(() => _busy.remove(key));
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            // Refused for this role → translated "no permission"; never the raw
            // exception text.
            content: Text(AccessErrors.actionMessage(e,
                fallback:
                    essT('hr.puantaj.approve_failed', 'Approval failed'))),
            backgroundColor: AppColors.error,
          ),
        );
      }
    }
  }

  /// Reopen a locked month: asks for the reason `fn_pdks_unlock_month`
  /// requires, then reports exactly what the server did.
  Future<void> _reopen(AttendanceLockRow row) async {
    final key = '${row.periodYear}-${row.periodMonth}';
    final label = essMonthYear(row.periodYear, row.periodMonth);
    final reason = await showDialog<String>(
      context: context,
      builder: (ctx) => _ReopenReasonDialog(periodLabel: label),
    );
    if (reason == null || !mounted) return;

    setState(() => _busy.add(key));
    final outcome = await adminAttendanceService
        .reopenPeriod(row.periodYear, row.periodMonth, reason: reason);
    if (!mounted) return;
    setState(() => _busy.remove(key));
    final ok = outcome.isOk;
    final String msg;
    switch (outcome) {
      case PdksWriteOutcome.ok:
        msg = essT('hr.puantaj.reopened_ok', 'The month was reopened');
      case PdksWriteOutcome.nothingToDo:
        msg = essT('hr.puantaj.not_locked', 'This month is not locked');
      case PdksWriteOutcome.denied:
        msg = AccessErrors.deniedActionText();
      case PdksWriteOutcome.notChanged:
        msg = PdksErrors.notChangedText();
      case PdksWriteOutcome.reasonRequired:
        msg = essT('hr.puantaj.reopen_reason_required',
            'The reason must be at least 3 characters');
      case PdksWriteOutcome.periodLocked:
      case PdksWriteOutcome.failed:
        msg =
            essT('hr.puantaj.reopen_failed', 'The month could not be reopened');
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: ok ? AppColors.success : AppColors.error,
    ));
    _ctrl.reload();
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: essT('hr.puantaj.approvals_title', 'Timesheet approvals'),
      onBack: () => context.pop(),
      actions: [
        AppIconButton(icon: Icons.refresh, onPressed: _ctrl.reload),
      ],
      child: AsyncView<List<AttendanceLockRow>>(
        controller: _ctrl,
        load: () => adminAttendanceService.puantajApprovals(),
        errorFallback: essT(
            'common.data_load_error', 'An error occurred while loading data'),
        isEmpty: (rows) => rows.isEmpty,
        emptyBuilder: (_) => pdksEmptyScroll(
          icon: Icons.fact_check_outlined,
          title: essT('hr.puantaj.no_periods', 'No approval periods'),
        ),
        builder: (context, rows) => _content(context, rows),
      ),
    );
  }

  Widget _content(BuildContext context, List<AttendanceLockRow> rows) {
    return ListView.separated(
      padding: AppSpacing.screenPadding,
      itemCount: rows.length,
      separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.sm),
      itemBuilder: (_, i) {
        final row = rows[i];
        final key = '${row.periodYear}-${row.periodMonth}';
        return _PeriodCard(
          row: row,
          busy: _busy.contains(key),
          onApprove: () => _approve(row),
          onReopen: () => _reopen(row),
        );
      },
    );
  }
}

class _PeriodCard extends StatelessWidget {
  final AttendanceLockRow row;
  final bool busy;
  final VoidCallback onApprove;
  final VoidCallback onReopen;

  const _PeriodCard({
    required this.row,
    required this.busy,
    required this.onApprove,
    required this.onReopen,
  });

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Padding(
        padding: AppSpacing.cardInsets,
        child: Row(
          children: [
            Icon(
              row.locked ? Icons.lock_outline : Icons.lock_open_outlined,
              color: row.locked
                  ? AppColors.success
                  : AppColors.secondaryLabel(context),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    essMonthYear(row.periodYear, row.periodMonth),
                    style: AppTypography.headline,
                  ),
                  if (row.locked && row.lockedAt != null) ...[
                    const SizedBox(height: AppSpacing.xxs),
                    Text(
                      '${essT('hr.puantaj.approved_at', 'Onay tarihi')}: ${essDate(row.lockedAt)}',
                      style: AppTypography.caption1.copyWith(
                        color: AppColors.secondaryLabel(context),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            if (row.locked) ...[
              AppBadge(
                label: essT('hr.puantaj.approved', 'Approved'),
                variant: AppBadgeVariant.success,
                size: AppBadgeSize.small,
              ),
              AppIconButton(
                icon: Icons.lock_open_outlined,
                tooltip: essT('hr.puantaj.reopen', 'Reopen'),
                onPressed: busy ? null : onReopen,
              ),
            ] else
              SizedBox(
                width: 108,
                child: AppButton(
                  label: essT('common.approve', 'Approve'),
                  onPressed: busy ? null : onApprove,
                  variant: AppButtonVariant.primary,
                  size: AppButtonSize.small,
                  isLoading: busy,
                  isFullWidth: true,
                  icon: Icons.check,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Asks for the reopen reason (3–500 characters, as the server checks).
class _ReopenReasonDialog extends StatefulWidget {
  final String periodLabel;
  const _ReopenReasonDialog({required this.periodLabel});

  @override
  State<_ReopenReasonDialog> createState() => _ReopenReasonDialogState();
}

class _ReopenReasonDialogState extends State<_ReopenReasonDialog> {
  final _text = TextEditingController();

  bool get _valid {
    final n = _text.text.trim().length;
    return n >= AdminAttendanceService.reopenReasonMin &&
        n <= AdminAttendanceService.reopenReasonMax;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(essT('hr.puantaj.reopen_title', 'Reopen the month')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${widget.periodLabel} — ${essT('hr.puantaj.reopen_hint', 'Kilit kaldırılır ve puantaj yeniden düzenlenebilir. Gerekçe denetim kaydına yazılır.')}',
          ),
          const SizedBox(height: AppSpacing.sm),
          TextField(
            controller: _text,
            autofocus: true,
            maxLength: AdminAttendanceService.reopenReasonMax,
            maxLines: 3,
            minLines: 1,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: essT('hr.puantaj.reopen_reason', 'Reason'),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(essT('common.cancel', 'Cancel')),
        ),
        TextButton(
          onPressed: _valid
              ? () => Navigator.of(context).pop(_text.text.trim())
              : null,
          child: Text(essT('hr.puantaj.reopen', 'Reopen')),
        ),
      ],
    );
  }
}
