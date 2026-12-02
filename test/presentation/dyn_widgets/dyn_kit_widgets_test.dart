import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

/// 1x1 transparent PNG so map tests never touch the network.
class _BlankTiles extends TileProvider {
  static final _png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) =>
      MemoryImage(_png);
}

Widget _host(Widget child) => MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

Priority _prio(String id, String code, String name, String color, int level) =>
    Priority(
      id: id,
      code: code,
      name: name,
      color: color,
      level: level,
      explicitlyActive: true,
    );

Set<Color> _pinColors(WidgetTester t) => t
    .widgetList<Icon>(find.byIcon(Icons.location_on))
    .map((i) => i.color!)
    .toSet();

void main() {
  setUp(() {
    Intl.defaultLocale = null;
    DynI18n.override = null;
  });

  group('DynGaugeWidget', () {
    testWidgets('empty data shows the no-rows hint', (t) async {
      await t.pumpWidget(_host(const DynGaugeWidget([], {})));
      expect(find.text('No data to show.'), findsOneWidget);
    });

    testWidgets('value from rows, unit and thresholds', (t) async {
      await t.pumpWidget(_host(const DynGaugeWidget(
        [
          {'v': 30},
          {'v': 20}
        ],
        {'valueField': 'v', 'unit': 'kWh', 'warnAt': 40, 'dangerAt': 80},
        label: 'Enerji',
      )));
      expect(find.text('50 kWh'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Enerji — 50 kWh — Warning')),
          findsOneWidget);
    });

    testWidgets('target line "Hedef X · N reached" (web contract)', (t) async {
      await t.pumpWidget(_host(const DynGaugeWidget(
        [
          {'v': 50}
        ],
        {'valueField': 'v', 'target': 200, 'unit': '%'},
      )));
      expect(find.textContaining('Target 200 % · '), findsOneWidget);
      expect(find.textContaining('25'), findsWidgets);
    });

    testWidgets('no target line without target or with target 0', (t) async {
      await t.pumpWidget(_host(const DynGaugeWidget(
        [
          {'v': 5}
        ],
        {'valueField': 'v', 'target': 0},
      )));
      expect(find.textContaining('Target'), findsNothing);
    });

    testWidgets('fixed value without a source', (t) async {
      await t.pumpWidget(_host(const DynGaugeWidget(
        [],
        {'value': 70, 'min': 0, 'max': 100},
        hasSource: false,
      )));
      expect(find.text('70'), findsOneWidget);
    });

    test('bands and variants follow the direction', () {
      final bad = DynMeasure.bands(0, 100, 50, 80);
      expect(bad.map((b) => b.$2),
          [DynVariant.success, DynVariant.warning, DynVariant.danger]);
      final good = DynMeasure.bands(0, 100, 50, 20, highGood: true);
      expect(good.map((b) => b.$2),
          [DynVariant.danger, DynVariant.warning, DynVariant.success]);
      expect(DynMeasure.variant(90, 50, 80), DynVariant.danger);
      expect(DynMeasure.variant(10, 50, 20, highGood: true), DynVariant.danger);
      expect(DynMeasure.variant(null, 50, 80), DynVariant.primary);
      expect(DynMeasure.bands(0, 100, null, null), isEmpty);
    });

    test('measure aggregates', () {
      final rows = [
        {'v': 1},
        {'v': 3},
        {'v': 8}
      ];
      expect(DynMeasure.measure(rows, 'v', null), 12);
      expect(DynMeasure.measure(rows, 'v', 'last'), 8);
      expect(DynMeasure.measure(rows, 'v', 'max'), 8);
      expect(DynMeasure.measure(rows, 'v', 'min'), 1);
      expect(DynMeasure.measure(rows, 'v', 'avg'), 4);
      expect(DynMeasure.measure(const [], 'v', null), isNull);
    });
  });

  group('DynProgressWidget', () {
    testWidgets('empty data shows a hint, not an empty bar', (t) async {
      await t.pumpWidget(_host(const DynProgressWidget([], {})));
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.text('No data to show.'), findsOneWidget);
    });

    testWidgets('value against max with threshold colour', (t) async {
      await t.pumpWidget(_host(const DynProgressWidget(
        [
          {'v': 30}
        ],
        {'valueField': 'v', 'max': 120, 'unit': 'adet', 'dangerAt': 40},
      )));
      expect(find.text('30 of 120 adet'), findsOneWidget);
      final bar = t.widget<LinearProgressIndicator>(
          find.byType(LinearProgressIndicator));
      expect(bar.value, closeTo(0.25, 1e-9));
      expect((bar.valueColor as AlwaysStoppedAnimation<Color>).value,
          AppColors.error);
    });
  });

  group('DynTimelineWidget', () {
    final rows = [
      {'id': '1', 'subject': 'A', 'created_at': '2026-11-01T10:00:00Z', 'team': 'Ops'},
      {'id': '2', 'subject': 'B', 'created_at': '2026-11-03T10:00:00Z', 'team': 'Dev'},
      {'id': '3', 'subject': 'C', 'created_at': '2026-11-02T10:00:00Z', 'team': 'Ops'},
      {'id': '4', 'subject': 'D', 'created_at': '2026-11-04T10:00:00Z', 'team': null},
    ];

    testWidgets('empty configured / unconfigured hints', (t) async {
      await t.pumpWidget(_host(const DynTimelineWidget([], {})));
      expect(find.text('No entries yet.'), findsOneWidget);
      await t.pumpWidget(
          _host(const DynTimelineWidget([], {}, configured: false)));
      expect(find.textContaining('data source'), findsOneWidget);
    });

    testWidgets('flat list, newest first', (t) async {
      await t.pumpWidget(_host(DynTimelineWidget(rows, const {})));
      final order = ['D', 'B', 'C', 'A'];
      final ys = [for (final s in order) t.getTopLeft(find.text(s)).dy];
      expect(ys, [...ys]..sort());
    });

    testWidgets('groupField: a titled section per value, no-value last',
        (t) async {
      await t.pumpWidget(_host(DynTimelineWidget(
          rows, const {'groupField': 'team', 'newestFirst': false})));
      final ops = t.getTopLeft(find.text('Ops')).dy;
      final dev = t.getTopLeft(find.text('Dev')).dy;
      final none = t.getTopLeft(find.text('No value')).dy;
      expect(ops < dev && dev < none, isTrue);
      expect(find.text('2 entries'), findsOneWidget);
      expect(find.text('1 entries'), findsNWidgets(2));
      expect(find.bySemanticsLabel('Ops, 2 entries'), findsOneWidget);
    });

    testWidgets('maxItems truncates and says so', (t) async {
      await t.pumpWidget(
          _host(DynTimelineWidget(rows, const {'maxItems': 2})));
      expect(find.text('A'), findsNothing);
      expect(find.textContaining('first 2 of 4'), findsOneWidget);
    });

    test('status and description share a line', () {
      final e = DynTimelineWidget.entriesOf([
        {'subject': 'X', 'st': 'open', 'ds': 'note'}
      ], {'statusField': 'st', 'descriptionField': 'ds'});
      expect(e.single.description, 'open · note');
    });
  });

  group('DynCalendarWidget', () {
    final today = DateTime(2026, 12, 2);

    testWidgets('not configured without a start field', (t) async {
      await t.pumpWidget(_host(const DynCalendarWidget([], {})));
      expect(find.textContaining('start date'), findsOneWidget);
    });

    testWidgets('empty data: grid with an empty-day line', (t) async {
      await t.pumpWidget(_host(DynCalendarWidget(
          const [], const {'startField': 'd'}, today: today)));
      expect(find.text('No events in this period.'), findsOneWidget);
    });

    testWidgets('selected day lists its events; day tap switches', (t) async {
      await t.pumpWidget(_host(DynCalendarWidget(
        const [
          {'id': '1', 'subject': 'Toplantı', 'd': '2026-12-02', 'st': 'open'},
          {'id': '2', 'subject': 'Bakım', 'd': '2026-12-05', 'st': 'done'},
          {'id': '3', 'subject': 'Bozuk', 'd': 'yok'},
        ],
        const {'startField': 'd', 'colorField': 'st'},
        today: today,
      )));
      expect(find.text('Toplantı'), findsOneWidget);
      expect(find.text('Bakım'), findsNothing);
      // The colour value is written out next to the colour.
      expect(find.text('open'), findsOneWidget);
      expect(find.textContaining('1 records have no start date'), findsOneWidget);
      final h = t.ensureSemantics();
      await t.tap(find.bySemanticsLabel(RegExp(r'December 5, 2026, 1')));
      await t.pump();
      expect(find.text('Bakım'), findsOneWidget);
      h.dispose();
    });

    testWidgets('month navigation and agenda view', (t) async {
      await t.pumpWidget(_host(DynCalendarWidget(
        const [
          {'subject': 'Ocak işi', 'd': '2027-01-10'},
        ],
        const {'startField': 'd', 'defaultView': 'agenda'},
        today: today,
      )));
      expect(find.text('Ocak işi'), findsNothing);
      await t.tap(find.byIcon(Icons.chevron_right));
      await t.pump();
      expect(find.text('Ocak işi'), findsOneWidget);
    });

    test('events: timed default duration, all-day end inclusive', () {
      final r = DynCalendarWidget.eventsOf([
        {'t': '2026-12-02T10:00', 'subject': 'a'},
        {'t': '2026-12-02', 'e': '2026-12-04', 'subject': 'b'},
      ], {'startField': 't', 'endField': 'e', 'defaultDurationMinutes': 30});
      expect(r.events[0].end, DateTime(2026, 12, 2, 10, 30));
      expect(r.events[1].allDay, isTrue);
      expect(r.events[1].lastDay, DateTime(2026, 12, 4));
      expect(r.events[1].occursOn(DateTime(2026, 12, 3)), isTrue);
    });
  });

  group('map tiles', () {
    test('platform setting accepted only as https {z}/{x}/{y} + text', () {
      final ok = parseMapTileSource({
        'url': 'https://tiles.example.com/{z}/{x}/{y}.png',
        'attribution': '© <a href="https://example.com">Example</a> <b>maps</b>',
      });
      expect(ok!.url, 'https://tiles.example.com/{z}/{x}/{y}.png');
      expect(ok.attribution, '© Example maps');
      for (final bad in <Object?>[
        null,
        'x',
        {'url': 'http://t.example.com/{z}/{x}/{y}.png', 'attribution': 'a'},
        {'url': 'https://t.example.com/tiles.png', 'attribution': 'a'},
        {'url': 'https://t.example.com/{z}/{x}/{y}.png', 'attribution': ''},
        {'url': 'https://t.example.com/{z}/{x}/{y}.png'},
        {'url': 'https://t.example.com/{z}/{x}/{y}.png"', 'attribution': 'a'},
      ]) {
        expect(parseMapTileSource(bad), isNull, reason: '$bad');
      }
    });

    test('invalid dark url is dropped, valid one kept', () {
      final s = parseMapTileSource({
        'url': 'https://t.example.com/{z}/{x}/{y}.png',
        'darkUrl': 'http://bad/{z}/{x}/{y}.png',
        'attribution': 'a',
      })!;
      expect(s.darkUrl, '');
      expect(s.urlFor(dark: true), s.url);
    });

    test('service without a client falls back to OSM', () async {
      final s = await MapTileSettingsService(null).source();
      expect(s.url, MapTileSource.openStreetMap.url);
      expect(s.attribution, contains('OpenStreetMap'));
    });
  });

  group('DynGeoMapWidget', () {
    const cfg = {
      'latField': 'lat',
      'lngField': 'lng',
      'labelField': 'name',
      'statusField': 'pr',
      'cluster': false,
    };
    final rows = [
      {'id': 'a', 'name': 'Mağaza A', 'lat': 41.0, 'lng': 29.0, 'pr': 'p-1'},
      {'id': 'b', 'name': 'Mağaza B', 'lat': 41.1, 'lng': 29.1, 'pr': 'LOW'},
      {'id': 'c', 'name': 'Konumsuz', 'lat': null, 'lng': null, 'pr': 'p-1'},
    ];
    final priorities = [
      _prio('p-1', 'critical', 'Kritik', '#112233', 1),
      _prio('p-4', 'low', 'Düşük', '#445566', 4),
    ];

    testWidgets('not configured / no positions', (t) async {
      await t.pumpWidget(_host(const DynGeoMapWidget([], {})));
      expect(find.textContaining('fields that hold the position'), findsOneWidget);
      await t.pumpWidget(_host(const DynGeoMapWidget([], cfg)));
      expect(find.text('No record has a position yet.'), findsOneWidget);
    });

    testWidgets('priority colours by id or code, from the row', (t) async {
      await t.pumpWidget(_host(DynGeoMapWidget(
        rows,
        const {...cfg, 'colorFrom': 'priority'},
        priorities: priorities,
        tileProvider: _BlankTiles(),
      )));
      await t.pump();
      expect(_pinColors(t),
          {const Color(0xFF112233), const Color(0xFF445566)});
      // Name falls back to the priority row; legend writes it out.
      expect(find.text('Kritik'), findsOneWidget);
      expect(find.text('Düşük'), findsOneWidget);
      expect(find.textContaining('1 records have no position'), findsOneWidget);
    });

    testWidgets('priority label key wins when a translation exists', (t) async {
      DynI18n.override =
          (k, p) => k == 'alarm.priority.critical' ? 'Çok acil' : k;
      await t.pumpWidget(_host(DynGeoMapWidget(
        rows,
        const {...cfg, 'colorFrom': 'priority'},
        priorities: priorities,
        tileProvider: _BlankTiles(),
      )));
      expect(find.text('Çok acil'), findsOneWidget);
    });

    testWidgets('unknown priority value stays on the palette, no crash',
        (t) async {
      await t.pumpWidget(_host(DynGeoMapWidget(
        rows,
        const {...cfg, 'colorFrom': 'priority'},
        priorities: const [],
        tileProvider: _BlankTiles(),
      )));
      await t.pump();
      expect(_pinColors(t).length, 2);
      await t.pump();
      expect(_pinColors(t), isNot(contains(const Color(0xFF112233))));
    });

    testWidgets('statusColors variants win over the palette', (t) async {
      await t.pumpWidget(_host(DynGeoMapWidget(
        rows,
        const {
          ...cfg,
          'statusColors': {'p-1': 'danger', 'LOW': 'success'}
        },
        tileProvider: _BlankTiles(),
      )));
      await t.pump();
      expect(_pinColors(t), {AppColors.error, AppColors.success});
    });

    testWidgets('tile fallback: built-in OSM and its attribution', (t) async {
      await t.pumpWidget(_host(DynGeoMapWidget(rows, cfg,
          tileProvider: _BlankTiles())));
      final layer = t.widget<TileLayer>(find.byType(TileLayer));
      expect(layer.urlTemplate, MapTileSource.openStreetMap.url);
      expect(find.textContaining('OpenStreetMap'), findsOneWidget);
    });

    testWidgets('platform tile source is used with its attribution',
        (t) async {
      await t.pumpWidget(_host(DynGeoMapWidget(
        rows,
        cfg,
        tileSource: const MapTileSource(
            url: 'https://t.example.com/{z}/{x}/{y}.png',
            attribution: 'Example maps'),
        tileProvider: _BlankTiles(),
      )));
      expect(t.widget<TileLayer>(find.byType(TileLayer)).urlTemplate,
          'https://t.example.com/{z}/{x}/{y}.png');
      expect(find.text('Example maps'), findsOneWidget);
    });

    testWidgets('tapping a marker shows popup fields and opens the record',
        (t) async {
      Map<String, dynamic>? opened;
      await t.pumpWidget(_host(DynGeoMapWidget(
        rows,
        const {
          ...cfg,
          'popupFields': ['name']
        },
        tileProvider: _BlankTiles(),
        onOpenRecord: (r) => opened = r,
      )));
      await t.pump();
      await t.tap(find.byIcon(Icons.location_on).first);
      await t.pump();
      expect(find.text('Open record'), findsOneWidget);
      await t.tap(find.text('Open record'));
      expect(opened, isNotNull);
    });

    testWidgets('clustering enabled renders without error', (t) async {
      await t.pumpWidget(_host(DynGeoMapWidget(
        rows,
        const {
          'latField': 'lat',
          'lngField': 'lng',
          'cluster': true,
        },
        tileProvider: _BlankTiles(),
      )));
      await t.pump();
      expect(t.takeException(), isNull);
      expect(find.byType(FlutterMap), findsOneWidget);
    });

    test('location mode reads {lat,lng} and "lat, lng" text', () {
      final r = DynGeoMapWidget.markersOf([
        {'loc': {'latitude': 40.5, 'longitude': 30.5}},
        {'loc': '41.2, 29.9'},
        {'loc': 'nope'},
      ], {'positionMode': 'location', 'locationField': 'loc'});
      expect(r.markers.length, 2);
      expect(r.skipped, 1);
      expect(r.markers[1].point, const LatLng(41.2, 29.9));
    });

    test('priority lookup is by id, then case-insensitive code', () {
      expect(dynPriorityForValue(priorities, 'p-4')?.code, 'low');
      expect(dynPriorityForValue(priorities, 'CRITICAL')?.id, 'p-1');
      expect(dynPriorityForValue(priorities, 'zzz'), isNull);
      expect(dynPriorityForValue(priorities, ' '), isNull);
    });
  });

  group('DynKitWidget', () {
    testWidgets('dispatches every kit type', (t) async {
      for (final type in DynKitWidget.types) {
        await t.pumpWidget(_host(DynKitWidget.build(
          type: type,
          rows: const [],
          config: const {},
          hasSource: true,
        )));
        expect(t.takeException(), isNull, reason: type);
      }
      expect(DynKitWidget.handles('calendar'), isTrue);
      expect(DynKitWidget.handles('heading'), isFalse);
    });
  });
}
