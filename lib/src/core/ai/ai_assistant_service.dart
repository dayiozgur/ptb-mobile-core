import 'package:supabase_flutter/supabase_flutter.dart';

import '../di/service_locator.dart';
import '../platform/platform_context.dart';
import '../utils/logger.dart';
import '../localization/localization_service.dart';
import 'ai_chat_stream_client.dart';
import 'ai_consent_service.dart';
import 'ai_models.dart';
import 'ai_stream_protocol.dart';
import '../localization/translate_or.dart';

/// Web portalındaki AI asistanının mobil istemcisi.
///
/// `ai-assistant` Edge Function'ı AYNI Supabase projesindedir; `supabase_flutter`
/// `functions.invoke` çağrısı JWT'yi otomatik ekler → tenant/RLS kapsamı web ile
/// birebir aynıdır.
///
/// Two ways to run a chat turn:
///  * [AiAssistantService.sendStream] — the streamed turn (protocol v2: tool
///    steps, sources, heartbeats, stop). What the chat screen uses.
///  * [AiAssistantService.send] — the blocking JSON answer (no steps, no
///    stop); used when no stream transport is wired (tests, headless use).
///
/// Geçmiş AI konuşması (liste öğesi) — web `AiConversation` ile birebir.
class AiConversation {
  final String id;
  final String? title;
  final DateTime? updatedAt;
  const AiConversation({required this.id, this.title, this.updatedAt});
  factory AiConversation.fromJson(Map<String, dynamic> j) => AiConversation(
        id: j['id']?.toString() ?? '',
        title: j['title']?.toString(),
        updatedAt: j['updated_at'] != null
            ? DateTime.tryParse(j['updated_at'].toString())
            : null,
      );
  String get displayTitle =>
      (title != null && title!.trim().isNotEmpty) ? title!.trim() : 'Sohbet';
}

/// Geçmiş bir konuşmanın tek mesajı (rol + içerik).
class AiHistoryMessage {
  final String role; // 'user' | 'assistant'
  final String content;
  const AiHistoryMessage({required this.role, required this.content});
}

/// Ctor stili [notification_service.dart] ile aynıdır (named `supabase`).
class AiAssistantService {
  final SupabaseClient _supabase;

  static const String _functionName = 'ai-assistant';

  /// Sağlayıcı yapılandırılmadığında EF'in döndürdüğü kod.
  static const String _noLlmKeyCode = 'ERR_NO_LLM_KEY';

  /// When set, [send] refuses until the user has accepted the AI consent
  /// (Apple 5.1.2(i)); null keeps the old behaviour (tests, headless use).
  final AiConsentService? _consent;

  /// Transport of the streamed turn; null → [sendStream] runs the blocking
  /// call and reports it as the same events.
  final AiChatStreamClient? _stream;

  AiAssistantService({
    required SupabaseClient supabase,
    AiConsentService? consent,
    AiChatStreamClient? stream,
  })  : _supabase = supabase,
        _consent = consent,
        _stream = stream;

  /// One chat turn as a stream of events (see [AiChatStreamClient.send] for
  /// the guarantees: exactly one final [AiStreamDone] / [AiStreamError];
  /// cancelling the subscription stops the turn on the server).
  ///
  /// Nothing is sent before the person has accepted the AI consent: the
  /// stream then ends with [kAiConsentCode].
  Stream<AiStreamEvent> sendStream(
    String message, {
    String? conversationId,
    bool useRag = true,
    String? platformCode,
  }) async* {
    if (_consent != null && !await _consent.hasConsent()) {
      yield const AiStreamError('', code: kAiConsentCode);
      return;
    }
    final resolvedPlatform = platformCode ?? _resolvePlatformCode();
    final stream = _stream;
    if (stream == null) {
      final answer = await send(
        message,
        conversationId: conversationId,
        useRag: useRag,
        platformCode: resolvedPlatform,
      );
      if (answer.isError) {
        yield AiStreamError(answer.answer, code: answer.errorCode);
      } else {
        yield AiStreamStart(conversationId: answer.conversationId);
        yield AiStreamDone(answer);
      }
      return;
    }
    yield* stream.send(AiStreamRequest(
      message: message,
      conversationId: conversationId,
      useRag: useRag,
      platformCode: resolvedPlatform,
      language: _language(),
    ));
  }

  /// Kullanıcının geçmiş AI konuşmaları (RLS tenant+user kapsamlı), en yeni önce.
  /// Web `AiAssistantService.listConversations` ile birebir (`ai_conversations`).
  /// A failed read is rethrown (the history sheet says "could not load", not
  /// "no conversations yet").
  Future<List<AiConversation>> listConversations({int limit = 30}) async {
    try {
      final res = await _supabase
          .from('ai_conversations')
          .select('id, title, updated_at')
          .order('updated_at', ascending: false)
          .limit(limit);
      return (res as List)
          .map((e) => AiConversation.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (e) {
      Logger.warning('ai listConversations başarısız', e);
      rethrow;
    }
  }

  /// Bir konuşmanın mesajları (user/assistant), eskiden yeniye — devam ettirmek
  /// için. Web `loadConversation` ile birebir (`ai_messages`).
  Future<List<AiHistoryMessage>> loadConversation(String conversationId) async {
    try {
      final res = await _supabase
          .from('ai_messages')
          .select('role, content')
          .eq('conversation_id', conversationId)
          .inFilter('role', ['user', 'assistant'])
          .order('created_at', ascending: true);
      return (res as List).map((e) {
        final m = Map<String, dynamic>.from(e as Map);
        return AiHistoryMessage(
          role: m['role']?.toString() ?? 'assistant',
          content: m['content']?.toString() ?? '',
        );
      }).toList();
    } catch (e) {
      Logger.warning('ai loadConversation başarısız', e);
      return [];
    }
  }

  /// AI asistanına bir mesaj gönderir ve yanıtı döndürür.
  ///
  /// [conversationId] verilirse sohbet sürekliliği korunur. [platformCode]
  /// verilmezse `PlatformContext.activePlatformCode` üzerinden çözülür.
  ///
  /// Hata durumunda çökmez; kullanıcıya gösterilebilir Türkçe bir mesaj taşıyan
  /// `AiAnswer.error(...)` döndürür (isError = true).
  Future<AiAnswer> send(
    String message, {
    String? conversationId,
    bool useRag = true,
    String? platformCode,
  }) async {
    if (_consent != null && !await _consent.hasConsent()) {
      return AiAnswer.error(sl<LocalizationService>().translate('ai.consent.required'),
          conversationId: conversationId);
    }
    final resolvedPlatform = platformCode ?? _resolvePlatformCode();

    try {
      final response = await _supabase.functions.invoke(
        _functionName,
        body: {
          'message': message,
          if (conversationId != null) 'conversation_id': conversationId,
          'use_rag': useRag,
          if (resolvedPlatform != null) 'platform_code': resolvedPlatform,
          if (_language() != null) 'language': _language(),
        },
      );

      final data = response.data;
      if (data is Map<String, dynamic>) {
        // EF 200 içinde hata kodu döndürebilir.
        if (data['code'] == _noLlmKeyCode) {
          return AiAnswer.error(_noLlmKeyMessage, conversationId: conversationId);
        }
        return AiAnswer.fromJson(data);
      }
      if (data is Map) {
        return AiAnswer.fromJson(Map<String, dynamic>.from(data));
      }

      Logger.warning('ai-assistant beklenmeyen gövde döndürdü: $data');
      return AiAnswer.error(_genericErrorMessage, conversationId: conversationId);
    } on FunctionException catch (e) {
      // functions.invoke, 2xx OLMAYAN her yanıtı FunctionException olarak FIRLATIR.
      // EF gövdesi application/json olduğundan `e.details` çözülmüş bir Map'tir:
      // { error, code } alanlarını buradan okuyup GERÇEK nedeni görünür kıl.
      final detail = _detailsFromFunctionError(e);
      // A credit / plan / licence refusal (402, 429, 503 with its own code)
      // or a failed provider chain: the server's reason, in the person's
      // language — not "could not reach the assistant".
      final known = aiErrorTextKey(detail.code);
      if (known != null && detail.code != _noLlmKeyCode) {
        final text = _translated(known) ?? detail.message ?? _genericErrorMessage;
        return AiAnswer.error(text,
            conversationId: conversationId, errorCode: detail.code);
      }
      if (detail.code == _noLlmKeyCode || e.status == 503) {
        Logger.warning('ai-assistant: LLM sağlayıcı yapılandırılmamış (503)');
        return AiAnswer.error(_noLlmKeyMessage,
            conversationId: conversationId, errorCode: _noLlmKeyCode);
      }
      Logger.error(
        'ai-assistant call failed — status ${e.status}'
        '${detail.code != null ? ', code ${detail.code}' : ''}'
        '${detail.message != null ? ', ${detail.message}' : ''}',
      );
      return AiAnswer.error(
        _diagnosticMessage(status: e.status, code: detail.code, serverMessage: detail.message),
        conversationId: conversationId,
      );
    } catch (e) {
      Logger.error('ai-assistant çağrısı başarısız (beklenmeyen)', e);
      return AiAnswer.error(_genericErrorMessage, conversationId: conversationId);
    }
  }

  /// Onay bekleyen (staged) bir yazma eylemini onaylar veya iptal eder.
  ///
  /// [decision] `'confirm'` veya `'cancel'` olmalıdır.
  Future<AiActionResult> confirmAction(
    String requestId,
    String decision, {
    String? conversationId,
  }) async {
    try {
      final response = await _supabase.functions.invoke(
        _functionName,
        body: {
          'mode': 'confirm_action',
          'request_id': requestId,
          'decision': decision,
          if (conversationId != null) 'conversation_id': conversationId,
        },
      );

      final data = response.data;
      if (data is Map<String, dynamic>) {
        return AiActionResult.fromJson(data);
      }
      if (data is Map) {
        return AiActionResult.fromJson(Map<String, dynamic>.from(data));
      }

      Logger.warning('confirm_action beklenmeyen gövde döndürdü: $data');
      return AiActionResult.error(_genericErrorMessage);
    } on FunctionException catch (e) {
      Logger.error('confirm_action başarısız (status ${e.status})');
      return AiActionResult.error(_genericErrorMessage);
    } catch (e) {
      Logger.error('confirm_action başarısız', e);
      return AiActionResult.error(_genericErrorMessage);
    }
  }

  // ============================================
  // HELPERS
  // ============================================

  /// The UI language as the function expects it (`tr-TR`, `en-US` …); null
  /// when no localisation is registered (tests).
  String? _language() {
    try {
      if (!sl.isRegistered<LocalizationService>()) return null;
      final l = sl<LocalizationService>().currentLocale;
      return '${l.languageCode}-${l.countryCode}';
    } catch (_) {
      return null;
    }
  }

  /// Translation of [key], or null when there is none.
  String? _translated(String key) {
    try {
      if (!sl.isRegistered<LocalizationService>()) return null;
      final v = sl<LocalizationService>().translate(key);
      return v.isEmpty || v == key ? null : v;
    } catch (_) {
      return null;
    }
  }

  String? _resolvePlatformCode() {
    try {
      return sl<PlatformContext>().activePlatformCode;
    } catch (_) {
      // PlatformContext kayıtlı değilse (ör. test) sessizce atla.
      return null;
    }
  }

  /// FunctionException gövdesinden EF'in `code` ve `error` alanlarını çıkarır.
  ///
  /// EF tüm hataları `application/json` `{ error, code }` gövdesiyle döndürür ve
  /// `functions.invoke` bunu çözerek `e.details`'e (Map) koyar. Bazı ağ geçidi
  /// hatalarında düz metin de gelebileceğinden String duruma da toleranslıdır.
  ({String? code, String? message}) _detailsFromFunctionError(FunctionException e) {
    final details = e.details;
    if (details is Map) {
      final code = details['code'];
      final err = details['error'] ?? details['message'];
      return (
        code: code is String ? code : null,
        message: err is String ? err : null,
      );
    }
    if (details is String && details.isNotEmpty) {
      return (code: null, message: details);
    }
    return (code: null, message: null);
  }

  /// Kullanıcıya gösterilebilir ama TANILANABILIR bir hata mesajı üretir:
  /// EF'in gerçek kodu/mesajı ve HTTP durumu görünür kalır (jenerik yutma yerine).
  String _diagnosticMessage({required int status, String? code, String? serverMessage}) {
    final parts = <String>[
      if (code != null && code.isNotEmpty) code,
      if (serverMessage != null && serverMessage.isNotEmpty) serverMessage,
      'HTTP $status',
    ];
    return tOr('mobile.ai.unreachable_with_detail',
        'The AI assistant could not be reached ({{detail}}). Please try again.',
        params: {'detail': parts.join(' · ')});
  }

  static String get _noLlmKeyMessage =>
      tOr('mobile.ai.ai_is_currently_unavailable_please_try_a', 'AI is currently unavailable. Please try again later.');

  static String get _genericErrorMessage =>
      tOr('mobile.ai.the_ai_assistant_could_not_be_reached_pl', 'The AI assistant could not be reached. Please try again.');
}
