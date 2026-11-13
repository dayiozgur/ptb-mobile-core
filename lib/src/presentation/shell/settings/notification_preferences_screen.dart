import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show SupabaseClient;

import '../../../core/di/service_locator.dart';
import '../../../core/errors/access_errors.dart';
import '../../../core/errors/write_outcome.dart';
import '../../../core/localization/localization_service.dart';
import '../../../core/notification/notification_preferences_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../widgets/cards/app_card.dart';
import '../../widgets/feedback/app_no_access_view.dart';
import '../../widgets/navigation/app_scaffold.dart';

/// Settings → Notifications: category × channel preferences
/// (`notification_categories` / `notification_preferences`).
///
/// Locked categories are shown on and read-only; push is off and disabled
/// while in-app is off for the category; a channel a category does not use
/// has no toggle. Saving is optimistic and rolls back on a refusal. Before
/// the server migration is applied the screen only explains that every
/// notification is on.
class NotificationPreferencesScreen extends StatefulWidget {
  /// Injectable for tests; defaults to a service on the registered client.
  final NotificationPreferencesService? service;

  const NotificationPreferencesScreen({super.key, this.service});

  @override
  State<NotificationPreferencesScreen> createState() =>
      _NotificationPreferencesScreenState();
}

class _NotificationPreferencesScreenState
    extends State<NotificationPreferencesScreen> {
  late final NotificationPreferencesController _ctrl;

  @override
  void initState() {
    super.initState();
    final service = widget.service ??
        NotificationPreferencesService(supabase: sl<SupabaseClient>());
    _ctrl = NotificationPreferencesController(service)..addListener(_changed);
    _ctrl.load();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _ctrl.removeListener(_changed);
    _ctrl.dispose();
    super.dispose();
  }

  String _t(String key, [String? fallback]) {
    if (!sl.isRegistered<LocalizationService>()) return fallback ?? key;
    final v = sl<LocalizationService>().translate(key);
    return v == key ? (fallback ?? key) : v;
  }

  Future<void> _toggle(NotificationPrefCategory c, NotificationPrefChannel ch,
      bool value) async {
    final outcome = await _ctrl.toggle(c.code, ch, value);
    if (!mounted || outcome.isOk) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(outcome == WriteOutcome.denied
          ? AccessErrors.deniedActionText()
          : _t('settings.notifications.save_error',
              'The preference could not be saved; the previous value was restored.')),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: _t('settings.notifications.title', 'Notifications'),
      child: _body(context),
    );
  }

  Widget _body(BuildContext context) {
    if (_ctrl.loading) {
      return const Center(child: CircularProgressIndicator());
    }
    switch (_ctrl.availability) {
      case NotificationPrefsAvailability.failed:
        return AppLoadFailedView(
          error: null,
          message: _t('settings.notifications.load_error',
              'Notification preferences could not be loaded.'),
          onRetry: _ctrl.load,
        );
      case NotificationPrefsAvailability.notDeployed:
        return ListView(
          padding: AppSpacing.screenPadding,
          children: [
            AppCard(
              child: Padding(
                padding: AppSpacing.cardInsets,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.info_outline,
                        color: AppColors.secondaryLabel(context)),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        _t('settings.notifications.not_configurable',
                            'Personal notification preferences cannot be configured yet.'),
                        key: const ValueKey('npref-not-deployed'),
                        style: AppTypography.subhead,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      case NotificationPrefsAvailability.available:
        break;
    }
    final m = _ctrl.matrix;
    if (m.categories.isEmpty) {
      return Center(
        child: Text(_t('settings.notifications.empty',
            'No notification types are available to configure.')),
      );
    }
    return ListView(
      padding: AppSpacing.screenPadding,
      children: [
        Text(
          _t('settings.notifications.matrix_intro',
              'Choose how you want to hear about each kind of notification.'),
          style: AppTypography.footnote
              .copyWith(color: AppColors.secondaryLabel(context)),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          _t('settings.notifications.locked_hint',
              'Account security notifications and requests waiting for your approval cannot be switched off.'),
          style: AppTypography.footnote
              .copyWith(color: AppColors.secondaryLabel(context)),
        ),
        const SizedBox(height: AppSpacing.md),
        for (final c in m.categories) ...[
          _categoryCard(context, m, c),
          const SizedBox(height: AppSpacing.sm),
        ],
      ],
    );
  }

  Widget _categoryCard(BuildContext context, NotificationPreferenceMatrix m,
      NotificationPrefCategory c) {
    final desc = _t(c.descKey, '');
    final pushBlocked = c.channels.contains(NotificationPrefChannel.push) &&
        !c.locked &&
        !m.isEditable(c.code, NotificationPrefChannel.push);
    return AppCard(
      child: Padding(
        padding: AppSpacing.cardInsets,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(_t(c.titleKey, c.code),
                      style: AppTypography.headline),
                ),
                if (c.locked)
                  Text(
                    _t('settings.notifications.locked', 'Required'),
                    style: AppTypography.caption1
                        .copyWith(color: AppColors.secondaryLabel(context)),
                  ),
              ],
            ),
            if (desc.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.xxs),
              Text(desc,
                  style: AppTypography.footnote
                      .copyWith(color: AppColors.secondaryLabel(context))),
            ],
            const SizedBox(height: AppSpacing.xs),
            for (final ch in NotificationPrefChannel.values)
              _channelRow(context, m, c, ch),
            if (pushBlocked)
              Text(
                _t('settings.notifications.push_needs_in_app',
                    'Mobile push is sent only while in-app notifications are on.'),
                style: AppTypography.caption1
                    .copyWith(color: AppColors.secondaryLabel(context)),
              ),
          ],
        ),
      ),
    );
  }

  Widget _channelRow(BuildContext context, NotificationPreferenceMatrix m,
      NotificationPrefCategory c, NotificationPrefChannel ch) {
    final label = Text(_t(ch.labelKey, ch.code), style: AppTypography.body);
    if (!c.channels.contains(ch)) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
        child: Row(
          children: [
            Expanded(child: label),
            Flexible(
              child: Text(
                _t('settings.notifications.not_offered',
                    'Not sent through this channel'),
                textAlign: TextAlign.end,
                style: AppTypography.caption1
                    .copyWith(color: AppColors.tertiaryLabel(context)),
              ),
            ),
          ],
        ),
      );
    }
    final editable = m.isEditable(c.code, ch) && !_ctrl.isSaving(c.code, ch);
    return Row(
      children: [
        Expanded(child: label),
        Switch.adaptive(
          key: ValueKey('npref-${c.code}-${ch.code}'),
          value: m.effective(c.code, ch),
          onChanged: editable ? (v) => _toggle(c, ch, v) : null,
          activeThumbColor: AppColors.primary,
        ),
      ],
    );
  }
}
