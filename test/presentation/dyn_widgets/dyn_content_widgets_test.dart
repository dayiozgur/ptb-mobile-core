import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

Widget _host(Widget child, {double textScale = 1}) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
        child: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    );

Widget _view(String type, Map<String, dynamic> config,
        {String? title, String? webPath}) =>
    _host(DashboardWidgetView(
      descriptor: DashboardWidgetDescriptor(
          id: 'w1', type: type, title: title, config: config),
      webPath: webPath,
    ));

void main() {
  final opened = <String>[];
  final openedWeb = <Uri>[];

  setUp(() {
    Intl.defaultLocale = null;
    DynI18n.override = null;
    opened.clear();
    openedWeb.clear();
    DynContentActions.openUrl = (u) async {
      opened.add(u);
      return true;
    };
    DynContentActions.openWeb = (u) async {
      openedWeb.add(u);
      return true;
    };
    InAppRoute.configure(webOrigin: 'https://app.example.test');
  });

  tearDown(InAppRoute.resetConfig);

  group('unknown type degrades to "view on web"', () {
    testWidgets('unknown type: card + button that opens the web app',
        (t) async {
      await t.pumpWidget(
          _view('totally_new_type', {}, title: 'Mystery', webPath: '/page/x'));
      expect(find.text('Mystery'), findsOneWidget);
      expect(find.text('This widget is not available in the app yet.'),
          findsOneWidget);
      expect(tester(t), isNull);
      await t.tap(find.byKey(const ValueKey('view-on-web')));
      expect(openedWeb.single.toString(), 'https://app.example.test/page/x');
    });

    testWidgets('known-but-web-only types (gallery, my_work) also degrade',
        (t) async {
      for (final type in ['gallery', 'my_work', 'report_embed']) {
        await t.pumpWidget(_view(type, {}, title: type));
        expect(find.byKey(const ValueKey('view-on-web')), findsOneWidget,
            reason: type);
      }
    });

    testWidgets('no web origin: explains only, no button, no error',
        (t) async {
      InAppRoute.resetConfig();
      await t.pumpWidget(_view('gallery', {}, title: 'G'));
      expect(find.text('This widget is not available in the app yet.'),
          findsOneWidget);
      expect(find.byKey(const ValueKey('view-on-web')), findsNothing);
      expect(tester(t), isNull);
    });

    testWidgets('semantics: one labelled container', (t) async {
      final h = t.ensureSemantics();
      await t.pumpWidget(_view('gallery', {}, title: 'Photos'));
      expect(
          find.bySemanticsLabel(RegExp('Photos. This widget is not available')),
          findsOneWidget);
      h.dispose();
    });
  });

  group('spacer', () {
    test('parses css lengths', () {
      expect(DynSpacerWidget.parseHeight('2rem'), 32);
      expect(DynSpacerWidget.parseHeight('1.5em'), 24);
      expect(DynSpacerWidget.parseHeight('40px'), 40);
      expect(DynSpacerWidget.parseHeight(10), 10);
      expect(DynSpacerWidget.parseHeight('9999px'), 400);
      expect(DynSpacerWidget.parseHeight('calc(1px)'), isNull);
    });

    testWidgets('renders the configured height, hidden from a11y', (t) async {
      await t.pumpWidget(_host(const DynSpacerWidget({'height': '3rem'})));
      expect(t.getSize(find.byType(DynSpacerWidget)).height, 48);
    });
  });

  group('button', () {
    testWidgets('https address opens in the browser', (t) async {
      await t.pumpWidget(_view(
          'button', {'clickRoute': 'https://example.com/a'},
          title: 'Go'));
      await t.tap(find.byType(AppButton));
      expect(opened, ['https://example.com/a']);
    });

    testWidgets('unsafe or empty target leaves it disabled', (t) async {
      for (final target in ['javascript:alert(1)', 'http://x.test', '', 'rel']) {
        await t.pumpWidget(
            _view('button', {'clickRoute': target}, title: 'Go'));
        await t.tap(find.byType(AppButton), warnIfMissed: false);
        expect(opened, isEmpty, reason: target);
      }
    });

    testWidgets('in-app path with no screen opens its web twin', (t) async {
      await t.pumpWidget(
          _view('button', {'clickRoute': '/no/such/screen'}, title: 'Go'));
      await t.tap(find.byType(AppButton));
      await t.pump();
      expect(openedWeb.single.path, '/no/such/screen');
    });

    testWidgets('keeps a tap target of 44 and scales with text', (t) async {
      await t.pumpWidget(_host(
          const DynButtonWidget({'clickRoute': '/x'}, label: 'Go'),
          textScale: 2));
      expect(t.getSize(find.byType(AppButton)).height, greaterThanOrEqualTo(44));
    });
  });

  group('image', () {
    testWidgets('only https is fetched; alt is the semantics label', (t) async {
      final h = t.ensureSemantics();
      await t.pumpWidget(_host(const DynImageWidget(
          {'src': 'http://insecure.test/a.png', 'alt': 'Logo'})));
      expect(find.byType(Image), findsNothing);
      expect(find.bySemanticsLabel('Logo'), findsOneWidget);
      h.dispose();
    });

    testWidgets('https src builds an Image', (t) async {
      await t.pumpWidget(_host(const DynImageWidget(
          {'src': 'https://example.com/a.png', 'alt': 'Logo'})));
      expect(find.byType(Image), findsOneWidget);
    });

    test('dynSafeHttps rejects look-alikes', () {
      expect(dynSafeHttps('https://example.com/x'), isNotNull);
      for (final bad in [
        'http://example.com',
        'javascript:alert(1)',
        'data:text/html,x',
        '//example.com',
        '/relative',
        'https://user:pw@example.com',
        'https:///nohost',
        '',
        null,
        5,
      ]) {
        expect(dynSafeHttps(bad), isNull, reason: '$bad');
      }
    });
  });

  group('markdown', () {
    testWidgets('headings, lists, bold and an https link', (t) async {
      await t.pumpWidget(_host(const DynMarkdownWidget({
        'content':
            '# Title\n\nSome **bold** and [site](https://example.com).\n\n- one\n- two\n1. first',
      })));
      expect(find.textContaining('Title'), findsOneWidget);
      expect(find.textContaining('Some bold and site.', findRichText: true),
          findsOneWidget);
      expect(find.text('one', findRichText: true), findsOneWidget);
      expect(find.text('1. '), findsOneWidget);
    });

    testWidgets('raw HTML and unsafe links are literal / dead text',
        (t) async {
      await t.pumpWidget(_host(const DynMarkdownWidget({
        'content': '<script>alert(1)</script> [bad](javascript:alert(1))',
      })));
      expect(
          find.textContaining('<script>alert(1)</script>',
              findRichText: true),
          findsOneWidget);
      expect(find.textContaining('bad', findRichText: true), findsOneWidget);
      expect(find.textContaining('javascript', findRichText: true),
          findsNothing);
    });

    testWidgets('empty content shows a hint; over the cap is cut + noted',
        (t) async {
      await t.pumpWidget(_host(const DynMarkdownWidget({})));
      expect(find.text('No text to show.'), findsOneWidget);
      await t.pumpWidget(_host(DynMarkdownWidget(
          {'content': 'a' * (kDynMarkdownMaxChars + 10)})));
      expect(find.textContaining('cut at'), findsOneWidget);
    });
  });

  group('notes', () {
    testWidgets('shows the text, or a read-only hint', (t) async {
      await t.pumpWidget(_host(const DynNotesWidget({'text': 'Buy milk'})));
      expect(find.text('Buy milk'), findsOneWidget);
      await t.pumpWidget(_host(const DynNotesWidget({'mode': 'text'})));
      expect(find.textContaining('written on the web'), findsOneWidget);
    });
  });

  group('greeting', () {
    DateTime at(int h) => DateTime(2026, 12, 4, h, 7);

    test('day parts', () {
      expect([5, 11, 12, 17, 18, 21, 22, 4].map(DynGreetingWidget.dayPart), [
        'morning', 'morning', 'afternoon', 'afternoon', 'evening', 'evening',
        'night', 'night'
      ]);
    });

    testWidgets('greets by first name with time and date', (t) async {
      final h = t.ensureSemantics();
      await t.pumpWidget(_host(
          DynGreetingWidget(const {}, name: 'Ada', now: () => at(9))));
      expect(find.text('Good morning, Ada'), findsOneWidget);
      expect(find.text('09:07'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Good morning, Ada, 09:07, ')),
          findsOneWidget);
      h.dispose();
    });

    testWidgets('showName:false drops the name', (t) async {
      await t.pumpWidget(_host(DynGreetingWidget(const {'showName': false},
          name: 'Ada', now: () => at(20))));
      expect(find.text('Good evening'), findsOneWidget);
    });
  });

  group('countdown', () {
    final now = DateTime(2026, 12, 4, 12);

    test('parts', () {
      final target =
          now.add(const Duration(days: 2, hours: 3, minutes: 4, seconds: 5));
      final p = DynCountdownWidget.parts(
          target.millisecondsSinceEpoch, now.millisecondsSinceEpoch);
      expect((p.days, p.hours, p.minutes, p.seconds, p.done), (2, 3, 4, 5, false));
      expect(
          DynCountdownWidget.parts(
                  now.millisecondsSinceEpoch, now.millisecondsSinceEpoch)
              .done,
          isTrue);
    });

    testWidgets('counts, then unmounts cleanly (timer cancelled)', (t) async {
      final target = now.add(const Duration(days: 1, hours: 2));
      await t.pumpWidget(_host(DynCountdownWidget(
          {'targetAt': target.toIso8601String(), 'label': 'Launch'},
          now: () => now)));
      expect(find.text('Launch'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
      expect(find.text('Days'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('past target shows the done text; no target shows a hint',
        (t) async {
      await t.pumpWidget(_host(DynCountdownWidget({
        'targetAt': now.subtract(const Duration(hours: 1)).toIso8601String(),
        'doneText': 'Launched',
      }, now: () => now)));
      expect(find.text('Launched'), findsOneWidget);
      await t.pumpWidget(_host(const DynCountdownWidget({})));
      expect(find.textContaining('target date'), findsOneWidget);
    });
  });

  group('link_list', () {
    test('parses title | https lines; skips the rest', () {
      final r = dynParseLinkLines(
          'Docs | https://docs.example.com\nhttps://bare.example.com\nbad | http://x.test\nxss | javascript:alert(1)\n');
      expect(r.links.map((l) => l.title), ['Docs', 'bare.example.com']);
      expect(r.skipped, 2);
    });

    test('caps at 30 links', () {
      final lines = [for (var i = 0; i < 40; i++) 'L$i | https://e.test/$i'];
      final r = dynParseLinkLines(lines.join('\n'));
      expect(r.links.length, 30);
      expect(r.skipped, 10);
    });

    testWidgets('tap opens the link; semantics say it opens the browser',
        (t) async {
      final h = t.ensureSemantics();
      await t.pumpWidget(_host(const DynLinkListWidget(
          {'links': 'Docs | https://docs.example.com'})));
      expect(find.bySemanticsLabel(RegExp('Docs, opens in the browser')),
          findsOneWidget);
      await t.tap(find.text('Docs'));
      expect(opened, ['https://docs.example.com']);
      h.dispose();
    });

    testWidgets('empty shows a hint; skipped shows a note', (t) async {
      await t.pumpWidget(_host(const DynLinkListWidget({})));
      expect(find.text('Add links in the widget settings.'), findsOneWidget);
      await t.pumpWidget(
          _host(const DynLinkListWidget({'links': 'x | http://insecure.test'})));
      expect(find.textContaining('1 entries were left out'), findsOneWidget);
    });
  });

  group('kpi_trend', () {
    testWidgets('value, unit, trend and a sparkline from "3,5,4,8"',
        (t) async {
      final h = t.ensureSemantics();
      await t.pumpWidget(_host(const DynKpiTrendWidget({
        'title': 'Revenue',
        'value': 1250,
        'unit': 'TL',
        'trendPct': 12.5,
        'series': '3,5,4,8',
      })));
      expect(find.text('1,250 TL'), findsOneWidget);
      expect(find.text('+12.50%'), findsOneWidget);
      expect(find.byType(DynSparkline), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('Revenue, 1,250 TL, up 12.50%')),
          findsOneWidget);
      h.dispose();
    });

    test('series accepts lists and drops non-numbers', () {
      expect(DynKpiTrendWidget.seriesOf([1, '2', 'x', null]), [1.0, 2.0]);
      expect(DynKpiTrendWidget.seriesOf(null), isEmpty);
    });

    testWidgets('no value shows a dash and no series draws nothing',
        (t) async {
      await t.pumpWidget(_host(const DynKpiTrendWidget({})));
      expect(find.text('—'), findsOneWidget);
      expect(find.byType(DynSparkline), findsNothing);
    });
  });

  group('sparkline', () {
    testWidgets('draws the last maxPoints of valueField with the last value',
        (t) async {
      await t.pumpWidget(_host(const DynSparklineWidget(
        [
          {'v': 1},
          {'v': 2},
          {'v': 3},
          {'v': 9}
        ],
        {'valueField': 'v', 'maxPoints': 3, 'unit': 'kWh'},
        hasSource: true,
        label: 'Load',
      )));
      expect(find.text('9 kWh'), findsOneWidget);
      expect(find.byType(DynSparkline), findsOneWidget);
    });

    testWidgets('no source / no numbers show hints', (t) async {
      await t.pumpWidget(
          _host(const DynSparklineWidget([], {}, hasSource: false)));
      expect(find.textContaining('Choose a data source'), findsOneWidget);
      await t.pumpWidget(_host(const DynSparklineWidget(
          [<String, dynamic>{'a': 'x'}], {}, hasSource: true)));
      expect(find.text('No data to show.'), findsOneWidget);
    });

    testWidgets('height follows the text scale', (t) async {
      await t.pumpWidget(_host(
          const DynSparkline([1, 2, 3], color: Colors.blue)));
      final base = t.getSize(find.byType(DynSparkline)).height;
      await t.pumpWidget(_host(
          const DynSparkline([1, 2, 3], color: Colors.blue),
          textScale: 2));
      expect(t.getSize(find.byType(DynSparkline)).height, greaterThan(base));
    });
  });

  group('routing', () {
    test('every new type is handled by the kit entry', () {
      for (final type in DynContentWidget.types.difference({'spacer'})) {
        expect(DynKitWidget.handles(type), isTrue, reason: type);
      }
    });

    testWidgets('dashboard view renders each new type without error',
        (t) async {
      final configs = <String, Map<String, dynamic>>{
        'spacer': {},
        'button': {'clickRoute': 'https://example.com'},
        'image': {},
        'markdown': {'content': 'hi'},
        'notes': {},
        'countdown': {},
        'link_list': {},
        'kpi_trend': {'value': 1},
        'sparkline': {},
      };
      for (final e in configs.entries) {
        await t.pumpWidget(_view(e.key, e.value, title: e.key));
        expect(tester(t), isNull, reason: e.key);
        expect(find.byKey(const ValueKey('view-on-web')), findsNothing,
            reason: e.key);
      }
    });
  });
}

Object? tester(WidgetTester t) => t.takeException();
