import '../di/service_locator.dart';
import 'localization_service.dart';

/// The name of a configuration row (a status, a status step, a record type) in
/// the reader's language: the row's own translation (`name_i18n`), else its
/// English one, else the stored `name`.
///
/// Same rule as the web (`localName`, libs/core/contracts) and the database
/// (`fn_local_name`). A server without the column sends none: then the stored
/// name speaks, as before.
class LocalName {
  LocalName._();

  /// What a `name_i18n` column says; null when it holds no text.
  static Map<String, String>? texts(Object? nameI18n) {
    if (nameI18n is! Map) return null;
    final out = <String, String>{
      for (final e in nameI18n.entries)
        if (e.value is String && (e.value as String).trim().isNotEmpty)
          e.key.toString(): (e.value as String).trim(),
    };
    return out.isEmpty ? null : out;
  }

  /// [texts] in [lang] (`tr`, `tr-TR`; null = the language of the app), else
  /// in English; null = say the stored name.
  static String? pick(Map<String, String> texts, [String? lang]) =>
      texts[_code(lang ?? language)] ?? texts['en'];

  /// The row's own words, or null when it has no translation: only then a
  /// product text may speak for it.
  static String? own(Map<String, dynamic> row, [String? lang]) {
    final t = texts(row['name_i18n']);
    if (t == null) return null;
    final name = pick(t, lang) ?? (row['name'] as String?)?.trim();
    return (name == null || name.isEmpty) ? null : name;
  }

  static String _code(String lang) =>
      lang.toLowerCase().split(RegExp('[-_]')).first;

  /// The language of the app (`tr`), `en` before the locale service is there.
  static String get language => sl.isRegistered<LocalizationService>()
      ? sl<LocalizationService>().currentLocale.languageCode
      : 'en';
}
