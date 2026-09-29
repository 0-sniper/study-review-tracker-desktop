import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/formatting/fa_format.dart';
import '../models/statistics.dart';
import '../theme/app_theme.dart';

/// One radar for all lessons: each spoke is a lesson, the radius is time
/// spent. A single polygon over a shared scale, so the shape reads as the
/// week's time distribution at a glance - a lesson pulling the polygon
/// toward itself owns a larger share of study time.
///
/// Only the top [_maxSpokes] lessons by time get their own spoke; anything
/// beyond that folds into a «سایر درس‌ها» aggregate spoke so twenty lessons
/// never turn the polygon into noise.
class LessonRadarChart extends StatefulWidget {
  const LessonRadarChart({super.key, required this.lessons});

  final List<LessonStats> lessons;

  @override
  State<LessonRadarChart> createState() => _LessonRadarChartState();
}

class _Spoke {
  const _Spoke({
    required this.lessonId,
    required this.name,
    required this.seconds,
  });

  final int? lessonId;
  final String name;
  final int seconds;

  Color get color => lessonColor(lessonId);
}

class _RadarPainter extends CustomPainter {
  _RadarPainter({
    required this.spokes,
    required this.fractions,
    required this.selectedIndex,
    required this.progress,
    required this.gridColor,
    required this.labelColor,
    required this.surfaceColor,
  });

  /// Time share per spoke (0..1 of the top lesson).
  final List<_Spoke> spokes;
  final List<double> fractions;
  final int? selectedIndex;

  /// 0..1 entrance (scale from center).
  final double progress;
  final Color gridColor;
  final Color labelColor;
  final Color surfaceColor;

  static const _fill = ChartColors.teal;
  static const _rings = 4;

  /// Polygon vertex for [index] at [radius] in a [size] box. Exposed for
  /// hit-testing so the widget and painter never disagree on geometry.
  static Offset vertex(
    Size size,
    int index,
    int count,
    double radius, {
    double progress = 1,
  }) {
    final center = size.center(Offset.zero);
    // First spoke at the top, clockwise - the echarts convention.
    final angle = -math.pi / 2 + index * 2 * math.pi / count;
    return center +
        Offset(math.cos(angle), math.sin(angle)) * radius * progress;
  }

  void _label(Canvas canvas, String text, Offset at, double maxWidth) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(color: labelColor, fontSize: 10.5),
      ),
      textDirection: TextDirection.rtl,
      maxLines: 1,
      ellipsis: '…',
    )..layout(maxWidth: maxWidth);
    painter.paint(canvas, at - Offset(painter.width / 2, painter.height / 2));
  }

  Path _ring(Size size, double radius) {
    final path = Path();
    for (var i = 0; i < spokes.length; i++) {
      final point = vertex(size, i, spokes.length, radius);
      if (i == 0) {
        path.moveTo(point.dx, point.dy);
      } else {
        path.lineTo(point.dx, point.dy);
      }
    }
    path.close();
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (spokes.isEmpty) return;
    final center = size.center(Offset.zero);
    final radius =
        (math.min(size.width, size.height) / 2 - 30) * progress.clamp(0.0, 1.0);
    if (radius <= 0) return;

    // Concentric dashed rings.
    final ringPaint = Paint()
      ..color = gridColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (var r = 1; r <= _rings; r++) {
      canvas.drawPath(
        _dash(_ring(size, radius * r / _rings), 3, 4),
        ringPaint,
      );
    }

    // Spokes from the center.
    for (var i = 0; i < spokes.length; i++) {
      final end = vertex(size, i, spokes.length, radius);
      canvas.drawLine(center, end, ringPaint);
    }

    // The distribution polygon.
    final polygon = Path();
    for (var i = 0; i < spokes.length; i++) {
      final point = vertex(
        size,
        i,
        spokes.length,
        radius * fractions[i].clamp(0.0, 1.0),
      );
      if (i == 0) {
        polygon.moveTo(point.dx, point.dy);
      } else {
        polygon.lineTo(point.dx, point.dy);
      }
    }
    polygon.close();
    canvas.drawPath(
      polygon,
      Paint()
        ..color = _fill.withValues(alpha: 0.30)
        ..style = PaintingStyle.fill,
    );
    canvas.drawPath(
      polygon,
      Paint()
        ..color = _fill
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round,
    );

    // Vertex dots in each lesson's own color; non-selected dots dim while
    // one spoke owns the readout.
    for (var i = 0; i < spokes.length; i++) {
      final point = vertex(
        size,
        i,
        spokes.length,
        radius * fractions[i].clamp(0.0, 1.0),
      );
      final dim = selectedIndex != null && selectedIndex != i;
      canvas.drawCircle(
        point,
        4,
        Paint()..color = surfaceColor,
      );
      canvas.drawCircle(
        point,
        4,
        Paint()
          ..color = spokes[i].color.withValues(alpha: dim ? 0.3 : 1)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2,
      );
      canvas.drawCircle(
        point,
        1.6,
        Paint()..color = spokes[i].color.withValues(alpha: dim ? 0.3 : 1),
      );
    }

    // Perimeter lesson names.
    final maxLabel = (2 * math.pi * (radius + 18) / spokes.length).clamp(
      40.0,
      110.0,
    );
    for (var i = 0; i < spokes.length; i++) {
      final angle = -math.pi / 2 + i * 2 * math.pi / spokes.length;
      final at =
          center + Offset(math.cos(angle), math.sin(angle)) * (radius + 18);
      _label(canvas, spokes[i].name, at, maxLabel.toDouble());
    }
  }

  @override
  bool shouldRepaint(covariant _RadarPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.selectedIndex != selectedIndex ||
      oldDelegate.gridColor != gridColor ||
      oldDelegate.labelColor != labelColor ||
      oldDelegate.surfaceColor != surfaceColor;
}

Path _dash(Path source, double dash, double gap) {
  final out = Path();
  for (final metric in source.computeMetrics()) {
    var distance = 0.0;
    while (distance < metric.length) {
      out.addPath(metric.extractPath(distance, distance + dash), Offset.zero);
      distance += dash + gap;
    }
  }
  return out;
}

class _LessonRadarChartState extends State<LessonRadarChart>
    with SingleTickerProviderStateMixin {
  late final AnimationController _entrance;
  int? _selected;

  static const _maxSpokes = 6;

  @override
  void initState() {
    super.initState();
    _entrance = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _entrance.value = 1;
    } else if (!_entrance.isCompleted && _entrance.value == 0) {
      _entrance.forward();
    }
  }

  @override
  void dispose() {
    _entrance.dispose();
    super.dispose();
  }

  List<_Spoke> _spokes() {
    final ordered = List<LessonStats>.of(widget.lessons)
      ..sort((a, b) => b.totalSeconds.compareTo(a.totalSeconds));
    if (ordered.length <= _maxSpokes) {
      return [
        for (final lesson in ordered)
          _Spoke(
            lessonId: lesson.lessonId,
            name: lesson.name,
            seconds: lesson.totalSeconds,
          ),
      ];
    }
    final rest = ordered.sublist(_maxSpokes);
    return [
      for (final lesson in ordered.take(_maxSpokes))
        _Spoke(
          lessonId: lesson.lessonId,
          name: lesson.name,
          seconds: lesson.totalSeconds,
        ),
      _Spoke(
        lessonId: null,
        name: 'سایر درس‌ها',
        seconds: rest.fold<int>(0, (sum, lesson) => sum + lesson.totalSeconds),
      ),
    ];
  }

  void _hover(Offset local, Size size, List<_Spoke> spokes, double radius) {
    var nearest = -1;
    var best = 28.0;
    for (var i = 0; i < spokes.length; i++) {
      final point = _RadarPainter.vertex(size, i, spokes.length, radius);
      final distance = (point - local).distance;
      if (distance < best) {
        best = distance;
        nearest = i;
      }
    }
    final next = nearest < 0 ? null : nearest;
    if (next != _selected) setState(() => _selected = next);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final spokes = _spokes();
    final total = spokes.fold<int>(0, (sum, spoke) => sum + spoke.seconds);
    final top =
        spokes.isEmpty ? 1 : spokes.map((s) => s.seconds).reduce(math.max);
    final fractions = [
      for (final spoke in spokes) top <= 0 ? 0.0 : spoke.seconds / top,
    ];

    final summary = spokes.isEmpty || total <= 0
        ? 'توزیع زمانی درس‌ها: هنوز زمانی ثبت نشده است'
        : 'توزیع زمانی درس‌ها: ${[
            for (final spoke in spokes)
              '${spoke.name} ${faDurationPlain(spoke.seconds)}',
          ].join('، ')}';

    return Semantics(
      label: summary,
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('نقشه زمانی درس‌ها', style: theme.textTheme.titleMedium),
            const SizedBox(height: 2),
            Text(
              'سهم هر درس از کل زمان مطالعه',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            if (spokes.isEmpty || total <= 0)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 48),
                child: Center(
                  child: Text(
                    'هنوز زمانی ثبت نشده است',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              )
            else
              SizedBox(
                height: 300,
                child: RepaintBoundary(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final size = Size(constraints.maxWidth, 300);
                      final radius =
                          (math.min(size.width, size.height) / 2 - 30).clamp(
                        0.0,
                        double.infinity,
                      );
                      return AnimatedBuilder(
                        animation: _entrance,
                        builder: (context, _) {
                          final reduce = MediaQuery.disableAnimationsOf(
                            context,
                          );
                          final progress = reduce
                              ? 1.0
                              : CurvedAnimation(
                                  parent: _entrance,
                                  curve: Curves.easeOutCubic,
                                ).value;
                          return Stack(
                            children: [
                              Positioned.fill(
                                child: MouseRegion(
                                  onHover: (event) => _hover(
                                    event.localPosition,
                                    size,
                                    spokes,
                                    radius.toDouble() * progress,
                                  ),
                                  onExit: (_) =>
                                      setState(() => _selected = null),
                                  child: CustomPaint(
                                    painter: _RadarPainter(
                                      spokes: spokes,
                                      fractions: fractions,
                                      selectedIndex: _selected,
                                      progress: progress,
                                      gridColor: colors.outlineVariant,
                                      labelColor: colors.onSurfaceVariant,
                                      surfaceColor: colors.surface,
                                    ),
                                  ),
                                ),
                              ),
                              if (_selected != null)
                                _spokeTip(spokes[_selected!], total),
                            ],
                          );
                        },
                      );
                    },
                  ),
                ),
              ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var i = 0; i < spokes.length; i++)
                  _LessonChip(
                    spoke: spokes[i],
                    selected: _selected == i,
                    onTap: () => setState(() {
                      _selected = _selected == i ? null : i;
                    }),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _spokeTip(_Spoke spoke, int total) {
    final share = total > 0 ? spoke.seconds / total * 100 : 0.0;
    return Positioned(
      left: 0,
      top: 0,
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.inverseSurface,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                spoke.name,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: Theme.of(context)
                          .colorScheme
                          .onInverseSurface
                          .withValues(alpha: 0.76),
                    ),
              ),
              Text(
                '${faDurationPlain(spoke.seconds)} · ${faNum(share, fractionDigits: 1)}٪',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onInverseSurface,
                      fontWeight: FontWeight.w800,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LessonChip extends StatelessWidget {
  const _LessonChip({
    required this.spoke,
    required this.selected,
    required this.onTap,
  });

  final _Spoke spoke;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: selected
          ? spoke.color.withValues(alpha: 0.16)
          : theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
      borderRadius: BorderRadius.circular(99),
      child: InkWell(
        borderRadius: BorderRadius.circular(99),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(99),
            border: Border.all(
              color: selected
                  ? spoke.color.withValues(alpha: 0.7)
                  : theme.colorScheme.outlineVariant.withValues(alpha: 0.6),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: spoke.color,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                spoke.name,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: selected ? spoke.color : theme.colorScheme.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
