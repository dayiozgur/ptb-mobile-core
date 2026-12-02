import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import 'dyn_record_helpers.dart';
import 'dyn_widget_helpers.dart';
import 'dyn_widget_i18n.dart';

/// One timeline entry.
class DynTimelineEntry {
  final String id;
  final String title;
  final String description;
  final String time;
  final String group;
  final DateTime? at;

  const DynTimelineEntry({
    required this.id,
    required this.title,
    this.description = '',
    this.time = '',
    this.group = '',
    this.at,
  });
}

/// Timeline widget (`timeline`): rows as a vertical list of events in time.
///
/// Config (same as web): `titleField` (default subject/name/title/code),
/// `timeField` (createdAt/created_at/date), `statusField`, `descriptionField`
/// (shown as "status · description"), `groupField` (one titled section per
/// value; rows without a value last under "No value"), `maxItems` (default 10,
/// at most 50), `newestFirst` (default on; sorts only when every shown row has
/// a parsable time).
class DynTimelineWidget extends StatelessWidget {
  static const int maxItemsCap = 50;

  final List<Map<String, dynamic>> rows;
  final Map<String, dynamic> config;

  /// False = neither a data source nor a record type is configured.
  final bool configured;

  /// Widget name, used in the accessible group labels.
  final String? label;

  const DynTimelineWidget(
    this.rows,
    this.config, {
    super.key,
    this.configured = true,
    this.label,
  });

  /// Rows → shown entries (sorted/truncated as the web widget does).
  static List<DynTimelineEntry> entriesOf(
    List<Map<String, dynamic>> rows,
    Map<String, dynamic> config,
  ) {
    final limitRaw = DynWidgetHelpers.readInt(config, 'maxItems') ?? 10;
    final limit = limitRaw.clamp(1, maxItemsCap);
    final titleFields = DynRecord.pick(config, 'titleField', ['subject', 'name', 'title', 'code']);
    final timeFields = DynRecord.pick(config, 'timeField', ['createdAt', 'created_at', 'date']);
    final statusFields = DynRecord.pick(config, 'statusField', const []);
    final descFields = DynRecord.pick(config, 'descriptionField', const []);
    final groupFields = DynRecord.pick(config, 'groupField', const []);

    var mapped = <DynTimelineEntry>[];
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      final time = DynRecord.firstText(row, timeFields);
      final parsed = time.isEmpty ? null : DynRecord.parseDate(time);
      final description = [
        DynRecord.firstText(row, statusFields),
        DynRecord.firstText(row, descFields),
      ].where((s) => s.isNotEmpty).join(' · ');
      final id = DynRecord.firstText(row, ['id']);
      mapped.add(DynTimelineEntry(
        id: id.isEmpty ? '$i' : id,
        title: DynRecord.firstText(row, titleFields).ifEmpty('—'),
        description: description,
        time: time,
        at: parsed?.date,
        group: groupFields.isEmpty ? '' : DynRecord.firstText(row, groupFields),
      ));
    }
    if (config['newestFirst'] != false &&
        mapped.length > 1 &&
        mapped.every((m) => m.at != null)) {
      mapped = [...mapped]..sort((a, b) => b.at!.compareTo(a.at!));
    }
    return mapped.take(limit).toList();
  }

  /// Entries split by group value in first-seen order; '' (no value) last.
  static List<MapEntry<String, List<DynTimelineEntry>>> group(
    List<DynTimelineEntry> entries,
  ) {
    final by = <String, List<DynTimelineEntry>>{};
    for (final e in entries) {
      (by[e.group] ??= []).add(e);
    }
    final list = by.entries.toList();
    return [
      ...list.where((g) => g.key.isNotEmpty),
      ...list.where((g) => g.key.isEmpty),
    ];
  }

  String _timeText(DynTimelineEntry e) {
    final parsed = DynRecord.parseDate(e.time);
    if (parsed == null) return e.time;
    final loc = DynWidgetHelpers.locale;
    return parsed.allDay
        ? DateFormat.yMd(loc).format(parsed.date)
        : DateFormat.yMd(loc).add_Hm().format(parsed.date);
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final textPrimary = AppColors.textPrimary(brightness);
    final textSecondary = AppColors.textSecondary(brightness);
    final entries = entriesOf(rows, config);

    if (entries.isEmpty) {
      final hint = configured
          ? DynI18n.t('widgets.timeline.empty', 'No entries yet.')
          : DynI18n.t('widgets.timeline.no_source',
              'Choose a record type or a data source in the widget settings.');
      return Semantics(
        container: true,
        liveRegion: true,
        label: hint,
        child: ExcludeSemantics(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
            child: Center(
              child: Text(hint,
                  style: AppTypography.withColor(AppTypography.footnote, textSecondary)),
            ),
          ),
        ),
      );
    }

    final grouped = DynRecord.cfgText(config, 'groupField').isNotEmpty;
    final total = rows.length;
    final note = total > entries.length
        ? DynI18n.t('widgets.timeline.truncated',
            'Showing the first {{count}} of {{total}} entries.',
            params: {'count': entries.length, 'total': total})
        : '';

    final children = <Widget>[];
    if (grouped) {
      for (final g in group(entries)) {
        final title = g.key.isEmpty
            ? DynI18n.t('widgets.timeline.group_empty', 'No value')
            : g.key;
        final count = DynI18n.t('widgets.timeline.group_count', '{{count}} entries',
            params: {'count': g.value.length});
        children.add(Semantics(
          container: true,
          header: true,
          label: '$title, $count',
          child: ExcludeSemantics(
            child: Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm, bottom: AppSpacing.xs),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Flexible(
                    child: Text(title,
                        style: AppTypography.withColor(AppTypography.subhead, textPrimary)
                            .copyWith(fontWeight: FontWeight.w600)),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Text(count,
                      style: AppTypography.withColor(AppTypography.footnote, textSecondary)),
                ],
              ),
            ),
          ),
        ));
        children.add(_list(context, g.value, '${label ?? ''}: $title'));
      }
    } else {
      children.add(_list(context, entries, label ?? ''));
    }
    if (note.isNotEmpty) {
      children.add(Padding(
        padding: const EdgeInsets.only(top: AppSpacing.sm),
        child: Semantics(
          liveRegion: true,
          child: Text(note,
              style: AppTypography.withColor(AppTypography.footnote, textSecondary)),
        ),
      ));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }

  Widget _list(BuildContext context, List<DynTimelineEntry> items, String listLabel) {
    final brightness = Theme.of(context).brightness;
    final line = AppColors.border(brightness);
    final textPrimary = AppColors.textPrimary(brightness);
    final textSecondary = AppColors.textSecondary(brightness);
    return Semantics(
      container: true,
      label: listLabel,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < items.length; i++)
            Semantics(
              container: true,
              label: [
                items[i].title,
                if (items[i].time.isNotEmpty) _timeText(items[i]),
                if (items[i].description.isNotEmpty) items[i].description,
              ].join(', '),
              child: ExcludeSemantics(
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: 20,
                        child: Column(
                          children: [
                            const SizedBox(height: 4),
                            Container(
                              width: 10,
                              height: 10,
                              decoration: BoxDecoration(
                                color: AppColors.primary,
                                shape: BoxShape.circle,
                              ),
                            ),
                            if (i < items.length - 1)
                              Expanded(child: Container(width: 2, color: line)),
                          ],
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: AppSpacing.md),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(items[i].title,
                                  style: AppTypography.withColor(AppTypography.subhead, textPrimary)),
                              if (items[i].description.isNotEmpty)
                                Text(items[i].description,
                                    style: AppTypography.withColor(AppTypography.footnote, textSecondary)),
                              if (items[i].time.isNotEmpty)
                                Text(_timeText(items[i]),
                                    style: AppTypography.withColor(AppTypography.caption1, textSecondary)),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

extension on String {
  String ifEmpty(String other) => isEmpty ? other : this;
}
