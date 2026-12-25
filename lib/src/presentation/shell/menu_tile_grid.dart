import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme/app_spacing.dart';

/// Grid of menu tiles whose names are never cut: a row is as high as its
/// longest name, and large text gets fewer, wider columns.
class MenuTileGrid extends StatelessWidget {
  /// Columns at the normal text size.
  final int columns;

  /// Width / height of a tile with a short name.
  final double aspectRatio;
  final List<Widget> tiles;

  const MenuTileGrid({
    super.key,
    required this.columns,
    required this.aspectRatio,
    required this.tiles,
  });

  static const double _gap = AppSpacing.md;

  int _columnsFor(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(100) / 100;
    if (scale <= 1.15) return columns;
    return scale <= 1.5 ? math.max(1, columns - 1) : 1;
  }

  @override
  Widget build(BuildContext context) {
    final perRow = _columnsFor(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = (constraints.maxWidth - _gap * (columns - 1)) / columns;
        final minHeight = width / aspectRatio;
        return Column(
          children: [
            for (var i = 0; i < tiles.length; i += perRow) ...[
              if (i > 0) const SizedBox(height: _gap),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var c = 0; c < perRow; c++) ...[
                      if (c > 0) const SizedBox(width: _gap),
                      Expanded(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(minHeight: minHeight),
                          child: i + c < tiles.length ? tiles[i + c] : null,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}
