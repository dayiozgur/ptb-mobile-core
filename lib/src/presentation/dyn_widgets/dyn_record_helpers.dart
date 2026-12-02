import 'package:latlong2/latlong.dart';

import 'dyn_widget_helpers.dart';

/// Row access + parsing shared by the widget-kit renderers (calendar, map,
/// timeline). Port of the web `widget-records.model` rules.
class DynRecord {
  DynRecord._();

  /// Field of a row: a data-source column, or a record-type `values` entry.
  static dynamic value(Map<String, dynamic> row, String? ref) {
    if (ref == null || ref.isEmpty) return null;
    if (row.containsKey(ref)) return row[ref];
    final values = row['values'];
    if (values is Map) return values[ref];
    return null;
  }

  /// A value as one line of text ('' for empty; maps use label/name/address).
  static String text(dynamic v) {
    if (v == null) return '';
    if (v is String) return v.trim();
    if (v is num || v is bool) return v.toString();
    if (v is DateTime) return v.toIso8601String();
    if (v is Map) {
      for (final k in const ['label', 'name', 'address', 'value']) {
        final s = v[k];
        if (s is String && s.trim().isNotEmpty) return s.trim();
      }
    }
    return '';
  }

  /// First non-empty text among [fields].
  static String firstText(Map<String, dynamic> row, Iterable<String> fields) {
    for (final f in fields) {
      final t = text(value(row, f));
      if (t.isNotEmpty) return t;
    }
    return '';
  }

  /// Config string, trimmed ('' when unset).
  static String cfgText(Map<String, dynamic> cfg, String key) {
    final v = cfg[key];
    return v is String ? v.trim() : '';
  }

  /// `[field]` for a configured column, else [defaults].
  static List<String> pick(
    Map<String, dynamic> cfg,
    String key,
    List<String> defaults,
  ) {
    final f = cfgText(cfg, key);
    return f.isEmpty ? defaults : [f];
  }

  /// A stored date: day-only values are all-day; `YYYY-MM-DDTHH:mm` has no zone
  /// (wall clock); anything else is an instant converted to device local time.
  static ({DateTime date, bool allDay})? parseDate(dynamic v) {
    if (v == null || v == '') return null;
    if (v is DateTime) return _instant(v);
    if (v is num) return _instant(DateTime.fromMillisecondsSinceEpoch(v.toInt(), isUtc: true));
    if (v is! String) return null;
    final s = v.trim();
    final day = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(s);
    if (day != null) {
      final d = _ymd(day);
      return d == null ? null : (date: d, allDay: true);
    }
    final wall = RegExp(r'^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2})(?::\d{2}(?:\.\d+)?)?$')
        .firstMatch(s);
    if (wall != null) {
      final d = _ymd(wall);
      final h = int.parse(wall.group(4)!);
      final m = int.parse(wall.group(5)!);
      if (d == null || h > 23 || m > 59) return null;
      return (date: DateTime(d.year, d.month, d.day, h, m), allDay: false);
    }
    // Postgres "2026-11-22 16:00:00+00" → ISO.
    final iso = s
        .replaceFirstMapped(RegExp(r'^(\d{4}-\d{2}-\d{2}) '), (m) => '${m[1]}T')
        .replaceFirstMapped(RegExp(r'([+-]\d{2})$'), (m) => '${m[1]}:00');
    final parsed = DateTime.tryParse(iso);
    return parsed == null ? null : _instant(parsed);
  }

  static DateTime? _ymd(RegExpMatch m) {
    final y = int.parse(m.group(1)!);
    final mo = int.parse(m.group(2)!);
    final d = int.parse(m.group(3)!);
    if (mo < 1 || mo > 12 || d < 1 || d > 31) return null;
    return DateTime(y, mo, d);
  }

  static ({DateTime date, bool allDay}) _instant(DateTime at) {
    final utc = at.toUtc();
    if (utc.hour == 0 &&
        utc.minute == 0 &&
        utc.second == 0 &&
        utc.millisecond == 0) {
      return (date: DateTime(utc.year, utc.month, utc.day), allDay: true);
    }
    return (date: at.toLocal(), allDay: false);
  }

  /// Valid WGS84 position or null.
  static LatLng? position(double? lat, double? lng) {
    if (lat == null || lng == null) return null;
    if (lat.isNaN || lng.isNaN) return null;
    if (lat < -90 || lat > 90 || lng < -180 || lng > 180) return null;
    return LatLng(lat, lng);
  }

  /// `{lat,lng}` / `{latitude,longitude,lon}` map, JSON text or "lat, lng".
  static LatLng? positionOf(dynamic v) {
    if (v is String) {
      final t = v.trim();
      final m = RegExp(r'^(-?\d+(?:\.\d+)?)\s*[,;]\s*(-?\d+(?:\.\d+)?)$')
          .firstMatch(t);
      if (m != null) {
        return position(double.parse(m.group(1)!), double.parse(m.group(2)!));
      }
      return null;
    }
    if (v is Map) {
      final lat = DynWidgetHelpers.toNum(v['latitude'] ?? v['lat']);
      final lng = DynWidgetHelpers.toNum(v['longitude'] ?? v['lng'] ?? v['lon']);
      return position(lat?.toDouble(), lng?.toDouble());
    }
    return null;
  }
}
