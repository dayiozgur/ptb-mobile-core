import 'package:flutter/material.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

/// AI assistant chat — the mobile screen of the platform's assistant.
///
/// Speaks the platform's own stream protocol through [AiChatController]
/// (`ai-assistant` Edge Function, protocol v2): the answer arrives piece by
/// piece, tool steps show as short status lines while the model works, the
/// answer's sources sit folded under it, and "stop" ends the turn on the
/// server as well. A refusal on plan / credits / daily limit / licence is a
/// notice with the server's reason, not an error bubble.
///
/// LAYOUT RULE: no unbounded Flex inside a scroll view — the message list is
/// a [ListView], the input row sits in a bounded [Column].
class AiAssistantScreen extends StatefulWidget {
  /// Test seam: the chat state to draw (default: one over
  /// `sl<AiAssistantService>()`, owned and disposed by the screen).
  final AiChatController? controller;

  /// Scopes the assistant's data tools (default: the active platform).
  final String? platformCode;

  const AiAssistantScreen({super.key, this.controller, this.platformCode});

  @override
  State<AiAssistantScreen> createState() => _AiAssistantScreenState();
}

class _AiAssistantScreenState extends State<AiAssistantScreen> {
  final _inputController = TextEditingController();
  final _scrollController = ScrollController();
  late final AiChatController _chat;
  late final bool _ownsChat;

  @override
  void initState() {
    super.initState();
    _ownsChat = widget.controller == null;
    _chat = widget.controller ??
        AiChatController(service: sl<AiAssistantService>());
    _chat.addListener(_onChat);
  }

  @override
  void dispose() {
    _chat.removeListener(_onChat);
    if (_ownsChat) _chat.dispose(); // leaving the screen stops a running turn
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onChat() {
    if (!mounted) return;
    setState(() {});
    _scrollToBottom();
  }

  // ============================================
  // ACTIONS
  // ============================================

  Future<void> _send() async {
    final text = _inputController.text.trim();
    if (text.isEmpty || _chat.busy) return;

    // Apple 5.1.2(i): nothing is sent before the person has accepted (the
    // service refuses as well).
    if (sl.isRegistered<AiConsentService>()) {
      final consent = sl<AiConsentService>();
      if (!await consent.hasConsent()) {
        if (!mounted) return;
        final accepted = await showAiConsentSheet(context);
        if (!accepted) return;
        await consent.accept();
        if (!mounted) return;
      }
    }

    _inputController.clear();
    _chat.send(text, platformCode: widget.platformCode);
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
    });
  }

  /// Past conversations (bottom sheet) → the chosen one is loaded.
  Future<void> _openHistory() async {
    final List<AiConversation> convos;
    try {
      convos = await sl<AiAssistantService>().listConversations();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(AccessErrors.actionMessage(e,
              fallback: aiT('ai.history.load_failed',
                  'The chat history could not be loaded. Try again.')))));
      return;
    }
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(aiT('ai.chat.history', 'History'),
                    style: Theme.of(ctx).textTheme.titleMedium),
              ),
            ),
            const Divider(height: 1),
            if (convos.isEmpty)
              Padding(
                padding: const EdgeInsets.all(AppSpacing.lg),
                child: Text(
                    aiT('ai.chat.history_empty', 'No conversations yet.')),
              )
            else
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: convos.length,
                  itemBuilder: (_, i) {
                    final c = convos[i];
                    final title = (c.title ?? '').trim();
                    return ListTile(
                      leading: const Icon(Icons.chat_bubble_outline),
                      title: Text(
                          title.isNotEmpty
                              ? title
                              : aiT('ai.chat.untitled', 'Conversation'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis),
                      onTap: () {
                        Navigator.of(ctx).pop();
                        _chat.loadConversation(c.id);
                      },
                    );
                  },
                ),
              ),
            const SizedBox(height: AppSpacing.sm),
          ],
        ),
      ),
    );
  }

  // ============================================
  // BUILD
  // ============================================

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: aiT('ai.chat.title', 'AI Assistant'),
      actions: [
        IconButton(
          icon: const Icon(Icons.add_comment_outlined),
          tooltip: aiT('ai.chat.new_conversation', 'New conversation'),
          onPressed: _chat.working ? null : _chat.newChat,
        ),
        IconButton(
          icon: const Icon(Icons.history),
          tooltip: aiT('ai.chat.history', 'History'),
          onPressed: _chat.busy ? null : _openHistory,
        ),
      ],
      child: Column(
        children: [
          Expanded(child: _buildMessageList(context)),
          _buildInputBar(context),
        ],
      ),
    );
  }

  Widget _buildMessageList(BuildContext context) {
    final messages = _chat.messages;
    if (messages.isEmpty) {
      return _chat.working
          ? const Center(child: CircularProgressIndicator())
          : _buildEmptyState(context);
    }
    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.all(AppSpacing.md),
      itemCount: messages.length,
      itemBuilder: (context, index) => _buildMessage(context, messages[index]),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.auto_awesome_outlined,
                size: 48, color: AppColors.primary),
            const SizedBox(height: AppSpacing.md),
            Text(
              aiT('ai.chat.title', 'AI Assistant'),
              style: Theme.of(context).textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              aiT('ai.mobile.empty_hint',
                  'Ask about your records, tasks or how something works.'),
              style: TextStyle(color: AppColors.secondaryLabel(context)),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMessage(BuildContext context, AiChatMessage m) {
    switch (m.role) {
      case AiChatRole.note:
        return _buildNote(context, m.text);
      case AiChatRole.user:
        return _bubble(context, m.text, user: true);
      case AiChatRole.assistant:
        return _buildAnswer(context, m);
    }
  }

  Widget _buildAnswer(BuildContext context, AiChatMessage m) {
    final muted = AppColors.secondaryLabel(context);
    final waiting = m.streaming && m.text.isEmpty && !m.hasRunningStep;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (m.steps.isNotEmpty)
            _AiStepsBlock(
              // Open while the model still works without any text; folded to
              // "N steps" once the answer starts.
              key: ValueKey('steps-${identityHashCode(m)}-${m.text.isEmpty && m.streaming}'),
              steps: m.steps,
              initiallyOpen: m.streaming && m.text.isEmpty,
            ),
          if (waiting)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation(AppColors.primary),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Text(aiT('ai.chat.typing', 'typing…'),
                      style: TextStyle(color: muted)),
                ],
              ),
            ),
          if (m.text.isNotEmpty) _bubble(context, m.text, user: false, padded: false),
          if (m.stopped)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.stop_circle_outlined, size: 14, color: muted),
                  const SizedBox(width: 4),
                  Text(
                    aiT('ai.chat.stopped', 'stopped'),
                    key: const Key('ai_stopped_mark'),
                    style: TextStyle(
                        color: muted, fontSize: 12, fontStyle: FontStyle.italic),
                  ),
                ],
              ),
            ),
          if (m.isError)
            m.isCreditDenial
                ? _buildCreditNotice(context, m)
                : Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.xs),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.error_outline,
                            size: 18, color: AppColors.error),
                        const SizedBox(width: AppSpacing.xs),
                        Expanded(
                          child: Text(
                            m.errorText!,
                            key: const Key('ai_error_text'),
                            style: const TextStyle(color: AppColors.error),
                          ),
                        ),
                      ],
                    ),
                  ),
          if (m.sources.isNotEmpty) _AiSourcesBlock(message: m),
          for (final action in m.pendingActions)
            _buildActionCard(context, m, action),
        ],
      ),
    );
  }

  Widget _bubble(BuildContext context, String text,
      {required bool user, bool padded = true}) {
    final card = Align(
      alignment: user ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * (user ? 0.78 : 0.9),
        ),
        child: AppCard(
          variant: user ? AppCardVariant.filled : AppCardVariant.outlined,
          backgroundColor:
              user ? AppColors.primary : AppColors.cardBackground(context),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm,
          ),
          // Plain text on purpose: an answer is never rendered as HTML.
          child: SelectableText(
            text,
            style: TextStyle(
              color: user ? Colors.white : AppColors.primaryLabel(context),
            ),
          ),
        ),
      ),
    );
    if (!padded) return card;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: card,
    );
  }

  /// Refused on plan / balance / daily limit / licence: the server's reason
  /// and, when it sent them, what is left. Not retried.
  Widget _buildCreditNotice(BuildContext context, AiChatMessage m) {
    final left = m.credits?.totalRemaining;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: AppCard(
        key: const Key('ai_credit_notice'),
        variant: AppCardVariant.outlined,
        borderColor: AppColors.warning,
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.toll_outlined,
                    size: 18, color: AppColors.warning),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(
                    aiT('ai.mobile.credit_title', 'AI is not available right now'),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(m.errorText!),
            if (left != null) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                aiT('ai.mobile.credit_remaining', 'Credits left: {{count}}',
                    params: {'count': left}),
                style: TextStyle(
                    color: AppColors.secondaryLabel(context), fontSize: 13),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildActionCard(
    BuildContext context,
    AiChatMessage message,
    AiPendingAction action,
  ) {
    final resolved = message.resolvedActions.contains(action.id);
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: AppCard(
        variant: AppCardVariant.outlined,
        borderColor: AppColors.warning,
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.bolt, size: 18, color: AppColors.warning),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(
                    action.name.isNotEmpty
                        ? action.name
                        : aiT('ai.action.confirm_title',
                            'Action needs your confirmation'),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            if (action.summary.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                action.summary,
                style: TextStyle(color: AppColors.secondaryLabel(context)),
              ),
            ],
            const SizedBox(height: AppSpacing.sm),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: resolved || _chat.busy
                      ? null
                      : () => _chat.decide(message, action, 'cancel'),
                  child: Text(aiT('ai.action.cancel', 'Cancel')),
                ),
                const SizedBox(width: AppSpacing.sm),
                FilledButton(
                  onPressed: resolved || _chat.busy
                      ? null
                      : () => _chat.decide(message, action, 'confirm'),
                  child:
                      Text(aiT('ai.action.confirm_apply', 'Confirm and apply')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNote(BuildContext context, String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Center(
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: AppColors.secondaryLabel(context),
            fontSize: 13,
          ),
        ),
      ),
    );
  }

  Widget _buildInputBar(BuildContext context) {
    final streaming = _chat.streaming;
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.all(AppSpacing.sm),
        decoration: BoxDecoration(
          color: AppColors.cardBackground(context),
          border: Border(
            top: BorderSide(color: AppColors.separator(context)),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: TextField(
                key: const Key('ai_input'),
                controller: _inputController,
                minLines: 1,
                maxLines: 5,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _send(),
                decoration: InputDecoration(
                  hintText: aiT('ai.mobile.placeholder', 'Type your message…'),
                  border: const OutlineInputBorder(),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: AppSpacing.sm,
                  ),
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            if (streaming)
              IconButton(
                key: const Key('ai_stop'),
                onPressed: _chat.stop,
                icon: const Icon(Icons.stop_circle, color: AppColors.error),
                tooltip: aiT('ai.mobile.stop', 'Stop'),
              )
            else
              IconButton(
                key: const Key('ai_send'),
                onPressed: _chat.busy ? null : _send,
                icon: Icon(Icons.send, color: AppColors.primary),
                tooltip: aiT('ai.chat.send', 'Send'),
              ),
          ],
        ),
      ),
    );
  }
}

// ============================================
// STEPS
// ============================================

/// The turn's tool steps as short status lines ("Searching records…").
/// Shows only the step's fixed label — the stream carries no tool name,
/// argument or result, and the model's reasoning is never sent.
class _AiStepsBlock extends StatefulWidget {
  final List<AiChatStep> steps;
  final bool initiallyOpen;

  const _AiStepsBlock({
    super.key,
    required this.steps,
    required this.initiallyOpen,
  });

  @override
  State<_AiStepsBlock> createState() => _AiStepsBlockState();
}

class _AiStepsBlockState extends State<_AiStepsBlock> {
  late bool _open = widget.initiallyOpen;

  @override
  Widget build(BuildContext context) {
    final muted = AppColors.secondaryLabel(context);
    final steps = widget.steps;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!widget.initiallyOpen)
            InkWell(
              key: const Key('ai_steps_toggle'),
              onTap: () => setState(() => _open = !_open),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(_open ? Icons.expand_less : Icons.expand_more,
                        size: 16, color: muted),
                    const SizedBox(width: 4),
                    Text(
                      aiT('ai.mobile.steps_count', '{{count}} steps',
                          params: {'count': steps.length}),
                      style: TextStyle(color: muted, fontSize: 13),
                    ),
                  ],
                ),
              ),
            ),
          if (_open)
            for (final s in steps)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    SizedBox(width: 16, height: 16, child: _icon(s, muted)),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        aiT(s.labelKey, _fallback(s.kind)),
                        style: TextStyle(color: muted, fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }

  Widget _icon(AiChatStep s, Color muted) {
    switch (s.state) {
      case AiStepState.running:
        return CircularProgressIndicator(
          strokeWidth: 2,
          valueColor: AlwaysStoppedAnimation(AppColors.primary),
        );
      case AiStepState.ok:
        return const Icon(Icons.check, size: 16, color: AppColors.success);
      case AiStepState.failed:
        return const Icon(Icons.error_outline, size: 16, color: AppColors.warning);
      case AiStepState.stopped:
        return Icon(Icons.remove, size: 16, color: muted);
    }
  }

  static String _fallback(String kind) {
    switch (kind) {
      case 'retrieve_context':
        return 'Looking for related records';
      case 'search_records':
        return 'Searching records';
      case 'search_documents':
        return 'Searching documents';
      case 'search_help':
        return 'Reading help articles';
      case 'query_data':
        return 'Calculating data';
      case 'read_mail_calendar':
        return 'Reading mail / calendar';
      case 'check_completeness':
        return 'Checking what is missing in the passport';
      case 'propose_action':
        return 'Preparing an action for your confirmation';
    }
    return 'Working';
  }
}

// ============================================
// SOURCES
// ============================================

/// The answer's sources, folded: first what the model searched for, then the
/// grounding records under "related records". Titles are tenant data and are
/// drawn as plain text only.
class _AiSourcesBlock extends StatefulWidget {
  final AiChatMessage message;
  const _AiSourcesBlock({required this.message});

  @override
  State<_AiSourcesBlock> createState() => _AiSourcesBlockState();
}

class _AiSourcesBlockState extends State<_AiSourcesBlock> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final muted = AppColors.secondaryLabel(context);
    final m = widget.message;
    final search = m.searchSources;
    final related = m.contextSources;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            key: const Key('ai_sources_toggle'),
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(_open ? Icons.expand_less : Icons.expand_more,
                      size: 16, color: muted),
                  const SizedBox(width: 4),
                  Text(
                    aiT('ai.mobile.sources_count', 'Sources ({{count}})',
                        params: {'count': m.sources.length}),
                    style: TextStyle(color: muted, fontSize: 13),
                  ),
                ],
              ),
            ),
          ),
          if (_open) ...[
            if (search.isNotEmpty) ...[
              _heading(aiT('ai.source.search', 'Found by search'), muted),
              for (final s in search) _row(context, s, muted),
            ],
            if (related.isNotEmpty) ...[
              _heading(aiT('ai.source.context', 'Related records'), muted),
              for (final s in related) _row(context, s, muted),
            ],
          ],
        ],
      ),
    );
  }

  Widget _heading(String text, Color muted) => Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 2),
        child: Text(text,
            style: TextStyle(
                color: muted, fontSize: 12, fontWeight: FontWeight.w600)),
      );

  Widget _row(BuildContext context, AiAnswerSource s, Color muted) {
    final help = s.ref?.type == 'help';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(help ? Icons.menu_book_outlined : Icons.description_outlined,
              size: 16, color: muted),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              s.section == null ? s.title : '${s.title} — ${s.section}',
              style: const TextStyle(fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }
}
