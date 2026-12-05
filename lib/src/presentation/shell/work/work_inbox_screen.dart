import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

/// **Generic "Bana atanan iş" ekranı** — bir [WorkInboxSource]'un RPC'sini
/// yükler, gruplara (ör. gecikmiş/bugün/durgun) ayırıp listeler; bir öğeye
/// dokununca `/entities/<type>/<id>` detayına gider.
///
/// Platform-nötr: CRM `fn_crm_my_work`, PPM `fn_ppm_my_work` gibi kaynakları
/// aynı ekranla render eder (çekirdek yeniden-kullanım).
class WorkInboxScreen extends StatefulWidget {
  final WorkInboxSource source;

  const WorkInboxScreen({super.key, required this.source});

  @override
  State<WorkInboxScreen> createState() => _WorkInboxScreenState();
}

/// Keyword text; [fallback] when the key is not known yet.
String _tr(String key, String fallback) {
  if (!sl.isRegistered<LocalizationService>()) return fallback;
  final v = sl<LocalizationService>().translate(key);
  return v == key ? fallback : v;
}

class _WorkInboxScreenState extends State<WorkInboxScreen> {
  bool _loading = true;
  List<WorkInboxItem> _items = [];

  /// The list could not be loaded — shown instead of "no assigned work".
  Object? _loadError;
  final _rt = RealtimeRefresher();

  @override
  void initState() {
    super.initState();
    _load();
    // Canlı-yenileme: iş kayıtları (form_submissions) değişince sessizce tazele.
    _rt.start(
      table: 'form_submissions',
      onChange: () {
        if (mounted) _load(silent: true);
      },
    );
  }

  @override
  void dispose() {
    _rt.dispose();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() => _loading = true);
    try {
      final items = await sl<WorkInboxService>().loadOrThrow(widget.source);
      if (!mounted) return;
      setState(() {
        _items = items;
        _loadError = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        // a failed silent (realtime) refresh keeps what is on screen
        if (!silent || _items.isEmpty) {
          _loadError = e;
          _items = [];
        }
        _loading = false;
      });
    }
  }

  /// group → sıralı öğe listesi (group null ise tek grup).
  Map<String, List<WorkInboxItem>> get _grouped {
    final out = <String, List<WorkInboxItem>>{};
    for (final it in _items) {
      out.putIfAbsent(it.group ?? '', () => []).add(it);
    }
    return out;
  }

  void _open(WorkInboxItem it) {
    final type = it.entityType;
    if (type != null && type.isNotEmpty) {
      context.push('/entities/$type/${it.id}');
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: widget.source.title,
      onBack: () => context.pop(),
      actions: [AppIconButton(icon: Icons.refresh, onPressed: _load)],
      child: RefreshIndicator(
        onRefresh: _load,
        child: _buildBody(context),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading) return const Center(child: AppLoadingIndicator());
    if (_loadError != null) {
      return AppLoadFailedView(error: _loadError, onRetry: _load);
    }
    if (_items.isEmpty) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          const SizedBox(height: 160),
          Center(
            child: AppEmptyState(
              icon: Icons.inbox_outlined,
              title: _tr('work_inbox.empty', 'No work assigned to you'),
            ),
          ),
        ],
      );
    }
    final groups = _grouped;
    final children = <Widget>[];
    groups.forEach((group, items) {
      if (group.isNotEmpty) {
        children.add(Padding(
          padding: const EdgeInsets.fromLTRB(
              AppSpacing.md, AppSpacing.md, AppSpacing.md, AppSpacing.xs),
          child: Text(_groupLabel(group),
              style: AppTypography.withColor(
                  AppTypography.footnote, AppColors.secondaryLabel(context))),
        ));
      }
      for (final it in items) {
        children.add(Padding(
          padding: const EdgeInsets.fromLTRB(
              AppSpacing.md, 0, AppSpacing.md, AppSpacing.sm),
          child: _tile(context, it),
        ));
      }
    });
    return ListView(
      padding: const EdgeInsets.only(bottom: AppSpacing.lg),
      children: children,
    );
  }

  String _groupLabel(String g) {
    switch (g) {
      case 'overdue':
        return _tr('work_inbox.group.overdue', 'OVERDUE');
      case 'today':
        return _tr('work_inbox.group.today', 'TODAY');
      case 'stale':
        return _tr('work_inbox.group.stale', 'STALE');
      case 'upcoming':
        return _tr('work_inbox.group.upcoming', 'UPCOMING');
      default:
        return g.toUpperCase();
    }
  }

  Widget _tile(BuildContext context, WorkInboxItem it) {
    final b = Theme.of(context).brightness;
    return AppCard(
      child: InkWell(
        onTap: () => _open(it),
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: AppSpacing.cardInsets,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(it.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.withColor(
                            AppTypography.subhead, AppColors.textPrimary(b))),
                    if (it.subtitle != null && it.subtitle!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(it.subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.withColor(AppTypography.caption1,
                              AppColors.textSecondary(b))),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (it.status != null && it.status!.isNotEmpty)
                    AppBadge(
                      label: it.status ?? '',
                      variant: AppBadgeVariant.neutral,
                      size: AppBadgeSize.small,
                    ),
                  if (it.trailing != null && it.trailing!.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(it.trailing!,
                        style: AppTypography.withColor(AppTypography.caption1,
                            AppColors.tertiaryLabel(context))),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
