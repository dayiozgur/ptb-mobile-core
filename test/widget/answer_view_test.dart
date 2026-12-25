import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

/// One answer of the server and everything that can happen to it.
void main() {
  late List<Completer<({String value, DateTime? savedAt})>> asked;

  setUp(() => asked = []);

  Future<void> show(WidgetTester tester, {Object? request}) =>
      tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: AnswerView<String>(
            request: request,
            clock: () => DateTime.utc(2026, 12, 25, 12),
            read: () {
              final c = Completer<({String value, DateTime? savedAt})>();
              asked.add(c);
              return c.future;
            },
            builder: (_, v) => [Text(v)],
          ),
        ),
      ));

  Future<void> answer(WidgetTester tester, int i, String value,
      {DateTime? savedAt}) async {
    asked[i].complete((value: value, savedAt: savedAt));
    await tester.pumpAndSettle();
  }

  Future<void> fail(WidgetTester tester, int i, Object error) async {
    asked[i].completeError(error);
    await tester.pumpAndSettle();
  }

  testWidgets('an answer from before says how old it is', (tester) async {
    await show(tester);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await answer(tester, 0, 'one', savedAt: DateTime.utc(2026, 12, 25, 7));
    expect(find.text('one'), findsOneWidget);
    expect(find.textContaining('5 hours ago'), findsOneWidget);
  });

  testWidgets('an answer of now says nothing', (tester) async {
    await show(tester);
    await answer(tester, 0, 'one');
    expect(find.byType(SavedAnswerBanner), findsNothing);
  });

  testWidgets('no connection and nothing known: asked again by "Retry"',
      (tester) async {
    await show(tester);
    await fail(tester, 0, const SocketException('x'));
    expect(find.textContaining('Check your connection'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await answer(tester, 1, 'one');
    expect(find.text('one'), findsOneWidget);
  });

  testWidgets('a server that refuses is not a bad connection', (tester) async {
    await show(tester);
    await fail(tester, 0, StateError('refused'));
    expect(find.textContaining('Check your connection'), findsNothing);
    expect(find.textContaining('did not give an answer'), findsOneWidget);
  });

  testWidgets('a refresh that fails keeps what is shown and says so',
      (tester) async {
    await show(tester);
    await answer(tester, 0, 'one');
    await tester.drag(find.text('one'), const Offset(0, 300));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await fail(tester, 1, StateError('x'));
    expect(find.text('one'), findsOneWidget);
    expect(find.byKey(const Key('answer_refresh_failed')), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await answer(tester, 2, 'two');
    expect(find.text('two'), findsOneWidget);
    expect(find.byKey(const Key('answer_refresh_failed')), findsNothing);
  });

  testWidgets('a late answer to an earlier question is dropped',
      (tester) async {
    await show(tester, request: 'a');
    await show(tester, request: 'ab');
    expect(asked, hasLength(2));
    await answer(tester, 1, 'for ab');
    await answer(tester, 0, 'for a');
    expect(find.text('for ab'), findsOneWidget);
    expect(find.text('for a'), findsNothing);
  });

  testWidgets('the answer to another question never stands for this one',
      (tester) async {
    await show(tester, request: 'a');
    await answer(tester, 0, 'for a');
    await show(tester, request: 'b');
    await fail(tester, 1, StateError('x'));
    expect(find.text('for a'), findsNothing);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('the same question is not asked twice', (tester) async {
    await show(tester, request: 'a');
    await show(tester, request: 'a');
    expect(asked, hasLength(1));
  });
}
