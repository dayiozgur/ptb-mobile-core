import 'package:flutter/material.dart';

import '../../../core/di/service_locator.dart';
import '../../../core/localization/localization_service.dart';
import '../../../core/navigation/in_app_route.dart';
import '../../../core/theme/app_spacing.dart';
import '../coming_soon_screen.dart';

/// One-time consent sheet shown before the first message to the AI assistant
/// is sent. Resolves true only on "Accept".
Future<bool> showAiConsentSheet(BuildContext context) async {
  final accepted = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    isDismissible: false,
    enableDrag: false,
    builder: (_) => const _AiConsentSheet(),
  );
  return accepted == true;
}

class _AiConsentSheet extends StatelessWidget {
  const _AiConsentSheet();

  @override
  Widget build(BuildContext context) {
    final loc = sl<LocalizationService>();
    final privacy = InAppRoute.webUrlFor('/legal/privacy-policy');
    final theme = Theme.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(loc.translate('ai.consent.title'),
                style: theme.textTheme.titleLarge),
            const SizedBox(height: AppSpacing.md),
            Text(loc.translate('ai.consent.body')),
            const SizedBox(height: AppSpacing.sm),
            Text(loc.translate('ai.consent.no_ads')),
            if (privacy != null) ...[
              const SizedBox(height: AppSpacing.sm),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  key: const ValueKey('ai.consent.privacy_link'),
                  onPressed: () => ComingSoonScreen.openOnWeb(privacy),
                  child: Text(loc.translate('ai.consent.privacy')),
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.lg),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    key: const ValueKey('ai.consent.decline'),
                    onPressed: () => Navigator.of(context).pop(false),
                    child: Text(loc.translate('ai.consent.decline')),
                  ),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: FilledButton(
                    key: const ValueKey('ai.consent.accept'),
                    onPressed: () => Navigator.of(context).pop(true),
                    child: Text(loc.translate('ai.consent.accept')),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
