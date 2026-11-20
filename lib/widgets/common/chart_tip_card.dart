import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Where to float a [cardWidth]×[cardHeight] readout so it never covers
/// its [anchor] (the hovered dot): beside the dot on the roomier side,
/// vertically centered on it, clamped inside [chartSize].
Offset chartTipPlacement({
  required Offset anchor,
  required Size chartSize,
  double cardWidth = 150,
  double cardHeight = 96,
}) {
  final width = chartSize.width;
  final height = chartSize.height;
  final fitsRight = anchor.dx + 12 + cardWidth <= width;
  final left = (fitsRight ? anchor.dx + 12 : anchor.dx - 12 - cardWidth)
      .clamp(0.0, math.max(0.0, width - cardWidth))
      .toDouble();
  final top = (anchor.dy - cardHeight / 2)
      .clamp(0.0, math.max(0.0, height - cardHeight))
      .toDouble();
  return Offset(left, top);
}

/// Floating readout card shared by the chart hover states: a dim title
/// row plus bold value rows, optionally tinted by [accent].
class ChartTipCard extends StatelessWidget {
  const ChartTipCard({
    super.key,
    required this.title,
    required this.lines,
    this.accent,
    this.width = 150,
  });

  final String title;
  final List<String> lines;
  final Color? accent;
  final double width;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Container(
        width: width,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: theme.colorScheme.inverseSurface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.9),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onInverseSurface.withValues(
                  alpha: 0.76,
                ),
              ),
            ),
            for (final line in lines)
              Text(
                line,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: accent ?? theme.colorScheme.onInverseSurface,
                  fontWeight: FontWeight.w800,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
