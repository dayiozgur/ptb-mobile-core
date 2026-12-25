import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

class _MockPlans extends Mock implements FixflowMaintenancePlanService {}

class _MockKb extends Mock implements FixflowKbService {}

class _MockStatus extends Mock implements FixflowStatusService {}

/// Maintenance plans and the knowledge base on the phone (to read).
void main() {
  late _MockPlans plans;
  late _MockKb kb;
  late _MockStatus status;
  final readAt = DateTime.utc(2026, 12, 24, 7);
  DateTime clock() => DateTime.utc(2026, 12, 25, 7);

  FixflowMaintenancePlan plan([Map<String, dynamic> more = const {}]) =>
      FixflowMaintenancePlan({
        'id': 'p1',
        'name': '[AI-TEST] cold rooms',
        'freq': 'week',
        'interval_count': 2,
        'by_weekday': [1, 4],
        'start_date': '2026-01-15',
        'start_time': '09:00:00',
        'priority': 'HIGH',
        'paused': false,
        '_target': 'Compressor 3',
        '_site': 'Store 12',
        '_assignee': 'Ayse',
        '_next': ['2026-12-28', '2026-12-31'],
        ...more,
      });

  setUp(() async {
    await sl.reset();
    AppClock.setZone('Europe/Istanbul');
    plans = _MockPlans();
    kb = _MockKb();
    status = _MockStatus();
    FixflowServices.override(maintenancePlans: plans, kb: kb, status: status);
    when(() => status.catalog(any()))
        .thenAnswer((_) async => FixflowStatusCatalog(const [
              FixflowStatus(code: 'scheduled', name: 'Planned'),
            ]));
    when(() => kb.categories()).thenAnswer((_) async => const []);
  });

  tearDown(() async {
    FixflowServices.reset();
    AppClock.setZone(null);
    await sl.reset();
  });

  Future<void> show(WidgetTester tester, Widget page) async {
    await tester.pumpWidget(MaterialApp(theme: AppTheme.light, home: page));
    await tester.pumpAndSettle();
  }

  group('the rule in words', () {
    for (final (more, words) in [
      (const {'freq': 'day', 'interval_count': 3}, 'Every 3 day(s)'),
      (const <String, dynamic>{}, 'Every 2 week(s): Mon, Thu'),
      (
        const {'freq': 'month', 'interval_count': 1},
        'Every 1 month(s) on day 15'
      ),
      (
        const {'freq': 'month', 'by_monthday': 31},
        'Every 2 month(s) on day 31 (month end)'
      ),
    ]) {
      test(words, () => expect(fixflowPlanRule(plan(more)), words));
    }
  });

  group('maintenance plans', () {
    void answer(List<FixflowMaintenancePlan> list, {DateTime? savedAt}) =>
        when(() => plans.list())
            .thenAnswer((_) async => (plans: list, savedAt: savedAt));

    testWidgets('what, where, how often, when next, who', (tester) async {
      answer([plan()]);
      await show(tester, const FixflowMaintenancePlansScreen());
      for (final text in [
        '[AI-TEST] cold rooms',
        'Active',
        'Compressor 3',
        'Every 2 week(s): Mon, Thu',
        'Mon, 28 Dec 2026',
        'Ayse',
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
    });

    testWidgets('dates that could not be read are said', (tester) async {
      answer([
        plan(const {'_next': null})
      ]);
      await show(tester, const FixflowMaintenancePlansScreen());
      expect(find.text('The dates could not be calculated.'), findsOneWidget);
    });

    testWidgets('search, also by place; nothing found is not "no plans"',
        (tester) async {
      answer([plan(), plan(const {'id': 'p2', 'name': 'B', '_site': 'X'})]);
      await show(tester, const FixflowMaintenancePlansScreen());
      final field = find.byKey(const Key('fixflow_plans_search'));
      await tester.enterText(field, 'store 12');
      await tester.pump();
      expect(find.byKey(const ValueKey('fixflow_plan_row_p1')), findsOneWidget);
      expect(find.byKey(const ValueKey('fixflow_plan_row_p2')), findsNothing);
      await tester.enterText(field, 'zzz');
      await tester.pump();
      expect(find.text('No plan matches your search'), findsOneWidget);
      verify(() => plans.list()).called(1);
    });

    testWidgets('without a connection: how old the answer is', (tester) async {
      answer([plan()], savedAt: readAt);
      await show(tester, FixflowMaintenancePlansScreen(clock: clock));
      expect(find.textContaining('1 days ago (24.12.2026 10:00)'),
          findsOneWidget);
    });

    testWidgets('one plan: next dates and its jobs', (tester) async {
      answer([plan()]);
      when(() => plans.read('p1')).thenAnswer((_) async => (
            plan: plan(const {'end_date': '2027-06-30'}),
            jobs: <FixflowPlanJob>[
              (
                id: 'm1',
                code: 'MNT-1',
                name: '[AI-TEST] job',
                status: 'scheduled',
                on: DateTime(2026, 12, 14),
              ),
            ],
            savedAt: null,
          ));
      await show(tester, const FixflowMaintenancePlansScreen());
      await tester.tap(find.byKey(const ValueKey('fixflow_plan_row_p1')));
      await tester.pumpAndSettle();
      expect(find.text('Mon, 28 Dec 2026'), findsOneWidget);
      expect(find.text('Thu, 31 Dec 2026'), findsOneWidget);
      expect(find.text('30.06.2027'), findsOneWidget);
      expect(find.text('Store 12'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('[AI-TEST] job'), 200,
          scrollable: find.byType(Scrollable).last);
      expect(find.text('MNT-1 · 14.12.2026 · Planned'), findsOneWidget);
    });

    testWidgets('a paused plan with an error says both', (tester) async {
      when(() => plans.read('p1')).thenAnswer((_) async => (
            plan: plan(const {
              'paused': true,
              'last_error': 'SQLSTATE 23503',
              '_next': null,
            }),
            jobs: null,
            savedAt: null,
          ));
      await show(tester, const FixflowMaintenancePlanScreen(planId: 'p1'));
      expect(find.text('Error'), findsOneWidget);
      expect(find.text('The last run failed'), findsOneWidget);
      expect(find.textContaining('SQLSTATE'), findsNothing);
      await tester.scrollUntilVisible(
          find.text('This could not be read.'), 200);
      expect(find.text('The plan is paused; it opens no jobs.'),
          findsOneWidget);
      expect(find.text('No job has been opened by this plan'), findsNothing);
    });

    testWidgets('one that is not there', (tester) async {
      when(() => plans.read('p1')).thenAnswer((_) async => null);
      await show(tester, const FixflowMaintenancePlanScreen(planId: 'p1'));
      expect(find.text('This plan is not there, or you may not see it.'),
          findsOneWidget);
    });
  });

  group('knowledge base', () {
    KbArticle article(String id, {String body = '', String state = 'published',
            String seenBy = 'internal'}) =>
        KbArticle(
          id: id,
          title: '[AI-TEST] article $id',
          status: state,
          visibility: seenBy,
          category: 'Cooling',
          excerpt: 'Hold the button',
          body: body,
          updatedAt: DateTime.utc(2026, 12, 1, 22),
          tags: const ['wifi'],
          helpfulYes: 2,
          helpfulNo: 1,
        );

    void found(List<KbArticle> list, {DateTime? savedAt}) => when(() => kb.search(
            query: any(named: 'query'), category: any(named: 'category')))
        .thenAnswer((_) async => (articles: list, savedAt: savedAt));

    testWidgets('asks once the person stops typing', (tester) async {
      found([article('a1')]);
      await show(tester, const FixflowKbScreen());
      expect(find.text('Cooling · 02.12.2026'), findsOneWidget);
      final field = find.byKey(const Key('fixflow_kb_search'));
      for (final t in ['d', 'de', 'def']) {
        await tester.enterText(field, t);
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle(const Duration(milliseconds: 400));
      final words = verify(() => kb.search(
          query: captureAny(named: 'query'),
          category: any(named: 'category'))).captured;
      expect(words, ['', 'def']);
    });

    testWidgets('a category narrows the search and can be taken back',
        (tester) async {
      when(() => kb.categories()).thenAnswer((_) async => ['Cooling', 'IT']);
      found([]);
      await show(tester, const FixflowKbScreen());
      expect(find.text('No articles yet.'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilterChip, 'IT'));
      await tester.pumpAndSettle();
      verify(() => kb.search(query: '', category: 'IT')).called(1);
      expect(find.text('No article matches this search.'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilterChip, 'IT'));
      await tester.pumpAndSettle();
      verify(() => kb.search(query: '', category: null)).called(2);
    });

    testWidgets('what the customer sees and what is a draft is marked',
        (tester) async {
      found([
        article('a1', seenBy: 'customer'),
        article('a2', state: 'draft'),
        article('a3', state: 'archived'),
      ]);
      await show(tester, const FixflowKbScreen());
      expect(find.text('Customers can see it'), findsOneWidget);
      expect(find.text('Draft'), findsOneWidget);
      expect(find.text('Archived'), findsOneWidget);
    });

    group('an article', () {
      const apps = MethodChannel('plugins.flutter.io/url_launcher');
      late List<String> opened;
      setUp(() {
        opened = [];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(apps, (call) async {
          if (call.method == 'launch') {
            opened.add((call.arguments as Map)['url'] as String);
          }
          return true;
        });
      });

      testWidgets('is read, with its age when it is an old answer',
          (tester) async {
        found([article('a1')]);
        when(() => kb.read('a1')).thenAnswer((_) async => (
              article: article('a1', body: '<h2>First</h2><p>Hold it.</p>'),
              savedAt: readAt,
            ));
        await show(tester, FixflowKbScreen(clock: clock));
        await tester.tap(find.byKey(const ValueKey('fixflow_kb_row_a1')));
        await tester.pumpAndSettle();
        expect(find.textContaining('First', findRichText: true), findsWidgets);
        expect(
            find.textContaining('Hold it.', findRichText: true), findsWidgets);
        expect(
            find.text('Cooling · Updated 02.12.2026 01:00 · Helpful 67%'),
            findsOneWidget);
        expect(find.byType(SavedAnswerBanner), findsOneWidget);
      });

      Future<void> tapLink(WidgetTester tester, String href) async {
        when(() => kb.read('a1')).thenAnswer((_) async => (
              article: article('a1', body: '<a href="$href">here</a>'),
              savedAt: null,
            ));
        await show(tester, const FixflowKbArticleScreen(articleId: 'a1'));
        await tester.tapOnText(find.textRange.ofSubstring('here'));
        await tester.pumpAndSettle();
      }

      testWidgets('its links open outside the app', (tester) async {
        await tapLink(tester, 'https://example.com/a');
        expect(opened, ['https://example.com/a']);
      });

      testWidgets('but not every address', (tester) async {
        await tapLink(tester, 'intent://x#Intent;end');
        expect(opened, isEmpty);
      });

      testWidgets('that is not there', (tester) async {
        when(() => kb.read('a1')).thenAnswer((_) async => null);
        await show(tester, const FixflowKbArticleScreen(articleId: 'a1'));
        expect(find.text('Article not found, or you may not see it.'),
            findsOneWidget);
      });
    });

    testWidgets('no connection and nothing kept', (tester) async {
      when(() => kb.search(
              query: any(named: 'query'), category: any(named: 'category')))
          .thenThrow(const SocketException('x'));
      await show(tester, const FixflowKbScreen());
      expect(find.textContaining('Check your connection'), findsOneWidget);
      expect(find.text('No articles yet.'), findsNothing);
    });
  });

  test('the addresses of the web open these pages', () {
    Widget? at(String path) =>
        fixflowResolve(MenuItem(itemKey: '', title: '', path: path));
    expect(at('/fixflow/maintenance/plans'), isA<FixflowMaintenancePlansScreen>());
    expect((at('/fixflow/maintenance/plans/P-1') as FixflowMaintenancePlanScreen).planId, 'P-1');
    expect(at('/fixflow/maintenance/plans/new'), isNull);
    expect((at('/fixflow/maintenance/M-1') as FixflowJobScreen).id, 'M-1');
    expect(at('/fixflow/maintenance/create'), isNull);
    expect(at('/fixflow/kb'), isA<FixflowKbScreen>());
    expect((at('/fixflow/kb/A-1') as FixflowKbArticleScreen).articleId, 'A-1');
    expect(at('/fixflow/kb/new'), isNull);
  });

  for (final (width, scale) in [(390.0, 1.0), (320.0, 2.0)]) {
    testWidgets('$width wide, text x$scale: nothing cut, buttons large enough '
        'and named', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 2400);
      addTearDown(tester.view.reset);
      final semantics = tester.ensureSemantics();
      when(() => plans.list())
          .thenAnswer((_) async => (plans: [plan()], savedAt: readAt));
      when(() => plans.read('p1')).thenAnswer((_) async => (
            plan: plan(),
            jobs: <FixflowPlanJob>[
              (id: 'm', code: 'M', name: 'x', status: 'scheduled', on: null),
            ],
            savedAt: null,
          ));
      when(() => kb.categories()).thenAnswer((_) async => ['Cooling', 'IT']);
      final a = KbArticle.fromRow(const {
        'id': 'a1',
        'title': '[AI-TEST] a long title of an article about cold rooms',
        'status': 'draft',
        'visibility': 'customer',
        'category': 'Cooling',
        'body': '<p>Text</p>',
        'updated_at': '2026-12-01T10:00:00Z',
      })!;
      when(() => kb.search(
              query: any(named: 'query'), category: any(named: 'category')))
          .thenAnswer((_) async => (articles: [a], savedAt: null));
      when(() => kb.read('a1'))
          .thenAnswer((_) async => (article: a, savedAt: null));
      for (final page in [
        FixflowMaintenancePlansScreen(clock: clock),
        FixflowMaintenancePlanScreen(planId: 'p1', clock: clock),
        FixflowKbScreen(clock: clock),
        FixflowKbArticleScreen(articleId: 'a1', clock: clock),
      ]) {
        await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
          key: UniqueKey(),
          home: MediaQuery.withClampedTextScaling(
              minScaleFactor: scale, maxScaleFactor: scale, child: page),
        ));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$page');
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      }
      semantics.dispose();
    });
  }
}
