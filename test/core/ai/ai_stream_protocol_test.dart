import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

/// Assistant stream protocol (v1 + v2) — the events the `ai-assistant` Edge
/// Function sends, as this client must read them. Fixture text is tagged
/// `[AI-TEST]`.
void main() {
  group('parseAiStreamEvent', () {
    test('start: v2 only when the function announced exactly 2', () {
      final v2 = parseAiStreamEvent(
          {'type': 'start', 'conversation_id': 'c1', 'stream_protocol': 2});
      expect(v2, isA<AiStreamStart>());
      expect((v2! as AiStreamStart).conversationId, 'c1');
      expect((v2 as AiStreamStart).streamProtocol, 2);

      final v1 = parseAiStreamEvent({'type': 'start', 'conversation_id': 'c1'});
      expect((v1! as AiStreamStart).streamProtocol, 1);
      final odd = parseAiStreamEvent(
          {'type': 'start', 'conversation_id': 'c1', 'stream_protocol': '2'});
      expect((odd! as AiStreamStart).streamProtocol, 1);
    });

    test('token / reset / heartbeat', () {
      expect(
          (parseAiStreamEvent({'type': 'token', 'text': '[AI-TEST] a'})!
                  as AiStreamToken)
              .text,
          '[AI-TEST] a');
      expect(parseAiStreamEvent({'type': 'token'}), isNull);
      expect(parseAiStreamEvent({'type': 'reset'}), isA<AiStreamReset>());
      expect(
          (parseAiStreamEvent({'type': 'heartbeat', 'at_ms': 10000})!
                  as AiStreamHeartbeat)
              .atMs,
          10000);
    });

    test('steps: id + fixed kind + outcome; unknown kind → other; no id → ignored',
        () {
      final s = parseAiStreamEvent({
        'type': 'step_start',
        'id': 's1',
        'kind': 'search_records',
        'at_ms': 12,
      })! as AiStreamStepStart;
      expect([s.id, s.kind, s.atMs], ['s1', 'search_records', 12]);

      final e = parseAiStreamEvent({
        'type': 'step_end',
        'id': 's1',
        'kind': 'search_records',
        'outcome': 'ok',
        'duration_ms': 340,
      })! as AiStreamStepEnd;
      expect([e.id, e.ok, e.durationMs], ['s1', true, 340]);

      final failed = parseAiStreamEvent({
        'type': 'step_end',
        'id': 's2',
        'kind': 'query_data',
        'outcome': 'failed',
      })! as AiStreamStepEnd;
      expect(failed.ok, isFalse);

      final newer = parseAiStreamEvent(
          {'type': 'step_start', 'id': 's3', 'kind': 'brand_new_kind'})!
          as AiStreamStepStart;
      expect(newer.kind, 'other');
      expect(aiStepLabelKey('brand_new_kind'), 'ai.step.other');
      expect(aiStepLabelKey('search_help'), 'ai.step.search_help');

      expect(parseAiStreamEvent({'type': 'step_start', 'kind': 'other'}), isNull);
    });

    test('sources: record / help refs, plain titles, empty list → ignored', () {
      final ev = parseAiStreamEvent({
        'type': 'sources',
        'items': [
          {
            'n': 1,
            'origin': 'search',
            'title': '[AI-TEST] Leave request and balance',
            'ref': {'type': 'help', 'slug': 'phr-leave-request'},
            'section': 'Balance',
          },
          {
            'n': 2,
            'origin': 'context',
            'title': '[AI-TEST] TKT-0007 Chiller',
            'ref': {
              'type': 'record',
              'id': '11111111-1111-4111-8111-111111111111',
              'entity_type': 'ticket',
            },
          },
          {'n': 3, 'origin': 'search', 'title': ''}, // no title → dropped
          {'n': 4, 'origin': 'search', 'title': '[AI-TEST] no ref', 'ref': {'type': 'url', 'href': 'https://x'}},
        ],
      })! as AiStreamSources;
      expect(ev.items, hasLength(3));
      expect(ev.items[0].ref!.type, 'help');
      expect(ev.items[0].ref!.slug, 'phr-leave-request');
      expect(ev.items[0].section, 'Balance');
      expect(ev.items[0].isContext, isFalse);
      expect(ev.items[1].isContext, isTrue);
      expect(ev.items[1].ref!.entityType, 'ticket');
      expect(ev.items[2].ref, isNull); // an unknown ref type is never opened

      expect(parseAiStreamEvent({'type': 'sources', 'items': []}), isNull);
      expect(parseAiStreamEvent({'type': 'sources'}), isNull);
    });

    test('done carries the blocking answer + credits', () {
      final d = parseAiStreamEvent({
        'type': 'done',
        'conversation_id': 'c9',
        'answer': '[AI-TEST] final',
        'model': 'm',
        'rag_used': true,
        'tools_used': ['fixflow_ticket_list'],
        'pending_actions': [
          {'id': 'a1', 'action_key': 'k', 'name': 'N', 'summary': 'S', 'params': {}}
        ],
        'credits': {'remaining_monthly': 90, 'remaining_topup': 5, 'charged': 2},
      })! as AiStreamDone;
      expect(d.answer.answer, '[AI-TEST] final');
      expect(d.answer.conversationId, 'c9');
      expect(d.answer.pendingActions.single.id, 'a1');
      expect(d.credits!.totalRemaining, 95);
      expect(d.credits!.charged, 2);
    });

    test('error: code + credits; credit / chain codes are recognised', () {
      final e = parseAiStreamEvent({
        'type': 'error',
        'error': 'refused',
        'code': 'ERR_AI_DAILY_CAP',
        'credits': {'cap_scope': 'user', 'daily_cap': 100, 'used_today': 100},
      })! as AiStreamError;
      expect(e.code, 'ERR_AI_DAILY_CAP');
      expect(isAiCreditDenial(e.code), isTrue);
      expect(aiErrorTextKey(e.code, credits: e.credits),
          'ai.credits.error.daily_cap_user');
      expect(aiErrorTextKey('ERR_AI_DAILY_CAP'), 'ai.credits.error.daily_cap');
      expect(aiErrorTextKey('ERR_AI_CREDITS_EXHAUSTED'),
          'ai.credits.error.exhausted');
      expect(aiErrorTextKey('ERR_AI_PLAN'), 'ai.credits.error.plan');
      expect(aiErrorTextKey('ERR_ENTITLEMENT'), 'ai.credits.error.entitlement');
      expect(aiErrorTextKey('ERR_AI_ALL_FAILED'), 'ai.error.all_failed');
      expect(isAiChainFailure('ERR_AI_REFUSAL'), isTrue);
      expect(isAiCreditDenial('ERR_AI_REFUSAL'), isFalse);
      expect(aiErrorTextKey('ERR_SOMETHING_NEW'), isNull);
      expect(aiErrorTextKey(null), isNull);
    });

    test('unknown event types and non-objects are ignored, never an error', () {
      expect(parseAiStreamEvent({'type': 'reasoning', 'text': 'x'}), isNull);
      expect(parseAiStreamEvent({'no': 'type'}), isNull);
      expect(parseAiStreamEvent('text'), isNull);
      expect(parseAiStreamEvent(null), isNull);
      expect(parseAiStreamEvent([1, 2]), isNull);
    });
  });

  group('aiSsePayloads (text/event-stream framing)', () {
    Future<List<Object?>> read(List<List<int>> chunks) =>
        aiSsePayloads(Stream.fromIterable(chunks)).toList();

    test('one payload per data: line; blanks, comments, event: lines skipped',
        () async {
      final body = utf8.encode(': keep-alive\n'
          'event: message\n'
          'data: {"type":"start","conversation_id":"c1"}\n\n'
          'data:{"type":"token","text":"a"}\r\n\r\n'
          'data: \n'
          'data: not json\n\n'
          'id: 7\n'
          'data: {"type":"reset"}\n\n');
      final out = await read([body]);
      expect(out, [
        {'type': 'start', 'conversation_id': 'c1'},
        {'type': 'token', 'text': 'a'},
        {'type': 'reset'},
      ]);
    });

    test('a line and a multi-byte character split across chunks are joined',
        () async {
      final bytes = utf8.encode(
          'data: {"type":"token","text":"[AI-TEST] ğüşiöç İstanbul ✓"}\n\n'
          'data: {"type":"done","answer":"x"}\n\n');
      // Every possible two-way split, plus byte-by-byte.
      for (var cut = 1; cut < bytes.length; cut++) {
        final out = await read([bytes.sublist(0, cut), bytes.sublist(cut)]);
        expect(out, hasLength(2), reason: 'cut at $cut');
        expect((out[0] as Map)['text'], '[AI-TEST] ğüşiöç İstanbul ✓',
            reason: 'cut at $cut');
      }
      final single = await read([for (final b in bytes) [b]]);
      expect((single[0] as Map)['text'], '[AI-TEST] ğüşiöç İstanbul ✓');
      expect((single[1] as Map)['type'], 'done');
    });

    test('a last line without a newline is still delivered', () async {
      final out =
          await read([utf8.encode('data: {"type":"heartbeat","at_ms":1}')]);
      expect(out, [
        {'type': 'heartbeat', 'at_ms': 1}
      ]);
    });
  });

  test('AiStreamRequest.toBody = the web client\'s request, field for field',
      () {
    expect(
      const AiStreamRequest(
        message: '[AI-TEST] hi',
        conversationId: 'c1',
        platformCode: 'FIXFLOW',
        language: 'tr-TR',
      ).toBody(),
      {
        'message': '[AI-TEST] hi',
        'conversation_id': 'c1',
        'use_rag': true,
        'platform_code': 'FIXFLOW',
        'stream': true,
        'language': 'tr-TR',
        'stream_protocol': 2,
      },
    );
    // Nothing optional is sent as null; v1 asks for no protocol at all.
    expect(
      const AiStreamRequest(message: 'm', useRag: false, protocolV2: false)
          .toBody(),
      {'message': 'm', 'use_rag': false, 'stream': true},
    );
  });
}
