import 'package:supabase_flutter/supabase_flutter.dart';

/// Where page-widget map tiles come from (flutter_map URL template + the
/// attribution the provider requires, as plain text).
class MapTileSource {
  final String url;

  /// Dark-mode template; empty = use [url].
  final String darkUrl;
  final String attribution;

  const MapTileSource({
    required this.url,
    this.darkUrl = '',
    required this.attribution,
  });

  /// Built-in fallback: OpenStreetMap's public tiles (same as the web default).
  static const MapTileSource openStreetMap = MapTileSource(
    url: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
    attribution: '© OpenStreetMap contributors',
  );

  String urlFor({required bool dark}) =>
      dark && darkUrl.isNotEmpty ? darkUrl : url;
}

/// `platform_configurations.config_key` of the platform tile setting.
const String kMapTilesConfigKey = 'map_tiles';

final RegExp _anchorRe =
    RegExp(r'<a\s+href="https://[^"\s<>]+"\s*>([^<]*)</a>', caseSensitive: false);

String? _validTileUrl(Object? v) {
  if (v is! String) return null;
  final url = v.trim();
  if (url.length > 300 || !RegExp(r'^https://[^\s"' "'" r'<>`\\]+$').hasMatch(url)) {
    return null;
  }
  for (final p in const ['{z}', '{x}', '{y}']) {
    if (!url.contains(p)) return null;
  }
  return url;
}

/// Plain-text attribution: links reduce to their text, every other tag and
/// angle bracket / quote is dropped; '' when nothing is left.
String _plainAttribution(Object? v) {
  if (v is! String || v.length > 500) return '';
  final noAnchors = v.replaceAllMapped(_anchorRe, (m) => m.group(1) ?? '');
  return noAnchors
      .replaceAll(RegExp(r'<[^>]*>'), '')
      .replaceAll(RegExp(r'[<>"]'), '')
      .trim();
}

/// The tile source a `map_tiles` setting value describes, or null when it is
/// missing or unusable (non-https / no `{z}/{x}/{y}` / no attribution) — the
/// caller then keeps the built-in source. Mirrors web `parseMapTileSource`.
MapTileSource? parseMapTileSource(Object? value) {
  if (value is! Map) return null;
  final url = _validTileUrl(value['url']);
  final attribution = _plainAttribution(value['attribution']);
  if (url == null || attribution.isEmpty) return null;
  final darkRaw = value['darkUrl'];
  final dark = darkRaw is String && darkRaw.trim().isNotEmpty
      ? (_validTileUrl(darkRaw) ?? '')
      : '';
  return MapTileSource(url: url, darkUrl: dark, attribution: attribution);
}

/// Reads the platform tile setting once; never throws.
class MapTileSettingsService {
  final SupabaseClient? _supabase;
  Future<MapTileSource>? _pending;

  MapTileSettingsService(this._supabase);

  Future<MapTileSource> source() => _pending ??= _fetch();

  Future<MapTileSource> _fetch() async {
    final client = _supabase;
    if (client == null) return MapTileSource.openStreetMap;
    try {
      final data = await client
          .from('platform_configurations')
          .select('config_value')
          .eq('config_key', kMapTilesConfigKey)
          .isFilter('platform_id', null)
          .maybeSingle();
      return parseMapTileSource(data?['config_value']) ??
          MapTileSource.openStreetMap;
    } catch (_) {
      return MapTileSource.openStreetMap;
    }
  }
}
