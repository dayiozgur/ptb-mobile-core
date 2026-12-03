import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

/// The AI assistant in this app: the shared shell's entry point
/// ([AiAssistantEntryButton]) is offered only while the server says the
/// tenant has an AI allowance (`fn_ai_credit_status`, read through
/// `sl<AiAccessService>()`), and opens the core chat screen
/// (`AiAssistantScreen`, covered by the core's own widget tests).
void main() {
  setUp(() => sl.reset());
  tearDown(() => sl.reset());

  void registerAccess(Object? answer) {
    sl.registerSingleton<AiAccessService>(AiAccessService(
      fetchStatus: (_) async {
        if (answer is Exception) throw answer;
        return answer;
      },
      tenantId: () => 'tenant-x',
      userId: () => 'person-x',
    ));
  }

  Future<void> pumpShellBar(WidgetTester tester,
      {VoidCallback? onOpen}) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        // As in the shared shell's app bar (MainShellScreen).
        appBar: AppBar(actions: [AiAssistantEntryButton(onOpen: onOpen)]),
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('entitled tenant → the entry is offered and opens the chat',
      (tester) async {
    registerAccess({'monthly_allowance': 2000, 'topup_balance': 0});
    var opened = 0;
    await pumpShellBar(tester, onOpen: () => opened++);
    expect(find.byKey(const Key('ai_assistant_entry')), findsOneWidget);

    await tester.tap(find.byKey(const Key('ai_assistant_entry')));
    expect(opened, 1);
  });

  testWidgets('no allowance / an error → no entry', (tester) async {
    registerAccess({'monthly_allowance': 0, 'topup_balance': 0});
    await pumpShellBar(tester);
    expect(find.byKey(const Key('ai_assistant_entry')), findsNothing);

    await sl.reset();
    registerAccess(Exception('not authorized'));
    await pumpShellBar(tester);
    expect(find.byKey(const Key('ai_assistant_entry')), findsNothing);
  });
}
