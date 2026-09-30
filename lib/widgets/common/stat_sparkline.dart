import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The shared micro-chart of the statistics page: a filled area of a single
/// series, drawn with no axes, no labels and no interaction.
///
/// It exists so a number and its trend read as one object. A tile showing
/// "۱٬۲۰۰ دقیقه" with nothing beside it answers "how much"; the same number
/// over a 90-day ridge answers "how much, and which way".
///
/// [values] is painted oldest-first from the right (RTL) to the left, so the
/// most recent day sits under the big number it belongs to.
class StatSparkline extends StatelessWidget {
  const StatSparkline({
    super.key,
    required this.values,
    this.color = const Color(0xFF0F766E),
    this.height = 34,
    this.fill = true,
    this.baseline = true,
  });

  /// Oldest-first. A single value still draws (a dot on the right edge).
  final List<double> values;
  final Color color;
  final double height;

  /// Paint the area wash under the line. Off where a sparkline sits behind
  /// text and the wash would fight the digits.
  final bool fill;

  /// Hairline along the bottom so an all-zero series still reads as "empty"
  /// rather than "missing".
  final bool baseline;

  @override
  Widget build(BuildContext context) {
    if (values.isEmpty) return SizedBox(height: height);
    return SizedBox(
      height: height,
      width: double.infinity,
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _SparkPainter(
            values: values,
            color: color,
            fill: fill,
            baseline: baseline,
            baselineColor: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
      ),
    );
  }
}

class _SparkPainter extends CustomPainter {
  _SparkPainter({
    required this.values,
    required this.color,
    required this.fill,
    required this.baseline,
    required this.baselineColor,
  });

  final List<double> values;
  final Color color;
  final bool fill;
  final bool baseline;
  final Color baselineColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (baseline) {
      canvas.drawLine(
        Offset(0, size.height - 0.5),
        Offset(size.width, size.height - 0.5),
        Paint()
          ..color = baselineColor.withValues(alpha: 0.55)
          ..strokeWidth = 1,
      );
    }
    if (values.isEmpty || size.width <= 0 || size.height <= 0) return;

    var maxValue = 0.0;
    for (final value in values) {
      if (value > maxValue) maxValue = value;
    }
    // A flat all-zero series: the floor keeps the line off the baseline.
    final top = maxValue <= 0 ? 1.0 : maxValue;
    final usable = math.max(1.0, size.height - 2);

    Offset pointAt(int index) {
      final count = values.length;
      // Right-to-left: index 0 (oldest) on the right.
      final x = count <= 1
          ? size.width - 1.0
          : size.width - (index / (count - 1)) * (size.width - 2);
      final y = size.height - 1 - (values[index] / top) * usable;
      return Offset(x, y);
    }

    final line = Path()..moveTo(pointAt(0).dx, pointAt(0).dy);
    for (var i = 1; i < values.length; i++) {
      line.lineTo(pointAt(i).dx, pointAt(i).dy);
    }

    if (fill) {
      final area = Path.from(line)
        ..lineTo(pointAt(values.length - 1).dx, size.height)
        ..lineTo(pointAt(0).dx, size.height)
        ..close();
      canvas.drawPath(
        area,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              color.withValues(alpha: 0.28),
              color.withValues(alpha: 0.0),
            ],
          ).createShader(Offset.zero & size),
      );
    }

    canvas.drawPath(
      line,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    // The latest point gets a dot: the eye lands on "now" first.
    final last = pointAt(values.length - 1);
    canvas.drawCircle(
      last,
      2.6,
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(covariant _SparkPainter oldDelegate) =>
      oldDelegate.values != values ||
      oldDelegate.color != color ||
      oldDelegate.fill != fill ||
      oldDelegate.baseline != baseline ||
      oldDelegate.baselineColor != baselineColor;
}
