import 'package:flutter/material.dart' hide FormField;
import 'package:go_router/go_router.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

/// Portal'da tanımlı bir entity kaydının salt-okunur detayını gösterir.
///
/// Config [EntityConfigService] ile ([typeCode] → [EntityTypeConfig]), kayıt
/// [EntityDataService] ile çözülür. Gövde [DynamicFormWidget]'ı `viewMode`
/// ile sarar; başlık alanında durum/kod/atanan gösterilir. "Düzenle" aksiyonu
/// `/entities/<type>/<id>/edit` rotasına gider.
///
/// Field access and record lock (MB-03, [FieldAccessService]): fields hidden
/// for the person are not shown; a record in a locked status shows the lock
/// badge and its note, and "Edit" is offered only to a person who may unlock
/// it (`fn_can_unlock_records`). A status change stays available.
class EntityDetailScreen extends StatefulWidget {
  final String typeCode;
  final String id;

  const EntityDetailScreen({
    super.key,
    required this.typeCode,
    required this.id,
  });

  @override
  State<EntityDetailScreen> createState() => _EntityDetailScreenState();
}

class _EntityDetailScreenState extends State<EntityDetailScreen> {
  bool _isLoading = true;
  String? _errorMessage;

  EntityTypeConfig? _config;
  GenericEntity? _entity;
  FormTemplate? _template;
  Map<String, EntityStatusLabel> _statusLabels = const {};
  FieldAccessRules _fieldRules = FieldAccessRules.none;
  RecordLockState _lock = RecordLockState.open;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  String _t(String key, String fallback) {
    final v = sl<LocalizationService>().translate(key);
    return v == key ? fallback : v;
  }

  Future<void> _loadData() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final config = await sl<EntityConfigService>().getByCode(widget.typeCode);
      if (config == null) {
        if (mounted) {
          setState(() {
            _config = null;
            _entity = null;
            _template = null;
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

      final labelsF = dataService
          .statusLabels(config.code)
          .catchError((_) => const <String, EntityStatusLabel>{});
      final entity = await dataService.getEntity(config, widget.id);
      final template = await _resolveTemplate(config, entity);
      final labels = await labelsF;
      final access = await _loadAccess(config, entity);

      if (mounted) {
        setState(() {
          _config = config;
          _entity = entity;
          _template = template;
          _statusLabels = labels;
          _fieldRules = access.rules;
          _lock = access.lock;
          _isLoading = false;
        });
      }
    } catch (e) {
      Logger.error(
          'Failed to load entity (${widget.typeCode}/${widget.id})', e);
      if (mounted) {
        setState(() {
          _errorMessage =
              '${sl<LocalizationService>().translate('common.error')}: $e';
          _isLoading = false;
        });
      }
    }
  }

  /// Field rules of the type and the record's lock state. Never throws: no
  /// service / any problem → no rule, not locked (the server enforces).
  Future<({FieldAccessRules rules, RecordLockState lock})> _loadAccess(
    EntityTypeConfig config,
    GenericEntity? entity,
  ) async {
    const none = (rules: FieldAccessRules.none, lock: RecordLockState.open);
    if (!sl.isRegistered<FieldAccessService>()) return none;
    final access = sl<FieldAccessService>();
    try {
      final rules = access.rulesFor(config.code);
      final lock = entity == null
          ? Future.value(RecordLockState.open)
          : access.lockStateFor(
              entityType: config.code,
              status: entity.status,
              isStandalone: config.isStandalone,
            );
      return (rules: await rules, lock: await lock);
    } catch (_) {
      return none;
    }
  }

  /// Sırayla: kaydın `formTemplateId`'si → config'in varsayılanı → entity-type
  /// üzerinden ilk uygun şablon.
  Future<FormTemplate?> _resolveTemplate(
    EntityTypeConfig config,
    GenericEntity? entity,
  ) async {
    final service = sl<FormTemplateService>();

    final entityTemplateId = entity?.formTemplateId;
    if (entityTemplateId != null && entityTemplateId.isNotEmpty) {
      final t = await service.getById(entityTemplateId);
      if (t != null) return t;
    }

    final defaultId = config.defaultFormTemplateId;
    if (defaultId != null && defaultId.isNotEmpty) {
      final t = await service.getById(defaultId);
      if (t != null) return t;
    }

    return service.getByEntityType(config.code);
  }

  String get _title {
    final entity = _entity;
    if (entity != null) return entity.displayTitle;
    final config = _config;
    if (config != null) {
      final lang = sl<LocalizationService>().currentLocale.languageCode;
      return config.localizedName(lang);
    }
    return widget.typeCode;
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: _title,
      onBack: () => context.pop(),
      actions: [
        // A sent form that counts as a record has no status buttons
        // (status-transition answers 404 for it).
        if (!_isLoading &&
            _errorMessage == null &&
            _entity != null &&
            _entity!.isStandalone)
          AppIconButton(
            icon: Icons.swap_horiz,
            onPressed: _changeStatus,
          ),
        // Locked record: edit only for a person who may unlock it.
        if (!_isLoading &&
            _errorMessage == null &&
            _template != null &&
            _lock.editAllowed)
          AppIconButton(
            key: const ValueKey('entity-edit-action'),
            icon: Icons.edit_outlined,
            onPressed: () => context.push(
              '/entities/${widget.typeCode}/${widget.id}/edit',
            ),
          ),
        // Platform/tipe özel domain aksiyonları (CRM sonraki-adım, PPM worklog…).
        if (!_isLoading && _errorMessage == null && _entity != null)
          ...EntityDetailExtensions.actionsFor(
              context, widget.typeCode, _entity!, _loadData),
      ],
      child: _buildContent(),
    );
  }

  Widget _buildContent() {
    if (_isLoading) {
      return const Center(child: AppLoadingIndicator());
    }

    if (_errorMessage != null) {
      return Center(
        child: AppErrorView(
          message: _errorMessage!,
          onRetry: _loadData,
        ),
      );
    }

    final entity = _entity;
    if (entity == null) {
      return Center(
        child: AppEmptyState(
          icon: Icons.inbox_outlined,
          title: _t('common.no_records', 'No records'),
        ),
      );
    }

    final template = _template;
    if (template == null) {
      return Center(
        child: AppEmptyState(
          icon: Icons.description_outlined,
          title: _t('entity.no_form', 'No form defined for this type'),
        ),
      );
    }

    return SingleChildScrollView(
      padding: AppSpacing.screenPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHeader(entity),
          const SizedBox(height: AppSpacing.md),
          if (_lock.locked) ...[
            RecordLockNotice(lock: _lock),
            const SizedBox(height: AppSpacing.md),
          ],
          // FixFlow konum-tabanlı süre takibi — YALNIZ FixFlow platformunda +
          // worklog-etkin tiplerde. (enableWorklogs CRM/PPM tiplerinde de true
          // olduğundan tek başına gate DEĞİL: kart CRM activity / PPM task
          // detayında yanlışlıkla çıkıyordu — cross-domain sızıntı.)
          if (_config?.enableWorklogs == true &&
              sl<PlatformContext>().activePlatformCode == 'FIXFLOW') ...[
            WorkGeoSessionCard(
              workRequestId: widget.id,
              siteId: entity.fieldValues['site_id']?.toString() ??
                  entity.fieldValues['location_id']?.toString(),
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          DynamicFormWidget(
            template: template,
            initialValues: entity.fieldValues,
            viewMode: true,
            fieldAccess: _fieldRules,
          ),
          // Platform/tipe özel domain bölümleri (CRM aktivite-feed, PPM worklog
          // listesi…) — form ile yorumlar arasına.
          ...EntityDetailExtensions.sectionsFor(
              context, widget.typeCode, entity, _loadData),
          // Yorum/tartışma thread'i — yorum-etkin tiplerde (CRM aktivite,
          // PPM issue vb.). Çekirdek paylaşılan primitif.
          if (_config?.enableComments == true) ...[
            const SizedBox(height: AppSpacing.md),
            CommentsThread(
              entityType: widget.typeCode,
              entityId: widget.id,
            ),
          ],
        ],
      ),
    );
  }

  /// Durum değiştir — yalnız mevcut durumdan İZİNLİ geçişler sunulur
  /// (`status_transitions`, EF ile aynı satır seçimi + rol kontrolü; form
  /// gerektiren ve sihirbaz-yalnız hedefler — lead→converted — hariç). Geçiş
  /// yorum/onay isterse alınır; yürütme `status-transition` EF ile.
  Future<void> _changeStatus() async {
    final entity = _entity;
    if (entity == null) return;
    final current = entity.status ?? '';
    final transitions = await sl<EntityDataService>()
        .availableTransitions(widget.typeCode, current);
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    if (transitions.isEmpty) {
      messenger.showSnackBar(SnackBar(
          content: Text(_t('fixflow.mobile.no_transitions',
              'No status change is available to you.'))));
      return;
    }
    String nameOf(String code) {
      final known = _statusLabels[code];
      if (known != null) return EntityStatusLabels.nameOf(code, _statusLabels);
      for (final t in transitions) {
        if (t.toCode == code) {
          return StatusTransitionRules.localizedName(
              t.toRow, sl<LocalizationService>().translate);
        }
      }
      return EntityStatusLabels.humanize(code);
    }

    final choice = await showStatusTransitionFlow(
      context,
      transitions: transitions,
      currentCode: current,
      nameOf: nameOf,
      colorOf: (code) =>
          _statusLabels[code]?.color ??
          EntityStatusLabels.parseHex(transitions
              .where((t) => t.toCode == code)
              .map((t) => t.toRow['color'] as String?)
              .firstOrNull),
    );
    if (choice == null || !mounted) return;
    // Tipe özel ön-adım (ör. CRM kazanma/kaybetme nedeni) — vazgeçilirse dur.
    final plan = await EntityDetailExtensions.planTransition(
        context, widget.typeCode, entity, choice.transition);
    if (plan == null || !mounted) return;
    try {
      await sl<EntityDataService>().updateStatus(
        entityType: widget.typeCode,
        entityId: widget.id,
        toStatus: choice.transition.toCode,
        comment: choice.comment,
      );
      if (!mounted) return;
      final label = entity.code?.isNotEmpty == true
          ? entity.code!
          : nameOf(choice.transition.toCode);
      messenger.showSnackBar(SnackBar(
          content: Text(
              _t('fixflow.kanban.status_updated', '{{code}} status updated')
                  .replaceAll('{{code}}', label))));
      final after = plan.afterSuccess;
      if (after != null) await after(context);
      if (mounted) _loadData();
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text(_transitionError(e))));
    }
  }

  /// EF hata kodu → kullanıcı mesajı (FixFlow modülüyle aynı anahtarlar).
  String _transitionError(Object e) {
    final s = e.toString();
    final refusal = AccessErrors.refusalOf(e);
    if (isEntitlementError(e) != null ||
        refusal == AccessRefusal.recordLocked ||
        refusal == AccessRefusal.fieldForbidden) {
      return AccessErrors.actionMessage(e, fallback: '');
    }
    if (AccessErrors.isDenied(e) || s.contains('ERR_FORBIDDEN')) {
      return _t('fixflow.mobile.transition_forbidden',
          'You are not allowed to make this change.');
    }
    if (s.contains('ERR_INVALID_TRANSITION')) {
      return _t('fixflow.kanban.invalid_transition',
          'This status transition is not allowed');
    }
    return _t('fixflow.kanban.transition_error', 'Status transition failed');
  }

  Widget _buildHeader(GenericEntity entity) {
    final status = entity.status;
    final code = entity.code;
    final assignee = entity.assignedToName;

    return AppCard(
      child: Padding(
        padding: AppSpacing.cardInsets,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    entity.displayTitle,
                    style: AppTypography.headline,
                  ),
                ),
                if (status != null && status.isNotEmpty) ...[
                  const SizedBox(width: AppSpacing.sm),
                  AppBadge(
                    label: EntityStatusLabels.nameOf(status, _statusLabels),
                    variant: _statusVariant(status),
                    color: _statusLabels[status]?.color,
                    size: AppBadgeSize.small,
                  ),
                ],
              ],
            ),
            if (code != null && code.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.xxs),
              Text(
                code,
                style: AppTypography.caption1.copyWith(
                  color: AppColors.secondaryLabel(context),
                ),
              ),
            ],
            if (assignee != null && assignee.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.xs),
              Row(
                children: [
                  _assigneeAvatar(entity.assignedToAvatar, assignee),
                  const SizedBox(width: AppSpacing.xs),
                  Flexible(
                    child: Text(
                      assignee,
                      style: AppTypography.caption1.copyWith(
                        color: AppColors.secondaryLabel(context),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ],
            _buildFactsStrip(entity),
          ],
        ),
      ),
    );
  }

  /// Öncelik / story-point / sprint / üst-epik / termin gibi native alanları
  /// kompakt çip şeridi olarak gösterir (yalnız dolu olanlar). PPM görev
  /// detayları bu native kolonlarda tutulduğundan, form-şablonu bunları
  /// haritalamasa bile bilgiler burada görünür.
  Widget _buildFactsStrip(GenericEntity entity) {
    final chips = <Widget>[];
    void add(IconData icon, String? value) {
      if (value == null || value.trim().isEmpty) return;
      chips.add(_factChip(icon, value.trim()));
    }

    final priority = entity.priority;
    if (priority != null && priority.isNotEmpty) {
      add(Icons.flag_outlined, priority);
    }
    if (entity.storyPoints != null) {
      final p = entity.storyPoints!;
      final pStr = p == p.roundToDouble() ? p.toInt().toString() : p.toString();
      add(Icons.speed_outlined, '$pStr SP');
    }
    add(Icons.directions_run_outlined, entity.sprintName);
    add(Icons.account_tree_outlined, entity.parentSubject);
    final due = entity.dueDate;
    if (due != null) {
      add(Icons.event_outlined, AppClock.date(due));
    }

    if (chips.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Wrap(
          spacing: AppSpacing.xs, runSpacing: AppSpacing.xs, children: chips),
    );
  }

  Widget _factChip(IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.secondarySystemBackground(context),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: AppColors.secondaryLabel(context)),
          const SizedBox(width: 4),
          Text(
            label,
            style: AppTypography.caption2.copyWith(
              color: AppColors.primaryLabel(context),
            ),
          ),
        ],
      ),
    );
  }

  /// Atanan kişi avatarı — 20px, çekirdek [AppStorageAvatar].
  Widget _assigneeAvatar(String? rawPath, String name) =>
      AppStorageAvatar(rawPath: rawPath, name: name, radius: 10);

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
