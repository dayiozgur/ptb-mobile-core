import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

/// Every key proposed in docs/proposed-sql/20261116_mobile_wave4_keywords.sql
/// has a built-in tr / en / de fallback, and the file has four languages per
/// key (insert-only, idempotent shape).
void main() {
  final sql = File('docs/proposed-sql/20261116_mobile_wave4_keywords.sql')
      .readAsStringSync();
  final rows =
      RegExp(r"^\s+\('([a-z0-9_.]+)', '([0-9a-f-]{36})',", multiLine: true)
          .allMatches(sql)
          .toList();
  final keys = {for (final m in rows) m.group(1)!};

  test('four languages per key, idempotent insert', () {
    expect(keys, isNotEmpty);
    expect(rows.length, keys.length * 4);
    expect(sql, contains('WHERE NOT EXISTS'));
    expect(
        sql.contains(RegExp(r'\b(UPDATE|DELETE|ALTER|DROP|GRANT)\b')), isFalse);
  });

  test('built-in tr / en / de fallbacks exist for every proposed key', () {
    final missing = <String>[];
    for (final locale in [
      AppLocale.turkish,
      AppLocale.english,
      AppLocale.german
    ]) {
      final map = AppLocalizations.getTranslations(locale);
      for (final k in keys) {
        if (!map.containsKey(k)) missing.add('$locale: $k');
      }
    }
    expect(missing, isEmpty);
  });
}
