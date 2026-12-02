import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import 'dyn_w3_common.dart';
import 'dyn_w3_model.dart';
import 'dyn_widget_i18n.dart';

/// Read-only board (`kanban`) over a data source: one section per column
/// (status definitions of `entityType` in their order/name/colour, else the
/// distinct values), cards under it. Rows matching no column are counted.
///
/// Config (as web): `columnField`, `cardTitleField`, `cardDetailField`,
/// `entityType`, `pageSize` (5..100, default 20), `openRecord`.
class DynKanbanWidget extends StatelessWidget {
  final List<Map<String, dynamic>> rows;
  final Map<String, dynamic> config;
  final String? label;
  final ValueChanged<Map<String, dynamic>>? onOpenRecord;

  const DynKanbanWidget(this.rows, this.config,
      {super.key, this.label, this.onOpenRecord});

  @override
  Widget build(BuildContext context) {
    final cfg = DynBoardConfig.read(config);
    if (cfg.columnField.isEmpty) {
      return DynHint(DynI18n.t('widgets.kanban.rows_not_configured',
          'Choose the status column of the data source in the widget settings.'));
    }
    if (cfg.statusEntityType.isEmpty) return _board(context, cfg, null);
    return DynStatusLoader(
      entityType: cfg.statusEntityType,
      builder: (context, statuses, loading) =>
          loading ? const DynLoadingLine() : _board(context, cfg, statuses),
    );
  }

  Widget _board(
      BuildContext context, DynBoardConfig cfg, List<DynStatus>? statuses) {
    final brightness = Theme.of(context).brightness;
    final primary = AppColors.textPrimary(brightness);
    final secondary = AppColors.textSecondary(brightness);
    final border = AppColors.border(brightness);
    final board = DynBoard.build(rows, cfg, statuses);
    final name = label ?? DynI18n.t('widgets.kanban.label', 'Board');

    final notes = <Widget>[
      DynNote(DynI18n.t('widgets.kanban.rows_read_only',
          'This board shows a data source and is read-only.')),
      if (rows.length >= dynW3MaxRows)
        DynNote(DynI18n.t('widgets.kanban.rows_truncated',
            'Showing the first {{count}} rows of the data source.',
            params: {'count': dynW3MaxRows})),
      if (board.outside > 0)
        Semantics(
          liveRegion: true,
          child: DynNote(DynI18n.t('widgets.kanban.outside',
              '{{count}} record(s) match no column and are not shown.',
              params: {'count': board.outside})),
        ),
    ];

    return Semantics(
      container: true,
      label: name,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ...notes,
          for (final col in board.columns)
            _column(context, col, board, cfg, primary, secondary, border),
        ],
      ),
    );
  }

  Widget _column(
    BuildContext context,
    DynBoardColumn col,
    DynBoard board,
    DynBoardConfig cfg,
    Color primary,
    Color secondary,
    Color border,
  ) {
    final cards = board.cards[col.id] ?? const <DynBoardCard>[];
    final total = board.totals[col.id] ?? 0;
    final color = dynStatusColor(col.color);
    final count = total > cards.length
        ? DynI18n.t('widgets.kanban.count_of', '{{shown}} of {{total}} shown',
            params: {'shown': cards.length, 'total': total})
        : '$total';
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Semantics(
        container: true,
        label: '${col.title}, $count',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: ExcludeSemantics(
                child: Row(children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                        color: color ?? secondary, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Flexible(
                    child: Text(col.title,
                        style: AppTypography.withColor(
                                AppTypography.subhead, primary)
                            .copyWith(fontWeight: FontWeight.w600)),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Text(count,
                      style: AppTypography.withColor(
                          AppTypography.footnote, secondary)),
                ]),
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            if (cards.isEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 18, bottom: AppSpacing.xs),
                child: Text(
                    DynI18n.t('widgets.kanban.empty_column', 'No records'),
                    style: AppTypography.withColor(
                        AppTypography.footnote, secondary)),
              )
            else
              for (final c in cards)
                _card(c, cfg, primary, secondary, border, color),
          ],
        ),
      ),
    );
  }

  Widget _card(DynBoardCard c, DynBoardConfig cfg, Color primary,
      Color secondary, Color border, Color? accent) {
    final open = cfg.openRecord ? onOpenRecord : null;
    final text = [c.title, if (c.detail.isNotEmpty) c.detail].join(', ');
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xs),
      child: Semantics(
        container: true,
        button: open != null,
        label: text,
        onTap: open == null ? null : () => open(c.row),
        child: ExcludeSemantics(
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: open == null ? null : () => open(c.row),
              borderRadius: BorderRadius.circular(8),
              child: Container(
                decoration: BoxDecoration(
                  border: Border.all(color: border),
                  borderRadius: BorderRadius.circular(8),
                ),
                clipBehavior: Clip.antiAlias,
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(width: 4, color: accent ?? border),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.all(AppSpacing.sm),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(c.title,
                                  style: AppTypography.withColor(
                                      AppTypography.subhead, primary)),
                              if (c.detail.isNotEmpty)
                                Text(c.detail,
                                    style: AppTypography.withColor(
                                        AppTypography.footnote, secondary)),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Hierarchy tree (`record_tree`) over a data source: id / parent id / label
/// columns. The first two levels start open; orphans and parent loops sit at
/// the top level with a note.
class DynRecordTreeWidget extends StatefulWidget {
  final List<Map<String, dynamic>> rows;
  final Map<String, dynamic> config;
  final String? label;
  final ValueChanged<Map<String, dynamic>>? onOpenRecord;

  const DynRecordTreeWidget(this.rows, this.config,
      {super.key, this.label, this.onOpenRecord});

  @override
  State<DynRecordTreeWidget> createState() => _DynRecordTreeWidgetState();
}

class _DynRecordTreeWidgetState extends State<DynRecordTreeWidget> {
  /// Levels shown on first view (as web: roots expanded, their children visible).
  static const int _openLevels = 2;

  /// Ids the user toggled away from the default.
  final Set<String> _toggled = {};

  bool _open(DynTreeNode n, int depth) =>
      (depth < _openLevels - 1) != _toggled.contains(n.id);

  void _toggle(DynTreeNode n) => setState(() {
        if (!_toggled.remove(n.id)) _toggled.add(n.id);
      });

  @override
  Widget build(BuildContext context) {
    final cfg = DynTreeConfig.read(widget.config);
    if (!cfg.configured) {
      return DynHint(DynI18n.t('widgets.record_tree.rows_not_configured',
          'Choose the id, parent id and label columns in the widget settings.'));
    }
    final tree = DynTree.build(widget.rows, cfg);
    if (tree.roots.isEmpty) {
      return DynHint(DynI18n.t('widgets.record_tree.empty', 'No records yet.'));
    }
    final brightness = Theme.of(context).brightness;
    final primary = AppColors.textPrimary(brightness);
    final secondary = AppColors.textSecondary(brightness);
    final open = cfg.openRecord ? widget.onOpenRecord : null;

    final items = <Widget>[];
    void walk(DynTreeNode n, int depth) {
      final hasKids = n.children.isNotEmpty;
      final expanded = hasKids && _open(n, depth);
      items.add(_row(n, depth, hasKids, expanded, open, primary, secondary));
      if (expanded) {
        for (final c in n.children) {
          walk(c, depth + 1);
        }
      }
    }

    for (final r in tree.roots) {
      walk(r, 0);
    }

    return Semantics(
      container: true,
      label:
          widget.label ?? DynI18n.t('widgets.record_tree.label', 'Hierarchy'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.rows.length >= dynW3MaxRows)
            DynNote(DynI18n.t('widgets.kanban.rows_truncated',
                'Showing the first {{count}} rows of the data source.',
                params: {'count': dynW3MaxRows})),
          if (tree.loose > 0)
            Semantics(
              liveRegion: true,
              child: DynNote(DynI18n.t('widgets.record_tree.rows_loose',
                  '{{count}} row(s) name a parent that is not in the data, or a loop of parents, and are shown at the top level.',
                  params: {'count': tree.loose})),
            ),
          ...items,
        ],
      ),
    );
  }

  Widget _row(
    DynTreeNode n,
    int depth,
    bool hasKids,
    bool expanded,
    ValueChanged<Map<String, dynamic>>? open,
    Color primary,
    Color secondary,
  ) {
    return Semantics(
      container: true,
      label: n.label,
      expanded: hasKids ? expanded : null,
      child: Padding(
        padding: EdgeInsets.only(left: depth * 16.0),
        child: Row(children: [
          SizedBox(
            width: 40,
            height: 40,
            child: hasKids
                ? IconButton(
                    padding: EdgeInsets.zero,
                    tooltip: n.label,
                    icon: Icon(
                        expanded ? Icons.expand_more : Icons.chevron_right,
                        color: secondary),
                    onPressed: () => _toggle(n),
                  )
                : null,
          ),
          Expanded(
            child: InkWell(
              onTap: open == null ? null : () => open(n.row),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
                child: Text(n.label,
                    style: AppTypography.withColor(
                        AppTypography.subhead, primary)),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
