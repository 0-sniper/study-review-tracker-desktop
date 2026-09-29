import 'package:flutter/material.dart';

/// Dashed copy of [source]: [dash] on, [gap] off, walked along every
/// contour. Shared by the chart painters (forecast fan, lesson radar) so
/// the dash rhythm can never drift between charts.
Path dashPath(Path source, double dash, double gap) {
  final out = Path();
  for (final metric in source.computeMetrics()) {
    var distance = 0.0;
    while (distance < metric.length) {
      out.addPath(
        metric.extractPath(distance, distance + dash),
        Offset.zero,
      );
      distance += dash + gap;
    }
  }
  return out;
}
