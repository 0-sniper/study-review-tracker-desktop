import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import 'stat_tile.dart';
import 'stats_type.dart';

/// A tile whose value is a rate, drawn as a ring instead of digits.
///
/// Four of the surviving insights are percentages or clocks, and a bare
/// "۸۴٪" in a 500px box carried no shape. A ring gives the number a scale
/// the eye can compare across tiles at a glance.
class InsightTile extends StatelessWidget {
  const InsightTile({
    super.key,
    required this.role,
    required this.label,
    required this.value,
    this.fraction,
    this.caption,
  });

  final StatRole role;
  final String label;
  final String value;

  /// 0..1 for the ring. Null (or zero) draws the role icon instead - a
  /// clock-shaped insight has no meaningful percentage to ring.
  final double? fraction;
  final String? caption;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accent = role.accent;
    final ring = (fraction ?? 0) <= 0 ? null : fraction;

    return Container(
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: colors.outlineVariant.withValues(alpha: 0.6)),
      ),
      padding: const EdgeInsets.fromLTRB(14, 13, 14, 12),
      child: Row(
        children: [
          if (ring != null) ...[
            SizedBox(
              width: 34,
              height: 34,
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _RingPainter(fraction: ring, color: accent),
                ),
              ),
            ),
            const SizedBox(width: 12),
          ] else ...[
            Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.13),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(role.icon, size: 15, color: accent),
            ),
            const SizedBox(width: 10),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: StatsType.label(context),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 3),
                Text(
                  value,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (caption != null && caption!.isNotEmpty) ...[
                  const SizedBox(height: 1),
                  Text(
                    caption!,
                    style: StatsType.micro(context),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.fraction, required this.color});

  final double fraction;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    const radius = 15.0;
    final rect = Rect.fromCircle(center: center, radius: radius);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = color.withValues(alpha: 0.16)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4,
    );
    final clamped = fraction.clamp(0.0, 1.0);
    if (clamped <= 0) return;
    canvas.drawArc(
      rect,
      -1.5708,
      3.14159 * 2 * clamped,
      false,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _RingPainter oldDelegate) =>
      oldDelegate.fraction != fraction || oldDelegate.color != color;
}
