import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_pem/features/dashboard/pem_dashboard_service.dart';
import 'package:protoolbag_pem/features/shared/pem_cost.dart';
import 'package:protoolbag_pem/features/shared/pem_models.dart';
import 'package:protoolbag_pem/features/sites/pem_sites_service.dart';

import 'helpers/fake_pem.dart';

/// What the server answers since 2026-12-24: a cost that is missing is NULL (it
/// was 0), costs in two currencies give no amount, and a site total leaves
/// sub-meters out.
void main() {
  setUp(() => registerFakeLocalization());

  Map<String, dynamic> trend(String at, num kwh,
          {num? cost, String? currency, num? peak}) =>
      {
        'bucket_start': at,
        'utility_type': 'electricity',
        'total_kwh': '$kwh',
        'total_cost': cost?.toString(),
        'cost_currency': currency,
        'avg_peak_kw': peak?.toString(),
        'reading_count': 24,
      };
  Map<String, dynamic> site(num kwh, {num? cost, int meters = 2, int without = 0}) =>
      {
        'label': 'Depo',
        'total_kwh': '$kwh',
        'total_cost': cost?.toString(),
        'pct': '100',
        'meter_count': meters,
        'meters_without_cost': without,
      };
  Future<PemKpis> kpis(List<Map<String, dynamic>> rows,
          [List<Map<String, dynamic>> sites = const []]) async =>
      (await PemDashboardService(
        backend: FakePemBackend(rollup: rows, dimension: {'site': sites}),
        clock: fixedNow,
      ).load(PemPeriod.last30Days))
          .kpis;

  /// Digits and signs only: the space before a currency sign is a matter of ICU.
  String plain(String label) => label.replaceAll(RegExp(r'\s'), ' ');

  group('cost of the cockpit', () {
    test('no cost is "—", never 0', () async {
      final k = await kpis([trend('2026-11-02T00:00:00Z', 100)],
          [site(100, without: 0, meters: 0)]);
      expect(k.cost.label, '—');
      expect(k.peakDemandKw, isNull);
    });

    test('a cost of 0 is a cost', () async {
      final k = await kpis(
          [trend('2026-11-02T00:00:00Z', 100, cost: 0, currency: 'EUR')]);
      expect(plain(k.cost.label), contains('0,00'));
      expect(k.cost.label, contains('€'));
    });

    test('one total per currency', () async {
      final k = await kpis([
        trend('2026-11-01T00:00:00Z', 10, cost: 3, currency: 'TRY'),
        trend('2026-11-02T00:00:00Z', 10, cost: 2, currency: 'EUR'),
        trend('2026-11-03T00:00:00Z', 10, cost: 5, currency: 'EUR'),
      ]);
      expect(k.cost.totals, {'TRY': 3, 'EUR': 7});
      final said = plain(k.cost.label).split(' · ');
      expect(said, hasLength(2));
      expect(said.first, allOf(contains('7,00'), contains('€')));
      expect(said.last, allOf(contains('3,00'), contains('₺')));
    });

    test('meters without a cost: words instead of an amount', () async {
      final k = await kpis(
        [trend('2026-11-02T00:00:00Z', 100, cost: 12, currency: 'TRY')],
        [
          site(60, cost: 12, meters: 3, without: 1),
          site(40, cost: null, meters: 1, without: 1),
        ],
      );
      expect(k.cost.label, 'Cost missing: 2 of 4 meters');
    });

    test('a period in which nothing ran has no cost and hides no currency',
        () async {
      final k = await kpis([
        trend('2026-11-01T00:00:00Z', 10, cost: 3, currency: 'TRY'),
        trend('2026-11-02T00:00:00Z', 0),
      ], [
        site(10, cost: 3)
      ]);
      expect(plain(k.cost.label), allOf(contains('3,00'), contains('₺')));
    });

    test('two currencies in one row: no amount', () async {
      const words = 'Several currencies';
      final rows = [
        trend('2026-11-01T00:00:00Z', 10, cost: 3, currency: 'TRY'),
        trend('2026-11-02T00:00:00Z', 10),
      ];
      expect((await kpis(rows, [site(20)])).cost.label, words);
      expect(PemCost.sum([(PemCost.mixedCurrency, null)]).label, words);
    });
  });

  group('days', () {
    test('imported days and days cut at local midnight are the same day',
        () async {
      final d = await PemDashboardService(
        backend: FakePemBackend(rollup: [
          trend('2026-11-02T00:00:00+00:00', 5),
          trend('2026-11-01T21:00:00+00:00', 7), // 2 November in Istanbul
        ]),
        clock: fixedNow,
      ).load(PemPeriod.last30Days);
      expect(d.series.single.period, DateTime.utc(2026, 11, 2));
      expect(d.series.single.value, 12);
    });

    test('a month stays its month', () {
      final p = ConsumptionTrendPoint.fromRow(trend('2026-11-01T00:00:00Z', 1));
      expect(p!.bucketStart, DateTime.utc(2026, 11));
    });
  });

  group('total of a site', () {
    Map<String, dynamic> meter(String id,
            {String utility = 'electricity', String? parent, bool main = false}) =>
        {
          'id': id,
          'site_id': 's1',
          'utility_type': utility,
          'parent_meter_id': parent,
          'is_site_main': main,
        };
    Map<String, dynamic> day(String meterId, num kwh,
            {String at = '2026-11-02T00:00:00Z',
            String utility = 'electricity',
            num? cost,
            String? currency = 'TRY',
            num? peak}) =>
        {
          'meter_id': meterId,
          'utility_type': utility,
          'bucket_start': at,
          'consumption_kwh': '$kwh',
          'cost': cost?.toString(),
          'cost_currency': cost == null ? null : currency,
          'peak_demand_kw': peak,
        };
    Future<PemSiteDetail> detail(List<Map<String, dynamic>> meters,
            List<Map<String, dynamic>> rows) =>
        PemSitesService(
          backend: FakePemBackend(meterRows: meters, daily: rows),
          clock: fixedNow,
        ).siteDetail('s1');

    test('the main meter alone when there is one', () async {
      final d = await detail([
        meter('main', main: true),
        meter('hall', parent: 'main'),
        meter('loose'),
      ], [
        day('main', 100, cost: 10, peak: 20),
        day('hall', 60, cost: 6, peak: 30),
        day('loose', 5, cost: 1),
      ]);
      expect(d.totalKwh, 100);
      expect(d.cost.totals, {'TRY': 10});
      expect(d.peakKw, 20);
      expect(d.meters, hasLength(3), reason: 'the list still names them all');
    });

    test('without a main meter: the meters without a parent', () async {
      final d = await detail(
          [meter('a'), meter('b', parent: ''), meter('c', parent: 'a')],
          [day('a', 10), day('b', 20), day('c', 9), day('closed', 7)]);
      expect(d.totalKwh, 30);
    });

    test('electricity is not added to water and gas; their cost is', () async {
      final d = await detail([
        meter('e', main: true),
        meter('w', utility: 'water'),
      ], [
        day('e', 100, cost: 10),
        day('w', 40, utility: 'water', cost: 4),
      ]);
      expect(d.totalKwh, 100);
      expect(d.cost.totals, {'TRY': 14});
    });

    test('a site with gas only still has its numbers', () async {
      final d = await detail(
          [meter('g', utility: 'gas')], [day('g', 8, utility: 'gas')]);
      expect(d.totalKwh, 8);
    });

    test('a counted meter without a cost is named', () async {
      final d = await detail([meter('a'), meter('b'), meter('idle')], [
        day('a', 10, cost: 3),
        day('b', 5),
        day('idle', 0),
      ]);
      expect(d.cost.label, 'Cost missing: 1 of 3 meters');
    });

    test('nothing measured is "—", not 0', () async {
      final d = await detail([meter('a')], const []);
      expect(d.totalKwh, isNull);
      expect(d.peakKw, isNull);
      expect(d.cost.label, '—');
    });

    test('the 30 days are calendar days of the tenant', () async {
      final d = await detail([
        meter('a'),
      ], [
        day('a', 1, at: '2026-10-08T21:00:00Z'), // 9 October: the day before
        day('a', 2, at: '2026-10-09T21:00:00Z'), // 10 October: the first
        day('a', 4, at: '2026-11-07T21:00:00Z'), // 8 November: today
        day('a', 8, at: '2026-11-09T00:00:00Z'), // tomorrow
      ]);
      expect(d.daily.map((x) => x.day),
          [DateTime.utc(2026, 10, 10), DateTime.utc(2026, 11, 8)]);
      expect(d.totalKwh, 6);
    });
  });
}
