import 'package:flutter/material.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

/// Settings → Offline: tells how many queued changes of ANOTHER account wait on
/// this device (they are never sent here) and lets the user discard them after
/// a confirmation. Draws nothing when none wait or the queue is not available.
class OfflineSettingsSection extends StatefulWidget {
  /// Test seam (default: `sl<OfflineSyncService>()` when registered).
  final OfflineSyncService? sync;

  const OfflineSettingsSection({super.key, this.sync});

  @override
  State<OfflineSettingsSection> createState() => _OfflineSettingsSectionState();
}

class _OfflineSettingsSectionState extends State<OfflineSettingsSection> {
  int _count = 0;
  bool _busy = false;

  OfflineSyncService? get _sync {
    final s = widget.sync ??
        (sl.isRegistered<OfflineSyncService>()
            ? sl<OfflineSyncService>()
            : null);
    return (s != null && s.isInitialized) ? s : null;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = _sync;
    if (s == null) return;
    try {
      final n = await s.foreignHeldCount;
      if (mounted) setState(() => _count = n);
    } catch (_) {/* queue closed: show nothing new */}
  }

  Future<void> _discard() async {
    final s = _sync;
    if (s == null || _busy) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tOr('mobile.offline.discard_title',
            'Discard changes from another account?')),
        content: Text(tOr('mobile.offline.discard_confirm',
            'These changes were made by another account on this device and have not been sent. They will be deleted and cannot be recovered.')),
        actions: [
          TextButton(
            key: const ValueKey('offline.foreign.cancel'),
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tOr('common.cancel', 'Cancel')),
          ),
          TextButton(
            key: const ValueKey('offline.foreign.confirm'),
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            child: Text(tOr('mobile.offline.discard', 'Discard')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      await s.discardForeign();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_count <= 0) return const SizedBox.shrink();
    final text = _count == 1
        ? tOr('mobile.offline.foreign_one',
            '1 change from another account is waiting')
        : tOr('mobile.offline.foreign_other',
            '{{count}} changes from another account are waiting',
            params: {'count': _count});
    return Column(
      key: const ValueKey('offline.foreign.section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AppSectionHeader(title: tOr('mobile.offline.section_title', 'Offline')),
        const SizedBox(height: AppSpacing.sm),
        AppCard(
          child: AppListTile(
            leading: Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppColors.warning.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.schedule_send_outlined,
                  color: AppColors.warning),
            ),
            title: text,
            subtitle: tOr('mobile.offline.foreign_hint',
                'Kept for up to 30 days and never sent from this account.'),
            trailing: TextButton(
              key: const ValueKey('offline.foreign.discard'),
              onPressed: _busy ? null : _discard,
              child: Text(tOr('mobile.offline.discard', 'Discard')),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
      ],
    );
  }
}
