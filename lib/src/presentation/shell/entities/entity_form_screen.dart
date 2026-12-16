import 'dart:async';

import 'package:flutter/material.dart' hide FormField;
import 'package:go_router/go_router.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show SupabaseClient;

import 'create_right_gate.dart';

/// Tek ekran, iki mod: [id] null ise CREATE, dolu ise EDIT.
///
/// Config + form şablonu çözülür (düzenlemede kayıt da yüklenip
/// `initialValues` sağlar); gövde [DynamicFormWidget]'ı `viewMode:false` ile
/// sarar. Submit [EntityDataService.submitEntity] ile portala yazılır.
///
/// Field access and record lock (MB-03, [FieldAccessService]): fields hidden
/// for the person are not shown, read-only ones are disabled, and neither is
/// sent. A record in a locked status opens read-only with the lock note,
/// unless the person may unlock it. A refusal from the server still maps
/// through [AccessErrors] and refreshes these rules.
///
/// A create has two steps (see [RecordPromotion]). When the form was saved but
/// not turned into a record ([EntityNotFinished]) the screen stays open,
/// read-only, says so and repeats only the missing step.
///
/// Work items of a project ([kPpmTypesNeedingProject]) need a project, as on
/// the web: the person chooses it first ([showProjectPicker]; opened from a
/// project, [parentEntityId] is already chosen). The save is refused without
/// one, and before it the project's own rights ([PpmPermissionService],
/// `issue.create`) are asked. The project is written as `parent_entity_id`
/// ([RecordPromotion]), also when the save is queued offline.
class EntityFormScreen extends StatefulWidget {
  final String typeCode;
  final String? id;

  /// CREATE modunda formu ön-dolduran değerler (ör. fiş/fatura OCR taraması).
  /// EDIT modunda yok sayılır (kaydın kendi değerleri kullanılır).
  final Map<String, dynamic>? seedValues;

  /// CREATE: the project (parent record) the new record goes into, e.g. the
  /// project screen it was opened from. Null = the person chooses.
  final String? parentEntityId;

  /// Project rights; null = the app's own (`PpmPermissionService`).
  final PpmPermissionService? permissions;

  /// Form üstünde gösterilecek uyarı/bilgi notları (ör. OCR aritmetik
  /// çapraz-kontrol uyarıları — "KDV toplamı tutmuyor"). Boşsa banner çıkmaz.
  final List<String> notices;

  const EntityFormScreen({
    super.key,
    required this.typeCode,
    this.id,
    this.seedValues,
    this.parentEntityId,
    this.permissions,
    this.notices = const [],
  });

  @override
  State<EntityFormScreen> createState() => _EntityFormScreenState();
}

class _EntityFormScreenState extends State<EntityFormScreen> {
  bool _isLoading = true;
  bool _submitting = false;
  bool _dirty = false;
  String? _errorMessage;

  /// Refusal texts of the last `form-submit` answer (`valid: false`); the
  /// form stays open with the typed values.
  Map<String, List<String>> _serverErrors = const {};

  /// One request id per "save" of a new record, the same on every attempt.
  final _createAttempt = ClientRequestAttempt();

  /// Create: the form is saved, the record is not finished yet.
  EntityNotFinished? _notFinished;

  EntityTypeConfig? _config;
  GenericEntity? _entity;
  FormTemplate? _template;
  FieldAccessRules _fieldRules = FieldAccessRules.none;
  RecordLockState _lock = RecordLockState.open;

  bool get _isCreate => widget.id == null;

  /// The project chosen for a create (null = none yet).
  PickedProject? _project;

  bool get _needsProject =>
      _isCreate && kPpmTypesNeedingProject.contains(widget.typeCode);

  bool get _projectMissing => _needsProject && _project == null;

  String? get _parentId => _isCreate ? _project?.id : null;

  String get _projectRequired =>
      _t('entity.create.project_required', 'Select a project first.');

  @override
  void initState() {
    super.initState();
    final parent = widget.parentEntityId;
    if (_isCreate && parent != null && parent.isNotEmpty) {
      _project = PickedProject(parent, '');
      unawaited(_nameParent(parent));
    }
    _loadData();
  }

  String _t(String key, String fallback) {
    final v = sl<LocalizationService>().translate(key);
    return v == key ? fallback : v;
  }

  /// The project this screen was opened from has only an id: read its name.
  Future<void> _nameParent(String id) async {
    try {
      for (final type in kProjectPickerTypes) {
        final config = await sl<EntityConfigService>().getByCode(type);
        if (config == null) continue;
        final e = await sl<EntityDataService>().getEntity(config, id);
        if (e == null) continue;
        final subject = e.subject;
        final name = (subject != null && subject.isNotEmpty)
            ? subject
            : (e.code ?? '');
        if (mounted && _project?.id == id) {
          setState(() => _project = PickedProject(id, name));
        }
        return;
      }
    } catch (e) {
      Logger.warning('Project name could not be read: $e');
    }
  }

  Future<void> _chooseProject() async {
    final picked = await showProjectPicker(context);
    if (picked == null || !mounted) return;
    setState(() => _project = picked);
  }

  /// Web: a refusal of the project scheme (`issue.create`) is the calm "no
  /// permission" text. A question that could not be asked (offline, error)
  /// answers "open" (nothing hidden): the save then goes on (queued offline)
  /// and the server decides, so "no permission" is never shown for it.
  Future<bool> _mayCreateInProject() async {
    final id = _parentId;
    if (id == null || !_needsProject) return true;
    final service = widget.permissions ??
        (sl.isRegistered<PpmPermissionService>()
            ? sl<PpmPermissionService>()
            : PpmPermissionService(supabase: sl<SupabaseClient>()));
    final perms = await service.load(id);
    return perms.allows(PpmAction.issueCreate);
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

      GenericEntity? entity;
      if (!_isCreate) {
        entity = await dataService.getEntity(config, widget.id!);
      }

      final template = await _resolveTemplate(config, entity);
      final access = await _loadAccess(config, entity);

      if (mounted) {
        setState(() {
          _config = config;
          _entity = entity;
          _template = template;
          _fieldRules = access.rules;
          _lock = access.lock;
          _isLoading = false;
        });
      }
    } catch (e) {
      Logger.error('Failed to load entity form (${widget.typeCode})', e);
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
      final results = await Future.wait<Object>([
        access.rulesFor(config.code),
        if (entity != null)
          access.lockStateFor(
            entityType: config.code,
            status: entity.status,
            isStandalone: config.isStandalone,
          ),
      ]);
      return (
        rules: results.first as FieldAccessRules,
        lock: results.length > 1
            ? results[1] as RecordLockState
            : RecordLockState.open,
      );
    } catch (_) {
      return none;
    }
  }

  /// After a lock / field refusal the cached rules were stale: read again.
  Future<void> _refreshAccess() async {
    final config = _config;
    if (config == null || !sl.isRegistered<FieldAccessService>()) return;
    sl<FieldAccessService>().invalidate();
    final access = await _loadAccess(config, _entity);
    if (!mounted) return;
    setState(() {
      // Fresh answers: a newly locked record turns read-only, a newly hidden
      // field disappears; the person's other edits stay.
      _fieldRules = access.rules;
      _lock = access.lock;
    });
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

  Future<void> _submit(Map<String, dynamic> values) async {
    final config = _config;
    final template = _template;
    if (config == null || template == null || _submitting) return;
    if (_projectMissing) {
      AppSnackbar.error(context, message: _projectRequired);
      return;
    }

    setState(() {
      _submitting = true;
      _serverErrors = const {};
    });

    try {
      if (!await _mayCreateInProject()) {
        if (!mounted) return;
        AppSnackbar.error(context,
            message: _t(AccessErrors.actionKey,
                'You do not have permission to perform this action'));
        setState(() => _submitting = false);
        return;
      }
      await sl<EntityDataService>().submitEntity(
        templateId: template.id,
        values: values,
        entityType: config.code,
        entityId: widget.id,
        submissionId: widget.id,
        asDraft: false,
        clientRequestId: _isCreate
            ? _createAttempt
                .idFor([template.id, config.code, values, _parentId])
            : null,
        parentEntityId: _parentId,
      );
      _leaveSaved();
    } on EntityNotFinished catch (e) {
      _showNotFinished(e);
    } on FormSubmitRefused catch (e) {
      // Refused values (200, valid:false): nothing was saved. The form stays
      // open with what was typed; the texts stand at the fields (or on top).
      Logger.error('Entity values refused (${widget.typeCode}): $e');
      if (!mounted) return;
      AppSnackbar.error(
        context,
        message: _t('entity.save_failed', 'Could not save the record'),
      );
      setState(() {
        _serverErrors = Map.of(e.fieldErrors);
        _submitting = false;
      });
    } catch (e) {
      Logger.error('Failed to submit entity (${widget.typeCode})', e);
      if (!mounted) return;
      // DB trigger tg_enforce_create_quota (aktif satırları sayar:
      // active IS DISTINCT FROM false) → 'quota_exceeded: …' (23514). Mobilde
      // istemci-taraflı kota sayımı YOK; sunucu yetkili, burada dostça mesaj.
      // A refused write (403 / 42501 — e.g. the PPM permission scheme) gets
      // the calm "no permission" text; never the raw exception (it carries
      // SQL / policy names).
      final quota = '$e'.contains('quota_exceeded');
      final refusal = AccessErrors.refusalOf(e);
      if (refusal == AccessRefusal.recordLocked ||
          refusal == AccessRefusal.fieldForbidden) {
        unawaited(_refreshAccess());
      }
      AppSnackbar.error(
        context,
        message: quota
            ? sl<LocalizationService>().translate('quota.exceeded')
            : AccessErrors.actionMessage(e,
                fallback:
                    _t('entity.save_failed', 'Could not save the record')),
      );
      setState(() => _submitting = false);
    }
  }

  void _leaveSaved() {
    if (!mounted) return;
    setState(() => _dirty = false); // kaydedildi → çıkış uyarısı yok
    AppSnackbar.success(
      context,
      message: _t('entity.saved', 'Record saved'),
    );
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/entities/${widget.typeCode}');
    }
  }

  void _showNotFinished(EntityNotFinished e) {
    if (!mounted) return;
    AppSnackbar.error(context, message: e.message);
    setState(() {
      _notFinished = e;
      _submitting = false;
      // Refused: there is nothing left to do here, leaving needs no question.
      if (e.isRefused) _dirty = false;
    });
  }

  /// Repeats the missing step only; the form is not sent again.
  Future<void> _finish() async {
    final open = _notFinished;
    if (open == null || _submitting) return;
    setState(() => _submitting = true);
    try {
      await sl<EntityDataService>().finishEntity(open.promotion);
      _leaveSaved();
    } on EntityNotFinished catch (e) {
      _showNotFinished(e);
    }
  }

  String get _title {
    final config = _config;
    final lang = sl<LocalizationService>().currentLocale.languageCode;
    final name = config != null ? config.localizedName(lang) : widget.typeCode;
    if (_isCreate) {
      final tpl = _t('entity.create_title', 'New {name}');
      return tpl.replaceAll('{name}', name);
    }
    final tpl = _t('entity.edit_title', 'Edit {name}');
    return tpl.replaceAll('{name}', name);
  }

  @override
  Widget build(BuildContext context) {
    // Kaydedilmemiş değişiklik varken geri/kaydırma-geri onay ister.
    return UnsavedChangesGuard(
      hasChanges: _dirty && !_submitting,
      child: AppScaffold(
        title: _title,
        onBack: () => Navigator.of(context).maybePop(),
        // Creating a project needs ppm.project.manage; opened directly (deep
        // link, pushed route) the form is not shown without it.
        child: CreateRightGate(
          typeCode: widget.typeCode,
          enabled: _isCreate,
          child: _buildContent(),
        ),
      ),
    );
  }

  Widget _buildContent() {
    if (_isLoading) {
      return const AppListSkeleton(itemCount: 5, showTrailing: false);
    }

    if (_errorMessage != null) {
      return Center(
        child: AppErrorView(
          message: _errorMessage!,
          onRetry: _loadData,
        ),
      );
    }

    if (_config == null) {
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

    // Locked and not unlockable: shown read-only, nothing to save.
    // Saved but not finished: what was sent cannot change any more.
    final notFinished = _notFinished;
    final readOnly =
        notFinished != null || (!_isCreate && !_lock.editAllowed);

    return SingleChildScrollView(
      padding: AppSpacing.screenPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_needsProject && !readOnly) ...[
            _ProjectField(
              project: _project,
              label: _t('entity.create.project', 'Project'),
              placeholder:
                  _t('entity.create.project_ph', 'Select a project'),
              enabled: !_submitting,
              onTap: _chooseProject,
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          if (_projectMissing || (_isCreate && widget.notices.isNotEmpty)) ...[
            _NoticeBanner(notices: [
              if (_projectMissing) _projectRequired,
              ...widget.notices,
            ]),
            const SizedBox(height: AppSpacing.md),
          ],
          if (notFinished != null) ...[
            _NoticeBanner(
              key: const ValueKey('entity-not-finished'),
              notices: [notFinished.message],
            ),
            const SizedBox(height: AppSpacing.md),
            if (!notFinished.isRefused) ...[
              AppButton(
                label: _t('common.retry', 'Retry'),
                isLoading: _submitting,
                onPressed: _finish,
              ),
              const SizedBox(height: AppSpacing.md),
            ],
          ],
          if (!_isCreate && _lock.locked) ...[
            RecordLockNotice(lock: _lock),
            const SizedBox(height: AppSpacing.md),
          ],
          DynamicFormWidget(
            template: template,
            initialValues: _isCreate ? widget.seedValues : _entity?.fieldValues,
            viewMode: readOnly,
            fieldAccess: _fieldRules,
            submitting: _submitting,
            submitLabelKey: 'common.save',
            onSubmit: readOnly ? null : _submit,
            serverErrors: _serverErrors,
            onDirtyChanged: (d) {
              if (mounted && d != _dirty) setState(() => _dirty = d);
            },
          ),
        ],
      ),
    );
  }
}

/// The "project" field above the form: tap to choose.
class _ProjectField extends StatelessWidget {
  final PickedProject? project;
  final String label;
  final String placeholder;
  final bool enabled;
  final VoidCallback onTap;

  const _ProjectField({
    required this.project,
    required this.label,
    required this.placeholder,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final name = project?.label ?? '';
    return ListTile(
      key: const ValueKey('entity-project-field'),
      enabled: enabled,
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.folder_outlined),
      title: Text(label, style: AppTypography.footnote),
      subtitle: Text(
        project == null ? placeholder : (name.isEmpty ? project!.id : name),
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: enabled ? onTap : null,
    );
  }
}

/// OCR/doğrulama uyarılarını form üstünde gösteren amber banner.
class _NoticeBanner extends StatelessWidget {
  final List<String> notices;
  const _NoticeBanner({super.key, required this.notices});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.warning.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
        border: Border.all(color: AppColors.warning.withValues(alpha: 0.4)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.warning_amber_rounded,
              size: 20, color: AppColors.warning),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final n in notices)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 1),
                    child: Text(n, style: AppTypography.footnote),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
