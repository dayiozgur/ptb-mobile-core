import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/connectivity/offline_sync_service.dart';
import '../../core/localization/translate_or.dart';
import 'offline_pending_indicator.dart' show offlineWriteName;

/// Tells the person what the server refused of the writes that had waited on
/// this phone — each once. What was typed stands in a dialog, to be copied,
/// until the person closes it; a write without a text of its own is one line.
Future<void> showRefusedWrites(
    BuildContext context, OfflineSyncService sync) async {
  final refused = sync.takeUnseenRejections();
  final typed = [for (final r in refused) if (r.typed != null) r];
  // One notice per reason, not one per queued write.
  final messages = {
    for (final r in refused)
      if (r.typed == null) r.message,
  };
  if (messages.isNotEmpty) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      content: Text(messages.join('\n')),
      duration: const Duration(seconds: 8),
    ));
  }
  if (typed.isEmpty) return;
  await showDialog<void>(
    context: context,
    barrierDismissible: false, // a tap beside it must not lose the text
    builder: (_) => _RefusedWritesDialog(typed),
  );
  for (final r in typed) {
    await sync.dismissRejection(r.operation.id);
  }
}

class _RefusedWritesDialog extends StatelessWidget {
  const _RefusedWritesDialog(this.refused);

  final List<RejectedOperation> refused;

  @override
  Widget build(BuildContext context) => AlertDialog(
        scrollable: true,
        title: Text(tOr('offline.refused.title', 'Not accepted by the server')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, r) in refused.indexed) ...[
              if (i > 0) const Divider(height: 24),
              _Refused(r),
            ],
          ],
        ),
        actions: [
          TextButton(
            key: const Key('refused_writes_close'),
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tOr('common.close', 'Close')),
          ),
        ],
      );
}

class _Refused extends StatelessWidget {
  const _Refused(this.refused);

  final RejectedOperation refused;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final typed = refused.typed!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(offlineWriteName(refused.operation),
            style: theme.textTheme.titleSmall),
        const SizedBox(height: 4),
        Text(refused.message),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(8),
          ),
          child: SelectableText(typed),
        ),
        TextButton.icon(
          key: ValueKey('refused_copy_${refused.operation.id}'),
          icon: const Icon(Icons.copy_outlined),
          label: Text(tOr('offline.refused.copy', 'Copy what I typed')),
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: typed));
            if (!context.mounted) return;
            ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                SnackBar(content: Text(tOr('common.copied', 'Copied'))));
          },
        ),
      ],
    );
  }
}
