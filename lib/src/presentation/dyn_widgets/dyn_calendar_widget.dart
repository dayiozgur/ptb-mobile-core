import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import 'dyn_record_helpers.dart';
import 'dyn_widget_helpers.dart';
import 'dyn_widget_i18n.dart';

/// One calendar event.
class DynCalendarEvent {
  final String id;
  final String title;
  final DateTime start;
  final DateTime? end;
  final bool allDay;

  /// Value of the colour field ('' = none) — shown as text next to the colour.
  final String colorValue;
  final Map<String, dynamic> row;

  const DynCalendarEvent({
    required this.id,
    required this.title,
    required this.start,
    required this.end,
    required this.allDay,
    required this.colorValue,
    required this.row,
  });

  DateTime get firstDay => DateTime(start.year, start.month, start.day);

  /// Last day the event touches (an all-day end day is included).
  DateTime get lastDay {
    final e = end;
    if (e == null || !e.isAfter(start)) return firstDay;
    // The end is exclusive (an all-day end was already moved to the next midnight).
    final shifted = e.subtract(const Duration(minutes: 1));
    final d = DateTime(shifted.year, shifted.month, shifted.day);
    return d.isBefore(firstDay) ? firstDay : d;
  }

  bool occursOn(DateTime day) {
    final d = DateTime(day.year, day.month, day.day);
    return !d.isBefore(firstDay) && !d.isAfter(lastDay);
  }
}

/// Calendar widget (`calendar`): month grid (default) or agenda list.
///
/// Config (same as web): `titleField` (default subject/name/title/code),
/// `startField` (required), `endField`, `colorField` (colour follows the
/// field's value; the value is also written out so colour is never the only
/// cue), `defaultView` (`month` → grid; `agenda`/`week`/`day` → list of the
/// shown month), `defaultDurationMinutes`, `maxEvents`.
class DynCalendarWidget extends StatefulWidget {
  final List<Map<String, dynamic>> rows;
  final Map<String, dynamic> config;

  /// Widget name for the accessible grid label.
  final String? label;

  /// Fixed "today" (tests).
  final DateTime? today;

  /// Called with the row when an event is tapped (config `openRecord` != false).
  final ValueChanged<Map<String, dynamic>>? onOpenRecord;

  const DynCalendarWidget(
    this.rows,
    this.config, {
    super.key,
    this.label,
    this.today,
    this.onOpenRecord,
  });

  /// Rows → events; rows without a readable start are counted in `skipped`.
  static ({List<DynCalendarEvent> events, int skipped}) eventsOf(
    List<Map<String, dynamic>> rows,
    Map<String, dynamic> config,
  ) {
    final startField = DynRecord.cfgText(config, 'startField');
    final endField = DynRecord.cfgText(config, 'endField');
    final colorField = DynRecord.cfgText(config, 'colorField');
    final titleFields = DynRecord.pick(config, 'titleField', ['subject', 'name', 'title', 'code']);
    final dur = DynWidgetHelpers.readInt(config, 'defaultDurationMinutes') ?? 60;
    final duration = (dur >= 5 && dur <= 1440) ? dur : 60;
    final maxRaw = DynWidgetHelpers.readInt(config, 'maxEvents') ?? 300;
    final max = maxRaw < 1 ? 300 : (maxRaw > 1000 ? 1000 : maxRaw);

    final events = <DynCalendarEvent>[];
    var skipped = 0;
    for (var i = 0; i < rows.length && events.length < max; i++) {
      final row = rows[i];
      final start = DynRecord.parseDate(DynRecord.value(row, startField));
      if (start == null) {
        skipped++;
        continue;
      }
      DateTime? end;
      if (endField.isNotEmpty) {
        final e = DynRecord.parseDate(DynRecord.value(row, endField));
        if (e != null) {
          // The end is exclusive: a day value as an end includes that whole day.
          end = e.allDay
              ? DateTime(e.date.year, e.date.month, e.date.day + 1)
              : e.date;
          if (!end.isAfter(start.date)) end = null;
        }
      }
      if (end == null && !start.allDay) {
        end = start.date.add(Duration(minutes: duration));
      }
      final id = DynRecord.firstText(row, ['id']);
      events.add(DynCalendarEvent(
        id: id.isEmpty ? 'row-$i' : id,
        title: DynRecord.firstText(row, titleFields).isEmpty
            ? '—'
            : DynRecord.firstText(row, titleFields),
        start: start.date,
        end: end,
        allDay: start.allDay,
        colorValue: colorField.isEmpty ? '' : DynRecord.text(DynRecord.value(row, colorField)),
        row: row,
      ));
    }
    return (events: events, skipped: skipped);
  }

  @override
  State<DynCalendarWidget> createState() => _DynCalendarWidgetState();
}

class _DynCalendarWidgetState extends State<DynCalendarWidget> {
  late DateTime _month;
  late DateTime _selected;

  DateTime get _today {
    final t = widget.today ?? DateTime.now();
    return DateTime(t.year, t.month, t.day);
  }

  @override
  void initState() {
    super.initState();
    _selected = _today;
    _month = DateTime(_today.year, _today.month);
  }

  bool get _isMonthView {
    final v = DynRecord.cfgText(widget.config, 'defaultView');
    return v.isEmpty || v == 'month';
  }

  void _shift(int delta) => setState(() {
        _month = DateTime(_month.year, _month.month + delta);
        _selected = _month.year == _today.year && _month.month == _today.month
            ? _today
            : _month;
      });

  /// Stable colour per colour-field value (sorted values → palette index).
  Map<String, Color> _colours(List<DynCalendarEvent> events) {
    final values = {
      for (final e in events)
        if (e.colorValue.isNotEmpty) e.colorValue
    }.toList()
      ..sort();
    final palette = DynWidgetHelpers.defaultPalette;
    return {
      for (var i = 0; i < values.length; i++) values[i]: palette[i % palette.length]
    };
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final textPrimary = AppColors.textPrimary(brightness);
    final textSecondary = AppColors.textSecondary(brightness);
    final loc = DynWidgetHelpers.locale;

    final startField = DynRecord.cfgText(widget.config, 'startField');
    if (startField.isEmpty) {
      return _hint(DynI18n.t('widgets.calendar.not_configured',
          'Choose a record type or a data source, and the field that holds the start date.'));
    }

    final result = DynCalendarWidget.eventsOf(widget.rows, widget.config);
    final events = result.events;
    final colours = _colours(events);
    final monthLabel = DateFormat.yMMMM(loc).format(_month);

    final header = Row(
      children: [
        IconButton(
          tooltip: DateFormat.yMMMM(loc).format(DateTime(_month.year, _month.month - 1)),
          icon: const Icon(Icons.chevron_left),
          onPressed: () => _shift(-1),
        ),
        Expanded(
          child: Semantics(
            header: true,
            liveRegion: true,
            child: Text(
              monthLabel,
              textAlign: TextAlign.center,
              style: AppTypography.withColor(AppTypography.headline, textPrimary),
            ),
          ),
        ),
        IconButton(
          tooltip: DateFormat.yMMMM(loc).format(DateTime(_month.year, _month.month + 1)),
          icon: const Icon(Icons.chevron_right),
          onPressed: () => _shift(1),
        ),
      ],
    );

    final monthEvents = events
        .where((e) => !e.lastDay.isBefore(_month) &&
            e.firstDay.isBefore(DateTime(_month.year, _month.month + 1)))
        .toList()
      ..sort((a, b) => a.start.compareTo(b.start));

    final children = <Widget>[header];
    if (_isMonthView) {
      children.add(_grid(context, events, colours));
      final dayEvents = events.where((e) => e.occursOn(_selected)).toList()
        ..sort((a, b) => a.start.compareTo(b.start));
      children.add(Padding(
        padding: const EdgeInsets.only(top: AppSpacing.sm),
        child: Semantics(
          header: true,
          child: Text(DateFormat.yMMMMEEEEd(loc).format(_selected),
              style: AppTypography.withColor(AppTypography.subhead, textPrimary)
                  .copyWith(fontWeight: FontWeight.w600)),
        ),
      ));
      if (dayEvents.isEmpty) {
        children.add(_emptyLine());
      } else {
        children.addAll(dayEvents.map((e) => _eventTile(e, colours, showDate: false)));
      }
    } else if (monthEvents.isEmpty) {
      children.add(_emptyLine());
    } else {
      children.addAll(monthEvents.map((e) => _eventTile(e, colours, showDate: true)));
    }
    if (result.skipped > 0) {
      children.add(Padding(
        padding: const EdgeInsets.only(top: AppSpacing.sm),
        child: Text(
          DynI18n.t('widgets.calendar.skipped',
              '{{count}} records have no start date and are not shown.',
              params: {'count': result.skipped}),
          style: AppTypography.withColor(AppTypography.footnote, textSecondary),
        ),
      ));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }

  Widget _hint(String text) {
    final c = AppColors.textSecondary(Theme.of(context).brightness);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
      child: Center(
        child: Text(text, style: AppTypography.withColor(AppTypography.footnote, c)),
      ),
    );
  }

  Widget _emptyLine() => Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        child: Semantics(
          liveRegion: true,
          child: Text(
            DynI18n.t('widgets.calendar.empty', 'No events in this period.'),
            style: AppTypography.withColor(AppTypography.footnote,
                AppColors.textSecondary(Theme.of(context).brightness)),
          ),
        ),
      );

  Widget _grid(BuildContext context, List<DynCalendarEvent> events, Map<String, Color> colours) {
    final brightness = Theme.of(context).brightness;
    final textPrimary = AppColors.textPrimary(brightness);
    final textSecondary = AppColors.textSecondary(brightness);
    final loc = DynWidgetHelpers.locale;
    final first = _month;
    final leading = (first.weekday + 6) % 7; // Monday first.
    final daysInMonth = DateTime(_month.year, _month.month + 1, 0).day;
    final cells = ((leading + daysInMonth + 6) ~/ 7) * 7;

    // Monday-first weekday headings (2024-01-01 was a Monday).
    final weekdays = [
      for (var i = 0; i < 7; i++)
        DateFormat.E(loc).format(DateTime(2024, 1, 1 + i)),
    ];

    return Semantics(
      container: true,
      label: [widget.label ?? '', DateFormat.yMMMM(loc).format(_month)]
          .where((s) => s.isNotEmpty)
          .join(': '),
      child: Column(
        children: [
          Row(
            children: [
              for (final w in weekdays)
                Expanded(
                  child: ExcludeSemantics(
                    child: Center(
                      child: Text(w,
                          style: AppTypography.withColor(AppTypography.caption1, textSecondary)),
                    ),
                  ),
                ),
            ],
          ),
          for (var row = 0; row < cells ~/ 7; row++)
            Row(
              children: [
                for (var col = 0; col < 7; col++)
                  Expanded(child: _cell(row * 7 + col - leading + 1, daysInMonth, events, colours,
                      textPrimary, textSecondary, loc)),
              ],
            ),
        ],
      ),
    );
  }

  Widget _cell(int dayNumber, int daysInMonth, List<DynCalendarEvent> events,
      Map<String, Color> colours, Color textPrimary, Color textSecondary, String? loc) {
    if (dayNumber < 1 || dayNumber > daysInMonth) return const SizedBox(height: 44);
    final day = DateTime(_month.year, _month.month, dayNumber);
    final dayEvents = events.where((e) => e.occursOn(day)).toList();
    final selected = day == _selected;
    final isToday = day == _today;
    final dots = dayEvents.take(3).map((e) => colours[e.colorValue] ?? AppColors.primary).toList();
    final count = dayEvents.length;
    return Semantics(
      button: true,
      selected: selected,
      label: [
        DateFormat.yMMMMEEEEd(loc).format(day),
        if (count > 0) '$count',
      ].join(', '),
      child: InkWell(
        onTap: () => setState(() => _selected = day),
        borderRadius: BorderRadius.circular(8),
        child: ExcludeSemantics(
          child: Container(
            height: 44,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              color: selected ? AppColors.primary.withValues(alpha: 0.14) : null,
              border: isToday ? Border.all(color: AppColors.primary) : null,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text('$dayNumber',
                    style: AppTypography.withColor(AppTypography.footnote, textPrimary)),
                const SizedBox(height: 2),
                SizedBox(
                  height: 6,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (final c in dots)
                        Container(
                          width: 5,
                          height: 5,
                          margin: const EdgeInsets.symmetric(horizontal: 1),
                          decoration: BoxDecoration(color: c, shape: BoxShape.circle),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _eventTile(DynCalendarEvent e, Map<String, Color> colours, {required bool showDate}) {
    final brightness = Theme.of(context).brightness;
    final textPrimary = AppColors.textPrimary(brightness);
    final textSecondary = AppColors.textSecondary(brightness);
    final loc = DynWidgetHelpers.locale;
    final when = e.allDay
        ? (showDate ? DateFormat.MMMd(loc).format(e.start) : '')
        : (showDate
            ? DateFormat.MMMd(loc).add_Hm().format(e.start)
            : DateFormat.Hm(loc).format(e.start));
    final colour = colours[e.colorValue] ?? AppColors.primary;
    final openable = widget.config['openRecord'] != false && widget.onOpenRecord != null;
    final label = [e.title, if (when.isNotEmpty) when, if (e.colorValue.isNotEmpty) e.colorValue]
        .join(', ');
    return Semantics(
      container: true,
      button: openable,
      label: label,
      child: InkWell(
        onTap: openable ? () => widget.onOpenRecord!(e.row) : null,
        child: ExcludeSemantics(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
            child: Row(
              children: [
                Container(width: 4, height: 32, decoration: BoxDecoration(
                    color: colour, borderRadius: BorderRadius.circular(2))),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(e.title,
                          style: AppTypography.withColor(AppTypography.subhead, textPrimary)),
                      if (when.isNotEmpty || e.colorValue.isNotEmpty)
                        Text(
                          [if (when.isNotEmpty) when, if (e.colorValue.isNotEmpty) e.colorValue]
                              .join(' · '),
                          style: AppTypography.withColor(AppTypography.footnote, textSecondary),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
