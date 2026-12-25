import 'package:flutter/material.dart' hide FormField;
import 'package:go_router/go_router.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import 'create_right_gate.dart';

/// Portal'da (low-code builder) tanımlanmış bir entity tipinin kayıtlarını
/// gezilebilir bir liste olarak gösterir.
///
/// [typeCode] `entity_type_configs.code` değeridir (ör. `arge_proje`). Config
/// [EntityConfigService] ile çözülür, kayıtlar [EntityDataService] ile
/// listelenir. Satıra dokununca detay rotasına (`/entities/<type>/<id>`)
/// gidilir; detay ekranı başka bir ajan tarafından sağlanır — bu ekran onu
/// import ETMEZ, string rota üzerinden çözer.
class EntityListScreen extends StatefulWidget {
  final String typeCode;

  const EntityListScreen({super.key, required this.typeCode});

  @override
  State<EntityListScreen> createState() => _EntityListScreenState();
}

/// Types whose record is a row of their own table that `form-submit` does not
/// open: the generic form would leave an answer without a ticket / a
/// maintenance. Value = the app's own screen for them. (A work request is
/// opened by `form-submit` itself, so it is not listed.)
const _typesWithOwnScreen = {
  'ticket': '/fixflow/tickets',
  'maintenance': '/fixflow/maintenance',
};

/// Does this app have its own screen for [typeCode], so that the generic
/// "create" must not be offered?
bool _hasOwnScreen(String typeCode) =>
    ScreenResolver.hasScreen(_typesWithOwnScreen[typeCode]);

class _EntityListScreenState extends State<EntityListScreen> {
  bool _isLoading = true;
  String? _errorMessage;

  EntityTypeConfig? _config;
  List<GenericEntity> _entities = [];
  Map<String, EntityStatusLabel> _statusLabels = const {};
  String _search = '';

  final _rt = RealtimeRefresher();

  /// May the person create a record of this type? Only `project` and `arge_proje` are asked
  /// (ppm.project.manage, types project and arge_proje); every other type is open from the start. Closed
  /// until the answer is known, and when it cannot be had.
  late bool _mayCreate = !ProjectCreateRightService.guards(widget.typeCode) &&
      !_hasOwnScreen(widget.typeCode);

  @override
  void initState() {
    super.initState();
    _loadRight();
    _loadData();
    // Canlı-yenileme: form_submissions değişince listeyi sessizce tazele.
    _rt.start(
      table: 'form_submissions',
      onChange: () {
        if (mounted) _loadData(silent: true);
      },
    );
  }

  Future<void> _loadRight() async {
    if (!ProjectCreateRightService.guards(widget.typeCode)) return;
    final may = await mayCreateRecord(widget.typeCode);
    // null (could not be asked) keeps the button hidden.
    final open = may == true;
    if (mounted && open != _mayCreate) setState(() => _mayCreate = open);
  }

  @override
  void dispose() {
    _rt.dispose();
    super.dispose();
  }

  Future<void> _loadData({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    }

    try {
      final config = await sl<EntityConfigService>().getByCode(widget.typeCode);
      if (config == null) {
        if (mounted) {
          setState(() {
            _config = null;
            _entities = [];
            _isLoading = false;
          });
        }
        return;
      }

      final tenantId = sl<TenantService>().currentTenantId;
      final dataService = sl<EntityDataService>();
      if (tenantId != null) {
        dataService.setTenant(tenantId);
      }

      // Durum adları + renkleri (status_definitions) — ham kod gösterilmez.
      // Hata durumunda boş harita → humanize fallback (liste yine açılır).
      final labelsF = dataService
          .statusLabels(config.code)
          .catchError((_) => const <String, EntityStatusLabel>{});
      final entities = await dataService.listEntities(
        config,
        search: _search.trim().isEmpty ? null : _search.trim(),
      );
      final labels = await labelsF;

      if (mounted) {
        setState(() {
          _config = config;
          _entities = entities;
          _statusLabels = labels;
          _isLoading = false;
        });
      }
    } catch (e) {
      Logger.error('Failed to load entities (${widget.typeCode})', e);
      if (mounted) {
        setState(() {
          _errorMessage =
              '${sl<LocalizationService>().translate('common.error')}: $e';
          _isLoading = false;
        });
      }
    }
  }

  void _onSearchChanged(String value) {
    _search = value;
    _loadData();
  }

  String get _title {
    final config = _config;
    if (config == null) return widget.typeCode;
    final lang = sl<LocalizationService>().currentLocale.languageCode;
    return config.localizedName(lang);
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: _title,
      onBack: () => context.pop(),
      actions: [
        if (_config != null)
          AppIconButton(
            icon: Icons.view_kanban_outlined,
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => EntityKanbanScreen(typeCode: widget.typeCode),
              ),
            ),
          ),
        if (_config != null)
          AppIconButton(
            icon: Icons.reorder,
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => BacklogScreen(typeCode: widget.typeCode),
              ),
            ),
          ),
        AppIconButton(
          icon: Icons.refresh,
          onPressed: _loadData,
        ),
      ],
      floatingActionButton: _config == null || !_mayCreate
          ? null
          : FloatingActionButton(
              onPressed: () =>
                  context.push('/entities/${widget.typeCode}/create'),
              tooltip: sl<LocalizationService>().translate('common.create'),
              child: const Icon(Icons.add),
            ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.sm,
              AppSpacing.md,
              0,
            ),
            child: AppSearchField(
              placeholder: sl<LocalizationService>().translate('common.search'),
              onChanged: _onSearchChanged,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _loadData,
              child: _buildContent(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildContent() {
    if (_isLoading) {
      return const AppListSkeleton();
    }

    if (_errorMessage != null) {
      return Center(
        child: AppErrorView(
          message: _errorMessage!,
          onRetry: _loadData,
        ),
      );
    }

    if (_entities.isEmpty) {
      return LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Center(
              child: _search.trim().isNotEmpty || _config == null
                  ? AppEmptyState(
                      icon: Icons.inbox_outlined,
                      title: sl<LocalizationService>()
                          .translate('common.no_records'),
                      message: _search.trim().isNotEmpty
                          ? sl<LocalizationService>()
                              .translate('common.no_results_found')
                          : null,
                    )
                  // About a person: nothing here is not the same as none.
                  : _config!.personal
                      ? AppEmptyState(
                          icon: Icons.lock_person_outlined,
                          title: tOr('entity.personal.empty_title',
                              'No records you can see'),
                          message: tOr(
                              'entity.personal.empty_message',
                              'These records are about a person and are shown '
                                  'only to the people concerned. There may be '
                                  'records you do not see.'),
                          actionLabel: _mayCreate
                              ? tOr('empty.create_named', 'Create',
                                  params: {'item': _title})
                              : null,
                          onAction: _mayCreate
                              ? () => context
                                  .push('/entities/${widget.typeCode}/create')
                              : null,
                        )
                  // İlk kayıt CTA'sı (web empty-state parity).
                  : _mayCreate
                      ? AppNoItemsState(
                          itemName: _title,
                          onAction: () => context
                              .push('/entities/${widget.typeCode}/create'),
                        )
                      // No right to create: the same empty state, no action
                      // and no "create the first one" line.
                      : AppEmptyState(
                          icon: Icons.folder_open_outlined,
                          title: sl<LocalizationService>().translate(
                            'empty.no_items_named',
                            params: {'item': _title},
                          ),
                        ),
            ),
          ),
        ),
      );
    }

    return ListView.separated(
      padding: AppSpacing.screenPadding,
      itemCount: _entities.length,
      separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.sm),
      itemBuilder: (context, index) {
        final entity = _entities[index];
        return _EntityCard(
          entity: entity,
          statusLabels: _statusLabels,
          onTap: () => context.push(
            '/entities/${widget.typeCode}/${entity.id}',
          ),
        );
      },
    );
  }
}

class _EntityCard extends StatelessWidget {
  final GenericEntity entity;
  final Map<String, EntityStatusLabel> statusLabels;
  final VoidCallback onTap;

  const _EntityCard({
    required this.entity,
    required this.statusLabels,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final status = entity.status;
    final priority = entity.priority;
    final assignee = entity.assignedToName;

    return AppCard(
      onTap: onTap,
      child: Padding(
        padding: AppSpacing.cardInsets,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          entity.displayTitle,
                          style: AppTypography.headline,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (status != null && status.isNotEmpty) ...[
                        const SizedBox(width: AppSpacing.sm),
                        AppBadge(
                          label:
                              EntityStatusLabels.nameOf(status, statusLabels),
                          variant: _statusVariant(status),
                          color: statusLabels[status]?.color,
                          size: AppBadgeSize.small,
                        ),
                      ],
                    ],
                  ),
                  if (entity.code != null && entity.code!.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.xxs),
                    Text(
                      entity.code!,
                      style: AppTypography.caption1.copyWith(
                        color: AppColors.secondaryLabel(context),
                      ),
                    ),
                  ],
                  if ((assignee != null && assignee.isNotEmpty) ||
                      (priority != null && priority.isNotEmpty)) ...[
                    const SizedBox(height: AppSpacing.xxs),
                    Row(
                      children: [
                        if (assignee != null && assignee.isNotEmpty) ...[
                          _miniAvatar(
                              context, entity.assignedToAvatar, assignee),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              assignee,
                              style: AppTypography.caption2.copyWith(
                                color: AppColors.tertiaryLabel(context),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                        if (priority != null && priority.isNotEmpty) ...[
                          if (assignee != null && assignee.isNotEmpty)
                            const SizedBox(width: AppSpacing.sm),
                          Icon(
                            Icons.flag_outlined,
                            size: 14,
                            color: AppColors.tertiaryLabel(context),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            priority,
                            style: AppTypography.caption2.copyWith(
                              color: AppColors.tertiaryLabel(context),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const Icon(Icons.chevron_right),
          ],
        ),
      ),
    );
  }

  /// Liste satırı için 14px atanan-avatarı — çekirdek [AppStorageAvatar].
  Widget _miniAvatar(BuildContext context, String? rawPath, String name) =>
      AppStorageAvatar(rawPath: rawPath, name: name, radius: 7);

  AppBadgeVariant _statusVariant(String status) {
    switch (status.toLowerCase()) {
      case 'done':
      case 'completed':
      case 'closed':
      case 'approved':
      case 'resolved':
      case 'active':
        return AppBadgeVariant.success;
      case 'in_progress':
      case 'in-progress':
      case 'pending':
      case 'open':
      case 'new':
        return AppBadgeVariant.info;
      case 'on_hold':
      case 'waiting':
      case 'review':
        return AppBadgeVariant.warning;
      case 'cancelled':
      case 'canceled':
      case 'rejected':
      case 'failed':
        return AppBadgeVariant.error;
      default:
        return AppBadgeVariant.neutral;
    }
  }
}
