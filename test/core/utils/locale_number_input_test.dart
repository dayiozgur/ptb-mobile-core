import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

void main() {
  num ok(String raw, String lang) {
    final v = LocaleNumberInput.parse(raw, language: lang);
    expect(v, isA<num>(), reason: '$raw ($lang)');
    return v as num;
  }

  void bad(String raw, String lang) => expect(
      LocaleNumberInput.parse(raw, language: lang), isA<InvalidNumberInput>(),
      reason: '$raw ($lang)');

  test('tr / de / it: comma is the decimal mark, dot groups', () {
    for (final l in ['tr', 'de', 'it']) {
      expect(ok('1.500,00', l), 1500);
      expect(ok('1.500', l), 1500);
      expect(ok('1500,5', l), 1500.5);
      expect(ok('-3,25', l), -3.25);
      expect(ok('1.234.567,89', l), 1234567.89);
      bad('1.5', l);
      bad('1,500.00', l);
      bad('12abc', l);
      bad('1.50', l);
    }
  });

  test('en: dot is the decimal mark, comma groups', () {
    expect(ok('1,500.00', 'en'), 1500);
    expect(ok('1,500', 'en'), 1500);
    expect(ok('1500.5', 'en'), 1500.5);
    bad('1.500,00', 'en');
    bad('1,5', 'en');
    bad('abc', 'en');
  });

  test('empty is null; the value is a JSON number', () {
    expect(LocaleNumberInput.parse('  ', language: 'tr'), isNull);
    expect(ok('1500,00', 'tr'), isA<int>());
  });

  test('display shows the decimal mark of the locale', () {
    expect(LocaleNumberInput.display(1500.5, language: 'tr'), '1500,5');
    expect(LocaleNumberInput.display(1500.5, language: 'en'), '1500.5');
    expect(LocaleNumberInput.display(const InvalidNumberInput('1.5x')), '1.5x');
    expect(LocaleNumberInput.display(null), '');
  });

  test('a number stored as text keeps its value when it is shown and read again', () {
    for (final lang in ['tr', 'en']) {
      for (final stored in ['1.500', '1500.5', '1500']) {
        final shown = LocaleNumberInput.display(stored, language: lang);
        expect(LocaleNumberInput.parse(shown, language: lang), num.parse(stored), reason: '$lang $stored');
      }
    }
    expect(LocaleNumberInput.display('abc', language: 'tr'), 'abc');
  });
}
