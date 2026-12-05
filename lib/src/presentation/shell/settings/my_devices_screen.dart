import 'package:flutter/material.dart';

import '../../../core/account/device_registry_service.dart';
import '../../../core/di/service_locator.dart';
import '../../../core/localization/translate_or.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';
import '../../../core/utils/relative_time.dart';
import '../../widgets/cards/app_card.dart';
import '../../widgets/display/app_chip.dart';
import '../../widgets/feedback/app_empty_state.dart';
import '../../widgets/feedback/app_no_access_view.dart';
import '../../widgets/feedback/app_snackbar.dart';
import '../../widgets/navigation/app_scaffold.dart';

/// Settings → My devices: where the account is signed in (device registry,
/// `account-devices`). The user renames a device and signs another device
/// out. This device is marked and cannot be signed out from here (that is
/// the normal sign-out). Before the server side is deployed the screen only
/// says the list is not available yet.
class MyDevicesScreen extends StatefulWidget {
  /// Injectable for tests; defaults to the registered service.
  final DeviceRegistryService? service;

  const MyDevicesScreen({super.key, this.service});

  @override
  State<MyDevicesScreen> createState() => _MyDevicesScreenState();
}

class _MyDevicesScreenState extends State<MyDevicesScreen> {
  late final DeviceRegistryService _svc =
      widget.service ?? sl<DeviceRegistryService>();

  bool _loading = true;
  DeviceListResult _result = const DeviceListResult(DeviceListStatus.failed);
  String? _currentId;
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final current = await _svc.currentDeviceId();
    final result = await _svc.listMine();
    if (!mounted) return;
    setState(() {
      _currentId = current;
      _result = result;
      _loading = false;
    });
  }

  String _platformName(String platform) {
    switch (platform) {
      case 'ios':
        return 'iOS';
      case 'android':
        return 'Android';
      case 'web':
        return tOr('mobile.devices.platform.web', 'Web browser');
      default:
        return platform;
    }
  }

  IconData _icon(AccountDevice d) {
    switch (d.platform) {
      case 'ios':
      case 'android':
        return Icons.smartphone_outlined;
      case 'web':
        return Icons.laptop_outlined;
      default:
        return Icons.devices_other_outlined;
    }
  }

  String _details(AccountDevice d) {
    final parts = <String>[];
    final os = [d.osName, d.osMajor].whereType<String>().join(' ').trim();
    if (os.isNotEmpty) parts.add(os);
    final app = [d.appCode, d.appVersion].whereType<String>().join(' ').trim();
    if (app.isNotEmpty) parts.add(app);
    if (d.countryCode != null && d.countryCode!.isNotEmpty) {
      parts.add(d.countryCode!);
    }
    return parts.join(' · ');
  }

  Future<void> _rename(AccountDevice d) async {
    final value = await showDialog<String>(
      context: context,
      builder: (_) => _RenameDialog(
        initial: d.label ?? '',
        hint: d.modelFamily ?? _platformName(d.platform),
      ),
    );
    if (value == null || !mounted) return;
    setState(() => _busy.add(d.id));
    final ok = await _svc.rename(d.id, value);
    if (!mounted) return;
    setState(() => _busy.remove(d.id));
    if (ok) {
      await _load();
    } else {
      AppSnackbar.showError(context,
          message: tOr('mobile.devices.rename.failed',
              'The name could not be saved.'));
    }
  }

  Future<void> _signOut(AccountDevice d) async {
    final name = d.displayName ?? _platformName(d.platform);
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tOr('mobile.devices.sign_out.title', 'Sign out device')),
        content: Text(tOr(
            'mobile.devices.sign_out.confirm',
            '"{{name}}" will be signed out. Signing in on it again needs '
                'the password.',
            params: {'name': name})),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(tOr('common.cancel', 'Cancel')),
          ),
          TextButton(
            key: const ValueKey('devices.sign_out.confirm'),
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tOr('mobile.devices.sign_out.action', 'Sign out')),
          ),
        ],
      ),
    );
    if (go != true || !mounted) return;
    setState(() => _busy.add(d.id));
    final r = await _svc.revoke(d.id);
    if (!mounted) return;
    setState(() => _busy.remove(d.id));
    switch (r) {
      case DeviceRevokeResult.ok:
      case DeviceRevokeResult.already:
        AppSnackbar.showSuccess(context,
            message: tOr('mobile.devices.sign_out.done',
                'The device was signed out.'));
        await _load();
      case DeviceRevokeResult.notFound:
        await _load();
      case DeviceRevokeResult.notAvailable:
      case DeviceRevokeResult.forbidden:
      case DeviceRevokeResult.failed:
        AppSnackbar.showError(context,
            message: tOr('mobile.devices.sign_out.failed',
                'The device could not be signed out. Try again.'));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: tOr('mobile.devices.title', 'My devices'),
      child: _body(context),
    );
  }

  Widget _body(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    switch (_result.status) {
      case DeviceListStatus.failed:
        return AppLoadFailedView(
          error: null,
          message: tOr('mobile.devices.load_failed',
              'Your devices could not be loaded.'),
          onRetry: _load,
        );
      case DeviceListStatus.notAvailable:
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
                        tOr('mobile.devices.not_available',
                            'The device list is not available yet.'),
                        key: const ValueKey('devices-not-available'),
                        style: AppTypography.subhead,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      case DeviceListStatus.available:
        break;
    }
    final devices = _result.devices;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: AppSpacing.screenPadding,
        children: [
          Text(
            tOr('mobile.devices.intro',
                'Devices where your account is signed in. Sign out a device '
                    'you do not recognise and change your password.'),
            style: AppTypography.footnote
                .copyWith(color: AppColors.secondaryLabel(context)),
          ),
          const SizedBox(height: AppSpacing.md),
          if (devices.isEmpty)
            AppEmptyState(
              icon: Icons.devices_outlined,
              title: tOr('mobile.devices.empty', 'No devices yet.'),
              compact: true,
            ),
          for (final d in devices) ...[
            _deviceCard(context, d),
            const SizedBox(height: AppSpacing.sm),
          ],
          const SizedBox(height: AppSpacing.sm),
          Text(
            tOr('mobile.devices.privacy',
                'Only the model, system and app version and, when known, the '
                    'country are kept — no serial number, IP address or '
                    'location. Entries are deleted 90 days after last use.'),
            style: AppTypography.caption1
                .copyWith(color: AppColors.tertiaryLabel(context)),
          ),
        ],
      ),
    );
  }

  Widget _deviceCard(BuildContext context, AccountDevice d) {
    final isCurrent = d.id == _currentId;
    final busy = _busy.contains(d.id);
    final name = d.displayName ?? _platformName(d.platform);
    final details = _details(d);
    final seen = d.lastSeenAt;
    return AppCard(
      key: ValueKey('device-${d.id}'),
      child: Padding(
        padding: AppSpacing.cardInsets,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(_icon(d), color: AppColors.secondaryLabel(context)),
                const SizedBox(width: AppSpacing.sm),
                Expanded(child: Text(name, style: AppTypography.headline)),
                if (isCurrent)
                  AppChip(
                    key: const ValueKey('device-current'),
                    label: tOr('mobile.devices.this_device', 'This device'),
                    color: AppColors.primary,
                    small: true,
                  )
                else if (d.isRevoked)
                  AppChip(
                    label: tOr('mobile.devices.signed_out', 'Signed out'),
                    color: AppColors.secondaryLabel(context),
                    small: true,
                  ),
              ],
            ),
            if (details.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.xxs),
              Text(details,
                  style: AppTypography.footnote
                      .copyWith(color: AppColors.secondaryLabel(context))),
            ],
            if (seen != null) ...[
              const SizedBox(height: AppSpacing.xxs),
              Text(
                tOr('mobile.devices.last_active', 'Last active {{when}}',
                    params: {'when': RelativeTime.past(seen.toLocal())}),
                style: AppTypography.caption1
                    .copyWith(color: AppColors.tertiaryLabel(context)),
              ),
            ],
            const SizedBox(height: AppSpacing.xs),
            if (busy)
              const Padding(
                padding: EdgeInsets.all(AppSpacing.xs),
                child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2)),
              )
            else
              Wrap(
                spacing: AppSpacing.sm,
                children: [
                  TextButton.icon(
                    key: ValueKey('device-rename-${d.id}'),
                    onPressed: () => _rename(d),
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: Text(tOr('mobile.devices.rename.action', 'Rename')),
                  ),
                  if (!isCurrent && !d.isRevoked)
                    TextButton.icon(
                      key: ValueKey('device-sign-out-${d.id}'),
                      style: TextButton.styleFrom(
                          foregroundColor: AppColors.error),
                      onPressed: () => _signOut(d),
                      icon: const Icon(Icons.logout, size: 18),
                      label: Text(
                          tOr('mobile.devices.sign_out.action', 'Sign out')),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// Rename dialog; owns its text controller (disposed with the dialog, after
/// the closing animation).
class _RenameDialog extends StatefulWidget {
  final String initial;
  final String hint;

  const _RenameDialog({required this.initial, required this.hint});

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tOr('mobile.devices.rename.title', 'Rename device')),
      content: TextField(
        key: const ValueKey('devices.rename.field'),
        controller: _controller,
        autofocus: true,
        maxLength: 60,
        decoration: InputDecoration(
          hintText: widget.hint,
          helperText: tOr(
              'mobile.devices.rename.hint', 'Leave empty to show the model name.'),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tOr('common.cancel', 'Cancel')),
        ),
        TextButton(
          key: const ValueKey('devices.rename.save'),
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: Text(tOr('common.save', 'Save')),
        ),
      ],
    );
  }
}
