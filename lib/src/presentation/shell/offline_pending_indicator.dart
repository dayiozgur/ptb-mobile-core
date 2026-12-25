import 'package:flutter/material.dart';

import '../../core/ai/ai_chat_controller.dart' show aiT;
import '../../core/connectivity/offline_sync_service.dart';
import '../../core/di/service_locator.dart';

/// Visible "pending" indicator of the offline write queue: an app-bar action
/// with the number of writes that still wait to be sent. Nothing is drawn
/// while the queue is empty. A tap lists them — waiting, or given up after
/// the retries (then with "try again" and "discard").
class OfflinePendingIndicator extends StatelessWidget {
  /// Test seam (default: `sl<OfflineSyncService>()`; not registered or not
  /// started → nothing is drawn).
  final OfflineSyncService? sync;

  const OfflinePendingIndicator({super.key, this.sync});

  OfflineSyncService? get _sync {
    final s = sync ??
        (sl.isRegistered<OfflineSyncService>()
            ? sl<OfflineSyncService>()
            : null);
    return (s != null && s.isInitialized) ? s : null;
  }

  @override
  Widget build(BuildContext context) {
    final s = _sync;
    if (s == null) return const SizedBox.shrink();
    return ValueListenableBuilder<int>(
      valueListenable: s.pendingCountListenable,
      builder: (context, count, _) {
        if (count <= 0) return const SizedBox.shrink();
        return IconButton(
          key: const Key('offline_pending_indicator'),
          icon: Badge.count(
            count: count,
            child: const Icon(Icons.schedule_send_outlined),
          ),
          tooltip: _t('offline.queue.title', 'Waiting to be sent'),
          onPressed: () => showOfflinePendingSheet(context, s),
        );
      },
    );
  }
}

String _t(String key, String fallback, {Map<String, Object?>? params}) =>
    aiT(key, fallback, params: params);

/// The list behind [OfflinePendingIndicator].
Future<void> showOfflinePendingSheet(
  BuildContext context,
  OfflineSyncService sync,
) {
  return showModalBottomSheet<void>(
    context: context,
    builder: (ctx) => SafeArea(child: _PendingSheet(sync: sync)),
  );
}

class _PendingSheet extends StatefulWidget {
  final OfflineSyncService sync;
  const _PendingSheet({required this.sync});

  @override
  State<_PendingSheet> createState() => _PendingSheetState();
}

class _PendingSheetState extends State<_PendingSheet> {
  List<PendingOperation> _ops = const [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    widget.sync.pendingCountListenable.addListener(_reload);
    _reload();
  }

  @override
  void dispose() {
    widget.sync.pendingCountListenable.removeListener(_reload);
    super.dispose();
  }

  Future<void> _reload() async {
    try {
      final ops = await widget.sync.getPendingOperations();
      if (mounted) setState(() => _ops = ops);
    } catch (_) {/* queue closed: the sheet keeps what it shows */}
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      await _reload();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _t('offline.queue.title', 'Waiting to be sent'),
                  style: theme.textTheme.titleMedium,
                ),
              ),
              TextButton(
                key: const Key('offline_pending_send_now'),
                onPressed: _busy || _ops.isEmpty
                    ? null
                    : () => _run(() async {
                          await widget.sync.syncPendingOperations();
                        }),
                child: Text(_t('offline.queue.send_now', 'Send now')),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            _t('offline.queue.hint',
                'Saved on this device while offline. Sent automatically when the connection is back; the server may still refuse a change.'),
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.outline),
          ),
        ),
        const SizedBox(height: 8),
        const Divider(height: 1),
        if (_ops.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(_t('offline.queue.empty', 'Nothing is waiting.')),
          )
        else
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: _ops.length,
              itemBuilder: (_, i) => _tile(context, _ops[i]),
            ),
          ),
      ],
    );
  }

  Widget _tile(BuildContext context, PendingOperation op) {
    final theme = Theme.of(context);
    final gaveUp = op.retryCount >= OfflineSyncService.maxRetries;
    final state = gaveUp
        ? _t('offline.queue.gave_up',
            'Could not be sent after several attempts.')
        : op.retryCount > 0
            ? _t('offline.queue.retrying',
                'Will be tried again (attempt {{count}}).',
                params: {'count': op.retryCount + 1})
            : _t('offline.queue.waiting', 'Waiting for a connection.');
    return ListTile(
      key: Key('offline_pending_${op.id}'),
      leading: Icon(
        gaveUp ? Icons.sync_problem : Icons.schedule_send_outlined,
        color: gaveUp ? theme.colorScheme.error : theme.colorScheme.outline,
      ),
      title: Text(offlineWriteName(op)),
      subtitle: Text(
        op.typed == null ? state : '${op.typed}\n$state',
        maxLines: 4,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: gaveUp
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  key: Key('offline_pending_retry_${op.id}'),
                  icon: const Icon(Icons.refresh),
                  tooltip: _t('offline.queue.retry', 'Try again'),
                  onPressed: _busy
                      ? null
                      : () =>
                          _run(() => widget.sync.retryOperation(op.id)),
                ),
                IconButton(
                  key: Key('offline_pending_discard_${op.id}'),
                  icon: const Icon(Icons.delete_outline),
                  tooltip: _t('offline.queue.discard', 'Discard'),
                  onPressed: _busy
                      ? null
                      : () =>
                          _run(() => widget.sync.removeOperation(op.id)),
                ),
              ],
            )
          : null,
    );
  }
}

/// What waits, in words: its kind, and the record it belongs to.
String offlineWriteName(PendingOperation op) {
  final kind = _t('offline.queue.kind.${op.entityType}', _kind(op));
  final label = op.data['label']?.toString() ?? '';
  return label.isEmpty ? kind : '$kind · $label';
}

/// English name by operation type (a keyword `offline.queue.kind.<type>` wins).
String _kind(PendingOperation op) => switch (op.entityType) {
      'fixflow.status_transition' => 'Status change',
      'fixflow.worklog' => 'Work log',
      'fixflow.wo_line' => 'Part or labour',
      'fixflow.photo' => 'Photo',
      'comment_create' => 'Comment',
      _ => switch (op.type) {
          PendingOperationType.create ||
          PendingOperationType.tableInsert =>
            'New entry',
          PendingOperationType.update ||
          PendingOperationType.genericRpc =>
            'Change',
          PendingOperationType.delete => 'Deletion',
        },
    };
