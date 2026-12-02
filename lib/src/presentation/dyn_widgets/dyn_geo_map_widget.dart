import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_map_marker_cluster/flutter_map_marker_cluster.dart';
import 'package:latlong2/latlong.dart';

import '../../core/di/service_locator.dart';
import '../../core/map/map_tile_source.dart';
import '../../core/priority/priority_model.dart';
import '../../core/priority/priority_service.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import 'dyn_record_helpers.dart';
import 'dyn_widget_helpers.dart';
import 'dyn_widget_i18n.dart';

/// One marker of the map widget.
class DynGeoMapMarker {
  final String id;
  final LatLng point;
  final String label;

  /// Status value as stored ('' = none).
  final String status;
  final List<({String label, String value})> details;
  final Map<String, dynamic> row;

  const DynGeoMapMarker({
    required this.id,
    required this.point,
    required this.label,
    required this.status,
    required this.details,
    required this.row,
  });
}

/// Colour, name and rank of one status value.
class DynGeoMapStatusLook {
  final String label;
  final Color color;

  /// Lower = worse (priority level); null = unranked.
  final int? rank;

  const DynGeoMapStatusLook(this.label, this.color, this.rank);
}

/// The priority a status value names — by id, else by code (case-insensitive).
/// [priorities] must already be the platform rows (`vendor IS NULL AND active`).
Priority? dynPriorityForValue(Iterable<Priority> priorities, String value) {
  final v = value.trim();
  if (v.isEmpty) return null;
  final lower = v.toLowerCase();
  for (final p in priorities) {
    if (p.id == v) return p;
  }
  for (final p in priorities) {
    if ((p.code ?? '').toLowerCase() == lower) return p;
  }
  return null;
}

/// Map widget (`geo_map`): rows as markers (clustered), coloured by status.
///
/// Config (same as web): `positionMode` (`latlng` | `location`), `latField`,
/// `lngField`, `locationField`, `labelField`, `statusField`, `colorFrom`
/// (`status` | `priority`), `statusColors` (value → theme variant), `popupFields`,
/// `cluster`, `fitToMarkers`, `maxMarkers`, `openRecord`.
///
/// `colorFrom: 'priority'` matches each status value to a platform priority row
/// by id or code; its colour comes from the row (grey when it has none) and its
/// name from `alarm.priority.<code>` — no hard-coded colours or ids.
class DynGeoMapWidget extends StatefulWidget {
  final List<Map<String, dynamic>> rows;
  final Map<String, dynamic> config;

  /// Tile source (null = built-in OpenStreetMap).
  final MapTileSource? tileSource;

  /// Platform priority rows (only read when `colorFrom == 'priority'`).
  final List<Priority> priorities;

  final String? label;
  final ValueChanged<Map<String, dynamic>>? onOpenRecord;

  /// Injected in tests (no network); null = flutter_map's network provider.
  final TileProvider? tileProvider;

  final double height;

  const DynGeoMapWidget(
    this.rows,
    this.config, {
    super.key,
    this.tileSource,
    this.priorities = const [],
    this.label,
    this.onOpenRecord,
    this.tileProvider,
    this.height = 280,
  });

  static const List<String> _variantNames = [
    'primary', 'secondary', 'success', 'warning', 'danger', 'info',
  ];

  static Color variantColor(String name) {
    switch (name) {
      case 'success':
        return AppColors.success;
      case 'warning':
        return AppColors.warning;
      case 'danger':
        return AppColors.error;
      case 'info':
        return AppColors.info;
      case 'secondary':
        return AppColors.secondary;
      default:
        return AppColors.primary;
    }
  }

  /// Rows → markers; rows without a valid position are counted in `skipped`.
  static ({List<DynGeoMapMarker> markers, int skipped}) markersOf(
    List<Map<String, dynamic>> rows,
    Map<String, dynamic> config,
  ) {
    final mode = config['positionMode'] == 'location' ? 'location' : 'latlng';
    final latField = DynRecord.cfgText(config, 'latField');
    final lngField = DynRecord.cfgText(config, 'lngField');
    final locField = DynRecord.cfgText(config, 'locationField');
    final labelField = DynRecord.cfgText(config, 'labelField');
    final statusField = DynRecord.cfgText(config, 'statusField');
    final popup = <String>{
      if (config['popupFields'] is List)
        for (final f in (config['popupFields'] as List))
          if (f is String && f.trim().isNotEmpty) f.trim(),
    }.take(6).toList();
    final maxRaw = DynWidgetHelpers.readInt(config, 'maxMarkers') ?? 300;
    final max = maxRaw < 1 ? 300 : (maxRaw > 1000 ? 1000 : maxRaw);

    final markers = <DynGeoMapMarker>[];
    var skipped = 0;
    for (var i = 0; i < rows.length && markers.length < max; i++) {
      final row = rows[i];
      final pos = mode == 'location'
          ? DynRecord.positionOf(DynRecord.value(row, locField))
          : DynRecord.position(
              DynWidgetHelpers.toNum(DynRecord.value(row, latField))?.toDouble(),
              DynWidgetHelpers.toNum(DynRecord.value(row, lngField))?.toDouble());
      if (pos == null) {
        skipped++;
        continue;
      }
      final status = statusField.isEmpty ? '' : DynRecord.text(DynRecord.value(row, statusField));
      var label = DynRecord.text(DynRecord.value(row, labelField));
      if (label.isEmpty) {
        label = DynRecord.firstText(row, ['subject', 'code']);
      }
      if (label.isEmpty) {
        label = '${pos.latitude.toStringAsFixed(4)}, ${pos.longitude.toStringAsFixed(4)}';
      }
      final id = DynRecord.firstText(row, ['id']);
      markers.add(DynGeoMapMarker(
        id: id.isEmpty ? 'row-$i' : id,
        point: pos,
        label: label,
        status: status,
        details: [
          for (final f in popup)
            if (DynRecord.text(DynRecord.value(row, f)).isNotEmpty)
              (label: f, value: DynRecord.text(DynRecord.value(row, f))),
        ],
        row: row,
      ));
    }
    return (markers: markers, skipped: skipped);
  }

  /// Look of every status value present on the map.
  static Map<String, DynGeoMapStatusLook> looksOf(
    List<DynGeoMapMarker> markers,
    Map<String, dynamic> config,
    List<Priority> priorities,
  ) {
    final fromPriority = config['colorFrom'] == 'priority';
    final configured = <String, String>{};
    final raw = config['statusColors'];
    if (raw is Map) {
      raw.forEach((k, v) {
        if (k is String && v is String && _variantNames.contains(v) && k.trim().isNotEmpty) {
          configured[k.trim()] = v;
        }
      });
    }
    final values = {for (final m in markers) if (m.status.isNotEmpty) m.status}.toList()
      ..sort();
    final palette = DynWidgetHelpers.defaultPalette;
    final out = <String, DynGeoMapStatusLook>{};
    for (var i = 0; i < values.length; i++) {
      final v = values[i];
      final cfgVariant = configured[v];
      final priority = fromPriority ? dynPriorityForValue(priorities, v) : null;
      if (cfgVariant != null) {
        out[v] = DynGeoMapStatusLook(
            priority?.localizedLabel(_keyText) ?? v, variantColor(cfgVariant), null);
      } else if (priority != null) {
        out[v] = DynGeoMapStatusLook(
            priority.localizedLabel(_keyText), priority.displayColor, priority.level);
      } else {
        out[v] = DynGeoMapStatusLook(v, palette[i % palette.length], null);
      }
    }
    return out;
  }

  /// Keyword lookup that returns the key itself when no translation exists.
  static String _keyText(String key) => DynI18n.t(key, key);

  @override
  State<DynGeoMapWidget> createState() => _DynGeoMapWidgetState();
}

class _DynGeoMapWidgetState extends State<DynGeoMapWidget> {
  String? _selectedId;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final textPrimary = AppColors.textPrimary(brightness);
    final textSecondary = AppColors.textSecondary(brightness);
    final cfg = widget.config;

    final configured = cfg['positionMode'] == 'location'
        ? DynRecord.cfgText(cfg, 'locationField').isNotEmpty
        : DynRecord.cfgText(cfg, 'latField').isNotEmpty &&
            DynRecord.cfgText(cfg, 'lngField').isNotEmpty;
    if (!configured) {
      return _hint(DynI18n.t('widgets.geo_map.not_configured',
          'Choose a record type or a data source, and the fields that hold the position.'), textSecondary);
    }

    final result = DynGeoMapWidget.markersOf(widget.rows, cfg);
    final markers = result.markers;
    if (markers.isEmpty) {
      return _hint(DynI18n.t('widgets.geo_map.empty', 'No record has a position yet.'),
          textSecondary);
    }

    final looks = DynGeoMapWidget.looksOf(markers, cfg, widget.priorities);
    Color colorOf(DynGeoMapMarker m) => looks[m.status]?.color ?? AppColors.primary;
    int rankOf(DynGeoMapMarker m) => looks[m.status]?.rank ?? (1 << 30);
    final source = widget.tileSource ?? MapTileSource.openStreetMap;
    final dark = brightness == Brightness.dark;
    final selected = markers.where((m) => m.id == _selectedId).firstOrNull;

    final byPoint = <LatLng, DynGeoMapMarker>{};
    for (final m in markers) {
      final prev = byPoint[m.point];
      if (prev == null || rankOf(m) < rankOf(prev)) byPoint[m.point] = m;
    }

    final points = markers.map((m) => m.point).toList();
    final fit = cfg['fitToMarkers'] != false && points.length > 1;
    final options = MapOptions(
      initialCenter: points.first,
      initialZoom: 13,
      minZoom: 2,
      maxZoom: 18,
      initialCameraFit: fit
          ? CameraFit.bounds(
              bounds: LatLngBounds.fromPoints(points),
              padding: const EdgeInsets.all(32),
              maxZoom: 16,
            )
          : null,
    );

    Marker build(DynGeoMapMarker m) {
      final look = looks[m.status];
      final text = [m.label, if (look != null) look.label].join(', ');
      return Marker(
        key: ValueKey(m.id),
        point: m.point,
        width: 40,
        height: 40,
        child: Semantics(
          button: true,
          label: text,
          child: GestureDetector(
            onTap: () => setState(() => _selectedId = m.id),
            child: ExcludeSemantics(
              child: Icon(Icons.location_on, size: 40, color: colorOf(m)),
            ),
          ),
        ),
      );
    }

    final markerWidgets = markers.map(build).toList();
    final cluster = cfg['cluster'] != false;

    final map = SizedBox(
      height: widget.height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
        child: FlutterMap(
          options: options,
          children: [
            TileLayer(
              urlTemplate: source.urlFor(dark: dark),
              userAgentPackageName: 'com.protoolbag.core',
              maxZoom: 18,
              tileProvider: widget.tileProvider,
            ),
            if (cluster)
              MarkerClusterLayerWidget(
                options: MarkerClusterLayerOptions(
                  maxClusterRadius: 70,
                  size: const Size(40, 40),
                  markers: markerWidgets,
                  builder: (context, cm) {
                    // A cluster takes the colour of its worst-ranked marker.
                    DynGeoMapMarker? worst;
                    for (final c in cm) {
                      final m = byPoint[c.point];
                      if (m != null && (worst == null || rankOf(m) < rankOf(worst))) worst = m;
                    }
                    return Semantics(
                      label: '${cm.length}',
                      child: ExcludeSemantics(
                        child: Container(
                          decoration: BoxDecoration(
                            color: worst == null ? AppColors.primary : colorOf(worst),
                            shape: BoxShape.circle,
                          ),
                          alignment: Alignment.center,
                          child: Text('${cm.length}',
                              style: const TextStyle(
                                  color: Colors.white, fontWeight: FontWeight.w600)),
                        ),
                      ),
                    );
                  },
                ),
              )
            else
              MarkerLayer(markers: markerWidgets),
            SimpleAttributionWidget(
              source: Text(source.attribution),
              backgroundColor: AppColors.surface(brightness).withValues(alpha: 0.8),
            ),
          ],
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          container: true,
          label: widget.label ?? DynI18n.t('widgets.geo_map.label', 'Map'),
          child: map,
        ),
        if (looks.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.md,
            runSpacing: AppSpacing.xs,
            children: [
              for (final e in looks.entries)
                Semantics(
                  container: true,
                  label: e.value.label,
                  child: ExcludeSemantics(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(color: e.value.color, shape: BoxShape.circle),
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        Text(e.value.label,
                            style: AppTypography.withColor(AppTypography.footnote, textSecondary)),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
        if (selected != null) ...[
          const SizedBox(height: AppSpacing.sm),
          _detail(selected, looks[selected.status], textPrimary, textSecondary),
        ],
        if (result.skipped > 0)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Text(
              DynI18n.t('widgets.geo_map.skipped',
                  '{{count}} records have no position and are not on the map.',
                  params: {'count': result.skipped}),
              style: AppTypography.withColor(AppTypography.footnote, textSecondary),
            ),
          ),
      ],
    );
  }

  Widget _detail(DynGeoMapMarker m, DynGeoMapStatusLook? look, Color primary, Color secondary) {
    final openable = widget.config['openRecord'] != false && widget.onOpenRecord != null;
    return Semantics(
      container: true,
      liveRegion: true,
      label: [
        m.label,
        if (look != null) look.label,
        for (final d in m.details) '${d.label}: ${d.value}',
      ].join(', '),
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.all(AppSpacing.sm),
          decoration: BoxDecoration(
            border: Border.all(color: AppColors.border(Theme.of(context).brightness)),
            borderRadius: BorderRadius.circular(AppSpacing.radiusMd),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(m.label,
                  style: AppTypography.withColor(AppTypography.subhead, primary)
                      .copyWith(fontWeight: FontWeight.w600)),
              if (look != null)
                Text(look.label, style: AppTypography.withColor(AppTypography.footnote, look.color)),
              for (final d in m.details)
                Text('${d.label}: ${d.value}',
                    style: AppTypography.withColor(AppTypography.footnote, secondary)),
              if (openable)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => widget.onOpenRecord!(m.row),
                    child: Text(DynI18n.t('widgets.geo_map.open_record', 'Open record')),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _hint(String text, Color color) => Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
        child: Semantics(
          liveRegion: true,
          child: Center(
            child: Text(text, style: AppTypography.withColor(AppTypography.footnote, color)),
          ),
        ),
      );
}

/// [DynGeoMapWidget] with its services resolved: the platform tile source
/// (`platform_configurations.map_tiles`, else OSM) and, for
/// `colorFrom: 'priority'`, the platform priority rows. Both fall back
/// silently — a map never waits on or breaks because of them.
class DynGeoMapView extends StatefulWidget {
  final List<Map<String, dynamic>> rows;
  final Map<String, dynamic> config;
  final String? label;
  final ValueChanged<Map<String, dynamic>>? onOpenRecord;

  const DynGeoMapView(
    this.rows,
    this.config, {
    super.key,
    this.label,
    this.onOpenRecord,
  });

  @override
  State<DynGeoMapView> createState() => _DynGeoMapViewState();
}

class _DynGeoMapViewState extends State<DynGeoMapView> {
  late final Future<MapTileSource?> _tiles = _loadTiles();
  late final Future<List<Priority>> _priorities = _loadPriorities();

  Future<MapTileSource?> _loadTiles() async {
    try {
      if (!sl.isRegistered<MapTileSettingsService>()) return null;
      return await sl<MapTileSettingsService>().source();
    } catch (_) {
      return null;
    }
  }

  Future<List<Priority>> _loadPriorities() async {
    if (widget.config['colorFrom'] != 'priority') return const [];
    try {
      if (!sl.isRegistered<PriorityService>()) return const [];
      final all = await sl<PriorityService>().getAll();
      return all.where((p) => p.vendor == null && p.explicitlyActive).toList();
    } catch (_) {
      return const [];
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Object?>>(
      future: Future.wait<Object?>([_tiles, _priorities]),
      builder: (context, snap) {
        final data = snap.data;
        if (data == null) {
          // Wait for the tile setting so the platform source is used from the
          // first tile request (both loaders swallow their errors).
          return const SizedBox(
            height: 120,
            child: Center(child: CircularProgressIndicator()),
          );
        }
        return DynGeoMapWidget(
          widget.rows,
          widget.config,
          tileSource: data[0] as MapTileSource?,
          priorities: data[1] as List<Priority>,
          label: widget.label,
          onOpenRecord: widget.onOpenRecord,
        );
      },
    );
  }
}
