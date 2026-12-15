import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:protoolbag_core/protoolbag_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Erişim Talebi (Waitlist) ekranı — platform-nötr.
///
/// Invite-only: açık kayıt yoktur. Bu ekran talebi `submit-access-request`
/// Edge Function'ı ile gönderir (`access_requests`'a doğrudan yazılmaz: anon
/// INSERT yetkisi 2026-11-12'de kaldırıldı). Payload web ile aynı:
/// platform_code = AKTİF platform kodu, source='login' (EF yalnız
/// login|website|console kabul eder), language = uygulama dili,
/// status varsayılan 'pending'). Talep yönetici tarafından incelenir;
/// onaylanırsa davet gönderilir.
///
/// Platform kodu [PlatformContext.activePlatformCode]'dan gelir: her örnek app
/// `main()` içinde runApp'ten ÖNCE `setActivePlatform(..., code: ...)` çağırır
/// (CRM/PHR/PMP); PMS app'i çağırmaz ve PlatformContext varsayılanı 'PMS'dir.
/// Bkz. [resolveAccessRequestPlatformCode].
/// `access_requests.platform_code` değeri: aktif platform kodu (büyük harf,
/// `platforms.code` ile aynı biçim — canlı satırlar PMP/PHR/FIXFLOW).
///
/// Geri dönüş: PlatformContext yoksa/kod boşsa [PlatformContext.defaultPlatformId]
/// ile aynı platform olan 'PMS' — PlatformContext'in kendi varsayılanı da budur,
/// yani bu yalnız DI kurulmamış/bozuk durumda devreye girer.
String resolveAccessRequestPlatformCode(PlatformContext? platformContext) {
  final code = platformContext?.activePlatformCode?.trim();
  if (code == null || code.isEmpty) return 'PMS';
  return code.toUpperCase();
}

class RequestAccessScreen extends StatefulWidget {
  const RequestAccessScreen({super.key});

  @override
  State<RequestAccessScreen> createState() => _RequestAccessScreenState();
}

class _RequestAccessScreenState extends State<RequestAccessScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _companyController = TextEditingController();
  final _phoneController = TextEditingController();
  final _messageController = TextEditingController();
  bool _isLoading = false;

  String _t(String key) => sl<LocalizationService>().translate(key);

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _companyController.dispose();
    _phoneController.dispose();
    _messageController.dispose();
    super.dispose();
  }

  Future<void> _handleRequestAccess() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isLoading = true);
    try {
      final outcome = await AccessRequestService(
        supabase: Supabase.instance.client,
      ).submit(
        email: _emailController.text,
        fullName: _nameController.text,
        company: _companyController.text,
        phone: _phoneController.text,
        message: _messageController.text,
        platformCode: resolveAccessRequestPlatformCode(
          sl.isRegistered<PlatformContext>() ? sl<PlatformContext>() : null,
        ),
        language: localizationService.currentLocale.languageCode,
      );

      if (!mounted) return;
      if (outcome != AccessRequestOutcome.ok) {
        AppSnackbar.showError(
          context,
          message: _t(AccessRequestService.messageKeyFor(outcome)),
        );
        return;
      }

      _showConfirmation();
    } catch (e) {
      Logger.error('Access request failed', e);
      if (mounted) {
        AppSnackbar.showError(context, message: _t('auth.request_access.error'));
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  void _showConfirmation() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Row(
          children: [
            Icon(Icons.mark_email_read, color: AppColors.primary),
            const SizedBox(width: AppSpacing.sm),
            Expanded(child: Text(_t('auth.request_access.received_title'))),
          ],
        ),
        content: Text(_t('auth.request_access.received_message')),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              context.go('/login');
            },
            child: Text(_t('common.ok')),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: _t('auth.request_access.title'),
      showBackButton: true,
      onBack: () => context.go('/login'),
      child: SingleChildScrollView(
        padding: AppSpacing.screenPadding,
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: AppSpacing.lg),
              Text(
                _t('auth.request_access.heading'),
                style: AppTypography.largeTitle,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                _t('auth.request_access.subheading'),
                style: AppTypography.subheadline.copyWith(
                  color: AppColors.secondaryLabel(context),
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: AppSpacing.xl),

              AppTextField(
                controller: _nameController,
                label: _t('auth.request_access.full_name'),
                prefixIcon: Icons.person_outline,
                enabled: !_isLoading,
                validator: Validators.required(
                    _t('auth.request_access.full_name_required')),
                textCapitalization: TextCapitalization.words,
              ),
              const SizedBox(height: AppSpacing.md),

              AppEmailField(
                controller: _emailController,
                enabled: !_isLoading,
              ),
              const SizedBox(height: AppSpacing.md),

              AppTextField(
                controller: _companyController,
                label: _t('auth.request_access.company'),
                prefixIcon: Icons.business_outlined,
                enabled: !_isLoading,
              ),
              const SizedBox(height: AppSpacing.md),

              AppTextField(
                controller: _phoneController,
                label: _t('auth.request_access.phone'),
                prefixIcon: Icons.phone_outlined,
                keyboardType: TextInputType.phone,
                enabled: !_isLoading,
              ),
              const SizedBox(height: AppSpacing.md),

              AppTextField(
                controller: _messageController,
                label: _t('auth.request_access.message'),
                prefixIcon: Icons.message_outlined,
                maxLines: 3,
                enabled: !_isLoading,
              ),
              const SizedBox(height: AppSpacing.lg),

              AppButton(
                label: _t('auth.request_access.submit'),
                onPressed: _isLoading ? null : _handleRequestAccess,
                isLoading: _isLoading,
              ),
              const SizedBox(height: AppSpacing.xl),
            ],
          ),
        ),
      ),
    );
  }
}
