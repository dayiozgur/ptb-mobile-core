import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

class _MockSync extends Mock implements OfflineSyncService {}

/// What the server refused is told once, and what was typed can be copied.
/// Test data is tagged `[AI-TEST]`.
void main() {
  late _MockSync sync;
  late List<String> events;
  String? clipboard;

  RejectedOperation refused(String id, {String? typed, String? message}) =>
      RejectedOperation(
        PendingOperation(
          id: id,
          type: PendingOperationType.create,
          entityType: 'fixflow.worklog',
          entityId: 'tk',
          data: const {'label': 'TKT-7'},
          createdAt: DateTime.utc(2026, 12, 25),
          typed: typed,
        ),
        OperationRejection.denied,
        fallback: message,
        messageKey: message == null ? null : 'x.$id',
      );

  setUp(() {
    sync = _MockSync();
    events = [];
    clipboard = null;
    when(() => sync.dismissRejection(any()))
        .thenAnswer((i) async => events.add('${i.positionalArguments.single}'));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
  });

  Future<void> show(WidgetTester tester, List<RejectedOperation> list,
      {double text = 1}) async {
    when(() => sync.takeUnseenRejections()).thenReturn(list);
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(text)),
        child: child!,
      ),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showRefusedWrites(context, sync),
            child: const Text('go'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
  }

  testWidgets('typed text stays until it is closed, and can be copied',
      (tester) async {
    await show(tester, [
      refused('1', typed: '[AI-TEST] 90 min, belt', message: 'Not your job.'),
      refused('2', typed: '[AI-TEST] second'),
    ]);
    expect(find.text('Work log · TKT-7'), findsNWidgets(2));
    expect(find.text('Not your job.'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5)); // beside the dialog
    await tester.pumpAndSettle();
    expect(find.text('[AI-TEST] 90 min, belt'), findsOneWidget);
    expect(events, isEmpty, reason: 'not read yet: it stays on the phone');

    await tester.tap(find.byKey(const ValueKey('refused_copy_1')));
    await tester.pump();
    expect(clipboard, '[AI-TEST] 90 min, belt');

    await tester.tap(find.byKey(const Key('refused_writes_close')));
    await tester.pumpAndSettle();
    expect(events, ['1', '2']);
  });

  testWidgets('without a text of its own: one line a reason, no dialog',
      (tester) async {
    await show(tester, [
      refused('1', message: 'Locked.'),
      refused('2', message: 'Locked.'),
    ]);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('Locked.'), findsOneWidget);
    expect(events, isEmpty);
  });

  testWidgets('a long text on a small phone with big letters', (tester) async {
    tester.view.physicalSize = const Size(320, 560);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await show(tester, [refused('1', typed: '[AI-TEST] ${'long ' * 80}')],
        text: 2);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('refused_writes_close')));
    await tester.pumpAndSettle();
    expect(events, ['1']);
  });
}
