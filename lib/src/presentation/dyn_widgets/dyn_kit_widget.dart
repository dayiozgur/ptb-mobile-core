import 'package:flutter/widgets.dart';

import 'dyn_board_tree_widgets.dart';
import 'dyn_calendar_widget.dart';
import 'dyn_content_widgets.dart';
import 'dyn_geo_map_widget.dart';
import 'dyn_measure_widgets.dart';
import 'dyn_step_qr_widgets.dart';
import 'dyn_timeline_widget.dart';

/// Single entry point of the widget-kit renderers, so every surface (page
/// viewer, personal dashboard) draws the same types the same way.
class DynKitWidget {
  DynKitWidget._();

  /// Types this class renders.
  static const Set<String> types = {
    'calendar',
    'geo_map',
    'timeline',
    'gauge',
    'progress',
    'kanban',
    'record_tree',
    'step_indicator',
    'qr_code',
    // content widgets (no data source, except sparkline)
    'button',
    'image',
    'markdown',
    'notes',
    'greeting',
    'countdown',
    'link_list',
    'kpi_trend',
    'sparkline',
  };

  static bool handles(String type) => types.contains(type);

  /// [hasSource] = the widget is bound to a data source (rows are its data);
  /// otherwise gauge/progress read the fixed `config.value`.
  static Widget build({
    required String type,
    required List<Map<String, dynamic>> rows,
    required Map<String, dynamic> config,
    required bool hasSource,
    String? label,
    ValueChanged<Map<String, dynamic>>? onOpenRecord,
  }) {
    switch (type) {
      case 'calendar':
        return DynCalendarWidget(rows, config, label: label, onOpenRecord: onOpenRecord);
      case 'geo_map':
        return DynGeoMapView(rows, config, label: label, onOpenRecord: onOpenRecord);
      case 'timeline':
        return DynTimelineWidget(rows, config,
            configured: hasSource || _hasText(config, 'entityType'), label: label);
      case 'gauge':
        return DynGaugeWidget(rows, config, hasSource: hasSource, label: label);
      case 'progress':
        return DynProgressWidget(rows, config, hasSource: hasSource, label: label);
      case 'kanban':
        return DynKanbanWidget(rows, config, label: label, onOpenRecord: onOpenRecord);
      case 'record_tree':
        return DynRecordTreeWidget(rows, config, label: label, onOpenRecord: onOpenRecord);
      case 'step_indicator':
        return DynStepIndicatorWidget(rows, config, label: label);
      case 'qr_code':
        return DynQrCodeWidget(rows, config, label: label);
      case 'greeting':
        return DynGreetingTile(config);
      case 'button':
      case 'image':
      case 'markdown':
      case 'notes':
      case 'countdown':
      case 'link_list':
      case 'kpi_trend':
      case 'sparkline':
        return DynContentWidget.build(
            type: type, rows: rows, config: config, hasSource: hasSource, label: label);
    }
    return const SizedBox.shrink();
  }

  static bool _hasText(Map<String, dynamic> c, String k) {
    final v = c[k];
    return v is String && v.trim().isNotEmpty;
  }
}
