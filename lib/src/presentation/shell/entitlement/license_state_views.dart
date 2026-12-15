import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_typography.dart';

/// Çeviri fonksiyonu (shell `LocalizationService.translate` geçirir; testte sahte).
typedef LicenseTranslate = String Function(String key);

/// Lisans durum görünümlerinin kullandığı anahtarlar. Hepsi `keywords` tablosunda
/// web shell ile ORTAK (web `ReadOnlyBannerComponent` / not-licensed sayfası).
class LicenseKeys {
  LicenseKeys._();

  static const readOnlyTitle = 'entitlement.read_only.title';
  static const readOnlyDetail = 'entitlement.read_only.detail';
  static const readOnlyUntil = 'entitlement.read_only.until';
  static const readOnlyBilling = 'entitlement.read_only.billing';

  static const lockedTitle = 'not_licensed.title';
  static const lockedMessage = 'not_licensed.message';
  static const lockedBilling = 'not_licensed.billing';
  static const lockedRetry = 'not_licensed.retry';
  static const lockedSignOut = 'not_licensed.sign_out';

  // Slice 4 (trial / licence lapse on mobile). New `mobile.license.*` keys; [fallbacks] keep the
  // English text until the keywords are applied, so a raw key never shows.
  static const trialDaysOne = 'mobile.license.trial_days_one';
  static const trialDaysOther = 'mobile.license.trial_days_other';
  static const trialEndingDetail = 'mobile.license.trial_ending_detail';
  static const trialEndedTitle = 'mobile.license.trial_ended_title';
  static const trialEndedDetail = 'mobile.license.trial_ended_detail';
  static const readOnlyUntilDate = 'mobile.license.read_only_until_date';
  static const lockedTrialTitle = 'mobile.license.locked_trial_title';
  static const dataDeletion = 'mobile.license.data_deletion';
  static const deletionRequested = 'mobile.license.deletion_requested';
  static const manageOnWeb = 'mobile.license.manage_on_web';
  static const askAdmin = 'mobile.license.ask_admin';
  static const writeRefusedReadOnly = 'mobile.license.write_refused_read_only';
  static const writeRefusedLocked = 'mobile.license.write_refused_locked';

  /// English fallbacks of the `mobile.license.*` keys (`{{days}}` / `{{date}}` are filled by the widgets).
  static const Map<String, String> fallbacks = {
    trialDaysOne: '1 day left in your free trial',
    trialDaysOther: '{{days}} days left in your free trial',
    trialEndingDetail:
        'Your data stays safe. When the trial ends you can still view it, but changes pause until a plan is chosen.',
    trialEndedTitle: 'Your free trial has ended',
    trialEndedDetail:
        'You can view and export your data. Changes are paused until a plan is chosen.',
    readOnlyUntilDate: 'Read-only until {{date}}.',
    lockedTrialTitle: 'Your free trial has ended and access is locked',
    dataDeletion:
        'Your data will be deleted on {{date}} unless a plan is chosen before then.',
    deletionRequested: 'Deletion of your data has been requested.',
    manageOnWeb:
        'Manage your subscription on the web (Account, then Subscription).',
    askAdmin: 'Ask a workspace admin to choose a plan.',
    writeRefusedReadOnly:
        'This workspace is read-only because its subscription has ended, so the change was not saved.',
    writeRefusedLocked:
        'This workspace is locked because its subscription has ended, so the change was not saved.',
  };
}

String _fill(String text, Map<String, Object> params) {
  var out = text;
  params.forEach((k, v) {
    out = out.replaceAll('{{$k}}', '$v');
  });
  return out;
}

/// Hint under a lapse notice: admins manage the plan on the web (no in-app purchase, no prices);
/// everyone else is told to ask an admin.
Widget _lapseHint(LicenseTranslate translate, bool isAdmin, Brightness brightness) {
  return Text(
    translate(isAdmin ? LicenseKeys.manageOnWeb : LicenseKeys.askAdmin),
    key: const Key('license-lapse-hint'),
    style: AppTypography.footnote.copyWith(
      color: AppColors.textPrimary(brightness),
    ),
  );
}

/// "N days left in your free trial": shown in the last days of a running trial (state is still full).
class TrialEndingBanner extends StatelessWidget {
  final LicenseTranslate translate;
  final int daysLeft;
  final bool isAdmin;

  const TrialEndingBanner({
    super.key,
    required this.translate,
    required this.daysLeft,
    this.isAdmin = false,
  });

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final title = daysLeft == 1
        ? translate(LicenseKeys.trialDaysOne)
        : _fill(translate(LicenseKeys.trialDaysOther), {'days': daysLeft});
    return Semantics(
      liveRegion: true,
      container: true,
      child: Material(
        key: const Key('license-trial-ending-banner'),
        color: AppColors.warning.withValues(alpha: 0.14),
        child: SafeArea(
          top: false,
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 2),
                  child: Icon(Icons.hourglass_bottom,
                      size: 20, color: AppColors.warning),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: AppTypography.subhead.copyWith(
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary(brightness),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        translate(LicenseKeys.trialEndingDetail),
                        style: AppTypography.footnote.copyWith(
                          color: AppColors.textPrimary(brightness),
                        ),
                      ),
                      const SizedBox(height: 2),
                      _lapseHint(translate, isAdmin, brightness),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Salt-okunur (grace) bandı: lisans bitti, veriler güvende ve okunabilir, yazma
/// sunucuda reddedilir; fatura/abonelik bir dokunuş uzakta.
class ReadOnlyLicenseBanner extends StatelessWidget {
  final LicenseTranslate translate;

  /// Biçimlendirilmiş grace bitiş tarihi (yoksa gösterilmez).
  final String? graceUntilText;
  final VoidCallback? onBilling;

  /// The licence lapsed because the trial ended (the text says so).
  final bool trialEnded;

  /// Tenant admins get the "manage on the web" hint; others "ask an admin".
  final bool isAdmin;

  /// Formatted date the data is deleted on, when the server states one.
  final String? deletionDateText;

  /// A deletion of the tenant's data was requested.
  final bool deletionRequested;

  const ReadOnlyLicenseBanner({
    super.key,
    required this.translate,
    this.graceUntilText,
    this.onBilling,
    this.trialEnded = false,
    this.isAdmin = false,
    this.deletionDateText,
    this.deletionRequested = false,
  });

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final detail = StringBuffer(translate(
        trialEnded ? LicenseKeys.trialEndedDetail : LicenseKeys.readOnlyDetail));
    if (graceUntilText != null && graceUntilText!.isNotEmpty) {
      if (trialEnded) {
        detail.write(
            ' ${_fill(translate(LicenseKeys.readOnlyUntilDate), {'date': graceUntilText!})}');
      } else {
        detail
            .write(' ${translate(LicenseKeys.readOnlyUntil)} $graceUntilText');
      }
    }
    if (deletionDateText != null && deletionDateText!.isNotEmpty) {
      detail.write(
          ' ${_fill(translate(LicenseKeys.dataDeletion), {'date': deletionDateText!})}');
    }
    if (deletionRequested) {
      detail.write(' ${translate(LicenseKeys.deletionRequested)}');
    }
    return Semantics(
      liveRegion: true,
      container: true,
      child: Material(
        key: const Key('license-read-only-banner'),
        color: AppColors.warning.withValues(alpha: 0.14),
        child: SafeArea(
          top: false,
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 2),
                  child: Icon(Icons.lock_clock_outlined,
                      size: 20, color: AppColors.warning),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        translate(trialEnded
                            ? LicenseKeys.trialEndedTitle
                            : LicenseKeys.readOnlyTitle),
                        style: AppTypography.subhead.copyWith(
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary(brightness),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        detail.toString(),
                        style: AppTypography.footnote.copyWith(
                          color: AppColors.textPrimary(brightness),
                        ),
                      ),
                      const SizedBox(height: 2),
                      _lapseHint(translate, isAdmin, brightness),
                    ],
                  ),
                ),
                if (onBilling != null)
                  TextButton(
                    onPressed: onBilling,
                    child: Text(translate(LicenseKeys.readOnlyBilling)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Kilitli lisans ekranı: ürün ekranlarının yerini alır. Hesap/abonelik, tekrar
/// deneme ve çıkış her zaman erişilebilir kalır (ödemek isteyen müşteri çıkışsız
/// bir sayfaya kapatılmaz).
class LicenseLockedView extends StatelessWidget {
  final LicenseTranslate translate;
  final VoidCallback? onBilling;
  final VoidCallback? onRetry;
  final VoidCallback? onSignOut;

  /// Yenileme sürüyor mu (tekrar dene butonu meşgul).
  final bool busy;

  /// The lock follows an ended trial (own title).
  final bool trialEnded;
  final bool isAdmin;

  /// Formatted date the data is deleted on, when the server states one.
  final String? deletionDateText;

  /// A deletion of the tenant's data was requested.
  final bool deletionRequested;

  const LicenseLockedView({
    super.key,
    required this.translate,
    this.onBilling,
    this.onRetry,
    this.onSignOut,
    this.busy = false,
    this.trialEnded = false,
    this.isAdmin = false,
    this.deletionDateText,
    this.deletionRequested = false,
  });

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return Center(
      key: const Key('license-locked-view'),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_outline,
                  size: 56, color: AppColors.warning),
              const SizedBox(height: 16),
              Text(
                translate(trialEnded
                    ? LicenseKeys.lockedTrialTitle
                    : LicenseKeys.lockedTitle),
                textAlign: TextAlign.center,
                style: AppTypography.title3.copyWith(
                  color: AppColors.textPrimary(brightness),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                translate(LicenseKeys.lockedMessage),
                textAlign: TextAlign.center,
                style: AppTypography.body.copyWith(
                  color: AppColors.secondaryLabel(context),
                ),
              ),
              if (deletionDateText != null && deletionDateText!.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  _fill(translate(LicenseKeys.dataDeletion),
                      {'date': deletionDateText!}),
                  key: const Key('license-data-deletion'),
                  textAlign: TextAlign.center,
                  style: AppTypography.footnote.copyWith(
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary(brightness),
                  ),
                ),
              ],
              if (deletionRequested) ...[
                const SizedBox(height: 8),
                Text(
                  translate(LicenseKeys.deletionRequested),
                  key: const Key('license-deletion-requested'),
                  textAlign: TextAlign.center,
                  style: AppTypography.footnote.copyWith(
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary(brightness),
                  ),
                ),
              ],
              const SizedBox(height: 8),
              _lapseHint(translate, isAdmin, brightness),
              const SizedBox(height: 24),
              if (onBilling != null)
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: onBilling,
                    icon: const Icon(Icons.account_circle_outlined),
                    label: Text(translate(LicenseKeys.lockedBilling)),
                  ),
                ),
              if (onRetry != null) ...[
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: busy ? null : onRetry,
                    icon: busy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh),
                    label: Text(translate(LicenseKeys.lockedRetry)),
                  ),
                ),
              ],
              if (onSignOut != null) ...[
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: onSignOut,
                  icon: const Icon(Icons.logout),
                  label: Text(translate(LicenseKeys.lockedSignOut)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
