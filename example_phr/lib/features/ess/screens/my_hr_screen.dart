import 'package:flutter/material.dart' hide FormField;
import 'package:go_router/go_router.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import '../ess_common.dart';

/// "İK Özetim" — çalışan self-servis panosu (`/hr/my-hr`).
///
/// Özet kutucukları (kalan izin günü, bekleyen izin talebi, son bordro dönemi,
/// oryantasyon ilerleme %) + diğer ESS ekranlarına hızlı-erişim kartları. Web
/// `MyHrHubComponent` port'u; veri mevcut ESS servislerinden toplanır
/// (`HrProfileService.myHrSummary`). Hızlı-erişim kartları çekirdek
/// [ScreenResolver] üzerinden ilgili ekrana götürür.
class MyHrScreen extends StatefulWidget {
  const MyHrScreen({super.key});

  @override
  State<MyHrScreen> createState() => _MyHrScreenState();
}

class _MyHrScreenState extends State<MyHrScreen> {
  final _ctrl = AsyncViewController();

  void _navTo(String path) {
    // Resolved once: a redraw of the app must not swap the open page.
    final screen =
        ScreenResolver.resolve(MenuItem(itemKey: '', title: '', path: path));
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: essT('nav.phr_my_hr', 'My HR'),
      onBack: () => context.pop(),
      actions: [
        AppIconButton(icon: Icons.refresh, onPressed: _ctrl.reload),
      ],
      // Yükleme/hata/pull-to-refresh çekirdek AsyncView'de (boilerplate dedup).
      child: AsyncView<HrSummary>(
        controller: _ctrl,
        load: () => hrProfileService.myHrSummary(),
        errorFallback: essT(
            'common.data_load_error', 'An error occurred while loading data'),
        builder: (context, s) => _content(context, s),
      ),
    );
  }

  Widget _content(BuildContext context, HrSummary s) {
    return ListView(
      padding: AppSpacing.screenPadding,
      children: [
        _kpiGrid(context, s),
        const SizedBox(height: AppSpacing.lg),
        // Hızlı erişim ÖNCE (aksiyonlar her koşulda görünür — grafik render
        // sorunundan bağımsız).
        Text(
          essT('hr.my_hr.quick_links', 'Quick links'),
          style: AppTypography.headline,
        ),
        const SizedBox(height: AppSpacing.sm),
        ..._quickLinks(context),
        const SizedBox(height: AppSpacing.lg),
        // İzin bakiyesi grafiği EN SONDA (layout-izole; self p_staff_id null).
        AggregateChartCard(
          title: essT('hr.my_hr.leave_balance_chart', 'Leave balance'),
          subtitle: essT('hr.my_hr.leave_balance_chart_sub',
              'Entitled / used / remaining by leave type'),
          rpc: 'fn_leave_balance_summary',
          transform: leaveChartRows,
          chartKind: 'bar_chart',
          visualConfig: const {
            'labelField': 'leave_type_name',
            'valueFields': ['entitled', 'used', 'remaining'],
          },
          height: 240,
        ),
        const SizedBox(height: AppSpacing.md),
      ],
    );
  }

  Widget _kpiGrid(BuildContext context, HrSummary s) {
    final slip = s.latestPayslip;
    final tiles = <Widget>[
      _StatTile(
        icon: Icons.event_available_outlined,
        color: AppColors.success,
        value: _numStr(s.leaveRemainingDays),
        label: essT('hr.my_hr.kpi_leave_remaining', 'Leave remaining'),
      ),
      _StatTile(
        icon: Icons.hourglass_bottom_outlined,
        color: AppColors.warning,
        value: '${s.pendingLeaveRequests}',
        label: essT('hr.my_hr.kpi_leave_pending', 'Pending leave requests'),
      ),
      _StatTile(
        icon: Icons.receipt_long_outlined,
        color: AppColors.primary,
        value: slip != null
            ? essMonthYear(slip.periodYear, slip.periodMonth)
            : '—',
        label: essT('hr.my_hr.kpi_latest_payslip', 'Latest payslip period'),
      ),
      _StatTile(
        icon: Icons.checklist_outlined,
        color: AppColors.info,
        value: s.hasOnboarding ? '%${s.onboardingProgressPct}' : '—',
        label: essT('hr.my_hr.kpi_onboarding', 'Oryantasyon ilerleme'),
      ),
    ];

    // NOT: Row+crossAxisAlignment.stretch, ListView (sınırsız-yükseklik) içinde
    // IntrinsicHeight olmadan layout hatası verebiliyordu → IntrinsicHeight ile
    // sarıldı (eşit-yükseklik kart korunur, hata giderilir).
    return Column(
      children: [
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: tiles[0]),
              const SizedBox(width: AppSpacing.sm),
              Expanded(child: tiles[1]),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: tiles[2]),
              const SizedBox(width: AppSpacing.sm),
              Expanded(child: tiles[3]),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _quickLinks(BuildContext context) {
    final links = <_QuickLink>[
      _QuickLink(
          Icons.event_available_outlined,
          AppColors.success,
          essT('hr.my_hr.leave_balance', 'My leave balance'),
          '/hr/leave/my-balance'),
      _QuickLink(
          Icons.playlist_add_check_outlined,
          AppColors.success,
          essT('hr.my_hr.leave_requests', 'My leave requests'),
          '/hr/leave/my-requests'),
      _QuickLink(Icons.receipt_long_outlined, AppColors.primary,
          essT('hr.my_hr.payslips', 'My payslips'), '/hr/payroll/my-payslips'),
      _QuickLink(
          Icons.document_scanner_outlined,
          AppColors.info,
          essT('hr.my_hr.scan_expense', 'Scan receipt / invoice'),
          '/hr/expense/scan'),
      _QuickLink(Icons.campaign_outlined, AppColors.warning,
          essT('hr.my_hr.announcements', 'Duyurular'), '/announcements'),
      _QuickLink(Icons.account_tree_outlined, AppColors.secondary,
          essT('hr.my_hr.org_chart', 'Org chart'), '/admin/org-chart'),
      _QuickLink(Icons.access_time_outlined, AppColors.info,
          essT('hr.my_hr.attendance', 'My timesheet'), '/hr/pdks'),
      _QuickLink(Icons.flag_outlined, AppColors.primary,
          essT('hr.my_hr.goals', 'Hedeflerim'), '/hr/performance/my-goals'),
      _QuickLink(Icons.star_outline, AppColors.warning,
          essT('hr.my_hr.reviews', 'My reviews'), '/hr/performance/my-reviews'),
      _QuickLink(Icons.checklist_outlined, AppColors.info,
          essT('hr.my_hr.onboarding', 'Oryantasyonum'), '/my-onboarding'),
      _QuickLink(Icons.person_outline, AppColors.secondary,
          essT('hr.my_hr.profile', 'My HR profile'), '/hr/profile'),
    ];

    return [
      for (final l in links) ...[
        _linkCard(context, l),
        const SizedBox(height: AppSpacing.sm),
      ],
    ];
  }

  Widget _linkCard(BuildContext context, _QuickLink l) {
    return AppCard(
      onTap: () => _navTo(l.path),
      child: Padding(
        padding: AppSpacing.cardInsets,
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: l.color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(l.icon, color: l.color, size: 20),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Text(l.title, style: AppTypography.headline),
            ),
            Icon(Icons.chevron_right, color: AppColors.tertiaryLabel(context)),
          ],
        ),
      ),
    );
  }

  String _numStr(num v) {
    if (v == v.roundToDouble()) return v.toInt().toString();
    return v.toString();
  }
}

class _StatTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String value;
  final String label;

  const _StatTile({
    required this.icon,
    required this.color,
    required this.value,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    return AppCard(
      child: Padding(
        padding: AppSpacing.cardInsets,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(height: AppSpacing.sm),
            Text(
              value,
              style: AppTypography.title3,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: AppTypography.caption1.copyWith(
                color: AppColors.tertiaryLabel(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Rows of the balance chart: a type that asks for no balance (sick leave) has
/// no days left, so it has no bars (it would read as "used up").
@visibleForTesting
List<Map<String, dynamic>> leaveChartRows(dynamic raw) => [
      if (raw is List)
        for (final row in raw.whereType<Map>())
          if (row['needs_balance'] != false) Map<String, dynamic>.from(row),
    ];

/// Hızlı-erişim kartı tanımı.
class _QuickLink {
  final IconData icon;
  final Color color;
  final String title;
  final String path;
  const _QuickLink(this.icon, this.color, this.title, this.path);
}
