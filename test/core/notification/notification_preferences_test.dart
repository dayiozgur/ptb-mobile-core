import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../helpers/supabase_fakes.dart';

/// Per-user notification preferences against the contract in the web repo
/// (`docs/product/NOTIFICATION-PREFERENCES-DESIGN.md` §7).
void main() {
  late SupabaseHarness h;
  late NotificationPreferencesService svc;

  const catalog = [
    {
      'code': 'approvals',
      'sort_order': 20,
      'locked': true,
      'channels': ['in_app', 'email', 'push'],
    },
    {
      'code': 'assignments',
      'sort_order': 30,
      'locked': false,
      'channels': ['in_app', 'email', 'push'],
    },
    {
      'code': 'mentions_comments',
      'sort_order': 40,
      'locked': false,
      'channels': ['in_app', 'push'],
    },
  ];

  setUp(() {
    h = SupabaseHarness();
    svc = NotificationPreferencesService(supabase: h.client);
  });

  group('load', () {
    test('catalog in sort order; missing row = on; stored opt-out = off',
        () async {
      h.stubFrom('notification_categories',
          result: List<Map<String, dynamic>>.of(catalog.reversed));
      h.stubFrom('notification_preferences', result: [
        {'category': 'assignments', 'channel': 'email', 'enabled': false},
      ]);

      final r = await svc.load();
      expect(r.availability, NotificationPrefsAvailability.available);
      final m = r.matrix;
      expect(m.categories.map((c) => c.code),
          ['approvals', 'assignments', 'mentions_comments']);
      expect(m.effective('assignments', NotificationPrefChannel.inApp), isTrue);
      expect(
          m.effective('assignments', NotificationPrefChannel.email), isFalse);
      expect(m.isOffered('mentions_comments', NotificationPrefChannel.email),
          isFalse);
      expect(m.effective('mentions_comments', NotificationPrefChannel.email),
          isFalse);
    });

    for (final code in ['PGRST205', '42P01']) {
      test('$code (tables not applied yet) → notDeployed, no error', () async {
        h.stubFrom('notification_categories',
            error: PostgrestException(message: 'missing', code: code));
        final r = await svc.load();
        expect(r.availability, NotificationPrefsAvailability.notDeployed);
        expect(r.matrix.categories, isEmpty);
      });
    }

    test('another failure is "failed", not "all on"', () async {
      h.stubFrom('notification_categories', error: Exception('network'));
      expect((await svc.load()).availability,
          NotificationPrefsAvailability.failed);
    });
  });

  group('matrix rules', () {
    final m = NotificationPreferenceMatrix(
      categories:
          catalog.map((c) => NotificationPrefCategory.fromJson(c)).toList(),
      stored: const {
        'approvals': {NotificationPrefChannel.email: false}, // ignored: locked
        'assignments': {NotificationPrefChannel.inApp: false},
      },
    );

    test('locked rows are on and read-only', () {
      expect(m.effective('approvals', NotificationPrefChannel.email), isTrue);
      expect(m.isEditable('approvals', NotificationPrefChannel.email), isFalse);
    });

    test('push is off and disabled while in-app is off', () {
      expect(m.effective('assignments', NotificationPrefChannel.push), isFalse);
      expect(
          m.isEditable('assignments', NotificationPrefChannel.push), isFalse);
      expect(
          m.isEditable('assignments', NotificationPrefChannel.email), isTrue);
      expect(m.isEditable('mentions_comments', NotificationPrefChannel.push),
          isTrue);
    });
  });

  group('save', () {
    test('upserts category / channel / enabled only, on the composite key',
        () async {
      h.stubFrom('notification_preferences', result: null);
      expect(
          await svc.save('assignments', NotificationPrefChannel.email, false),
          WriteOutcome.ok);
      final upsert = h.queryByTable['notification_preferences']!.calls
          .firstWhere((c) => c.memberName == #upsert);
      expect(upsert.positionalArguments.first, {
        'category': 'assignments',
        'channel': 'email',
        'enabled': false,
      });
    });

    test('42501 → denied', () async {
      h.stubFrom('notification_preferences',
          error: const PostgrestException(
              message: 'new row violates row-level security policy',
              code: '42501'));
      expect(await svc.save('approvals', NotificationPrefChannel.email, false),
          WriteOutcome.denied);
    });
  });

  group('controller (optimistic save with rollback)', () {
    late NotificationPreferencesController ctrl;

    Future<void> loadWith(Object? saveError) async {
      var call = 0;
      when(() => h.client.from('notification_categories'))
          .thenAnswer((_) => FakeQueryBuilder(result: catalog));
      when(() => h.client.from('notification_preferences')).thenAnswer((_) {
        call++;
        return call == 1
            ? FakeQueryBuilder(result: <Map<String, dynamic>>[])
            : FakeQueryBuilder(error: saveError);
      });
      ctrl = NotificationPreferencesController(svc);
      await ctrl.load();
    }

    test('success keeps the new value', () async {
      await loadWith(null);
      final r = await ctrl.toggle(
          'assignments', NotificationPrefChannel.email, false);
      expect(r, WriteOutcome.ok);
      expect(
          ctrl.matrix.effective('assignments', NotificationPrefChannel.email),
          isFalse);
    });

    test('a refused save rolls back', () async {
      await loadWith(const PostgrestException(message: 'rls', code: '42501'));
      final seen = <bool>[];
      ctrl.addListener(() => seen.add(
          ctrl.matrix.effective('assignments', NotificationPrefChannel.email)));
      final r = await ctrl.toggle(
          'assignments', NotificationPrefChannel.email, false);
      expect(r, WriteOutcome.denied);
      expect(seen.first, isFalse, reason: 'shown at once (optimistic)');
      expect(
          ctrl.matrix.effective('assignments', NotificationPrefChannel.email),
          isTrue);
    });

    test('a locked cell is not sent at all', () async {
      await loadWith(null);
      expect(
          await ctrl.toggle('approvals', NotificationPrefChannel.email, false),
          WriteOutcome.denied);
      // only the load read touched notification_preferences
      verify(() => h.client.from('notification_preferences')).called(1);
    });
  });

  group('screen', () {
    testWidgets('locked switch disabled; push disabled while in-app is off',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      h.stubFrom('notification_categories', result: catalog);
      h.stubFrom('notification_preferences', result: [
        {'category': 'assignments', 'channel': 'in_app', 'enabled': false},
      ]);
      await tester.pumpWidget(
          MaterialApp(home: NotificationPreferencesScreen(service: svc)));
      await tester.pumpAndSettle();

      Switch sw(String k) => tester.widget<Switch>(find.byKey(ValueKey(k)));
      expect(sw('npref-approvals-email').onChanged, isNull);
      expect(sw('npref-approvals-email').value, isTrue);
      expect(sw('npref-assignments-push').onChanged, isNull);
      expect(sw('npref-assignments-push').value, isFalse);
      expect(sw('npref-assignments-email').onChanged, isNotNull);
      expect(find.byKey(const ValueKey('npref-mentions_comments-email')),
          findsNothing);
    });

    testWidgets('tables not applied yet → explanation, no switches',
        (tester) async {
      h.stubFrom('notification_categories',
          error: const PostgrestException(message: 'x', code: 'PGRST205'));
      await tester.pumpWidget(
          MaterialApp(home: NotificationPreferencesScreen(service: svc)));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('npref-not-deployed')), findsOneWidget);
      expect(find.byType(Switch), findsNothing);
    });
  });
}
