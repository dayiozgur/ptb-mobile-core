import 'dart:async';

import 'package:flutter/foundation.dart';

import '../di/service_locator.dart';
import '../localization/localization_service.dart';
import 'ai_assistant_service.dart';
import 'ai_models.dart';
import 'ai_stream_protocol.dart';

/// Translated text of [key], else [fallback] (English). `{{name}}` / `{name}`
/// placeholders are filled from [params].
String aiT(String key, String fallback, {Map<String, Object?>? params}) {
  var text = fallback;
  try {
    if (sl.isRegistered<LocalizationService>()) {
      final v = sl<LocalizationService>().translate(key);
      if (v.isNotEmpty && v != key) text = v;
    }
  } catch (_) {/* no localisation (tests): the fallback */}
  params?.forEach((k, v) {
    text = text.replaceAll('{{$k}}', '${v ?? ''}').replaceAll('{$k}', '${v ?? ''}');
  });
  return text;
}

/// Text lookup of the controller (injectable in tests).
typedef AiTextFn = String Function(String key, String fallback);

enum AiChatRole { user, assistant, note }

enum AiStepState { running, ok, failed, stopped }

/// One tool step of a turn, as the stream reported it: a turn-local id and a
/// fixed kind code. Never a tool name, an argument or a result.
class AiChatStep {
  final String id;
  final String kind;
  AiStepState state;
  AiChatStep({required this.id, required this.kind, this.state = AiStepState.running});

  /// Text key of the step's status line.
  String get labelKey => aiStepLabelKey(kind);
}

/// One bubble of the conversation.
class AiChatMessage {
  final AiChatRole role;

  /// Answer text so far (assistant), the question (user) or the note.
  String text;

  /// The turn is still being answered.
  bool streaming;

  /// The person stopped the turn.
  bool stopped;

  /// What went wrong, in the person's language (null = nothing).
  String? errorText;

  /// The server's (or the client's pseudo) error code.
  String? errorCode;

  /// Credit numbers the server attached to a refusal.
  AiCreditSnapshot? credits;

  final List<AiChatStep> steps = [];
  List<AiAnswerSource> sources = const [];
  List<AiPendingAction> pendingActions = const [];

  /// Ids of the actions the person already decided on.
  final Set<String> resolvedActions = {};

  AiChatMessage({
    required this.role,
    this.text = '',
    this.streaming = false,
    this.stopped = false,
    this.errorText,
    this.errorCode,
  });

  bool get isError => errorText != null;

  /// Refused on plan / balance / daily limit / licence: shown as a notice,
  /// never retried.
  bool get isCreditDenial => isAiCreditDenial(errorCode);

  bool get hasRunningStep => steps.any((s) => s.state == AiStepState.running);

  /// Sources the model searched for (shown first).
  List<AiAnswerSource> get searchSources =>
      sources.where((s) => !s.isContext).toList();

  /// Grounding records every turn carries (shown under "related records").
  List<AiAnswerSource> get contextSources =>
      sources.where((s) => s.isContext).toList();
}

/// State of the assistant chat: runs turns over [AiAssistantService.sendStream]
/// and turns the protocol's events into what the screen draws.
///
/// One turn at a time. [stop] cancels the running turn (the server is told by
/// the closed connection; events that would still arrive are never applied).
class AiChatController extends ChangeNotifier {
  final AiAssistantService _service;
  final AiTextFn _text;

  final List<AiChatMessage> _messages = [];
  StreamSubscription<AiStreamEvent>? _turn;
  AiChatMessage? _answering;
  String? _conversationId;
  bool _working = false;
  bool _disposed = false;

  AiChatController({required AiAssistantService service, AiTextFn? text})
      : _service = service,
        _text = text ?? aiT;

  List<AiChatMessage> get messages => List.unmodifiable(_messages);

  /// Conversation the next turn continues (null = a new one).
  String? get conversationId => _conversationId;

  /// A turn is being answered (the screen shows "stop").
  bool get streaming => _answering != null;

  /// A decision or a history load is running.
  bool get working => _working;

  bool get busy => streaming || _working;

  /// Protocol the function announced for the last turn (1 or 2).
  int lastProtocol = 1;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  // ============================================
  // TURN
  // ============================================

  /// Sends [text] as the next turn. Returns at once; the answer arrives
  /// through [notifyListeners]. Ignored while [busy] or when empty.
  void send(String text, {String? platformCode, bool useRag = true}) {
    final message = text.trim();
    if (message.isEmpty || busy) return;
    final answer = AiChatMessage(role: AiChatRole.assistant, streaming: true);
    _messages
      ..add(AiChatMessage(role: AiChatRole.user, text: message))
      ..add(answer);
    _answering = answer;
    lastProtocol = 1;
    _changed();

    // Cancelled in _end() / dispose().
    // ignore: cancel_subscriptions
    final turn = _service
        .sendStream(
          message,
          conversationId: _conversationId,
          useRag: useRag,
          platformCode: platformCode,
        )
        .listen(
          (ev) => _apply(answer, ev),
          onError: (Object _) =>
              _fail(answer, const AiStreamError('', code: kAiInterruptedCode)),
          onDone: () {
            // A transport that ended without a final event.
            if (identical(_answering, answer)) {
              _fail(answer, const AiStreamError('', code: kAiInterruptedCode));
            }
          },
        );
    // A turn that already ended inside listen() (synchronous error) is over.
    if (identical(_answering, answer)) {
      _turn = turn;
    } else {
      unawaited(turn.cancel());
    }
  }

  void _apply(AiChatMessage m, AiStreamEvent ev) {
    if (!identical(_answering, m)) return; // stopped: late events are dropped
    switch (ev) {
      case AiStreamStart():
        if (ev.conversationId != null) _conversationId = ev.conversationId;
        lastProtocol = ev.streamProtocol;
      case AiStreamToken():
        m.text += ev.text;
      case AiStreamReset():
        m.text = '';
      case AiStreamStepStart():
        m.steps.add(AiChatStep(id: ev.id, kind: ev.kind));
      case AiStreamStepEnd():
        for (final s in m.steps) {
          if (s.id == ev.id) s.state = ev.ok ? AiStepState.ok : AiStepState.failed;
        }
      case AiStreamSources():
        m.sources = ev.items;
      case AiStreamHeartbeat():
        return; // the transport's idle timer only
      case AiStreamDone():
        final a = ev.answer;
        if (a.conversationId != null) _conversationId = a.conversationId;
        if (m.text.isEmpty) {
          m.text = a.answer.isNotEmpty
              ? a.answer
              : _text('ai.launcher.empty_answer', '(empty answer)');
        }
        m.pendingActions = a.pendingActions;
        _settleSteps(m, AiStepState.ok);
        _end(m);
      case AiStreamError():
        _fail(m, ev);
        return;
    }
    _changed();
  }

  void _fail(AiChatMessage m, AiStreamError ev) {
    if (!identical(_answering, m)) return;
    m.errorCode = ev.code;
    m.credits = ev.credits;
    final key = aiErrorTextKey(ev.code, credits: ev.credits);
    final generic = _text('ai.launcher.error', 'AI error');
    m.errorText = key != null
        ? _text(key, ev.message.isNotEmpty ? ev.message : _fallbackFor(ev.code) ?? generic)
        : (ev.message.isNotEmpty ? ev.message : generic);
    _settleSteps(m, AiStepState.failed);
    _end(m);
    _changed();
  }

  /// English texts of the client's own pseudo codes (the server sends no
  /// message for them).
  static String? _fallbackFor(String? code) {
    switch (code) {
      case kAiTimeoutCode:
        return 'The AI did not answer in time. Try again.';
      case kAiInterruptedCode:
        return 'The connection was interrupted before the answer was complete. Try again.';
      case kAiNotSignedInCode:
        return 'Your session has ended. Sign in again.';
      case kAiConsentCode:
        return 'You need to give consent before using the assistant.';
      case kAiNoLlmKeyCode:
        return 'The AI assistant is not configured yet.';
    }
    return null;
  }

  void _settleSteps(AiChatMessage m, AiStepState to) {
    for (final s in m.steps) {
      if (s.state == AiStepState.running) s.state = to;
    }
  }

  void _end(AiChatMessage m) {
    m.streaming = false;
    _answering = null;
    final t = _turn;
    _turn = null;
    unawaited(t?.cancel());
  }

  /// Stops the running turn: the connection is closed (the server stops the
  /// model, runs no further tool and cancels the cards it staged in this
  /// turn), the partial answer stays on screen marked "stopped".
  void stop() {
    final m = _answering;
    if (m == null) return;
    m.stopped = true;
    _settleSteps(m, AiStepState.stopped);
    _end(m);
    _changed();
  }

  // ============================================
  // CONVERSATIONS
  // ============================================

  /// A new, empty conversation (stops a running turn first).
  void newChat() {
    stop();
    _messages.clear();
    _conversationId = null;
    _changed();
  }

  /// Loads a past conversation so it can be continued.
  Future<void> loadConversation(String id) async {
    if (busy) return;
    _working = true;
    _changed();
    try {
      final history = await _service.loadConversation(id);
      _messages
        ..clear()
        ..addAll(history.map((h) => AiChatMessage(
              role: h.role == 'user' ? AiChatRole.user : AiChatRole.assistant,
              text: h.content,
            )));
      _conversationId = id;
    } finally {
      _working = false;
      _changed();
    }
  }

  // ============================================
  // STAGED ACTIONS
  // ============================================

  /// Confirms (`confirm`) or cancels (`cancel`) an action the assistant
  /// staged. Nothing is written before the person confirms; the action then
  /// runs on the server with the person's own rights.
  Future<void> decide(
    AiChatMessage message,
    AiPendingAction action,
    String decision,
  ) async {
    if (busy || message.resolvedActions.contains(action.id)) return;
    message.resolvedActions.add(action.id);
    _working = true;
    _changed();
    try {
      final result = await _service.confirmAction(
        action.id,
        decision,
        conversationId: _conversationId,
      );
      final detail = result.message?.trim();
      final text = (detail != null && detail.isNotEmpty)
          ? detail
          : decision == 'confirm'
              ? _text('ai.action.applied', 'Applied.')
              : _text('ai.action.cancelled', 'Cancelled.');
      _messages.add(AiChatMessage(role: AiChatRole.note, text: text));
    } finally {
      _working = false;
      _changed();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    final t = _turn;
    _turn = null;
    _answering = null;
    unawaited(t?.cancel()); // leaving the screen stops the turn
    super.dispose();
  }
}
