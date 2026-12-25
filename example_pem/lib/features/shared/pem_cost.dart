import 'package:intl/intl.dart';

import '../../pem_common.dart';

/// Cost of a period, as the web says it (energy cockpit): one total per
/// currency, "—" when nothing has a cost, and words instead of an amount when
/// meters are missing in it. A missing cost is never 0.
class PemCost {
  /// Currency (ISO 4217; null = unknown) → amount.
  final Map<String?, double> totals;

  /// A row has costs in several currencies: the server gave no amount for it.
  final bool mixed;

  /// Meters with consumption but no cost, out of [meters].
  final int missing;
  final int meters;

  const PemCost({
    this.totals = const {},
    this.mixed = false,
    this.missing = 0,
    this.meters = 0,
  });

  /// `cost_currency` of a row whose costs are in several currencies.
  static const String mixedCurrency = 'XXX';

  /// (currency, cost) of each row; a row without a cost adds nothing.
  factory PemCost.sum(
    Iterable<(String?, double?)> rows, {
    bool mixed = false,
    int missing = 0,
    int meters = 0,
  }) {
    final totals = <String?, double>{};
    for (final (currency, cost) in rows) {
      if (currency == mixedCurrency) mixed = true;
      if (cost == null) continue;
      totals[currency] = (totals[currency] ?? 0) + cost;
    }
    return PemCost(
        totals: totals, mixed: mixed, missing: missing, meters: meters);
  }

  String get label {
    if (mixed) {
      return pemT('energy.cost.mixed_currency', 'Several currencies');
    }
    if (totals.isEmpty) return pemNum(null);
    if (missing > 0) {
      return pemTp(
        'energy.cost.meters_missing',
        'Cost missing: {{missing}} of {{meters}} meters',
        {'missing': missing, 'meters': meters},
      );
    }
    final known = totals.keys.whereType<String>().toList()..sort();
    return [
      for (final c in known) _money(totals[c]!, c),
      if (totals.containsKey(null)) pemNum(totals[null], decimals: 2),
    ].join(' · ');
  }

  static String _money(double amount, String currency) => NumberFormat.currency(
        locale: pemNumberLocale(),
        name: currency,
        // intl writes the lira as "TL"; the apps and the web write "₺".
        symbol: currency == 'TRY'
            ? '₺'
            : NumberFormat.simpleCurrency(name: currency).currencySymbol,
        decimalDigits: 2,
      ).format(amount);
}
