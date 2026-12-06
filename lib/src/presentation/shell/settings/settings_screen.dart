import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

import 'offline_settings_section.dart';

/// A public legal page of the web app (`<web origin>/legal/<slug>`).
class _LegalLink {
  final String slug;
  final String labelKey;
  final IconData icon;
  final Uri url;
  const _LegalLink(this.slug, this.labelKey, this.icon, this.url);
}

class SettingsScreen extends StatefulWidget {
  /// Shell sekmesi olarak gömülüyse kendi AppBar'ını çizmez (global chrome).
  final bool embedded;
  const SettingsScreen({super.key, this.embedded = false});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _biometricEnabled = false;
  late AppThemeMode _themeMode;
  UserProfile? _profile;
  String? _avatarUrl;

  @override
  void initState() {
    super.initState();
    _themeMode = themeService.themeMode;
    _loadSettings();
    _loadProfile();
    _loadVersion();
  }

  /// Installed version shown under "Version" (`1.0.0 (3)`); "—" until known.
  String _version = '—';

  Future<void> _loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (!mounted) return;
      setState(() => _version = info.buildNumber.isEmpty
          ? info.version
          : '${info.version} (${info.buildNumber})');
    } catch (_) {
      // plugin unavailable (tests / unsupported platform) → keep "—"
    }
  }

  /// Privacy policy and terms of service on the app's web origin. Empty when
  /// the app has not configured one ([InAppRoute.webOrigin]).
  List<_LegalLink> get _legalLinks {
    final privacy = InAppRoute.webUrlFor('/legal/privacy-policy');
    final terms = InAppRoute.webUrlFor('/legal/terms-of-service');
    return [
      if (privacy != null)
        _LegalLink('privacy-policy', 'legal.links.privacy_policy',
            Icons.privacy_tip_outlined, privacy),
      if (terms != null)
        _LegalLink('terms-of-service', 'legal.links.terms_of_service',
            Icons.description_outlined, terms),
    ];
  }

  /// Public account-deletion page on the app's web origin
  /// (`/legal/account-deletion`); null when no origin is configured.
  Uri? get _accountDeletionUrl =>
      InAppRoute.webUrlFor('/legal/account-deletion');

  /// "Delete my account": explains what happens, then opens the public web
  /// page in the browser. Deliberately independent of the server endpoint —
  /// the request itself is filed on that page.
  Future<void> _confirmAccountDeletion(Uri url) async {
    final loc = sl<LocalizationService>();
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(loc.translate('settings.delete_account.title')),
        content: Text(loc.translate('settings.delete_account.explanation')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(loc.translate('common.cancel')),
          ),
          TextButton(
            key: const ValueKey('settings.delete_account.continue'),
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            child: Text(loc.translate('settings.delete_account.continue')),
          ),
        ],
      ),
    );
    if (go == true && mounted) await _openLegal(url);
  }

  Future<void> _revokeAiConsent() async {
    await sl<AiConsentService>().revoke();
    if (!mounted) return;
    AppSnackbar.showSuccess(context,
        message: sl<LocalizationService>().translate('ai.consent.revoked'));
  }

  Future<void> _openLegal(Uri url) async {
    final ok = await ComingSoonScreen.openOnWeb(url);
    if (!ok && mounted) {
      AppSnackbar.showError(context,
          message: sl<LocalizationService>()
              .translate('common.web_only.open_failed'));
    }
  }

  Future<void> _loadSettings() async {
    final biometric = await authService.isBiometricLoginEnabled();
    setState(() {
      _biometricEnabled = biometric;
    });
  }

  /// Profil kimliğini Profil Hub ile aynı kaynaktan yükler: bundle + signed
  /// avatar URL (ham `avatar_url` public-URL'de 403 döner).
  Future<void> _loadProfile() async {
    final profile = await sl<ProfileService>().getProfileBundle();
    final avatar =
        await sl<FileStorageService>().getAvatarUrl(profile?.avatarUrl);
    if (!mounted) return;
    setState(() {
      _profile = profile;
      _avatarUrl = avatar;
    });
  }

  Future<void> _handleLogout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(sl<LocalizationService>().translate('settings.logout')),
        content: Text(
            sl<LocalizationService>().translate('settings.logout_confirm')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(
                sl<LocalizationService>().translate('common.cancel_ascii')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            child: Text(sl<LocalizationService>().translate('settings.logout')),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await CoreInitializer.signOut();
      if (mounted) {
        context.go('/login');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = authService.currentUser;

    return AppScaffold(
      title: sl<LocalizationService>().translate('settings.title'),
      showAppBar: !widget.embedded,
      showBackButton: !widget.embedded,
      onBack: widget.embedded ? null : () => context.go('/main'),
      child: SingleChildScrollView(
        padding: AppSpacing.screenPadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Profile section
            AppSectionHeader(
                title: sl<LocalizationService>().translate('profile.title')),
            const SizedBox(height: AppSpacing.sm),
            AppCard(
              child: InkWell(
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const ProfileHubScreen(),
                  ),
                ),
                child: Padding(
                  padding: AppSpacing.cardInsets,
                  child: Row(
                    children: [
                      AppAvatar(
                        imageUrl: _avatarUrl,
                        name: _profile?.displayName ?? user?.email ?? 'User',
                        size: AppAvatarSize.large,
                      ),
                      const SizedBox(width: AppSpacing.md),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _profile?.displayName ??
                                  user?.email ??
                                  sl<LocalizationService>()
                                      .translate('settings.user_fallback'),
                              style: AppTypography.headline,
                            ),
                            Text(
                              _profile?.email ?? user?.email ?? '',
                              style: AppTypography.subheadline.copyWith(
                                color: AppColors.secondaryLabel(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Icon(Icons.chevron_right,
                          color: AppColors.secondaryLabel(context)),
                    ],
                  ),
                ),
              ),
            ),

            const SizedBox(height: AppSpacing.lg),

            // Offline: other accounts' held writes (hidden when none)
            const OfflineSettingsSection(),

            // Integrations section — connect Microsoft (Outlook / Teams / OneDrive)
            AppSectionHeader(
                title:
                    sl<LocalizationService>().translate('integrations.title')),
            const SizedBox(height: AppSpacing.sm),
            AppCard(
              child: AppListTile(
                leading: const Icon(Icons.cloud_sync_outlined),
                title: sl<LocalizationService>()
                    .translate('integrations.ms.title'),
                subtitle: sl<LocalizationService>()
                    .translate('integrations.ms.subtitle'),
                showChevron: true,
                showDivider: false,
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const MicrosoftIntegrationScreen(),
                  ),
                ),
              ),
            ),

            const SizedBox(height: AppSpacing.lg),

            // Security section
            AppSectionHeader(
                title:
                    sl<LocalizationService>().translate('settings.security')),
            const SizedBox(height: AppSpacing.sm),
            AppCard(
              child: Column(
                children: [
                  AppListTile(
                    leading: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(Icons.lock_outline, color: AppColors.primary),
                    ),
                    title: sl<LocalizationService>()
                        .translate('settings.change_password'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _showChangePasswordDialog(),
                  ),
                  Divider(height: 1, color: AppColors.separator(context)),
                  AppListTile(
                    key: const ValueKey('settings.my_devices'),
                    leading: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(Icons.devices_outlined,
                          color: AppColors.primary),
                    ),
                    title: tOr('mobile.devices.title', 'My devices'),
                    subtitle: tOr('mobile.devices.subtitle',
                        'Where your account is signed in'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const MyDevicesScreen(),
                      ),
                    ),
                  ),
                  Divider(height: 1, color: AppColors.separator(context)),
                  FutureBuilder<bool>(
                    future: authService.isBiometricAvailable(),
                    builder: (context, snapshot) {
                      if (snapshot.data != true) return const SizedBox.shrink();
                      return AppListTile(
                        leading: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Colors.green.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(Icons.fingerprint,
                              color: Colors.green),
                        ),
                        title: sl<LocalizationService>()
                            .translate('settings.biometric_login'),
                        subtitle: sl<LocalizationService>()
                            .translate('settings.biometric_subtitle'),
                        trailing: Switch.adaptive(
                          value: _biometricEnabled,
                          onChanged: (value) async {
                            if (value) {
                              await authService.enableBiometricLogin();
                            } else {
                              await authService.disableBiometricLogin();
                            }
                            setState(() => _biometricEnabled = value);
                          },
                          activeThumbColor: AppColors.primary,
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),

            const SizedBox(height: AppSpacing.lg),

            // Preferences section
            AppSectionHeader(
                title: sl<LocalizationService>()
                    .translate('settings.preferences')),
            const SizedBox(height: AppSpacing.sm),
            AppCard(
              child: Column(
                children: [
                  AppListTile(
                    leading: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.blue.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(Icons.language, color: Colors.blue),
                    ),
                    title: _languageLabel(),
                    subtitle:
                        sl<LocalizationService>().currentLocale.displayName,
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () async {
                      await showLanguagePicker(context);
                      if (mounted) setState(() {});
                    },
                  ),
                  Divider(height: 1, color: AppColors.separator(context)),
                  AppListTile(
                    leading: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.indigo.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(Icons.palette, color: Colors.indigo),
                    ),
                    title:
                        sl<LocalizationService>().translate('settings.theme'),
                    subtitle: _getThemeName(_themeMode),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => _showThemeSelector(),
                  ),
                  Divider(height: 1, color: AppColors.separator(context)),
                  AppListTile(
                    leading: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.red.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(Icons.notifications, color: Colors.red),
                    ),
                    title: sl<LocalizationService>()
                        .translate('settings.notifications'),
                    trailing: const Icon(Icons.chevron_right),
                    // Category × channel preferences stored on the server
                    // (the old switch here changed nothing).
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const NotificationPreferencesScreen(),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: AppSpacing.lg),

            // Data Management
            AppSectionHeader(
                title: sl<LocalizationService>()
                    .translate('settings.data_management')),
            const SizedBox(height: AppSpacing.sm),
            AppCard(
              child: Column(
                children: [
                  AppListTile(
                    leading: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.teal.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(Icons.cached, color: Colors.teal),
                    ),
                    title: sl<LocalizationService>()
                        .translate('settings.clear_cache_ascii'),
                    subtitle: sl<LocalizationService>()
                        .translate('settings.clear_cache_subtitle'),
                    onTap: () async {
                      await cacheManager.clear();
                      if (context.mounted) {
                        AppSnackbar.showSuccess(
                          context,
                          message: sl<LocalizationService>()
                              .translate('settings.clear_cache_success_ascii'),
                        );
                      }
                    },
                  ),
                  Divider(height: 1, color: AppColors.separator(context)),
                  AppListTile(
                    key: const ValueKey('settings.ai_consent.revoke'),
                    leading: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(Icons.auto_awesome_outlined,
                          color: AppColors.primary),
                    ),
                    title: sl<LocalizationService>()
                        .translate('ai.consent.revoke'),
                    subtitle: sl<LocalizationService>()
                        .translate('ai.consent.revoke_sub'),
                    onTap: _revokeAiConsent,
                  ),
                  // Account deletion (Apple 5.1.1(v), Google Play account
                  // deletion policy): explained here, requested on the public
                  // web page of the app's own host.
                  if (_accountDeletionUrl != null) ...[
                    Divider(height: 1, color: AppColors.separator(context)),
                    AppListTile(
                      key: const ValueKey('settings.delete_account'),
                      leading: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: AppColors.error.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(Icons.person_remove_outlined,
                            color: AppColors.error),
                      ),
                      title: sl<LocalizationService>()
                          .translate('settings.delete_account.title'),
                      subtitle: sl<LocalizationService>()
                          .translate('settings.delete_account.subtitle'),
                      trailing: const Icon(Icons.open_in_new, size: 18),
                      onTap: () =>
                          _confirmAccountDeletion(_accountDeletionUrl!),
                    ),
                  ],
                ],
              ),
            ),

            const SizedBox(height: AppSpacing.lg),

            // About
            AppSectionHeader(
                title: sl<LocalizationService>()
                    .translate('settings.about_ascii')),
            const SizedBox(height: AppSpacing.sm),
            AppCard(
              child: Column(
                children: [
                  AppListTile(
                    leading: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(Icons.info_outline, color: AppColors.primary),
                    ),
                    title:
                        sl<LocalizationService>().translate('settings.version'),
                    // The installed version, not a hardcoded one.
                    subtitle: _version,
                  ),
                  // Privacy policy / terms: public pages of the web app
                  // (`/legal/<slug>`). Both stores expect the policy to be
                  // reachable from inside the app.
                  for (final link in _legalLinks) ...[
                    Divider(height: 1, color: AppColors.separator(context)),
                    AppListTile(
                      key: ValueKey('settings.legal.${link.slug}'),
                      leading: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.grey.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(link.icon, color: Colors.grey),
                      ),
                      title: sl<LocalizationService>().translate(link.labelKey),
                      trailing: const Icon(Icons.open_in_new, size: 18),
                      onTap: () => _openLegal(link.url),
                    ),
                  ],
                  Divider(height: 1, color: AppColors.separator(context)),
                  AppListTile(
                    leading: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.grey.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Icon(Icons.help_outline, color: Colors.grey),
                    ),
                    title: sl<LocalizationService>()
                        .translate('settings.help_support'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () {
                      AppSnackbar.showInfo(context,
                          message: sl<LocalizationService>()
                              .translate('settings.help_coming_soon'));
                    },
                  ),
                ],
              ),
            ),

            const SizedBox(height: AppSpacing.xl),

            // Logout button
            AppButton(
              label: sl<LocalizationService>().translate('settings.logout'),
              variant: AppButtonVariant.destructive,
              icon: Icons.logout,
              onPressed: _handleLogout,
            ),

            const SizedBox(height: AppSpacing.xl),
          ],
        ),
      ),
    );
  }

  /// "Dil / Language" satır etiketi — DB keyword'ü varsa onu, yoksa 'Dil'
  /// fallback'ini kullanır (keyword henüz eklenmemişse ham anahtar sızmasın).
  String _languageLabel() {
    const key = 'settings.language';
    final value = sl<LocalizationService>().translate(key);
    return value == key ? 'Dil' : value;
  }

  String _getThemeName(AppThemeMode mode) {
    switch (mode) {
      case AppThemeMode.system:
        return sl<LocalizationService>().translate('settings.theme_system');
      case AppThemeMode.light:
        return sl<LocalizationService>()
            .translate('settings.theme_light_ascii');
      case AppThemeMode.dark:
        return sl<LocalizationService>().translate('settings.theme_dark');
    }
  }

  void _showThemeSelector() {
    showModalBottomSheet(
      context: context,
      builder: (context) => AppBottomSheet(
        title: sl<LocalizationService>().translate('settings.theme_select'),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _ThemeOption(
              icon: Icons.brightness_auto,
              title:
                  sl<LocalizationService>().translate('settings.theme_system'),
              subtitle: sl<LocalizationService>()
                  .translate('settings.theme_system_subtitle'),
              isSelected: _themeMode == AppThemeMode.system,
              onTap: () async {
                await themeService.setThemeMode(AppThemeMode.system);
                setState(() => _themeMode = AppThemeMode.system);
                if (context.mounted) Navigator.pop(context);
              },
            ),
            Divider(height: 1, color: AppColors.separator(context)),
            _ThemeOption(
              icon: Icons.light_mode,
              title: sl<LocalizationService>()
                  .translate('settings.theme_light_ascii'),
              subtitle: sl<LocalizationService>()
                  .translate('settings.theme_light_subtitle'),
              isSelected: _themeMode == AppThemeMode.light,
              onTap: () async {
                await themeService.setThemeMode(AppThemeMode.light);
                setState(() => _themeMode = AppThemeMode.light);
                if (context.mounted) Navigator.pop(context);
              },
            ),
            Divider(height: 1, color: AppColors.separator(context)),
            _ThemeOption(
              icon: Icons.dark_mode,
              title: sl<LocalizationService>().translate('settings.theme_dark'),
              subtitle: sl<LocalizationService>()
                  .translate('settings.theme_dark_subtitle'),
              isSelected: _themeMode == AppThemeMode.dark,
              onTap: () async {
                await themeService.setThemeMode(AppThemeMode.dark);
                setState(() => _themeMode = AppThemeMode.dark);
                if (context.mounted) Navigator.pop(context);
              },
            ),
            const SizedBox(height: AppSpacing.lg),
          ],
        ),
      ),
    );
  }

  /// Şifre değişikliği sonucunu (başarı hariç) okunabilir metne çevirir.
  /// Rate-limit ve ağ/diğer hatalar ASLA "yanlış şifre" olarak gösterilmez.
  String _passwordChangeError(PasswordChangeOutcome outcome) {
    switch (outcome) {
      case PasswordChangeOutcome.wrongCurrentPassword:
        return sl<LocalizationService>().tr('settings.current_password_wrong');
      case PasswordChangeOutcome.samePassword:
        return sl<LocalizationService>()
            .tr('settings.password_same_as_current');
      case PasswordChangeOutcome.weakPassword:
        return sl<LocalizationService>().tr('settings.password_weak');
      case PasswordChangeOutcome.rateLimited:
        return sl<LocalizationService>().tr('settings.password_rate_limited');
      case PasswordChangeOutcome.reauthenticationNeeded:
        return sl<LocalizationService>().tr('profile.password_reauth_required');
      case PasswordChangeOutcome.mfaRequired:
        return sl<LocalizationService>()
            .tr('account.security.password.mfa_required');
      case PasswordChangeOutcome.mfaCodeInvalid:
        return sl<LocalizationService>()
            .tr('auth.mfa.email_error_invalid_code');
      case PasswordChangeOutcome.success:
      case PasswordChangeOutcome.networkError:
      case PasswordChangeOutcome.sessionMissing:
      case PasswordChangeOutcome.failed:
        return sl<LocalizationService>().tr('settings.password_update_failed');
    }
  }

  /// Self-servis şifre değişikliği: mevcut şifre zorunlu ve sunucuya karşı
  /// doğrulanır (`changePasswordVerified`, CRA F-108).
  void _showChangePasswordDialog() {
    final currentController = TextEditingController();
    final newController = TextEditingController();
    final confirmController = TextEditingController();
    final formKey = GlobalKey<FormState>();
    String? currentError;
    String? newError;
    String? formError;
    bool submitting = false;
    // MFA (authenticator) step-up: shown only after the server answered
    // `insufficient_aal` for this account (verified TOTP + AAL1 session).
    final mfaController = TextEditingController();
    bool needMfa = false;
    String? mfaError;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) => SecureScreenGuard(
          // MASVS-STORAGE: the change-password sheet is protected while it is open.
          child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(sheetContext).viewInsets.bottom,
          ),
          child: AppBottomSheet(
            title: sl<LocalizationService>().tr('settings.change_password'),
            child: Padding(
              padding: AppSpacing.screenPadding,
              child: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AppPasswordField(
                      key: const Key('settings.password.current'),
                      controller: currentController,
                      label: sl<LocalizationService>()
                          .tr('settings.current_password'),
                      validator: (value) {
                        if (value == null || value.isEmpty) {
                          return sl<LocalizationService>()
                              .tr('settings.current_password_required');
                        }
                        return currentError;
                      },
                    ),
                    const SizedBox(height: AppSpacing.md),
                    AppPasswordField(
                      key: const Key('settings.password.new'),
                      controller: newController,
                      label:
                          sl<LocalizationService>().tr('settings.new_password'),
                      validator: (value) {
                        final base = Validators.password()(value);
                        if (base != null) return base;
                        if (value == currentController.text) {
                          return _passwordChangeError(
                              PasswordChangeOutcome.samePassword);
                        }
                        return newError;
                      },
                    ),
                    const SizedBox(height: AppSpacing.md),
                    AppPasswordField(
                      key: const Key('settings.password.confirm'),
                      controller: confirmController,
                      label: sl<LocalizationService>()
                          .tr('settings.new_password_confirm'),
                      validator: (value) {
                        if (value != newController.text) {
                          return sl<LocalizationService>()
                              .tr('settings.passwords_not_match');
                        }
                        return null;
                      },
                    ),
                    if (needMfa) ...[
                      const SizedBox(height: AppSpacing.md),
                      AppTextField(
                        key: const Key('settings.password.mfa_code'),
                        controller: mfaController,
                        label:
                            sl<LocalizationService>().tr('auth.mfa.code_label'),
                        keyboardType: TextInputType.number,
                        maxLength: 6,
                        validator: (value) {
                          if (value == null || value.trim().isEmpty) {
                            return sl<LocalizationService>().tr(
                                'account.security.password.mfa_code_required');
                          }
                          return mfaError;
                        },
                      ),
                    ],
                    if (formError != null) ...[
                      const SizedBox(height: AppSpacing.md),
                      Text(
                        formError!,
                        style: TextStyle(
                            color: Theme.of(sheetContext).colorScheme.error),
                      ),
                    ],
                    const SizedBox(height: AppSpacing.lg),
                    AppButton(
                      label: sl<LocalizationService>()
                          .tr('settings.update_password'),
                      isLoading: submitting,
                      onPressed: submitting
                          ? null
                          : () async {
                              setSheetState(() {
                                currentError = null;
                                newError = null;
                                formError = null;
                                mfaError = null;
                              });
                              if (!(formKey.currentState?.validate() ??
                                  false)) {
                                return;
                              }
                              setSheetState(() => submitting = true);
                              final result = needMfa
                                  ? await authService.changePasswordVerified(
                                      currentPassword: currentController.text,
                                      newPassword: newController.text,
                                      mfaCode: mfaController.text.trim(),
                                    )
                                  : await authService.changePasswordVerified(
                                      currentPassword: currentController.text,
                                      newPassword: newController.text,
                                    );
                              if (!sheetContext.mounted) return;
                              setSheetState(() => submitting = false);
                              switch (result.outcome) {
                                case PasswordChangeOutcome.success:
                                  Navigator.pop(sheetContext);
                                  if (!mounted) return;
                                  AppSnackbar.showSuccess(
                                    context,
                                    message: sl<LocalizationService>()
                                        .tr('settings.password_updated'),
                                  );
                                case PasswordChangeOutcome.wrongCurrentPassword:
                                  currentError =
                                      _passwordChangeError(result.outcome);
                                  formKey.currentState?.validate();
                                case PasswordChangeOutcome.samePassword:
                                case PasswordChangeOutcome.weakPassword:
                                  newError =
                                      _passwordChangeError(result.outcome);
                                  formKey.currentState?.validate();
                                case PasswordChangeOutcome.mfaRequired:
                                  // Ask for the authenticator code and let the
                                  // user submit again (nothing was changed).
                                  setSheetState(() {
                                    needMfa = true;
                                    formError =
                                        _passwordChangeError(result.outcome);
                                  });
                                case PasswordChangeOutcome.mfaCodeInvalid:
                                  mfaError =
                                      _passwordChangeError(result.outcome);
                                  formKey.currentState?.validate();
                                case PasswordChangeOutcome
                                      .reauthenticationNeeded:
                                case PasswordChangeOutcome.rateLimited:
                                case PasswordChangeOutcome.networkError:
                                case PasswordChangeOutcome.sessionMissing:
                                case PasswordChangeOutcome.failed:
                                  setSheetState(() => formError =
                                      _passwordChangeError(result.outcome));
                              }
                            },
                    ),
                    const SizedBox(height: AppSpacing.md),
                  ],
                ),
              ),
            ),
          ),
          ),
        ),
      ),
    );
  }
}

class _ThemeOption extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool isSelected;
  final VoidCallback onTap;

  const _ThemeOption({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return AppListTile(
      leading: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: (isSelected ? AppColors.primary : Colors.grey)
              .withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(
          icon,
          color: isSelected ? AppColors.primary : Colors.grey,
        ),
      ),
      title: title,
      subtitle: subtitle,
      trailing: isSelected ? Icon(Icons.check, color: AppColors.primary) : null,
      onTap: onTap,
    );
  }
}
