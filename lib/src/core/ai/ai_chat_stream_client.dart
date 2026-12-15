import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../utils/logger.dart';
import 'ai_models.dart';
import 'ai_stream_protocol.dart';

/// Reads the signed-in person's access token (refreshing it when it has
/// expired). Null = nobody is signed in.
typedef AiAccessTokenReader = Future<String?> Function();

/// Client time limits of one streamed turn (the web client's numbers).
class AiStreamLimits {
  /// Until the first answer text (or `done`). The model may run data tools
  /// for a while before it writes; replaced by [idle] once the function
  /// announced protocol v2 (it then sends an event at least every 15 s).
  final Duration firstToken;

  /// v2 only: no event at all for this long → the turn is given up.
  final Duration idle;

  /// The whole turn.
  final Duration overall;

  const AiStreamLimits({
    this.firstToken = const Duration(seconds: 70),
    this.idle = const Duration(seconds: 30),
    this.overall = const Duration(seconds: 120),
  });
}

/// One chat turn to send.
class AiStreamRequest {
  final String message;
  final String? conversationId;
  final bool useRag;

  /// Scopes the assistant's data tools to the running product (PMS → alarms,
  /// FixFlow → tickets …). Sent in the BODY, as the function reads it.
  final String? platformCode;

  /// The UI language (`tr-TR`, `en-US` …): the answer follows it.
  final String? language;

  /// Ask for protocol v2 (steps, sources, heartbeats).
  final bool protocolV2;

  const AiStreamRequest({
    required this.message,
    this.conversationId,
    this.useRag = true,
    this.platformCode,
    this.language,
    this.protocolV2 = true,
  });

  /// The request body — the web client's, field for field. Tenant and person
  /// are never sent: the function takes them from the access token.
  Map<String, dynamic> toBody() => {
        'message': message,
        if (conversationId != null) 'conversation_id': conversationId,
        'use_rag': useRag,
        if (platformCode != null) 'platform_code': platformCode,
        'stream': true,
        if (language != null) 'language': language,
        if (protocolV2) 'stream_protocol': kAiStreamProtocolV2,
      };
}

/// Streamed chat turn against the `ai-assistant` Edge Function.
///
/// `functions.invoke` cannot stream, so this POSTs to the function itself —
/// through the http client it is given (the app's certificate-pinning client)
/// — with the same three headers the web sends (`Authorization: Bearer
/// <access token>`, `apikey`, `Content-Type`) and reads the
/// `text/event-stream` body.
///
/// The returned stream:
///  * emits the turn's events and ALWAYS ends with exactly one
///    [AiStreamDone] or [AiStreamError] — unless the listener cancels;
///  * cancel = stop: the connection is closed, which the function notices
///    (it aborts the model request, runs no further tool, cancels the action
///    cards staged in this turn and records the turn as stopped; a stopped
///    turn is not charged);
///  * time limits: [AiStreamLimits]. A limit that is hit ends the turn with
///    [kAiTimeoutCode];
///  * a refusal sent before the stream opens (credits / plan / licence 402,
///    daily limit 429, not signed in 401, no provider 503 …) arrives as JSON
///    `{ error, code, credits }` and becomes one [AiStreamError].
class AiChatStreamClient {
  final Uri endpoint;
  final String _apiKey;
  final AiAccessTokenReader _accessToken;
  final http.Client _http;
  final AiStreamLimits limits;

  AiChatStreamClient({
    required this.endpoint,
    required String apiKey,
    required AiAccessTokenReader accessToken,
    http.Client? httpClient,
    this.limits = const AiStreamLimits(),
  })  : _apiKey = apiKey,
        _accessToken = accessToken,
        _http = httpClient ?? http.Client();

  /// `<project url>/functions/v1/ai-assistant`.
  static Uri endpointFor(String supabaseUrl) => Uri.parse(
      '${supabaseUrl.replaceAll(RegExp(r'/+$'), '')}/functions/v1/ai-assistant');

  Stream<AiStreamEvent> send(AiStreamRequest request) {
    late final StreamController<AiStreamEvent> out;
    StreamSubscription<Object?>? body;
    Timer? firstTokenTimer;
    Timer? overallTimer;
    Timer? idleTimer;
    var settled = false;
    var idleRule = false;

    void finish([AiStreamEvent? last]) {
      if (settled) return;
      settled = true;
      firstTokenTimer?.cancel();
      overallTimer?.cancel();
      idleTimer?.cancel();
      // Closing the body closes the connection: this is the "stop" the
      // function sees.
      unawaited(body?.cancel());
      if (out.isClosed) return;
      if (last != null) out.add(last);
      unawaited(out.close());
    }

    void timedOut() => finish(const AiStreamError('', code: kAiTimeoutCode));

    void armIdle() {
      idleTimer?.cancel();
      idleTimer = Timer(limits.idle, timedOut);
    }

    Future<void> run() async {
      firstTokenTimer = Timer(limits.firstToken, timedOut);
      overallTimer = Timer(limits.overall, timedOut);
      try {
        final token = await _accessToken();
        if (settled) return;
        if (token == null || token.isEmpty) {
          finish(const AiStreamError('', code: kAiNotSignedInCode, status: 401));
          return;
        }
        final req = http.Request('POST', endpoint)
          ..headers.addAll({
            'Authorization': 'Bearer $token',
            'apikey': _apiKey,
            'Content-Type': 'application/json',
            'Accept': 'text/event-stream',
          })
          ..body = jsonEncode(request.toBody());
        final resp = await _http.send(req);
        if (settled) {
          // Stopped / timed out while the request was on its way: drop the
          // late response (closing it stops the turn on the server).
          unawaited(resp.stream.listen((_) {}).cancel());
          return;
        }
        final type = resp.headers['content-type'] ?? '';
        if (resp.statusCode != 200 || !type.contains('text/event-stream')) {
          String text = '';
          try {
            text = await resp.stream
                .bytesToString()
                .timeout(const Duration(seconds: 10));
          } catch (_) {/* unreadable body: the status alone decides */}
          if (settled) return;
          final events = _notAStream(resp.statusCode, text);
          for (var i = 0; i < events.length - 1; i++) {
            out.add(events[i]);
          }
          finish(events.last);
          return;
        }
        body = aiSsePayloads(resp.stream).listen(
          (raw) {
            if (settled) return;
            final ev = parseAiStreamEvent(raw);
            if (ev == null) return; // unknown / malformed: ignored
            if (request.protocolV2 &&
                ev is AiStreamStart &&
                ev.streamProtocol == kAiStreamProtocolV2) {
              idleRule = true;
              firstTokenTimer?.cancel();
            }
            if (idleRule) armIdle();
            if (ev is AiStreamToken || ev is AiStreamDone) {
              firstTokenTimer?.cancel();
            }
            if (!request.protocolV2 && _isV2(ev)) return;
            if (ev is AiStreamDone || ev is AiStreamError) {
              finish(ev);
              return;
            }
            out.add(ev);
          },
          onError: (Object e) {
            Logger.warning('ai-assistant stream broke', e);
            finish(const AiStreamError('', code: kAiInterruptedCode));
          },
          // The stream ended without `done` / `error`: the connection was cut.
          onDone: () =>
              finish(const AiStreamError('', code: kAiInterruptedCode)),
          cancelOnError: true,
        );
      } catch (e) {
        Logger.warning('ai-assistant stream could not be opened', e);
        finish(const AiStreamError('', code: kAiInterruptedCode));
      }
    }

    out = StreamController<AiStreamEvent>(
      onListen: () => unawaited(run()),
      onCancel: () => finish(),
    );
    return out.stream;
  }

  static bool _isV2(AiStreamEvent ev) =>
      ev is AiStreamStepStart ||
      ev is AiStreamStepEnd ||
      ev is AiStreamSources ||
      ev is AiStreamHeartbeat;

  /// A response that is not an event stream: a JSON refusal with its status,
  /// or (a function that answered in one piece) the blocking answer itself.
  List<AiStreamEvent> _notAStream(int status, String text) {
    Map<String, dynamic>? json;
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map) json = decoded.cast<String, dynamic>();
    } catch (_) {/* not JSON (gateway page) */}

    if (status == 200 && json != null && json['answer'] is String) {
      final answer = AiAnswer.fromJson(json);
      return [
        AiStreamStart(conversationId: answer.conversationId),
        AiStreamDone(answer, credits: AiCreditSnapshot.fromJson(json['credits'])),
      ];
    }
    final code = json?['code'];
    final error = json?['error'];
    return [
      AiStreamError(
        error is String ? error : '',
        code: code is String && code.isNotEmpty
            ? code
            : (status == 401 ? kAiNotSignedInCode : null),
        credits: AiCreditSnapshot.fromJson(json?['credits']),
        status: status,
      ),
    ];
  }
}
