import 'package:flutter/material.dart';

import '../../core/entity/entity_status_labels.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_spacing.dart';
import '../../core/theme/app_typography.dart';
import 'dyn_w3_model.dart';
import 'dyn_widget_i18n.dart';

/// A centered, announced hint (empty / not configured).
class DynHint extends StatelessWidget {
  final String text;
  const DynHint(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    final secondary = AppColors.textSecondary(Theme.of(context).brightness);
    return Semantics(
      container: true,
      liveRegion: true,
      label: text,
      child: ExcludeSemantics(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.lg),
          child: Center(
            child: Text(text,
                textAlign: TextAlign.center,
                style:
                    AppTypography.withColor(AppTypography.footnote, secondary)),
          ),
        ),
      ),
    );
  }
}

/// A small note line (read-only, truncated, outside, loose).
class DynNote extends StatelessWidget {
  final String text;
  const DynNote(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    final secondary = AppColors.textSecondary(Theme.of(context).brightness);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xs),
      child: Semantics(
        container: true,
        child: Text(text,
            style: AppTypography.withColor(AppTypography.footnote, secondary)),
      ),
    );
  }
}

/// Status colour (data) → [Color], null when missing/unparsable.
Color? dynStatusColor(String? hex) => EntityStatusLabels.parseHex(hex);

/// Readable ink for text on [fill].
Color dynInkOn(Color fill) => fill.computeLuminance() > 0.55
    ? const Color(0xFF000000)
    : const Color(0xFFFFFFFF);

/// Loads the statuses of [entityType] once (again when it changes) and hands
/// them to [builder]; while loading [builder] gets `null` and `loading=true`.
class DynStatusLoader extends StatefulWidget {
  final String entityType;
  final Widget Function(
      BuildContext context, List<DynStatus>? statuses, bool loading) builder;

  const DynStatusLoader(
      {super.key, required this.entityType, required this.builder});

  @override
  State<DynStatusLoader> createState() => _DynStatusLoaderState();
}

class _DynStatusLoaderState extends State<DynStatusLoader> {
  List<DynStatus>? _statuses;
  bool _loading = false;
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(DynStatusLoader old) {
    super.didUpdateWidget(old);
    if (old.entityType != widget.entityType) _load();
  }

  Future<void> _load() async {
    final seq = ++_seq;
    if (widget.entityType.isEmpty) {
      _statuses = null;
      _loading = false;
      return;
    }
    _loading = true;
    List<DynStatus>? result;
    try {
      result = await DynStatusSource.load(widget.entityType);
    } catch (_) {
      result = null; // fall back to the distinct values / no steps
    }
    if (!mounted || seq != _seq) return;
    setState(() {
      _statuses = result;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _statuses, _loading);
}

/// "Loading…" line.
class DynLoadingLine extends StatelessWidget {
  const DynLoadingLine({super.key});

  @override
  Widget build(BuildContext context) =>
      DynHint(DynI18n.t('widgets.process.loading', 'Loading…'));
}
