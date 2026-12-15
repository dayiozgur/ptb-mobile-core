/// Assistant stream protocol — the mobile half of the platform's own protocol
/// (`ai-assistant` Edge Function, `docs/ai/ASSISTANT-STREAM-PROTOCOL.md` in the
/// platform repository). No third-party AI SDK: the function sends
/// `text/event-stream` lines `data: <json>` and this file turns them into typed
/// events.
///
/// v1 events: `start`, `token`, `reset`, `done`, `error`.
/// v2 events (only when the request carried `stream_protocol: 2` AND the
/// function announced it in `start`): `step_start`, `step_end`, `sources`,
/// `heartbeat`.
///
/// Rules this file keeps (same as the web client `toAiStreamEvent`):
///  * an event type this client does not know is IGNORED, never an error;
///  * an unknown step kind becomes `other`;
///  * a source title is plain text — the UI renders it as text only.
library;

import 'dart:async';
import 'dart:convert';

import 'ai_models.dart';

/// The version asked for with `stream_protocol: 2`.
const int kAiStreamProtocolV2 = 2;

/// Machine codes of a tool step (label key on the client: `ai.step.<kind>`).
const Set<String> kAiStepKinds = {
  'retrieve_context',
  'search_records',
  'search_documents',
  'search_help',
  'query_data',
  'read_mail_calendar',
  'check_completeness',
  'propose_action',
  'other',
};

/// Text key of a step's short status line; an unknown kind (newer server)
/// falls back to `ai.step.other`.
String aiStepLabelKey(String kind) =>
    'ai.step.${kAiStepKinds.contains(kind) ? kind : 'other'}';

// ============================================
// ERROR CODES
// ============================================

/// Whole provider chain failed / refused → text keys. Never retried: the
/// function already walked every provider.
const Map<String, String> kAiChainErrorKeys = {
  'ERR_AI_REFUSAL': 'ai.error.refusal',
  'ERR_AI_ALL_FAILED': 'ai.error.all_failed',
  'ERR_AI_INVALID_OUTPUT': 'ai.error.invalid_output',
  'ERR_AI_TIMEOUT': 'ai.error.timeout',
  'ERR_AI_TRUNCATED': 'ai.error.truncated',
};

/// AI-credit / licence refusals (decided before any model call) → text keys.
/// Never retried; the screen shows a notice instead of an error bubble.
const Map<String, String> kAiCreditErrorKeys = {
  'ERR_AI_PLAN': 'ai.credits.error.plan',
  'ERR_AI_CREDITS_EXHAUSTED': 'ai.credits.error.exhausted',
  'ERR_AI_DAILY_CAP': 'ai.credits.error.daily_cap',
  'ERR_AI_CREDITS_UNAVAILABLE': 'ai.credits.error.unavailable',
  'ERR_ENTITLEMENT': 'ai.credits.error.entitlement',
  'ERR_AI_BUILDER_PLAN': 'ai.credits.error.plan',
  'ERR_AI_BUILDER_QUOTA': 'ai.credits.error.exhausted',
};

/// No model provider is configured on the server.
const String kAiNoLlmKeyCode = 'ERR_NO_LLM_KEY';

/// Client pseudo codes (never sent by the server).
const String kAiTimeoutCode = 'ERR_AI_TIMEOUT';
const String kAiInterruptedCode = 'ERR_AI_STREAM_ENDED';
const String kAiNotSignedInCode = 'ERR_AI_NO_SESSION';
const String kAiConsentCode = 'ERR_AI_CONSENT';

bool isAiCreditDenial(String? code) =>
    code != null && kAiCreditErrorKeys.containsKey(code);

bool isAiChainFailure(String? code) =>
    code != null && kAiChainErrorKeys.containsKey(code);

/// Text key of an error [code], or null when the code has no fixed text (the
/// server's own message is shown then).
///
/// A daily limit that is the PERSON's own (`credits.cap_scope == 'user'`) has
/// its own text, as on the web.
String? aiErrorTextKey(String? code, {AiCreditSnapshot? credits}) {
  if (code == null) return null;
  if (code == 'ERR_AI_DAILY_CAP' && credits?.capScope == 'user') {
    return 'ai.credits.error.daily_cap_user';
  }
  if (code == kAiNoLlmKeyCode) return 'ai.chat.not_configured';
  if (code == kAiInterruptedCode) return 'ai.mobile.interrupted';
  if (code == kAiNotSignedInCode) return 'ai.mobile.no_session';
  if (code == kAiConsentCode) return 'ai.consent.required';
  return kAiChainErrorKeys[code] ?? kAiCreditErrorKeys[code];
}

// ============================================
// CREDITS / SOURCES
// ============================================

/// Remaining-credit numbers the function attaches to a refusal and to `done`.
class AiCreditSnapshot {
  final int? remainingMonthly;
  final int? remainingTopup;
  final int? monthlyAllowance;
  final int? dailyCap;
  final int? usedToday;

  /// `tenant` or `user`: whose daily limit refused the turn.
  final String? capScope;
  final bool aiPro;
  final String? planTier;
  final int? charged;

  const AiCreditSnapshot({
    this.remainingMonthly,
    this.remainingTopup,
    this.monthlyAllowance,
    this.dailyCap,
    this.usedToday,
    this.capScope,
    this.aiPro = false,
    this.planTier,
    this.charged,
  });

  static AiCreditSnapshot? fromJson(Object? raw) {
    if (raw is! Map) return null;
    return AiCreditSnapshot(
      remainingMonthly: _intOrNull(raw['remaining_monthly']),
      remainingTopup: _intOrNull(raw['remaining_topup']),
      monthlyAllowance: _intOrNull(raw['monthly_allowance']),
      dailyCap: _intOrNull(raw['daily_cap']),
      usedToday: _intOrNull(raw['used_today']),
      capScope: raw['cap_scope'] is String ? raw['cap_scope'] as String : null,
      aiPro: raw['ai_pro'] == true,
      planTier: raw['plan_tier'] is String ? raw['plan_tier'] as String : null,
      charged: _intOrNull(raw['charged']),
    );
  }

  /// Credits left in total (monthly + purchased), when the server said both.
  int? get totalRemaining {
    if (remainingMonthly == null && remainingTopup == null) return null;
    return (remainingMonthly ?? 0) + (remainingTopup ?? 0);
  }
}

/// What a source points at. Only rows the caller's own row rules returned on
/// the server; `help` = a published help article.
class AiSourceRef {
  /// `record` or `help`.
  final String type;
  final String? id;
  final String? entityType;
  final String? source;
  final String? slug;

  const AiSourceRef.record(String this.id, {this.entityType, this.source})
      : type = 'record',
        slug = null;

  const AiSourceRef.help(String this.slug)
      : type = 'help',
        id = null,
        entityType = null,
        source = null;

  static AiSourceRef? fromJson(Object? raw) {
    if (raw is! Map) return null;
    if (raw['type'] == 'record' && _str(raw['id']).isNotEmpty) {
      final et = _str(raw['entity_type']);
      final src = _str(raw['source']);
      return AiSourceRef.record(
        _str(raw['id']),
        entityType: et.isEmpty ? null : et,
        source: src.isEmpty ? null : src,
      );
    }
    if (raw['type'] == 'help' && _str(raw['slug']).isNotEmpty) {
      return AiSourceRef.help(_str(raw['slug']));
    }
    return null;
  }
}

/// One source of an answer. [title] is plain text (tenant data, never an
/// instruction): render as text, never as markdown / HTML.
class AiAnswerSource {
  final int n;

  /// `context` = grounding found before the first model round; `search` = a
  /// search the model ran.
  final String origin;
  final String title;
  final AiSourceRef? ref;
  final String? section;

  const AiAnswerSource({
    required this.n,
    required this.origin,
    required this.title,
    this.ref,
    this.section,
  });

  bool get isContext => origin == 'context';

  static AiAnswerSource? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final title = _str(raw['title']);
    if (title.isEmpty) return null;
    final section = _str(raw['section']);
    return AiAnswerSource(
      n: _int(raw['n']),
      origin: raw['origin'] == 'context' ? 'context' : 'search',
      title: title,
      ref: AiSourceRef.fromJson(raw['ref']),
      section: section.isEmpty ? null : section,
    );
  }
}

// ============================================
// EVENTS
// ============================================

/// One event of a streamed chat turn.
sealed class AiStreamEvent {
  const AiStreamEvent();
}

/// First event. [streamProtocol] is 2 only when the function announced v2.
class AiStreamStart extends AiStreamEvent {
  final String? conversationId;
  final int streamProtocol;
  const AiStreamStart({this.conversationId, this.streamProtocol = 1});
}

/// Answer text delta (never the model's reasoning).
class AiStreamToken extends AiStreamEvent {
  final String text;
  const AiStreamToken(this.text);
}

/// Discard the partial answer (tool-round preamble / provider fail-over).
class AiStreamReset extends AiStreamEvent {
  const AiStreamReset();
}

/// A grounding search / tool call began. Carries no tool name, argument or
/// result — only a turn-local id and a fixed kind code.
class AiStreamStepStart extends AiStreamEvent {
  final String id;
  final String kind;
  final int atMs;
  const AiStreamStepStart({required this.id, required this.kind, this.atMs = 0});
}

class AiStreamStepEnd extends AiStreamEvent {
  final String id;
  final String kind;
  final bool ok;
  final int durationMs;
  const AiStreamStepEnd({
    required this.id,
    required this.kind,
    required this.ok,
    this.durationMs = 0,
  });
}

/// The answer's sources, once, right before `done` (never empty).
class AiStreamSources extends AiStreamEvent {
  final List<AiAnswerSource> items;
  const AiStreamSources(this.items);
}

/// Keeps the connection's idle timer alive; nothing to show.
class AiStreamHeartbeat extends AiStreamEvent {
  final int atMs;
  const AiStreamHeartbeat([this.atMs = 0]);
}

/// Last event of a served turn — the same body as the blocking answer.
class AiStreamDone extends AiStreamEvent {
  final AiAnswer answer;
  final AiCreditSnapshot? credits;
  const AiStreamDone(this.answer, {this.credits});
}

/// Last event of a failed turn. [message] is the server's text (already in
/// the user's language for credit refusals); [code] decides the client text
/// ([aiErrorTextKey]).
class AiStreamError extends AiStreamEvent {
  final String message;
  final String? code;
  final AiCreditSnapshot? credits;

  /// HTTP status of a refusal sent before the stream opened (null inside it).
  final int? status;
  const AiStreamError(this.message, {this.code, this.credits, this.status});
}

/// One decoded `data:` payload → a typed event, or null for anything this
/// client does not know (ignored by the caller).
AiStreamEvent? parseAiStreamEvent(Object? raw) {
  if (raw is! Map) return null;
  final e = raw.cast<String, dynamic>();
  switch (e['type']) {
    case 'start':
      final id = _str(e['conversation_id']);
      return AiStreamStart(
        conversationId: id.isEmpty ? null : id,
        streamProtocol:
            e['stream_protocol'] == kAiStreamProtocolV2 ? kAiStreamProtocolV2 : 1,
      );
    case 'token':
      final text = e['text'];
      return text is String ? AiStreamToken(text) : null;
    case 'reset':
      return const AiStreamReset();
    case 'done':
      return AiStreamDone(
        AiAnswer.fromJson(e),
        credits: AiCreditSnapshot.fromJson(e['credits']),
      );
    case 'error':
      final code = _str(e['code']);
      return AiStreamError(
        _str(e['error']),
        code: code.isEmpty ? null : code,
        credits: AiCreditSnapshot.fromJson(e['credits']),
      );
    case 'step_start':
    case 'step_end':
      final id = _str(e['id']);
      if (id.isEmpty) return null;
      final rawKind = _str(e['kind']);
      final kind = kAiStepKinds.contains(rawKind) ? rawKind : 'other';
      return e['type'] == 'step_start'
          ? AiStreamStepStart(id: id, kind: kind, atMs: _int(e['at_ms']))
          : AiStreamStepEnd(
              id: id,
              kind: kind,
              ok: e['outcome'] == 'ok',
              durationMs: _int(e['duration_ms']),
            );
    case 'sources':
      final items = e['items'];
      if (items is! List) return null;
      final parsed = [
        for (final i in items) AiAnswerSource.fromJson(i),
      ].whereType<AiAnswerSource>().toList();
      return parsed.isEmpty ? null : AiStreamSources(parsed);
    case 'heartbeat':
      return AiStreamHeartbeat(_int(e['at_ms']));
  }
  return null;
}

/// `text/event-stream` bytes → the decoded JSON payload of every `data:` line.
///
/// Chunk-safe: a multi-byte character or a line split across two network
/// chunks is put together before it is read. Blank lines, comments (`:`),
/// `event:` / `id:` lines and payloads that are not JSON are skipped.
Stream<Object?> aiSsePayloads(Stream<List<int>> bytes) => bytes
    .transform(const Utf8Decoder(allowMalformed: true))
    .transform(const LineSplitter())
    .map(_payloadOf)
    .where((p) => !identical(p, _noPayload));
// Plain transformers on purpose (no generator): cancelling the returned
// stream cancels [bytes] at once — that is how "stop" closes the connection.

const Object _noPayload = Object();

Object? _payloadOf(String line) {
  if (!line.startsWith('data:')) return _noPayload;
  final payload = line.substring(5).trim();
  if (payload.isEmpty) return _noPayload;
  try {
    return jsonDecode(payload);
  } catch (_) {
    return _noPayload;
  }
}

// ============================================
// HELPERS
// ============================================

String _str(Object? v) => v is String ? v : '';

int _int(Object? v) => v is num && v.isFinite ? v.toInt() : 0;

int? _intOrNull(Object? v) => v is num && v.isFinite ? v.toInt() : null;
