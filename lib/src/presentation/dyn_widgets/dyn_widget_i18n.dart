import '../../core/di/service_locator.dart';
import '../../core/localization/localization_service.dart';

/// Text lookup for the widget-kit renderers (calendar, map, timeline, gauge,
/// progress). Keys are the web `keywords` keys; a key the DB has not delivered
/// (or an app without the localisation service) falls back to [fallback].
/// Placeholders use the same `{{name}}` form as the keywords table.
class DynI18n {
  DynI18n._();

  /// Optional override (tests, previews). Receives the key and the params.
  static String Function(String key, Map<String, Object>? params)? override;

  static String t(
    String key,
    String fallback, {
    Map<String, Object>? params,
  }) {
    final custom = override;
    if (custom != null) return custom(key, params);
    String text = fallback;
    try {
      if (sl.isRegistered<LocalizationService>()) {
        final translated = sl<LocalizationService>().translate(key);
        if (translated.isNotEmpty && translated != key) text = translated;
      }
    } catch (_) {
      // Fall back to the built-in text.
    }
    params?.forEach((name, value) {
      text = text
          .replaceAll('{{$name}}', value.toString())
          .replaceAll('{$name}', value.toString());
    });
    return text;
  }
}
