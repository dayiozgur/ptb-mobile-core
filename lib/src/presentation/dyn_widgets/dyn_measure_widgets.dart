import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import 'dyn_widget_helpers.dart';
import 'dyn_widget_i18n.dart';
import '../../core/localization/translate_or.dart';

/// Colour variants of the threshold bands (web `DisplayVariant`).
enum DynVariant { primary, success, warning, danger }

/// Shared maths of gauge / progress (port of web `widget-display.util`).
class DynMeasure {
  DynMeasure._();

  /// Numeric values of [field] (or of the first numeric column) per row.
  static List<num> series(List<Map<String, dynamic>> rows, String? field) {
    final out = <num>[];
    for (final row in rows) {
      final key = (field != null && field.isNotEmpty)
          ? field
          : DynWidgetHelpers.firstNumericKey(row);
      if (key == null) continue;
      final n = DynWidgetHelpers.toNum(row[key]);
      if (n != null && row[key] is! bool) out.add(n);
    }
    return out;
  }

  /// One number out of the rows; null when nothing is numeric.
  /// [agg]: sum (default) | avg | last | max | min.
  static num? measure(
    List<Map<String, dynamic>> rows,
    String? field,
    String? agg,
  ) {
    final nums = series(rows, field);
    if (nums.isEmpty) return null;
    switch (agg) {
      case 'avg':
        return (nums.reduce((a, b) => a + b) / nums.length * 100).round() /
            100;
      case 'last':
        return nums.last;
      case 'max':
        return nums.reduce(math.max);
      case 'min':
        return nums.reduce(math.min);
      default:
        return nums.reduce((a, b) => a + b);
    }
  }

  static (num?, num?) _ordered(num? warn, num? danger, bool highGood) {
    if (warn == null || danger == null) return (warn, danger);
    final lo = math.min(warn, danger);
    final hi = math.max(warn, danger);
    return highGood ? (hi, lo) : (lo, hi);
  }

  /// Variant of a value against warning / critical thresholds.
  static DynVariant variant(
    num? value,
    num? warnAt,
    num? dangerAt, {
    bool highGood = false,
  }) {
    if (value == null || (warnAt == null && dangerAt == null)) {
      return DynVariant.primary;
    }
    final (warn, danger) = _ordered(warnAt, dangerAt, highGood);
    if (highGood) {
      if (danger != null && value <= danger) return DynVariant.danger;
      if (warn != null && value <= warn) return DynVariant.warning;
      return DynVariant.success;
    }
    if (danger != null && value > danger) return DynVariant.danger;
    if (warn != null && value > warn) return DynVariant.warning;
    return DynVariant.success;
  }

  /// Ascending bands `(upTo, variant)` of a range; [] without thresholds.
  static List<(num, DynVariant)> bands(
    num min,
    num max,
    num? warnAt,
    num? dangerAt, {
    bool highGood = false,
  }) {
    if (!(max > min) || (warnAt == null && dangerAt == null)) return const [];
    num clamp(num n) => n < min ? min : (n > max ? max : n);
    final (warn, danger) = _ordered(warnAt, dangerAt, highGood);
    final out = <(num, DynVariant)>[];
    void push(num upTo, DynVariant v) {
      final last = out.isEmpty ? min : out.last.$1;
      if (upTo > last) out.add((upTo, v));
    }

    if (highGood) {
      if (danger != null) push(clamp(danger), DynVariant.danger);
      if (warn != null) push(clamp(warn), DynVariant.warning);
      push(max, DynVariant.success);
    } else {
      if (warn != null) push(clamp(warn), DynVariant.success);
      if (danger != null) {
        push(clamp(danger), warn != null ? DynVariant.warning : DynVariant.success);
      }
      push(max, danger != null ? DynVariant.danger : DynVariant.warning);
    }
    return out;
  }

  static Color color(DynVariant v) {
    switch (v) {
      case DynVariant.success:
        return AppColors.success;
      case DynVariant.warning:
        return AppColors.warning;
      case DynVariant.danger:
        return AppColors.error;
      case DynVariant.primary:
        return AppColors.primary;
    }
  }

  static String variantText(DynVariant v) {
    switch (v) {
      case DynVariant.success:
        return DynI18n.t('widgets.display.band_normal', tOr('mobile.ui.normal', 'Normal'));
      case DynVariant.warning:
        return DynI18n.t('widgets.display.band_warning', 'Warning');
      case DynVariant.danger:
        return DynI18n.t('widgets.display.band_critical', tOr('mobile.ui.critical', 'Critical'));
      case DynVariant.primary:
        return '';
    }
  }

  /// Number (+ unit) in the UI locale.
  static String format(num v, String unit) => DynWidgetHelpers.formatNumber(
        v,
        suffix: unit.isEmpty ? null : ' $unit',
      );

  /// Share (1 = 100 %) as a whole percentage in the UI locale.
  static String percent(double share) {
    final f = NumberFormat.percentPattern(DynWidgetHelpers.locale)
      ..maximumFractionDigits = 0;
    return f.format(share);
  }

  /// "Target X · N reached"; '' without value / target (or a 0 target).
  static String targetText(num? value, num? target, String unit) {
    if (value == null || target == null || target == 0) return '';
    return DynI18n.t(
      'widgets.gauge.target',
      'Target {{target}} · {{percent}} reached',
      params: {
        'target': format(target, unit),
        'percent': percent(value / target),
      },
    );
  }
}

/// Gauge widget (`gauge`): one value on a dial between `min` and `max`, with
/// warning/critical bands and an optional `target` line.
///
/// Config (same as web): `value` (fixed, used when [hasSource] is false),
/// `valueField`, `valueAgg`, `min`, `max`, `unit`, `warnAt`, `dangerAt`,
/// `direction` (`high_bad` default | `high_good`), `target`.
class DynGaugeWidget extends StatelessWidget {
  final List<Map<String, dynamic>> rows;
  final Map<String, dynamic> config;

  /// True when the value comes from a data source (rows), false = `config.value`.
  final bool hasSource;

  /// Widget name, read by screen readers together with the value.
  final String? label;

  const DynGaugeWidget(
    this.rows,
    this.config, {
    super.key,
    this.hasSource = true,
    this.label,
  });

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final textPrimary = AppColors.textPrimary(brightness);
    final textSecondary = AppColors.textSecondary(brightness);

    final num? value = hasSource
        ? DynMeasure.measure(rows, DynWidgetHelpers.readString(config, 'valueField'),
            DynWidgetHelpers.readString(config, 'valueAgg'))
        : DynWidgetHelpers.readNum(config, 'value');
    final min = DynWidgetHelpers.readNum(config, 'min') ?? 0;
    var max = DynWidgetHelpers.readNum(config, 'max') ?? 100;
    if (!(max > min)) max = min + 100;
    final highGood = config['direction'] == 'high_good';
    final unit = DynWidgetHelpers.readString(config, 'unit') ?? '';
    final warnAt = DynWidgetHelpers.readNum(config, 'warnAt');
    final dangerAt = DynWidgetHelpers.readNum(config, 'dangerAt');
    final bands = DynMeasure.bands(min, max, warnAt, dangerAt, highGood: highGood);
    final variant =
        DynMeasure.variant(value, warnAt, dangerAt, highGood: highGood);
    final target = DynWidgetHelpers.readNum(config, 'target');
    final targetLine = DynMeasure.targetText(value, target?.toDouble(), unit);

    final noValue = DynI18n.t(
      hasSource && rows.isEmpty ? 'widgets.display.no_rows' : 'widgets.gauge.no_value',
      hasSource && rows.isEmpty ? 'No data to show.' : 'No value yet',
    );
    final valueText = value == null ? '—' : DynMeasure.format(value, unit);
    final bandText = value == null ? '' : DynMeasure.variantText(variant);

    final name = label ?? '';
    final semantics = [
      if (name.isNotEmpty) name,
      value == null ? noValue : valueText,
      if (bandText.isNotEmpty) bandText,
      if (targetLine.isNotEmpty) targetLine,
    ].join(' — ');

    final fraction = value == null
        ? 0.0
        : ((value - min) / (max - min)).clamp(0.0, 1.0).toDouble();

    return Semantics(
      container: true,
      label: semantics,
      child: ExcludeSemantics(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 120,
              width: 220,
              child: CustomPaint(
                painter: _GaugePainter(
                  fraction: fraction,
                  hasValue: value != null,
                  track: AppColors.border(brightness),
                  valueColor: DynMeasure.color(variant),
                  bands: [
                    for (final b in bands)
                      ((b.$1 - min) / (max - min), DynMeasure.color(b.$2)),
                  ],
                ),
                child: Align(
                  alignment: const Alignment(0, 0.55),
                  child: Text(
                    valueText,
                    style: AppTypography.withColor(AppTypography.title3, textPrimary),
                  ),
                ),
              ),
            ),
            SizedBox(
              width: 220,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(DynWidgetHelpers.formatNumber(min),
                      style: AppTypography.withColor(AppTypography.caption1, textSecondary)),
                  Text(DynWidgetHelpers.formatNumber(max),
                      style: AppTypography.withColor(AppTypography.caption1, textSecondary)),
                ],
              ),
            ),
            if (value == null) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(noValue,
                  style: AppTypography.withColor(AppTypography.footnote, textSecondary)),
            ],
            if (targetLine.isNotEmpty) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                targetLine,
                textAlign: TextAlign.center,
                style: AppTypography.withColor(AppTypography.footnote, textSecondary),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _GaugePainter extends CustomPainter {
  final double fraction;
  final bool hasValue;
  final Color track;
  final Color valueColor;

  /// `(upToFraction, colour)` ascending.
  final List<(double, Color)> bands;

  _GaugePainter({
    required this.fraction,
    required this.hasValue,
    required this.track,
    required this.valueColor,
    required this.bands,
  });

  static const double _stroke = 14;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = math.min(size.width / 2, size.height) - _stroke / 2;
    final center = Offset(size.width / 2, size.height - _stroke / 2);
    final rect = Rect.fromCircle(center: center, radius: radius);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _stroke
      ..strokeCap = StrokeCap.butt;

    // Track (the whole 180° arc), tinted per band when bands exist.
    paint.color = track;
    canvas.drawArc(rect, math.pi, math.pi, false, paint);
    var from = 0.0;
    for (final b in bands) {
      paint.color = b.$2.withValues(alpha: 0.35);
      canvas.drawArc(rect, math.pi + math.pi * from, math.pi * (b.$1 - from), false, paint);
      from = b.$1;
    }
    if (hasValue && fraction > 0) {
      paint
        ..color = valueColor
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(rect, math.pi, math.pi * fraction, false, paint);
    }
  }

  @override
  bool shouldRepaint(_GaugePainter old) =>
      old.fraction != fraction ||
      old.hasValue != hasValue ||
      old.track != track ||
      old.valueColor != valueColor ||
      old.bands != bands;
}

/// Progress widget (`progress`): a value against a target (`max` = 100 %) as a
/// bar. Config: `value`, `valueField`, `valueAgg`, `max`, `unit`, `warnAt`,
/// `dangerAt`, `direction` (`high_good` default | `high_bad`).
class DynProgressWidget extends StatelessWidget {
  final List<Map<String, dynamic>> rows;
  final Map<String, dynamic> config;
  final bool hasSource;
  final String? label;

  const DynProgressWidget(
    this.rows,
    this.config, {
    super.key,
    this.hasSource = true,
    this.label,
  });

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final textPrimary = AppColors.textPrimary(brightness);
    final textSecondary = AppColors.textSecondary(brightness);

    final num? value = hasSource
        ? DynMeasure.measure(rows, DynWidgetHelpers.readString(config, 'valueField'),
            DynWidgetHelpers.readString(config, 'valueAgg'))
        : DynWidgetHelpers.readNum(config, 'value');

    if (value == null) {
      final hint = DynI18n.t(
        hasSource ? 'widgets.display.no_rows' : 'widgets.gauge.no_value',
        hasSource ? 'No data to show.' : 'No value yet',
      );
      return Semantics(
        container: true,
        liveRegion: true,
        label: hint,
        child: ExcludeSemantics(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
            child: Center(
              child: Text(hint,
                  style: AppTypography.withColor(AppTypography.footnote, textSecondary)),
            ),
          ),
        ),
      );
    }

    final targetRaw = DynWidgetHelpers.readNum(config, 'max') ?? 100;
    final max = targetRaw > 0 ? targetRaw : 100;
    final unit = DynWidgetHelpers.readString(config, 'unit') ?? '';
    final highGood = config['direction'] != 'high_bad';
    final variant = DynMeasure.variant(
      value,
      DynWidgetHelpers.readNum(config, 'warnAt'),
      DynWidgetHelpers.readNum(config, 'dangerAt'),
      highGood: highGood,
    );
    final fraction = (value / max).clamp(0.0, 1.0).toDouble();
    final text = DynI18n.t(
      'widgets.progress.of',
      '{{value}} of {{max}}',
      params: {
        'value': DynWidgetHelpers.formatNumber(value),
        'max': DynMeasure.format(max, unit),
      },
    );
    final name = label ?? '';
    final bandText = DynMeasure.variantText(variant);
    final semantics = [
      if (name.isNotEmpty) name,
      text,
      DynMeasure.percent(fraction),
      if (bandText.isNotEmpty) bandText,
    ].join(' — ');

    return Semantics(
      container: true,
      label: semantics,
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(text,
                      style: AppTypography.withColor(AppTypography.headline, textPrimary)),
                ),
                Text(DynMeasure.percent(fraction),
                    style: AppTypography.withColor(AppTypography.footnote, textSecondary)),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
            ClipRRect(
              borderRadius: BorderRadius.circular(AppSpacing.radiusFull),
              child: LinearProgressIndicator(
                value: fraction,
                minHeight: 8,
                backgroundColor: AppColors.border(brightness),
                valueColor: AlwaysStoppedAnimation<Color>(DynMeasure.color(variant)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
