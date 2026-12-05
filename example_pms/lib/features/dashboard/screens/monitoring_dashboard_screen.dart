import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import '../../alarms/alarm_actions_helper.dart';

class MonitoringDashboardScreen extends StatefulWidget {
  const MonitoringDashboardScreen({super.key});

  @override
  State<MonitoringDashboardScreen> createState() =>
      _MonitoringDashboardScreenState();
}

class _MonitoringDashboardScreenState extends State<MonitoringDashboardScreen> {
  bool _isLoading = true;

  // Controller stats
  int _totalControllers = 0;

  // Provider stats
  int _totalProviders = 0;
  int _activeProviders = 0;
  int _inactiveProviders = 0;
  int _errorProviders = 0;

  // Alarm stats
  int _activeAlarmCount = 0;
  Map<String, int> _alarmCountByPriority = {};
  List<Alarm> _recentAlarms = [];
  Map<String, Priority> _priorityMap = {};
  List<Priority> _priorities = [];

  // Site stats
  /// null = the site read failed (KPI shows '—', not 0).
  int? _siteCount = 0;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);

    final tenantId = tenantService.currentTenantId;
    final orgId = organizationService.currentOrganizationId;

    if (tenantId != null) {
      controllerService.setTenant(tenantId);
      alarmService.setTenant(tenantId);
      dataProviderService.setTenant(tenantId);
    }

    if (orgId != null) {
      controllerService.setOrganization(orgId);
      alarmService.setOrganization(orgId);
    }

    // Load sites count
    int? siteCount = 0;
    if (orgId != null) {
      try {
        final sites = await siteService.getSites(orgId);
        siteCount = sites.length;
      } catch (e) {
        siteCount = null;
        Logger.error('Failed to load sites', e);
      }
    }

    // Load controllers
    List<Controller> controllers = [];
    try {
      controllers = await controllerService.getAll();
    } catch (e) {
      Logger.error('Failed to load controllers', e);
    }

    // Load providers
    List<DataProvider> providers = [];
    try {
      providers = await dataProviderService.getAll();
    } catch (e) {
      Logger.error('Failed to load providers', e);
    }

    // Load priorities
    List<Priority> priorities = [];
    try {
      priorities = await priorityService.getAll(forceRefresh: true);
    } catch (e) {
      Logger.error('Failed to load priorities', e);
    }

    // Vendor (Carel) satırları platform önceliğine eşlenir (web ile aynı).
    final pMap = PriorityCatalog(priorities).resolvedMap();

    // Load active alarms
    List<Alarm> activeAlarms = [];
    try {
      activeAlarms = await alarmService.getActiveAlarms(includeVariable: true);
    } catch (e) {
      Logger.error('Failed to load alarms', e);
    }

    // Count alarms by priority
    final alarmCountByPriority = <String, int>{};
    for (final alarm in activeAlarms) {
      // Ham priority_id (vendor satırı olabilir) → platform önceliği üzerinden say.
      final resolvedId = pMap[alarm.priorityId]?.id;
      if (resolvedId != null) {
        alarmCountByPriority[resolvedId] =
            (alarmCountByPriority[resolvedId] ?? 0) + 1;
      }
    }

    if (mounted) {
      setState(() {
        _siteCount = siteCount;
        _totalControllers = controllers.length;
        _totalProviders = providers.length;
        _activeProviders = providers
            .where((p) => p.status == DataProviderStatus.active)
            .length;
        _inactiveProviders = providers
            .where((p) => p.status == DataProviderStatus.inactive)
            .length;
        _errorProviders =
            providers.where((p) => p.status == DataProviderStatus.error).length;
        _activeAlarmCount = activeAlarms.length;
        _alarmCountByPriority = alarmCountByPriority;
        _recentAlarms = activeAlarms.take(5).toList();
        _priorityMap = pMap;
        // Yalnız platform öncelikleri (vendor IS NULL AND active), web sırası.
        _priorities = PriorityCatalog(priorities).platform;
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: sl<LocalizationService>().translate('dashboard.title'),
      showBackButton: false,
      actions: [
        AppIconButton(
          icon: Icons.refresh,
          onPressed: _loadData,
        ),
      ],
      child: RefreshIndicator(
        onRefresh: _loadData,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: AppSpacing.screenPadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Context Info (Organization)
              _buildContextInfo(),
              const SizedBox(height: AppSpacing.lg),

              // Genel Bakis: Siteler, Controllerlar, Providerlar
              AppSectionHeader(
                  title: sl<LocalizationService>()
                      .translate('dashboard.overview')),
              const SizedBox(height: AppSpacing.sm),
              Row(
                children: [
                  Expanded(
                    child: MetricCard(
                      title: sl<LocalizationService>()
                          .translate('dashboard.sites'),
                      value: _isLoading
                          ? '-'
                          : (_siteCount == null ? '—' : '$_siteCount'),
                      icon: Icons.location_city,
                      color: AppColors.primary,
                      onTap: () {
                        // Siteler tab'ina gecis
                        MainShellScope.of(context)?.switchTab(2);
                      },
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: MetricCard(
                      title: sl<LocalizationService>()
                          .translate('dashboard.controllers'),
                      value: _isLoading ? '-' : '$_totalControllers',
                      icon: Icons.developer_board,
                      color: Colors.blue,
                      onTap: () => context.push('/controllers'),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: MetricCard(
                      title: sl<LocalizationService>()
                          .translate('dashboard.providers'),
                      value: _isLoading ? '-' : '$_totalProviders',
                      icon: Icons.storage,
                      color: Colors.green,
                      onTap: () => context.push('/providers'),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: AppSpacing.lg),

              // Provider Durumu
              AppSectionHeader(
                title: sl<LocalizationService>()
                    .translate('dashboard.provider_status'),
                action: _isLoading
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : null,
              ),
              const SizedBox(height: AppSpacing.sm),
              Row(
                children: [
                  Expanded(
                    child: MetricCard(
                      title:
                          sl<LocalizationService>().translate('common.active'),
                      value: _isLoading ? '-' : '$_activeProviders',
                      icon: Icons.check_circle,
                      color: AppColors.success,
                      onTap: () => context.push('/providers'),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: MetricCard(
                      title: sl<LocalizationService>()
                          .translate('common.inactive'),
                      value: _isLoading ? '-' : '$_inactiveProviders',
                      icon: Icons.pause_circle,
                      color: AppColors.warning,
                      onTap: () => context.push('/providers'),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: MetricCard(
                      title:
                          sl<LocalizationService>().translate('common.error'),
                      value: _isLoading ? '-' : '$_errorProviders',
                      icon: Icons.error,
                      color: AppColors.error,
                      onTap: () => context.push('/providers'),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: AppSpacing.lg),

              // Alarm Durumu
              AppSectionHeader(
                  title: sl<LocalizationService>()
                      .translate('dashboard.alarm_status')),
              const SizedBox(height: AppSpacing.sm),
              // Aktif alarm kart
              MetricCard(
                title: sl<LocalizationService>()
                    .translate('dashboard.active_alarm'),
                value: _isLoading ? '-' : '$_activeAlarmCount',
                icon: Icons.warning_amber_rounded,
                color: AppColors.error,
              ),
              const SizedBox(height: AppSpacing.sm),
              // Priority bazli alarm sayilari
              if (!_isLoading && _priorities.isNotEmpty)
                _buildPriorityAlarmCards(),

              const SizedBox(height: AppSpacing.lg),

              // Alarm Analitiği — paylaşılan çekirdek grafik kartları
              AppSectionHeader(title: tOr('mobile.pms.alarm_analytics', 'Alarm analytics')),
              const SizedBox(height: AppSpacing.sm),
              _buildAlarmCharts(),

              const SizedBox(height: AppSpacing.lg),

              // Son Alarmlar
              AppSectionHeader(
                title: sl<LocalizationService>()
                    .translate('dashboard.recent_alarms'),
                action: TextButton(
                  onPressed: () => context.push('/alarms/active'),
                  child: Text(
                    sl<LocalizationService>().translate('dashboard.view_all'),
                    style: AppTypography.footnote.copyWith(
                      color: AppColors.primary,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              _buildRecentAlarms(),

              const SizedBox(height: AppSpacing.lg),

              // Hizli Erisim
              AppSectionHeader(
                  title: sl<LocalizationService>()
                      .translate('dashboard.quick_access')),
              const SizedBox(height: AppSpacing.sm),
              _buildQuickNavigation(),

              const SizedBox(height: AppSpacing.xl),
            ],
          ),
        ),
      ),
    );
  }

  /// Alarm analitiği grafikleri (paylaşılan çekirdek AggregateChartCard).
  /// GERÇEK VERİ NOTU: alarmlar yıla yayılı → 365 günlük pencere; dar pencere
  /// (30g) canlı veride boş görünür. Veri yoksa kartlar dürüst boş-durum.
  Widget _buildAlarmCharts() {
    final tenantId = sl<TenantService>().currentTenantId;
    final now = DateTime.now();
    final from = now.subtract(const Duration(days: 365)).toIso8601String();
    final to = now.toIso8601String();
    final base = <String, dynamic>{
      'p_tenant_id': tenantId,
      'p_from': from,
      'p_to': to,
    };
    return Column(
      children: [
        AggregateChartCard(
          title: tOr('mobile.pms.alarms_by_priority', 'Alarms by priority'),
          rpc: 'fn_pms_alarm_priority_breakdown',
          params: base,
          chartKind: 'donut_chart',
          visualConfig: const {
            'labelField': 'priority_name',
            'valueFields': ['cnt'],
          },
          height: 220,
        ),
        const SizedBox(height: AppSpacing.md),
        AggregateChartCard(
          title: 'Alarm Trendi',
          subtitle: tOr('mobile.pms.weekly_last_year', 'Weekly: last year'),
          rpc: 'fn_pms_alarm_trend',
          params: {...base, 'p_bucket': 'week'},
          chartKind: 'line_chart',
          visualConfig: const {
            'labelField': 'period',
            'valueFields': ['cnt', 'critical'],
          },
          height: 220,
        ),
        const SizedBox(height: AppSpacing.md),
        AggregateChartCard(
          title: tOr('mobile.pms.alarms_by_site', 'Alarms by site'),
          rpc: 'fn_pms_alarm_by_dimension',
          params: {...base, 'p_dim': 'site'},
          chartKind: 'bar_chart',
          visualConfig: const {
            'labelField': 'label',
            'valueFields': ['cnt'],
          },
          height: 220,
        ),
        const SizedBox(height: AppSpacing.md),
        AggregateChartCard(
          title: tOr('mobile.pms.provider_health', 'Provider health'),
          subtitle: tOr('mobile.pms.health_score_by_provider', 'Health score by provider'),
          rpc: 'fn_pms_provider_health',
          params: base,
          chartKind: 'bar_chart',
          visualConfig: const {
            'labelField': 'provider_name',
            'valueFields': ['health_score'],
          },
          height: 200,
        ),
      ],
    );
  }

  Widget _buildPriorityAlarmCards() {
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      children: _priorities.map((priority) {
        final count = _alarmCountByPriority[priority.id] ?? 0;
        return SizedBox(
          width: (MediaQuery.of(context).size.width -
                  AppSpacing.screenHorizontal * 2 -
                  AppSpacing.sm) /
              2,
          child: AppCard(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.sm),
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 32,
                    decoration: BoxDecoration(
                      color: priority.displayColor,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          priority.localizedLabel(
                              sl<LocalizationService>().translate),
                          style: AppTypography.caption1.copyWith(
                            color: AppColors.secondaryLabel(context),
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          '$count',
                          style: AppTypography.title3.copyWith(
                            color: count > 0
                                ? priority.displayColor
                                : AppColors.secondaryLabel(context),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildContextInfo() {
    final org = organizationService.currentOrganization;

    return AppCard(
      child: Padding(
        padding: AppSpacing.cardInsets,
        child: Row(
          children: [
            Icon(Icons.apartment, color: AppColors.primary),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (org != null)
                    Text(
                      org.name,
                      style: AppTypography.subheadline,
                    ),
                  if (org?.city != null)
                    Text(
                      org!.city!,
                      style: AppTypography.caption1.copyWith(
                        color: AppColors.secondaryLabel(context),
                      ),
                    ),
                ],
              ),
            ),
            TextButton(
              onPressed: () => context.go('/organizations'),
              child:
                  Text(sl<LocalizationService>().translate('dashboard.change')),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRecentAlarms() {
    if (_isLoading) {
      return AppCard(
        child: Padding(
          padding: AppSpacing.cardInsets,
          child: Center(
            child: SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        ),
      );
    }

    if (_recentAlarms.isEmpty) {
      return AppCard(
        child: Padding(
          padding: AppSpacing.cardInsets,
          child: Center(
            child: Column(
              children: [
                Icon(
                  Icons.check_circle_outline,
                  size: 40,
                  color: AppColors.success,
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  sl<LocalizationService>()
                      .translate('dashboard.no_active_alarms'),
                  style: AppTypography.subheadline.copyWith(
                    color: AppColors.secondaryLabel(context),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return AppCard(
      child: Column(
        children: List.generate(_recentAlarms.length, (index) {
          final alarm = _recentAlarms[index];
          final priority =
              alarm.priorityId != null ? _priorityMap[alarm.priorityId!] : null;
          final priorityColor = priority?.displayColor ?? AppColors.systemGray;

          return Column(
            children: [
              if (index > 0)
                Divider(height: 1, color: AppColors.separator(context)),
              AppListTile(
                leading: Container(
                  width: 8,
                  height: 40,
                  decoration: BoxDecoration(
                    color: priorityColor,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                title: alarm.name ??
                    alarm.code ??
                    sl<LocalizationService>().translate('common.alarm'),
                subtitle: priority
                        ?.localizedLabel(sl<LocalizationService>().translate) ??
                    alarm.durationFormatted,
                trailing: Text(
                  alarm.durationFormatted,
                  style: AppTypography.caption2.copyWith(
                    color: priorityColor,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onTap: () {
                  showAlarmActions(
                    context,
                    alarm: alarm,
                    priority: priority,
                    onRefresh: _loadData,
                  );
                },
              ),
            ],
          );
        }),
      ),
    );
  }

  Widget _buildQuickNavigation() {
    return AppCard(
      child: Column(
        children: [
          _QuickNavItem(
            icon: Icons.developer_board,
            color: Colors.blue,
            title: sl<LocalizationService>()
                .translate('dashboard.nav_controllers'),
            subtitle: _isLoading
                ? '...'
                : sl<LocalizationService>().translate(
                    'dashboard.controller_count',
                    params: {'count': '$_totalControllers'}),
            onTap: () => context.push('/controllers'),
          ),
          Divider(height: 1, color: AppColors.separator(context)),
          _QuickNavItem(
            icon: Icons.data_object,
            color: Colors.orange,
            title: sl<LocalizationService>().translate('dashboard.variables'),
            subtitle: sl<LocalizationService>()
                .translate('dashboard.variables_subtitle'),
            onTap: () => context.push('/variables'),
          ),
          Divider(height: 1, color: AppColors.separator(context)),
          _QuickNavItem(
            icon: Icons.warning_amber_rounded,
            color: Colors.red,
            title: sl<LocalizationService>()
                .translate('dashboard.alarm_management'),
            subtitle: sl<LocalizationService>()
                .translate('dashboard.alarm_management_subtitle'),
            onTap: () => context.push('/alarms'),
          ),
          Divider(height: 1, color: AppColors.separator(context)),
          _QuickNavItem(
            icon: Icons.article_outlined,
            color: Colors.teal,
            title: sl<LocalizationService>().translate('dashboard.log_view'),
            subtitle: sl<LocalizationService>()
                .translate('dashboard.log_view_subtitle'),
            onTap: () => context.push('/logs'),
          ),
          Divider(height: 1, color: AppColors.separator(context)),
          _QuickNavItem(
            icon: Icons.storage,
            color: Colors.green,
            title:
                sl<LocalizationService>().translate('dashboard.data_providers'),
            subtitle: _isLoading
                ? '...'
                : sl<LocalizationService>().translate(
                    'dashboard.provider_count',
                    params: {'count': '$_totalProviders'}),
            onTap: () => context.push('/providers'),
          ),
        ],
      ),
    );
  }
}

class _QuickNavItem extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _QuickNavItem({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return AppListTile(
      leading: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(icon, color: color),
      ),
      title: title,
      subtitle: subtitle,
      trailing: const Icon(Icons.chevron_right),
      onTap: onTap,
    );
  }
}
