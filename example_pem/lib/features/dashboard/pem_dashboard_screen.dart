import 'package:flutter/material.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import '../../pem_common.dart';
import '../shared/pem_widgets.dart';
import 'pem_dashboard_service.dart';

/// PEM **Enerji panosu** (`/admin/energy/dashboard`, `/admin/energy/cockpit`)
/// — web Enerji Kokpiti paritesi, telefona göre: 4 manşet KPI (toplam tüketim,
/// maliyet, tepe talep, aktif enerji alarmı), tüketim eğilimi, en çok tüketen
/// sahalar (hepsi elektrik), diğer tesisatlar kendi birimiyle ve veri tazeliği uyarısı (Core Bridge akışı yoksa
/// "canlı bağlantı bekleniyor").
class PemDashboardScreen extends StatefulWidget {
  const PemDashboardScreen({super.key, this.service, this.title});

  final PemDashboardService? service;

  /// Başlık (menü öğesine göre: pano / kokpit). Null → Enerji Panosu.
  final String? title;

  @override
  State<PemDashboardScreen> createState() => _PemDashboardScreenState();
}

class _PemDashboardScreenState extends State<PemDashboardScreen> {
  late final PemDashboardService _service =
      widget.service ?? PemDashboardService();

  PemPeriod _period = PemPeriod.last30Days;
  bool _loading = true;
  String? _error;
  PemDashboardData? _data;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final d = await _service.load(_period);
      if (!mounted) return;
      setState(() {
        _data = d;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      Logger.error('PEM dashboard load failed', e);
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  void _setPeriod(PemPeriod p) {
    if (p == _period) return;
    setState(() => _period = p);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: widget.title ?? pemT('energy.dashboard.title', 'Enerji Panosu'),
      onBack: () => Navigator.of(context).maybePop(),
      actions: [
        AppIconButton(
          icon: Icons.refresh,
          tooltip: pemT('common.refresh', 'Refresh'),
          onPressed: () => _load(),
        ),
      ],
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
                AppSpacing.md, AppSpacing.md, AppSpacing.md, 0),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<PemPeriod>(
                segments: [
                  ButtonSegment(
                    value: PemPeriod.last30Days,
                    label: Text(pemT('pem.mobile.period_30d', 'Last 30 days')),
                  ),
                  ButtonSegment(
                    value: PemPeriod.yearToDate,
                    label: Text(pemT('pem.mobile.period_ytd', 'Year to date')),
                  ),
                ],
                selected: {_period},
                showSelectedIcon: false,
                onSelectionChanged: (s) => _setPeriod(s.first),
              ),
            ),
          ),
          Expanded(child: _body()),
        ],
      ),
    );
  }

  Widget _body() {
    if (_loading) return const Center(child: AppLoadingIndicator());
    if (_error != null) {
      return PemErrorState(
        title: pemT('energy.cockpit.load_error',
            'Failed to load the energy cockpit. Please retry.'),
        onRetry: () => _load(),
      );
    }
    final d = _data!;
    return RefreshIndicator(
      onRefresh: () => _load(silent: true),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(AppSpacing.md),
        children: [
          _kpiGrid(d),
          if (d.isEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            PemFreshnessNotice(latestReadingAt: d.latestReadingAt),
            if (d.hasOtherUtilities) _utilities(d),
          ] else ...[
            PemSection(
              title:
                  '${pemT('energy.cockpit.trend_title', 'Consumption Trend')}'
                  ' · $_electricity',
              child: PemBarChart(
                values: d.series,
                labelOf: d.period == PemPeriod.last30Days
                    ? pemDayLabel
                    : pemMonthLabel,
              ),
            ),
            if (d.hasOtherUtilities) _utilities(d),
            PemSection(
              title:
                  '${pemT('energy.cockpit.top_consumers_title', 'Top Consumers')}'
                  '${d.topSitesAreElectricity ? ' · $_electricity' : ''}',
              child: d.topSites.isEmpty
                  ? PemInlineEmpty(
                      message: pemT('energy.cockpit.no_consumers',
                          'No site consumption data for the selected window'))
                  : Column(children: [
                      for (final s in d.topSites.take(5))
                        PemShareRow(
                          label: s.label,
                          value: pemKwh(s.totalKwh),
                          pct: s.pct,
                        ),
                    ]),
            ),
            if (d.latestReadingAt != null)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.md),
                child: Text(
                  '${pemT('energy.freshness.label', 'Sayaç verisi')}: '
                  '${pemDateTime(d.latestReadingAt)}',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
          ],
        ],
      ),
    );
  }

  static String get _electricity => pemUtilityLabel('electricity');

  Widget _utilities(PemDashboardData d) => PemSection(
        title: pemT('pem.mobile.by_utility', 'By utility'),
        child: Column(children: [
          for (final u in d.byUtility)
            PemShareRow(
              label: pemUtilityLabel(u.utilityType),
              value: pemAmount(u.amount, u.unit),
            ),
        ]),
      );

  Widget _kpiGrid(PemDashboardData d) {
    final k = d.kpis;
    final tiles = [
      PemKpiTile(
        label: '$_electricity · '
            '${pemT('energy.cockpit.kpi_total_kwh', 'Total Consumption')}',
        value: pemKwh(d.isEmpty ? null : k.totalKwh),
        icon: Icons.bolt,
      ),
      PemKpiTile(
        label: '$_electricity · '
            '${pemT('energy.cockpit.kpi_total_cost', 'Total cost')}',
        value: k.cost.label,
        icon: Icons.payments_outlined,
      ),
      PemKpiTile(
        label: pemPeakLabel(ofMainMeter: k.peakOfMainMeter),
        value: pemKw(k.peakDemandKw),
        icon: Icons.show_chart,
      ),
      PemKpiTile(
        label: pemT('energy.cockpit.kpi_alarms', 'Active Energy Alarms'),
        value: pemNum(k.activeAlarms),
        icon: Icons.notifications_active_outlined,
        color: k.activeAlarms > 0 ? Theme.of(context).colorScheme.error : null,
      ),
    ];
    return LayoutBuilder(builder: (context, c) {
      final w = (c.maxWidth - AppSpacing.sm) / 2;
      return Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.sm,
        children: [for (final t in tiles) SizedBox(width: w, child: t)],
      );
    });
  }
}
