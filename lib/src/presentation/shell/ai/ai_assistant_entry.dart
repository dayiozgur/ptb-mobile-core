import 'package:flutter/material.dart';

import '../../../core/ai/ai_access_service.dart';
import '../../../core/ai/ai_chat_controller.dart';
import '../../../core/di/service_locator.dart';
import 'ai_assistant_screen.dart';

/// The assistant's entry point (app-bar action of the shared shell, so every
/// app has it): shown ONLY while the server says the tenant has the AI
/// assistant ([AiAccessService.isOpen]).
///
/// Until the answer is known — and when it is "no", an error or no answer in
/// time — nothing is drawn (no show/hide flicker, and a paid feature is never
/// offered by mistake). Per-turn refusals (balance, daily limit, licence) are
/// the chat screen's job.
class AiAssistantEntryButton extends StatefulWidget {
  /// Test seam (default: `sl<AiAccessService>()`; not registered → hidden).
  final AiAccessService? access;

  /// What a tap opens (default: pushes [AiAssistantScreen]).
  final VoidCallback? onOpen;

  const AiAssistantEntryButton({super.key, this.access, this.onOpen});

  @override
  State<AiAssistantEntryButton> createState() => _AiAssistantEntryButtonState();
}

class _AiAssistantEntryButtonState extends State<AiAssistantEntryButton> {
  bool _open = false;

  AiAccessService? get _access =>
      widget.access ??
      (sl.isRegistered<AiAccessService>() ? sl<AiAccessService>() : null);

  @override
  void initState() {
    super.initState();
    final access = _access;
    if (access == null) return;
    _open = access.known ?? false;
    access.isOpen().then((open) {
      if (mounted && open != _open) setState(() => _open = open);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_open) return const SizedBox.shrink();
    return IconButton(
      key: const Key('ai_assistant_entry'),
      icon: const Icon(Icons.auto_awesome),
      tooltip: aiT('ai.chat.title', 'AI Assistant'),
      onPressed: widget.onOpen ??
          () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => const AiAssistantScreen())),
    );
  }
}
