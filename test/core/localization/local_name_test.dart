import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import '../../helpers/widget_test_helpers.dart';

/// Same cases as the web rule (libs/core/contracts/src/lib/local-name.ts).
void main() {
  tearDown(() => sl.reset());

  Map<String, dynamic> row(Object? i18n) => {'name': 'Açık', 'name_i18n': i18n};

  test('own language, else English, else the stored name', () {
    final r = row({'tr': 'Açık iş', 'en': 'Open', 'de': 'Offen'});
    expect(LocalName.own(r, 'de'), 'Offen');
    expect(LocalName.own(r, 'de-DE'), 'Offen');
    expect(LocalName.own(r, 'DE'), 'Offen');
    expect(LocalName.own(r, 'it'), 'Open');
    expect(LocalName.own(row({'tr': 'Açık iş'}), 'it'), 'Açık');
  });

  test('no text = no translation of its own', () {
    for (final none in [null, {}, {'tr': ' '}, {'tr': 5}, 'Open', ['Open']]) {
      expect(LocalName.own(row(none), 'tr'), isNull, reason: '$none');
    }
  });

  test('without a language the app speaks', () {
    registerFake<LocalizationService>(
        buildFakeLocalization(locale: AppLocale.italian));
    expect(LocalName.own(row({'it': 'Aperto', 'en': 'Open'})), 'Aperto');
  });

  test('a record type follows the same rule', () {
    final type = EntityTypeConfig.fromJson(const {
      'id': 't',
      'code': 'story',
      'name': 'Hikâye',
      'name_i18n': {'en': 'Story', 'de': ' '},
    });
    expect(type.localizedName('de'), 'Story');
    expect(type.localizedName('en'), 'Story');
    expect(type.localizedName(null), 'Hikâye');
  });
}
