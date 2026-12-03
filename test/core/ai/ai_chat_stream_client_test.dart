// ignore_for_file: depend_on_referenced_packages, close_sinks
import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

/// The streamed chat transport against a fake `ai-assistant` function: what
/// is sent (headers, body), what each server answer becomes, the time limits
/// and what "stop" does to the connection. No network. Test data is tagged
/// `[AI-TEST]`; the session and client values below are two-character
/// stand-ins, not key-shaped.
void main() {
  final endpoint = AiChatStreamClient.endpointFor('https://example.test/');

  List<int> sse(List<Map<String, dynamic>> events) => utf8.encode(
      events.map((e) => 'data: ${jsonEncode(e)}\n\n').join());

  http.StreamedResponse eventStream(Stream<List<int>> body) =>
      http.StreamedResponse(body, 200,
          headers: {'content-type': 'text/event-stream; charset=utf-8'});

  AiChatStreamClient client(
    Future<http.StreamedResponse> Function(http.BaseRequest, http.ByteStream)
        handler, {
    String? token = 'T1',
    AiStreamLimits limits = const AiStreamLimits(),
  }) =>
      AiChatStreamClient(
        endpoint: endpoint,
        apiKey: 'K1',
        accessToken: () async => token,
        httpClient: MockClient.streaming(handler),
        limits: limits,
      );

  test('endpointFor', () {
    expect(endpoint.toString(),
        'https://example.test/functions/v1/ai-assistant');
  });

  test('request: POST, the three headers of the web client, the v2 body',
      () async {
    late http.BaseRequest seen;
    late String seenBody;
    final c = client((req, body) async {
      seen = req;
      seenBody = await body.bytesToString();
      return eventStream(Stream.value(sse([
        {'type': 'start', 'conversation_id': 'c1', 'stream_protocol': 2},
        {'type': 'done', 'conversation_id': 'c1', 'answer': 'ok'},
      ])));
    });
    await c
        .send(const AiStreamRequest(
            message: '[AI-TEST] hello', platformCode: 'PMS', language: 'en-US'))
        .toList();

    expect(seen.method, 'POST');
    expect(seen.url, endpoint);
    expect(seen.headers['Authorization'], 'Bearer T1');
    expect(seen.headers['apikey'], 'K1');
    expect(seen.headers['Content-Type'], contains('application/json'));
    // No custom header: tenant, person and platform never travel in headers.
    expect(seen.headers.keys.map((k) => k.toLowerCase()),
        isNot(contains('x-platform-code')));
    expect(jsonDecode(seenBody), {
      'message': '[AI-TEST] hello',
      'use_rag': true,
      'platform_code': 'PMS',
      'stream': true,
      'language': 'en-US',
      'stream_protocol': 2,
    });
  });

  test('a v2 turn: start, steps, tokens, sources, done — in order, done last',
      () async {
    final c = client((req, body) async => eventStream(Stream.fromIterable([
          sse([
            {'type': 'start', 'conversation_id': 'c1', 'stream_protocol': 2},
            {'type': 'step_start', 'id': 's1', 'kind': 'retrieve_context', 'at_ms': 3},
            {'type': 'step_end', 'id': 's1', 'kind': 'retrieve_context', 'outcome': 'ok', 'duration_ms': 80},
          ]),
          sse([
            {'type': 'heartbeat', 'at_ms': 10000},
            {'type': 'something_newer', 'x': 1},
            {'type': 'token', 'text': '[AI-TEST] Hel'},
            {'type': 'token', 'text': 'lo'},
          ]),
          sse([
            {'type': 'sources', 'items': [{'n': 1, 'origin': 'search', 'title': '[AI-TEST] Doc'}]},
            {'type': 'done', 'conversation_id': 'c1', 'answer': '[AI-TEST] Hello', 'model': 'm'},
            {'type': 'token', 'text': 'after done — never delivered'},
          ]),
        ])));
    final events =
        await c.send(const AiStreamRequest(message: 'q')).toList();
    expect(events.map((e) => e.runtimeType).toList(), [
      AiStreamStart,
      AiStreamStepStart,
      AiStreamStepEnd,
      AiStreamHeartbeat,
      AiStreamToken,
      AiStreamToken,
      AiStreamSources,
      AiStreamDone,
    ]);
    expect((events.last as AiStreamDone).answer.answer, '[AI-TEST] Hello');
  });

  test('a v1 consumer never sees a v2 event', () async {
    final c = client((req, body) async => eventStream(Stream.value(sse([
          {'type': 'start', 'conversation_id': 'c1', 'stream_protocol': 2},
          {'type': 'step_start', 'id': 's1', 'kind': 'other'},
          {'type': 'token', 'text': 'a'},
          {'type': 'done', 'answer': 'a'},
        ]))));
    final events = await c
        .send(const AiStreamRequest(message: 'q', protocolV2: false))
        .toList();
    expect(events.map((e) => e.runtimeType).toList(),
        [AiStreamStart, AiStreamToken, AiStreamDone]);
  });

  group('refusals sent before the stream opens (JSON + status)', () {
    for (final c in [
      (status: 402, code: 'ERR_AI_CREDITS_EXHAUSTED'),
      (status: 402, code: 'ERR_AI_PLAN'),
      (status: 402, code: 'ERR_ENTITLEMENT'),
      (status: 429, code: 'ERR_AI_DAILY_CAP'),
      (status: 503, code: 'ERR_AI_CREDITS_UNAVAILABLE'),
      (status: 503, code: 'ERR_NO_LLM_KEY'),
    ]) {
      test('${c.status} ${c.code} → one error event with code and credits',
          () async {
        final cl = client((req, body) async => http.StreamedResponse(
              Stream.value(utf8.encode(jsonEncode({
                'error': '[AI-TEST] refused',
                'code': c.code,
                'credits': {'remaining_monthly': 0, 'remaining_topup': 0},
              }))),
              c.status,
              headers: {'content-type': 'application/json'},
            ));
        final events =
            await cl.send(const AiStreamRequest(message: 'q')).toList();
        final e = events.single as AiStreamError;
        expect(e.code, c.code);
        expect(e.status, c.status);
        expect(e.message, '[AI-TEST] refused');
        expect(e.credits!.totalRemaining, 0);
      });
    }

    test('401 without a code → "no session"; a gateway page → status only',
        () async {
      final unauth = client((req, body) async => http.StreamedResponse(
          Stream.value(utf8.encode('{"error":"authentication required"}')), 401,
          headers: {'content-type': 'application/json'}));
      final e1 = (await unauth
              .send(const AiStreamRequest(message: 'q'))
              .toList())
          .single as AiStreamError;
      expect(e1.code, kAiNotSignedInCode);

      final gateway = client((req, body) async => http.StreamedResponse(
          Stream.value(utf8.encode('<html>502</html>')), 502,
          headers: {'content-type': 'text/html'}));
      final e2 = (await gateway
              .send(const AiStreamRequest(message: 'q'))
              .toList())
          .single as AiStreamError;
      expect(e2.code, isNull);
      expect(e2.status, 502);
    });
  });

  test('nobody signed in → nothing is sent', () async {
    var calls = 0;
    final c = client((req, body) async {
      calls++;
      return eventStream(const Stream.empty());
    }, token: null);
    final e = (await c.send(const AiStreamRequest(message: 'q')).toList())
        .single as AiStreamError;
    expect(e.code, kAiNotSignedInCode);
    expect(calls, 0);
  });

  test('a function that answers in one piece (200 JSON) is start + done',
      () async {
    final c = client((req, body) async => http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(
            {'conversation_id': 'c5', 'answer': '[AI-TEST] whole'}))),
        200,
        headers: {'content-type': 'application/json'}));
    final events = await c.send(const AiStreamRequest(message: 'q')).toList();
    expect(events.map((e) => e.runtimeType).toList(),
        [AiStreamStart, AiStreamDone]);
    expect((events.last as AiStreamDone).answer.answer, '[AI-TEST] whole');
  });

  test('the connection is cut before done → one "interrupted" error', () async {
    final c = client((req, body) async => eventStream(Stream.value(sse([
          {'type': 'start', 'conversation_id': 'c1', 'stream_protocol': 2},
          {'type': 'token', 'text': 'par'},
        ]))));
    final events = await c.send(const AiStreamRequest(message: 'q')).toList();
    expect((events.last as AiStreamError).code, kAiInterruptedCode);
    expect(events.whereType<AiStreamToken>().single.text, 'par');
  });

  test('the request cannot be sent at all → "interrupted", not a throw',
      () async {
    final c = client((req, body) async => throw http.ClientException('down'));
    final e = (await c.send(const AiStreamRequest(message: 'q')).toList())
        .single as AiStreamError;
    expect(e.code, kAiInterruptedCode);
  });

  test('stop = cancel: the response body is closed (the function sees it)',
      () async {
    var serverSawClose = false;
    final body = StreamController<List<int>>(
        onCancel: () => serverSawClose = true);
    final c = client((req, _) async => eventStream(body.stream));
    final seen = <AiStreamEvent>[];
    final sub = c.send(const AiStreamRequest(message: 'q')).listen(seen.add);
    body.add(sse([
      {'type': 'start', 'conversation_id': 'c1', 'stream_protocol': 2},
      {'type': 'token', 'text': 'partial'},
    ]));
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(seen.whereType<AiStreamToken>(), hasLength(1));

    await sub.cancel();
    await Future<void>.delayed(Duration.zero);
    expect(serverSawClose, isTrue);
    // Nothing arrives after the stop, and no error is invented for it.
    expect(seen.whereType<AiStreamError>(), isEmpty);
  });

  group('time limits', () {
    test('v1: no answer text within the first-token limit (70 s) → timeout',
        () {
      fakeAsync((async) {
        final body = StreamController<List<int>>();
        final c = client((req, _) async => eventStream(body.stream));
        final seen = <AiStreamEvent>[];
        c.send(const AiStreamRequest(message: 'q')).listen(seen.add);
        async.flushMicrotasks();
        body.add(sse([
          {'type': 'start', 'conversation_id': 'c1'} // v1: no stream_protocol
        ]));
        async.elapse(const Duration(seconds: 69));
        expect(seen.whereType<AiStreamError>(), isEmpty);
        async.elapse(const Duration(seconds: 2));
        expect((seen.last as AiStreamError).code, kAiTimeoutCode);
      });
    });

    test('v2: heartbeats keep a long tool run alive; 30 s of silence ends it',
        () {
      fakeAsync((async) {
        final body = StreamController<List<int>>();
        final c = client((req, _) async => eventStream(body.stream));
        final seen = <AiStreamEvent>[];
        c.send(const AiStreamRequest(message: 'q')).listen(seen.add);
        async.flushMicrotasks();
        body.add(sse([
          {'type': 'start', 'conversation_id': 'c1', 'stream_protocol': 2},
          {'type': 'step_start', 'id': 's1', 'kind': 'query_data'},
        ]));
        // 80 s of a tool run with a heartbeat every 10 s: beyond the 70 s
        // first-token limit, which v2 replaced by the idle rule (and still
        // inside the 120 s of the whole turn once the silence below is added).
        for (var i = 0; i < 8; i++) {
          async.elapse(const Duration(seconds: 10));
          body.add(sse([
            {'type': 'heartbeat', 'at_ms': (i + 1) * 10000}
          ]));
          async.flushMicrotasks();
        }
        expect(seen.whereType<AiStreamError>(), isEmpty);
        // Then silence.
        async.elapse(const Duration(seconds: 29));
        expect(seen.whereType<AiStreamError>(), isEmpty);
        async.elapse(const Duration(seconds: 2));
        expect((seen.last as AiStreamError).code, kAiTimeoutCode);
      });
    });

    test('the whole turn is bounded (120 s) even while events keep coming', () {
      fakeAsync((async) {
        final body = StreamController<List<int>>();
        final c = client((req, _) async => eventStream(body.stream));
        final seen = <AiStreamEvent>[];
        c.send(const AiStreamRequest(message: 'q')).listen(seen.add);
        async.flushMicrotasks();
        body.add(sse([
          {'type': 'start', 'conversation_id': 'c1', 'stream_protocol': 2}
        ]));
        for (var i = 0; i < 13; i++) {
          async.elapse(const Duration(seconds: 10));
          if (seen.whereType<AiStreamError>().isNotEmpty) break;
          body.add(sse([
            {'type': 'token', 'text': '.'}
          ]));
          async.flushMicrotasks();
        }
        expect((seen.last as AiStreamError).code, kAiTimeoutCode);
      });
    });

    test('no response headers at all → timeout; the late response is dropped',
        () {
      fakeAsync((async) {
        final response = Completer<http.StreamedResponse>();
        var lateBodyClosed = false;
        final c = client((req, _) => response.future);
        final seen = <AiStreamEvent>[];
        c.send(const AiStreamRequest(message: 'q')).listen(seen.add);
        async.elapse(const Duration(seconds: 71));
        expect((seen.single as AiStreamError).code, kAiTimeoutCode);

        final late = StreamController<List<int>>(
            onCancel: () => lateBodyClosed = true);
        response.complete(eventStream(late.stream));
        async.flushMicrotasks();
        expect(lateBodyClosed, isTrue);
        expect(seen, hasLength(1));
      });
    });
  });
}
