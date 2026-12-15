import '../di/service_locator.dart';
import 'localization_service.dart';

/// Resolves a DB keyword through [LocalizationService] (same resolution order
/// as `translate`: DB keyword, static map, key) and falls back to the neutral
/// English [fallback] when the key is not seeded yet or no locale service is
/// registered (unit tests, very early start). Never returns the raw key.
///
/// `{{name}}` (keywords table form) and `{name}` placeholders are filled from
/// [params] in both the translated text and the fallback.
String tOr(String key, String fallback, {Map<String, dynamic>? params}) {
  var text = fallback;
  if (sl.isRegistered<LocalizationService>()) {
    final v = sl<LocalizationService>().translate(key, params: params);
    if (v != key) return v;
  }
  params?.forEach((k, value) {
    text = text.replaceAll('{{$k}}', '$value').replaceAll('{$k}', '$value');
  });
  return text;
}
