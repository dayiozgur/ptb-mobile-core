import 'package:flutter/material.dart';

import '../../../core/di/service_locator.dart';
import '../../../core/localization/localization_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_typography.dart';

/// Keyword of the hint text (DB `keywords`, dotted).
const String kSampleDataHintKey = 'sample_data.mobile.hint';

/// Built-in English text used until the keyword is live.
const String kSampleDataHintFallbackEn =
    'Nothing here yet? An admin can add example records in the web app with '
    '"Try with sample data", and remove them any time on the web.';

/// Read-only hint under an EMPTY list: the web app offers "Örnek veriyle dene"
/// (sample data, FixFlow + CRM). There is deliberately NO action button on
/// mobile — seeding and removing sample data is a web-only, admin-only action.
class SampleDataHint extends StatelessWidget {
  const SampleDataHint({super.key, this.fallback = kSampleDataHintFallbackEn});

  /// Text shown while the keyword is not live (the app passes its own
  /// language, like the other `*T(key, fallback)` helpers).
  final String fallback;

  /// The resolved text (keyword, else [fallback]).
  static String resolve(String fallback) {
    if (sl.isRegistered<LocalizationService>()) {
      final v = sl<LocalizationService>().translate(kSampleDataHintKey);
      if (v.isNotEmpty && v != kSampleDataHintKey) return v;
    }
    return fallback;
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return Padding(
      padding: AppSpacing.allMd,
      child: Container(
        key: const ValueKey('sample-data-hint'),
        padding: AppSpacing.allMd,
        decoration: BoxDecoration(
          color: AppColors.primary.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.lightbulb_outline, size: 20, color: AppColors.primary),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                resolve(fallback),
                style: AppTypography.footnote
                    .copyWith(color: AppColors.textSecondary(brightness)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
