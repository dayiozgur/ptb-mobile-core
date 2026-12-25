import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_pem/features/dashboard/pem_dashboard_screen.dart';
import 'package:protoolbag_pem/features/dashboard/pem_dashboard_service.dart';
import 'package:protoolbag_pem/features/shared/pem_models.dart';
import 'package:protoolbag_pem/features/shared/pem_widgets.dart';
import 'package:protoolbag_pem/features/sites/pem_site_detail_screen.dart';
import 'package:protoolbag_pem/features/sites/pem_sites_service.dart';

import 'helpers/fake_pem.dart';

/// The cockpit and the site page against the web of 2026-12-25 (wt/next-1225,
/// 737a13a8c): the figures are electricity, the peak is the highest single
/// meter and is called the demand of the site only when one main meter is the
/// whole total.
void main() {
  setUp(() => registerFakeLocalization());

  const single = 'Peak of the highest single meter';

  Map<String, dynamic> row(String day, String? utility, num amount,
          {num? cost, num? avg, Object? max = _absent}) =>
      {
        'bucket_start': '${day}T00:00:00+00:00',
        'utility_type': utility,
        'total_kwh': '$amount',
        'total_cost': cost?.toString(),
        'cost_currency': cost == null ? null : 'TRY',
        'avg_peak_kw': avg?.toString(),
        if (!identical(max, _absent)) 'max_peak_kw': max?.toString(),
        'reading_count': 24,
      };
  Map<String, dynamic> basis(int main, int top,
          {String utility = 'electricity', List<String> ids = const ['e']}) =>
      {
        'utility_type': utility,
        'main_sites': main > 0 ? 1 : 0,
        'main_meters': main,
        'top_sites': top > 0 ? 1 : 0,
        'top_meters': top,
        'meter_ids': ids,
      };

  Future<void> cockpit(WidgetTester tester, FakePemBackend be) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        home: PemDashboardScreen(
            service: PemDashboardService(backend: be, clock: fixedNow))));
    await tester.pumpAndSettle();
  }

  Future<void> siteDetailPage(WidgetTester tester, FakePemBackend be) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        home: PemSiteDetailScreen(
            site: const PemSite(id: 's1', name: 'Depo'),
            service: PemSitesService(backend: be, clock: fixedNow))));
    await tester.pumpAndSettle();
  }

  /// The value that stands in the tile with this label.
  String tile(WidgetTester tester, String label) => tester
      .widgetList<PemKpiTile>(find.byType(PemKpiTile))
      .singleWhere((t) => t.label == label)
      .value;

  group('cockpit', () {
    final mixed = [
      row('2026-11-01', 'electricity', 100, cost: 10, avg: 5),
      row('2026-11-01', 'water', 40, cost: 4),
      row('2026-11-02', 'natural_gas', 900, cost: 90),
      row('2026-11-02', '', 20, cost: 2, avg: 6), // no type = electricity
    ];

    testWidgets('total, cost and chart are electricity', (tester) async {
      await cockpit(tester, FakePemBackend(rollup: mixed));
      expect(tile(tester, 'Electricity · Total Consumption'), '120 kWh');
      expect(tile(tester, 'Electricity · Total cost'), contains('12,00'));
      final chart = tester.widget<PemBarChart>(find.byType(PemBarChart));
      expect(chart.values.map((v) => v.value), [100, 20]);
      expect(find.text('Consumption Trend · Electricity'), findsOneWidget);
    });

    testWidgets('gas and water stand beside it in their own unit, without a '
        'share of a sum that does not exist', (tester) async {
      await cockpit(tester, FakePemBackend(rollup: mixed));
      expect(find.text('120 kWh'), findsNWidgets(2)); // tile and line
      expect(find.text('40 m³'), findsOneWidget);
      expect(find.text('900 m³'), findsOneWidget);
      expect(find.textContaining('%'), findsNothing);
    });

    testWidgets('only water: no electricity figure, the water is still shown',
        (tester) async {
      await cockpit(
          tester,
          FakePemBackend(
              rollup: [row('2026-11-01', 'water', 40, cost: 4)],
              latest: '2026-11-01T00:00:00Z'));
      expect(tile(tester, 'Electricity · Total Consumption'), '—');
      expect(tile(tester, 'Electricity · Total cost'), '—');
      expect(find.text('40 m³'), findsOneWidget);
      expect(find.byType(PemBarChart), findsNothing);
    });

    test('the peak is the highest meter, not the highest average', () async {
      Future<double?> peak(List<Map<String, dynamic>> rows) async =>
          (await PemDashboardService(
                      backend: FakePemBackend(rollup: rows), clock: fixedNow)
                  .load(PemPeriod.last30Days))
              .kpis
              .peakDemandKw;
      expect(
          await peak([
            row('2026-11-01', 'electricity', 1, avg: 50, max: 61),
            row('2026-11-02', 'electricity', 1, avg: 20, max: 88.5),
            row('2026-11-02', 'water', 1, avg: 900, max: 900),
          ]),
          88.5);
      expect(
          await peak([row('2026-11-01', 'electricity', 1, avg: 50)]), 50,
          reason: 'a server without the column');
      expect(
          await peak([row('2026-11-01', 'electricity', 1, avg: 50, max: null)]),
          isNull,
          reason: 'the column is there and says: none measured');
    });

    for (final (rows, label, why) in [
      ([basis(1, 0)], 'Peak demand', 'one main meter'),
      ([basis(1, 0), basis(0, 3, utility: 'water')], 'Peak demand', 'water has '
          'nothing to say about it'),
      ([basis(2, 0)], single, 'two main meters'),
      ([basis(1, 1)], single, 'a site without a main meter beside it'),
      ([basis(0, 1)], single, 'no main meter'),
      ([basis(1, 0, utility: 'water')], single, 'no electricity meter'),
      (null, single, 'a server without the function'),
    ]) {
      testWidgets('the peak is called "$label": $why', (tester) async {
        final be = FakePemBackend(rollup: mixed, basis: rows);
        await cockpit(tester, be);
        expect(tile(tester, label), '6,0 kW');
        expect(be.last('fn_energy_site_total_basis')?.params,
            {'p_site_ids': null, 'p_organization_id': 'org-1'});
      });
    }
  });

  // Without the server's list the phone finds the total meters itself. A
  // meter without a type is electricity there too: as a group of its own it
  // would be "main" beside the real main meter and be counted twice.
  test('a sub-meter without a type hangs below the electricity main meter', () {
    final basis = SiteTotalBasis.ofMeters(const [
      PemMeter(id: 'e', utilityType: 'electricity', isSiteMain: true),
      PemMeter(id: 'a'),
      PemMeter(id: 'b', utilityType: ''),
      PemMeter(id: 'w', utilityType: 'water'),
    ]);
    expect({for (final b in basis) b.utilityType: b.meterIds.join(' ')},
        {'electricity': 'e', 'water': 'w'});
  });

  group('site page', () {
    Map<String, dynamic> meter(String id,
            {String utility = 'electricity',
            String? parent,
            bool main = false,
            String? unit}) =>
        {
          'id': id,
          'site_id': 's1',
          'utility_type': utility,
          'parent_meter_id': parent,
          'is_site_main': main,
          'unit': unit,
        };
    Map<String, dynamic> day(String meterId, num amount,
            {String utility = 'electricity', num? peak}) =>
        {
          'meter_id': meterId,
          'utility_type': utility,
          'bucket_start': '2026-11-02T00:00:00Z',
          'consumption_kwh': '$amount',
          'peak_demand_kw': peak,
        };

    testWidgets('one main meter: its peak is the demand of the site',
        (tester) async {
      await siteDetailPage(
          tester,
          FakePemBackend(
              meterRows: [meter('e', main: true), meter('w', utility: 'water')],
              daily: [day('e', 10, peak: 20), day('w', 3, utility: 'water')]));
      expect(tile(tester, 'Peak demand'), '20,0 kW');
    });

    testWidgets('two meters beside each other: the highest single one',
        (tester) async {
      await siteDetailPage(
          tester,
          FakePemBackend(
              meterRows: [meter('a'), meter('b')],
              daily: [day('a', 10, peak: 20), day('b', 10, peak: 30)]));
      expect(tile(tester, single), '30,0 kW');
    });

    testWidgets('a manager who may not read the meters gets the total of the '
        'server\'s list, not every meter', (tester) async {
      final be = FakePemBackend(
        daily: [day('e', 100, peak: 20), day('sub', 60, peak: 25)],
        basis: [basis(1, 0)],
      );
      await siteDetailPage(tester, be);
      expect(tile(tester, 'Electricity · Total Consumption'), '100 kWh');
      expect(tile(tester, 'Peak demand'), '20,0 kW');
      expect(be.last('fn_energy_site_total_basis')?.params['p_site_ids'],
          ['s1']);
    });

    testWidgets('the list of the server names no meter: no total',
        (tester) async {
      await siteDetailPage(
          tester, FakePemBackend(daily: [day('sub', 60)], basis: const []));
      expect(tile(tester, 'Electricity · Total Consumption'), '—');
    });

    testWidgets('neither the list nor the meters could be read: an error, not '
        'the sum of every meter', (tester) async {
      await siteDetailPage(
          tester,
          FakePemBackend(
            daily: [day('e', 100), day('sub', 60)],
            errors: {
              'fn_energy_site_total_basis': Exception('timeout'),
              'energy_meters': Exception('timeout'),
            },
          ));
      expect(find.text('Could not load site energy data'), findsOneWidget);
      expect(find.byType(PemKpiTile), findsNothing);
    });

    testWidgets('the list failed and no meter may be seen: an error as well',
        (tester) async {
      await siteDetailPage(
          tester,
          FakePemBackend(
            daily: [day('e', 100), day('sub', 60)],
            errors: {'fn_energy_site_total_basis': Exception('timeout')},
          ));
      expect(find.text('Could not load site energy data'), findsOneWidget);
      expect(find.byType(PemKpiTile), findsNothing);
    });

    testWidgets('a site with gas only: its own unit and name', (tester) async {
      await siteDetailPage(
          tester,
          FakePemBackend(
              meterRows: [meter('g', utility: 'natural_gas', main: true)],
              daily: [day('g', 8, utility: 'natural_gas', peak: 4)]));
      expect(tile(tester, single), '4,0 kW'); // demand is said of electricity
      expect(tile(tester, 'Natural gas · Total Consumption'), '8 m³');
      expect(tester.widget<PemBarChart>(find.byType(PemBarChart)).unit, 'm³');
    });

    testWidgets('the unit the meters carry wins over the usual one',
        (tester) async {
      await siteDetailPage(
          tester,
          FakePemBackend(
              meterRows: [meter('g', utility: 'natural_gas', unit: 'kWh')],
              daily: [day('g', 8, utility: 'natural_gas')]));
      expect(tile(tester, 'Natural gas · Total Consumption'), '8 kWh');
    });
  });

  group('the biggest consumers are called electricity only when they are', () {
    Future<void> open(
            WidgetTester tester, List<Map<String, dynamic>>? list) =>
        cockpit(
            tester,
            FakePemBackend(
              rollup: [row('2026-11-01', 'electricity', 10)],
              dimension: const {
                'site': [
                  {'label': 'Depo', 'total_kwh': '10'}
                ]
              },
              basis: list,
            ));

    testWidgets('a server that counts by the site total says so',
        (tester) async {
      await open(tester, [basis(1, 0)]);
      expect(find.text('Top Consumers · Electricity'), findsOneWidget);
    });

    testWidgets('a server that still adds every utility does not',
        (tester) async {
      await open(tester, null);
      expect(find.text('Top Consumers'), findsOneWidget);
      expect(find.text('Top Consumers · Electricity'), findsNothing);
    });
  });

  test('a weekday without a measured demand has none, not 0 kW', () {
    expect(
        LoadProfilePoint.fromRow({'dow': 1, 'avg_consumption_kwh': '3'})
            .maxPeakDemandKw,
        isNull);
  });
}

const Object _absent = Object();
