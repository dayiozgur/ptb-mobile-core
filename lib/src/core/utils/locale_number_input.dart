import 'package:intl/intl.dart';

/// A text typed in a number field that cannot be read in the active locale.
/// It stays in the field (visible, with an error) and is never sent.
class InvalidNumberInput {
  final String raw;
  const InvalidNumberInput(this.raw);

  @override
  bool operator ==(Object other) =>
      other is InvalidNumberInput && other.raw == raw;

  @override
  int get hashCode => raw.hashCode;

  @override
  String toString() => raw;
}

/// Reads and writes numbers the way a person types them in a locale.
///
/// With tr / de / it the comma is the decimal mark and the dot groups
/// thousands; with every other locale (en) the other way round. A text that
/// cannot be read in that locale ("1.5" in tr: a dot groups exactly three
/// digits) is an [InvalidNumberInput], never null and never another number.
/// The value sent is a JSON number.
class LocaleNumberInput {
  const LocaleNumberInput._();

  static const Set<String> _commaDecimal = {'tr', 'de', 'it'};

  /// Language of the app (`Intl.defaultLocale`, set by LocalizationService),
  /// else the device.
  static String get activeLanguage {
    final tag = Intl.defaultLocale ?? Intl.systemLocale;
    return tag.split(RegExp('[_-]')).first.toLowerCase();
  }

  /// `null` for empty text, a [num] for a readable number, otherwise an
  /// [InvalidNumberInput].
  static dynamic parse(String raw, {String? language}) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    final comma = _commaDecimal.contains(language ?? activeLanguage);
    final group = comma ? r'\.' : ',';
    final decimal = comma ? ',' : r'\.';
    final grouped = RegExp('^-?\\d{1,3}(?:$group\\d{3})+(?:$decimal\\d+)?\$');
    final plain = RegExp('^-?\\d+(?:$decimal\\d+)?\$');
    if (!grouped.hasMatch(text) && !plain.hasMatch(text)) {
      return InvalidNumberInput(raw);
    }
    final canonical = text
        .replaceAll(comma ? '.' : ',', '')
        .replaceAll(comma ? ',' : '.', '.');
    final value = num.tryParse(canonical);
    if (value == null || (value is double && !value.isFinite)) {
      return InvalidNumberInput(raw);
    }
    // 1500.0 is sent as 1500: a whole amount is an integer in JSON.
    if (value is double && value == value.truncateToDouble() &&
        value.abs() < 1e15) {
      return value.toInt();
    }
    return value;
  }

  /// What the field shows for a stored value: the number with the decimal mark
  /// of the locale, without grouping (what will be sent).
  static String display(dynamic value, {String? language}) {
    if (value is InvalidNumberInput) return value.raw;
    if (value == null) return '';
    // A stored text is a plain decimal with a dot ("1.500" is 1.5), whatever
    // the locale: read it as the number before it is shown.
    final number = value is String ? num.tryParse(value.trim()) : value;
    final text = (number ?? value).toString();
    if (number is num && _commaDecimal.contains(language ?? activeLanguage)) {
      return text.replaceFirst('.', ',');
    }
    return text;
  }
}
