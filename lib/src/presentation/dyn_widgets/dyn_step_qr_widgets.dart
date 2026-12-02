import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import 'dyn_barcode_client.dart';
import 'dyn_record_helpers.dart';
import 'dyn_w3_common.dart';
import 'dyn_w3_model.dart';
import 'dyn_widget_i18n.dart';

/// Step indicator (`step_indicator`): an ordered list of steps with the current
/// one marked (state is also written out, never colour alone).
///
/// Config (as web): `steps` (`value | label` per line) or `entityType` (statuses
/// without cancelling ones), `currentField` (first row's column) or `current`,
/// `orientation`.
class DynStepIndicatorWidget extends StatelessWidget {
  final List<Map<String, dynamic>> rows;
  final Map<String, dynamic> config;
  final String? label;

  const DynStepIndicatorWidget(this.rows, this.config, {super.key, this.label});

  @override
  Widget build(BuildContext context) {
    final cfg = DynStepConfig.read(config);
    if (cfg.steps.isEmpty && cfg.entityType.isEmpty) {
      return DynHint(DynI18n.t('widgets.step_indicator.not_configured',
          'Add the steps, or choose a record type, in the widget settings.'));
    }
    final current = cfg.currentField.isNotEmpty && rows.isNotEmpty
        ? DynRecord.text(DynRecord.value(rows.first, cfg.currentField))
        : cfg.current;
    if (cfg.steps.isNotEmpty) return _list(context, cfg, null, current);
    return DynStatusLoader(
      entityType: cfg.entityType,
      builder: (context, statuses, loading) => loading
          ? const DynLoadingLine()
          : _list(context, cfg, statuses, current),
    );
  }

  Widget _list(BuildContext context, DynStepConfig cfg,
      List<DynStatus>? statuses, String current) {
    final result = cfg.views(statuses, current);
    if (result.steps.isEmpty) {
      return DynHint(DynI18n.t('widgets.step_indicator.no_steps',
          'This record type has no statuses yet.'));
    }
    final brightness = Theme.of(context).brightness;
    final primary = AppColors.textPrimary(brightness);
    final secondary = AppColors.textSecondary(brightness);
    final line = AppColors.border(brightness);
    final doneText =
        DynI18n.t('widgets.step_indicator.state_done', 'completed');
    final currentText =
        DynI18n.t('widgets.step_indicator.state_current', 'current step');
    final todoText =
        DynI18n.t('widgets.step_indicator.state_todo', 'not reached');

    Widget step(DynStepView s, int i) {
      final stateText = switch (s.state) {
        DynStepState.done => doneText,
        DynStepState.current => currentText,
        DynStepState.todo => todoText,
      };
      final accent = dynStatusColor(s.color) ?? AppColors.primary;
      final reached = s.state != DynStepState.todo;
      final marker = Container(
        width: 28,
        height: 28,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: reached ? accent : Colors.transparent,
          border: Border.all(color: reached ? accent : line, width: 2),
        ),
        child: s.state == DynStepState.done
            ? Icon(Icons.check, size: 16, color: dynInkOn(accent))
            : Text('${i + 1}',
                style: AppTypography.withColor(
                    AppTypography.caption1,
                    s.state == DynStepState.current
                        ? dynInkOn(accent)
                        : secondary)),
      );
      final text = Column(
        crossAxisAlignment:
            cfg.vertical ? CrossAxisAlignment.start : CrossAxisAlignment.center,
        children: [
          Text(s.label,
              textAlign: cfg.vertical ? TextAlign.start : TextAlign.center,
              style: AppTypography.withColor(AppTypography.footnote,
                      s.state == DynStepState.todo ? secondary : primary)
                  .copyWith(
                      fontWeight: s.state == DynStepState.current
                          ? FontWeight.w700
                          : FontWeight.w400)),
          Text(stateText,
              style:
                  AppTypography.withColor(AppTypography.caption1, secondary)),
        ],
      );
      final body = cfg.vertical
          ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              marker,
              const SizedBox(width: AppSpacing.sm),
              Expanded(child: text),
            ])
          : Column(mainAxisSize: MainAxisSize.min, children: [
              marker,
              const SizedBox(height: AppSpacing.xs),
              text,
            ]);
      final padded = Padding(
        padding: cfg.vertical
            ? const EdgeInsets.only(bottom: AppSpacing.md)
            : const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
        child: SizedBox(width: cfg.vertical ? null : 96, child: body),
      );
      return Semantics(
        container: true,
        label: '${s.label}, $stateText',
        selected: s.state == DynStepState.current,
        child: ExcludeSemantics(child: padded),
      );
    }

    final steps = [
      for (var i = 0; i < result.steps.length; i++) step(result.steps[i], i)
    ];
    return Semantics(
      container: true,
      label: label ?? DynI18n.t('widgets.step_indicator.label', 'Steps'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (result.unknownCurrent)
            Semantics(
              liveRegion: true,
              child: DynNote(DynI18n.t('widgets.step_indicator.unknown_current',
                  'The current value "{{value}}" is not one of the steps.',
                  params: {'value': current})),
            ),
          if (cfg.vertical)
            Column(
                crossAxisAlignment: CrossAxisAlignment.stretch, children: steps)
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: steps),
            ),
        ],
      ),
    );
  }
}

/// QR code (`qr_code`): the text (or the first row's column) drawn by the
/// barcode service as an SVG image; without the service the text is shown.
class DynQrCodeWidget extends StatefulWidget {
  final List<Map<String, dynamic>> rows;
  final Map<String, dynamic> config;
  final String? label;

  const DynQrCodeWidget(this.rows, this.config, {super.key, this.label});

  @override
  State<DynQrCodeWidget> createState() => _DynQrCodeWidgetState();
}

class _DynQrCodeWidgetState extends State<DynQrCodeWidget> {
  Future<DynBarcodeResult>? _future;
  String _value = '';

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(DynQrCodeWidget old) {
    super.didUpdateWidget(old);
    final before = _value;
    final cfg = DynQrConfig.read(widget.config);
    if (_text(cfg) != before) _start();
  }

  String _text(DynQrConfig cfg) {
    if (cfg.textField.isNotEmpty) {
      return widget.rows.isEmpty
          ? ''
          : DynRecord.text(DynRecord.value(widget.rows.first, cfg.textField));
    }
    return cfg.text;
  }

  void _start() {
    final cfg = DynQrConfig.read(widget.config);
    _value = _text(cfg);
    _future = _value.trim().isEmpty ? null : DynBarcodeClient.renderQr(_value);
  }

  void _retry() => setState(_start);

  @override
  Widget build(BuildContext context) {
    final cfg = DynQrConfig.read(widget.config);
    if (cfg.textField.isEmpty && cfg.text.trim().isEmpty) {
      return DynHint(DynI18n.t('widgets.qr_code.not_configured',
          'Enter the text or address to encode in the widget settings.'));
    }
    if (_value.trim().isEmpty) {
      return DynHint(DynI18n.t('widgets.qr_code.no_value',
          'The data source has no value to encode.'));
    }
    return FutureBuilder<DynBarcodeResult>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return Semantics(
            container: true,
            liveRegion: true,
            label: DynI18n.t('widgets.process.loading', 'Loading…'),
            child: SizedBox(
              height: cfg.pixels,
              child: const Center(
                  child: SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(strokeWidth: 2))),
            ),
          );
        }
        final result =
            snap.data ?? const DynBarcodeResult.fail(DynBarcodeError.failed);
        return _figure(context, cfg, result);
      },
    );
  }

  Widget _figure(
      BuildContext context, DynQrConfig cfg, DynBarcodeResult result) {
    final brightness = Theme.of(context).brightness;
    final primary = AppColors.textPrimary(brightness);
    final secondary = AppColors.textSecondary(brightness);
    final svg = result.svg;
    final error = result.error;
    final showText = cfg.showText || svg == null;
    return Semantics(
      container: true,
      label: widget.label ?? DynI18n.t('widgets.qr_code.label', 'QR code'),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (error != null)
            Semantics(
              liveRegion: true,
              child: Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.sm),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Flexible(
                    child: Text(_errorText(error),
                        style: AppTypography.withColor(
                            AppTypography.footnote, secondary)),
                  ),
                  if (error != DynBarcodeError.unavailable)
                    TextButton(
                      onPressed: _retry,
                      child: Text(DynI18n.t('common.retry', 'Retry')),
                    ),
                ]),
              ),
            ),
          if (svg != null)
            Semantics(
              image: true,
              label: DynI18n.t('widgets.qr_code.alt', 'QR code: {{text}}',
                  params: {'text': _value}),
              child: ExcludeSemantics(
                // Black on white whatever the theme: scanners need the contrast.
                child: Container(
                  width: cfg.pixels,
                  height: cfg.pixels,
                  padding: const EdgeInsets.all(AppSpacing.xs),
                  color: const Color(0xFFFFFFFF),
                  child: SvgPicture.string(svg, fit: BoxFit.contain),
                ),
              ),
            ),
          if (cfg.caption.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(cfg.caption,
                  textAlign: TextAlign.center,
                  style: AppTypography.withColor(AppTypography.subhead, primary)
                      .copyWith(fontWeight: FontWeight.w600)),
            ),
          if (showText)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: SelectableText(_value,
                  textAlign: TextAlign.center,
                  style: AppTypography.withColor(
                      AppTypography.footnote, secondary)),
            ),
        ],
      ),
    );
  }

  String _errorText(DynBarcodeError e) => switch (e) {
        DynBarcodeError.unavailable => DynI18n.t(
            'widgets.qr_code.error.unavailable',
            'The code service is not available here. The text to encode is shown instead.'),
        DynBarcodeError.session => DynI18n.t('widgets.qr_code.error.session',
            'Your session has expired. Sign in again to see the code.'),
        DynBarcodeError.rejected => DynI18n.t('widgets.qr_code.error.rejected',
            'This text cannot be encoded (empty, or longer than 512 characters).'),
        DynBarcodeError.busy => DynI18n.t('widgets.qr_code.error.busy',
            'The code service is busy. Try again shortly.'),
        DynBarcodeError.failed => DynI18n.t(
            'widgets.qr_code.error.failed', 'The code could not be drawn.'),
      };
}
