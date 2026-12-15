import 'package:flutter/material.dart';

import '../../../core/di/service_locator.dart';
import '../../../core/form/field_access.dart';
import '../../../core/localization/localization_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';

String _t(String key, String fallback) {
  if (!sl.isRegistered<LocalizationService>()) return fallback;
  final v = sl<LocalizationService>().translate(key);
  return v == key ? fallback : v;
}

/// "Locked" pill (lock icon + text) for a record in a locked status — web
/// `record-locked-badge`. Screen readers hear the badge text and the hint.
class RecordLockBadge extends StatelessWidget {
  /// Changes the spoken hint for a person who may unlock.
  final bool canUnlock;

  const RecordLockBadge({super.key, this.canUnlock = false});

  @override
  Widget build(BuildContext context) {
    final label = _t(FieldAccessKeys.lockBadge, 'Locked');
    final hint = canUnlock
        ? _t(FieldAccessKeys.unlockHint,
            'The record is locked; you can edit it because you are allowed to unlock.')
        : _t(FieldAccessKeys.lockHint,
            'This record is in a locked status; its fields cannot be changed. You can still change its status.');
    return Semantics(
      key: const ValueKey('record-locked-badge'),
      container: true,
      label: label,
      hint: hint,
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm, vertical: AppSpacing.xxs),
          decoration: BoxDecoration(
            color: AppColors.warning.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(AppSpacing.radiusFull),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock, size: 12, color: AppColors.warning),
              const SizedBox(width: AppSpacing.xxs),
              Text(
                label,
                style: AppTypography.caption2.copyWith(
                  color: AppColors.primaryLabel(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Lock badge with its explanation, for the top of a record page / form.
/// Renders nothing for a record that is not locked.
class RecordLockNotice extends StatelessWidget {
  final RecordLockState lock;

  const RecordLockNotice({super.key, required this.lock});

  @override
  Widget build(BuildContext context) {
    if (!lock.locked) return const SizedBox.shrink();
    final hint = lock.canUnlock
        ? _t(FieldAccessKeys.unlockHint,
            'The record is locked; you can edit it because you are allowed to unlock.')
        : _t(FieldAccessKeys.lockHint,
            'This record is in a locked status; its fields cannot be changed. You can still change its status.');
    return Container(
      key: const ValueKey('record-locked-notice'),
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: AppColors.warning.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
        border: Border.all(color: AppColors.warning.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          RecordLockBadge(canUnlock: lock.canUnlock),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: ExcludeSemantics(
              child: Text(
                hint,
                key: const ValueKey('record-locked-hint'),
                style: AppTypography.footnote.copyWith(
                  color: AppColors.secondaryLabel(context),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
