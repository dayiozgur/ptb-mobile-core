// ignore_for_file: close_sinks
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import '../helpers/supabase_fakes.dart';

/// A chat service whose turns the test drives event by event.
class _FakeAssistant extends AiAssistantService {
  _FakeAssistant() : super(supabase: MockSupabaseClient());

  StreamController<AiStreamEvent>? turn;
  int cancelled = 0;
  final List<String> sent = [];
  final List<String?> conversations = [];
  final List<(String, String)> decisions = [];

  @override
  Stream<AiStreamEvent> sendStream(
    String message, {
    String? conversationId,
    bool useRag = true,
    String? platformCode,
  }) {
    sent.add(message);
    conversations.add(conversationId);
    final c = StreamController<AiStreamEvent>(onCancel: () => cancelled++);
    turn = c;
    return c.stream;
  }

  @override
  Future<AiActionResult> confirmAction(String requestId, String decision,
      {String? conversationId}) async {
    decisions.add((requestId, decision));
    return const AiActionResult(success: true);
  }
}

/// The assistant chat screen + its state ([AiChatController]) over the
/// platform's stream protocol. The locator is empty, so texts are the English
/// fallbacks. Test data is tagged `[AI-TEST]`.
void main() {
  late _FakeAssistant svc;
  late AiChatController chat;

  setUp(() async {
    await sl.reset();
    svc = _FakeAssistant();
    chat = AiChatController(service: svc);
  });

  tearDown(() async {
    chat.dispose();
    await sl.reset();
  });

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(home: AiAssistantScreen(controller: chat)));
    await tester.pump();
  }

  Future<void> ask(WidgetTester tester, String text) async {
    await tester.enterText(find.byKey(const Key('ai_input')), text);
    await tester.tap(find.byKey(const Key('ai_send')));
    await tester.pump();
  }

  Future<void> emit(WidgetTester tester, List<AiStreamEvent> events) async {
    for (final e in events) {
      svc.turn!.add(e);
    }
    await tester.pump();
    await tester.pump();
  }

  testWidgets('a v2 turn: step lines while working, folded to "N steps" once '
      'the answer starts, sources folded under it', (tester) async {
    await open(tester);
    expect(find.text('Ask about your records, tasks or how something works.'),
        findsOneWidget);

    await ask(tester, '[AI-TEST] how many open tickets?');
    expect(svc.sent, ['[AI-TEST] how many open tickets?']);
    expect(find.text('[AI-TEST] how many open tickets?'), findsOneWidget);
    expect(find.text('typing…'), findsOneWidget);
    expect(find.byKey(const Key('ai_stop')), findsOneWidget);
    expect(find.byKey(const Key('ai_send')), findsNothing);

    await emit(tester, const [
      AiStreamStart(conversationId: 'c1', streamProtocol: 2),
      AiStreamStepStart(id: 's1', kind: 'retrieve_context'),
      AiStreamStepEnd(id: 's1', kind: 'retrieve_context', ok: true),
      AiStreamStepStart(id: 's2', kind: 'search_records'),
    ]);
    // Only the fixed labels: no tool name ever reaches the screen.
    expect(find.text('Looking for related records'), findsOneWidget);
    expect(find.text('Searching records'), findsOneWidget);
    expect(find.text('typing…'), findsNothing);

    await emit(tester, const [
      AiStreamStepEnd(id: 's2', kind: 'search_records', ok: true),
      AiStreamToken('[AI-TEST] You have '),
      AiStreamToken('3 open tickets.'),
    ]);
    expect(find.text('[AI-TEST] You have 3 open tickets.'), findsOneWidget);
    expect(find.text('2 steps'), findsOneWidget);
    expect(find.text('Searching records'), findsNothing);
    await tester.tap(find.byKey(const Key('ai_steps_toggle')));
    await tester.pump();
    expect(find.text('Searching records'), findsOneWidget);

    await emit(tester, [
      const AiStreamSources([
        AiAnswerSource(n: 1, origin: 'search', title: '[AI-TEST] Help: tickets', ref: AiSourceRef.help('tickets')),
        AiAnswerSource(n: 2, origin: 'context', title: '[AI-TEST] TKT-0007 <b>Chiller</b>'),
      ]),
      const AiStreamDone(AiAnswer(conversationId: 'c1', answer: '[AI-TEST] You have 3 open tickets.')),
    ]);
    expect(chat.streaming, isFalse);
    expect(chat.conversationId, 'c1');
    expect(chat.lastProtocol, 2);
    expect(find.byKey(const Key('ai_send')), findsOneWidget);
    expect(find.text('Sources (2)'), findsOneWidget);
    expect(find.text('[AI-TEST] Help: tickets'), findsNothing); // folded
    await tester.tap(find.byKey(const Key('ai_sources_toggle')));
    await tester.pump();
    expect(find.text('Found by search'), findsOneWidget);
    expect(find.text('[AI-TEST] Help: tickets'), findsOneWidget);
    expect(find.text('Related records'), findsOneWidget);
    // A title is drawn as plain text, markup and all.
    expect(find.text('[AI-TEST] TKT-0007 <b>Chiller</b>'), findsOneWidget);

    // The next turn continues the conversation.
    await ask(tester, '[AI-TEST] and closed?');
    expect(svc.conversations.last, 'c1');
  });

  testWidgets('reset discards the partial answer; done without streamed text '
      'shows the final answer', (tester) async {
    await open(tester);
    await ask(tester, '[AI-TEST] q');
    await emit(tester, const [
      AiStreamStart(conversationId: 'c1'),
      AiStreamToken('[AI-TEST] preamble'),
    ]);
    expect(find.text('[AI-TEST] preamble'), findsOneWidget);
    await emit(tester, const [AiStreamReset()]);
    expect(find.text('[AI-TEST] preamble'), findsNothing);
    await emit(tester, const [
      AiStreamDone(AiAnswer(conversationId: 'c1', answer: '[AI-TEST] final')),
    ]);
    expect(find.text('[AI-TEST] final'), findsOneWidget);
  });

  testWidgets('stop: the turn is cancelled on the transport, the partial '
      'answer stays marked "stopped", late events are dropped', (tester) async {
    await open(tester);
    await ask(tester, '[AI-TEST] long one');
    await emit(tester, const [
      AiStreamStart(conversationId: 'c1', streamProtocol: 2),
      AiStreamStepStart(id: 's1', kind: 'query_data'),
      AiStreamToken('[AI-TEST] partial'),
    ]);
    final turn = svc.turn!;
    await tester.tap(find.byKey(const Key('ai_stop')));
    await tester.pump();

    expect(svc.cancelled, 1);
    expect(chat.streaming, isFalse);
    expect(find.byKey(const Key('ai_stopped_mark')), findsOneWidget);
    expect(find.text('[AI-TEST] partial'), findsOneWidget);
    expect(find.byKey(const Key('ai_send')), findsOneWidget);
    expect(chat.messages.last.steps.single.state, AiStepState.stopped);

    // An event that still arrives is not applied and nothing is invented.
    if (!turn.isClosed) turn.add(const AiStreamToken(' LATE'));
    await tester.pump();
    expect(find.textContaining('LATE'), findsNothing);
    expect(find.byKey(const Key('ai_error_text')), findsNothing);
  });

  for (final c in [
    (code: 'ERR_AI_CREDITS_EXHAUSTED', text: 'credits of this month'),
    (code: 'ERR_AI_PLAN', text: 'not included in your plan'),
    (code: 'ERR_AI_DAILY_CAP', text: 'daily AI credit limit'),
    (code: 'ERR_ENTITLEMENT', text: 'licence is not active'),
  ]) {
    testWidgets('${c.code}: a notice with the server\'s reason, not an error '
        'bubble', (tester) async {
      await open(tester);
      await ask(tester, '[AI-TEST] q');
      // The server's own message (already in the person's language) is the
      // text when the app has no translation of the key.
      await emit(tester, [
        AiStreamError('[AI-TEST] ${c.text}',
            code: c.code,
            credits: const AiCreditSnapshot(remainingMonthly: 0, remainingTopup: 0),
            status: 402),
      ]);
      expect(find.byKey(const Key('ai_credit_notice')), findsOneWidget);
      expect(find.text('AI is not available right now'), findsOneWidget);
      expect(find.textContaining(c.text), findsOneWidget);
      expect(find.text('Credits left: 0'), findsOneWidget);
      expect(find.byKey(const Key('ai_error_text')), findsNothing);
      expect(chat.messages.last.isCreditDenial, isTrue);
      expect(chat.streaming, isFalse);
    });
  }

  testWidgets('timeout / interrupted / provider failure: one clear error line, '
      'running steps end as failed', (tester) async {
    await open(tester);
    await ask(tester, '[AI-TEST] q1');
    await emit(tester, const [
      AiStreamStart(conversationId: 'c1', streamProtocol: 2),
      AiStreamStepStart(id: 's1', kind: 'search_help'),
      AiStreamError('', code: kAiTimeoutCode),
    ]);
    expect(find.text('The AI did not answer in time. Try again.'), findsOneWidget);
    expect(chat.messages.last.steps.single.state, AiStepState.failed);
    expect(find.byKey(const Key('ai_credit_notice')), findsNothing);

    await ask(tester, '[AI-TEST] q2');
    await emit(tester, const [AiStreamError('', code: kAiInterruptedCode)]);
    expect(
        find.text(
            'The connection was interrupted before the answer was complete. Try again.'),
        findsOneWidget);

    await ask(tester, '[AI-TEST] q3');
    await emit(tester,
        const [AiStreamError('[AI-TEST] all providers failed', code: 'ERR_AI_ALL_FAILED')]);
    expect(find.text('[AI-TEST] all providers failed'), findsOneWidget);

    await ask(tester, '[AI-TEST] q4');
    await emit(tester, const [AiStreamError('')]);
    expect(find.text('AI error'), findsOneWidget);
  });

  testWidgets('a transport that ends without a final event is an error, not '
      'an endless spinner', (tester) async {
    await open(tester);
    await ask(tester, '[AI-TEST] q');
    await svc.turn!.close();
    await tester.pump();
    await tester.pump();
    expect(chat.streaming, isFalse);
    expect(chat.messages.last.errorCode, kAiInterruptedCode);
  });

  testWidgets('a staged action is a card; nothing happens until confirmed',
      (tester) async {
    await open(tester);
    await ask(tester, '[AI-TEST] create a ticket');
    await emit(tester, const [
      AiStreamStart(conversationId: 'c1', streamProtocol: 2),
      AiStreamStepStart(id: 's1', kind: 'propose_action'),
      AiStreamStepEnd(id: 's1', kind: 'propose_action', ok: true),
      AiStreamDone(AiAnswer(
        conversationId: 'c1',
        answer: '[AI-TEST] I prepared it.',
        pendingActions: [
          AiPendingAction(id: 'req-1', actionKey: 'k', name: '[AI-TEST] Create ticket', summary: '[AI-TEST] Chiller'),
        ],
      )),
    ]);
    expect(find.text('[AI-TEST] Create ticket'), findsOneWidget);
    expect(svc.decisions, isEmpty);

    await tester.ensureVisible(find.text('Confirm and apply'));
    await tester.tap(find.text('Confirm and apply'));
    await tester.pumpAndSettle();
    expect(svc.decisions, [('req-1', 'confirm')]);
    expect(find.text('Applied.'), findsOneWidget);
    // Decided once: the buttons are off.
    expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Confirm and apply'))
            .onPressed,
        isNull);
  });

  testWidgets('new conversation stops a running turn and clears the screen',
      (tester) async {
    await open(tester);
    await ask(tester, '[AI-TEST] q');
    await emit(tester, const [AiStreamStart(conversationId: 'c1')]);
    await tester.tap(find.byIcon(Icons.add_comment_outlined));
    await tester.pump();
    expect(svc.cancelled, 1);
    expect(chat.messages, isEmpty);
    expect(chat.conversationId, isNull);
  });

  test('controller: one turn at a time; empty text is ignored', () {
    chat.send('   ');
    expect(svc.sent, isEmpty);
    chat.send('[AI-TEST] a');
    chat.send('[AI-TEST] b'); // ignored while the first is answered
    expect(svc.sent, ['[AI-TEST] a']);
  });

  group('AiAssistantService.sendStream without a stream transport', () {
    test('runs the blocking call and reports it as start + done', () async {
      final h = SupabaseHarness();
      h.stubFunction('ai-assistant',
          data: {'conversation_id': 'c7', 'answer': '[AI-TEST] whole'});
      final events = await AiAssistantService(supabase: h.client)
          .sendStream('[AI-TEST] q', platformCode: 'PMS')
          .toList();
      expect(events.map((e) => e.runtimeType).toList(),
          [AiStreamStart, AiStreamDone]);
      expect((events.last as AiStreamDone).answer.answer, '[AI-TEST] whole');
    });
  });
}
