import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/formatting/fa_format.dart';
import '../../../core/painting/dashed_path.dart';
import '../../../shared/models/statistics.dart';
import '../../../shared/theme/app_theme.dart';
import '../../../shared/widgets/common/chart_chip.dart';
import '../../../shared/widgets/common/chart_tip_card.dart';
import './stats_type.dart';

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

  /// The canvas is a stated height, so the whole card can be measured before
  /// it is laid out and the pair beside it can share that height.
  static const double _canvasHeight = 300;
  static const double _titleGap = 2;
  static const double _headerGap = 8;
  static const double _chipsGap = 10;

  /// The card's own copy, named once: the height below measures these exact
  /// strings in the exact gaps the build uses, so editing a title cannot
  /// silently leave the shared height one line short.
  static const String _title = 'نقشه زمانی درس‌ها';
  static const String _subtitle = 'سهم هر درس از کل زمان مطالعه';

  /// A chip's own chrome, read from the chip that paints it.
  static const double _chipChrome = ChartChip.chromeHeight;

  /// The header total, summed from the lesson rows - one owner for both the
  /// text the card prints and the width the height below reserves for it.
  static String _totalText(List<LessonStats> lessons) => faDurationTotalPlain([
        for (final lesson in lessons) lesson.totalSeconds,
      ]);

  /// Sub-pixel measurement never lands exactly on the painted height; two
  /// pixels of slack is cheaper than a one-pixel overflow stripe.
  static const double _roundingSlack = 2;

  static double _lineHeight(
    TextStyle? style,
    String text,
    TextScaler scaler,
  ) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.rtl,
      textScaler: scaler,
    )..layout();
    return painter.height;
  }

  /// The width [text] takes at [scaler] - unbounded, so one line.
  static double _textWidth(TextStyle? style, String text, TextScaler scaler) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.rtl,
      textScaler: scaler,
    )..layout();
    return painter.width;
  }

  /// The height [text] takes when it really gets [maxWidth] to wrap in.
  static double _blockHeight(
    TextStyle? style,
    String text,
    TextScaler scaler,
    double maxWidth,
  ) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.rtl,
      textScaler: scaler,
    )..layout(maxWidth: maxWidth);
    return painter.height;
  }

  /// One chip's height at [scaler] - the bar is a single line of them.
  static double _chipHeight(ThemeData theme, TextScaler scaler) =>
      _lineHeight(
        theme.textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w800),
        'م',
        scaler,
      ) +
      _chipChrome;

  /// The exact height of this card's content at the current text scale and
  /// [maxWidth].
  ///
  /// The chart pair gives both cards one computed height so the sides line
  /// up; a guessed constant would either clip the canvas or pad the table,
  /// and `IntrinsicHeight` cannot measure a chart that sizes itself with a
  /// [LayoutBuilder]. Every line here is measured with the real [TextScaler]
  /// and at the width the text will really occupy: the header's title block
  /// shares its row with the window total, so it is measured in whatever
  /// width the total leaves - measured unbounded, 200% text counted one line
  /// where the layout wrapped three.
  static double contentHeightOf(
    BuildContext context, {
    required double maxWidth,
    required List<LessonStats> lessons,
  }) {
    final theme = Theme.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final totalStyle = theme.textTheme.headlineSmall?.copyWith(
      fontWeight: FontWeight.w800,
    );
    // The total the header will really print, not a guessed sample: it takes
    // its width out of the title column, and a total wider than the guess
    // wrapped the title into lines this height never counted.
    final totalText = _totalText(lessons);
    final totalWidth = _textWidth(totalStyle, totalText, scaler);
    final columnWidth = math.max(0.0, maxWidth - totalWidth);
    // The same voices the build prints - [StatsType], like every other
    // chart title on the page - so a scale change moves the measured height
    // with the layout instead of leaving it stale.
    final title = _blockHeight(
      StatsType.chartTitle(context),
      _title,
      scaler,
      columnWidth,
    );
    final subtitle = _blockHeight(
      StatsType.micro(context),
      _subtitle,
      scaler,
      columnWidth,
    );
    final total = _lineHeight(totalStyle, totalText, scaler);
    final header = math.max(title + _titleGap + subtitle, total);
    return header +
        _headerGap +
        _canvasHeight +
        _chipsGap +
        _chipHeight(theme, scaler) +
        _roundingSlack;
  }

  @override
  State<LessonRadarChart> createState() => _LessonRadarChartState();
}

class _Spoke {
  _Spoke({
    required this.lessonId,
    required this.name,
    required this.seconds,
    required this.share,
  });

  final int? lessonId;
  final String name;
  final int seconds;

  /// Percent of the window's total, so the perimeter label and the number
  /// in the middle always agree.
  final int share;

  String get shareText => faPercent(share);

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
    this.fontFamily,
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

  /// TextPainter does not inherit the theme's font: without this the spoke
  /// names fell back to the platform face beside Vazirmatn.
  final String? fontFamily;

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

  void _label(
    Canvas canvas,
    String text,
    Offset at,
    double maxWidth, {
    bool bold = false,
    double size = 12,
    Color? color,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color ?? labelColor,
          fontSize: size,
          fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
          fontFamily: fontFamily,
        ),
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
        dashPath(_ring(size, radius * r / _rings), 3, 4),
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

    // Perimeter labels: name plus its share of the window, so the reader
    // gets the number without a hover and the shape gets a scale.
    final maxLabel = (2 * math.pi * (radius + 20) / spokes.length).clamp(
      46.0,
      116.0,
    );
    for (var i = 0; i < spokes.length; i++) {
      final angle = -math.pi / 2 + i * 2 * math.pi / spokes.length;
      final at =
          center + Offset(math.cos(angle), math.sin(angle)) * (radius + 20);
      _label(
        canvas,
        spokes[i].name,
        at.translate(0, -7),
        maxLabel.toDouble(),
        bold: true,
      );
      _label(
        canvas,
        spokes[i].shareText,
        at.translate(0, 7),
        maxLabel.toDouble(),
        color: spokes[i].color,
      );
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

class _LessonRadarChartState extends State<LessonRadarChart>
    with SingleTickerProviderStateMixin, AutomaticKeepAliveClientMixin {
  late final AnimationController _entrance;
  int? _selected;

  static const _maxSpokes = 6;

  /// The busiest lesson's seconds - the radar's 100% radius. Recomputed
  /// with [_spokes] so the shape never outlives the data behind it.
  int _top = 1;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _entrance = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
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
    final top = ordered.isEmpty
        ? 0
        : ordered.map((lesson) => lesson.totalSeconds).reduce(math.max);
    _top = top <= 0 ? 1 : top;

    // One aggregate spoke instead of a fourteenth sliver: the shape stays
    // readable when a user has twenty lessons.
    final overflow = ordered.length <= _maxSpokes
        ? const <LessonStats>[]
        : ordered.skip(_maxSpokes).toList();
    final shown = ordered.take(_maxSpokes).toList();
    final seconds = [
      for (final lesson in shown) lesson.totalSeconds,
      if (overflow.isNotEmpty)
        overflow.fold<int>(0, (sum, lesson) => sum + lesson.totalSeconds),
    ];
    // Largest remainder, like the lesson table: per-spoke .round() handed
    // out 101 for 34/31/19/17, and the two must print the same shares.
    final percents = largestRemainderPercents(seconds);
    final spokes = [
      for (var i = 0; i < shown.length; i++)
        _Spoke(
          lessonId: shown[i].lessonId,
          name: shown[i].name,
          seconds: shown[i].totalSeconds,
          share: percents[i],
        ),
    ];
    if (overflow.isNotEmpty) {
      spokes.add(
        _Spoke(
          lessonId: null,
          name: 'سایر درس‌ها',
          seconds: seconds.last,
          share: percents.last,
        ),
      );
    }
    return spokes;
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
    super.build(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final spokes = _spokes();
    final total = spokes.fold<int>(0, (sum, spoke) => sum + spoke.seconds);
    final top = _top;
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
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        LessonRadarChart._title,
                        style: StatsType.chartTitle(context),
                      ),
                      const SizedBox(height: LessonRadarChart._titleGap),
                      Text(
                        LessonRadarChart._subtitle,
                        style: StatsType.micro(context),
                      ),
                    ],
                  ),
                ),
                // The window total lives here, next to the title - not
                // painted over the polygon fill, where it fought the teal
                // for contrast and duplicated the table's own total row.
                //
                // Summed from the per-lesson rows, not from the spokes: the
                // «سایر درس‌ها» spoke folds several lessons into one, and a
                // folded part rounds once where the rows round apart. The
                // header has to print the table's own total.
                if (spokes.isNotEmpty && total > 0)
                  Text(
                    LessonRadarChart._totalText(widget.lessons),
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: LessonRadarChart._headerGap),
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
                height: LessonRadarChart._canvasHeight,
                child: RepaintBoundary(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final size = Size(
                        constraints.maxWidth,
                        LessonRadarChart._canvasHeight,
                      );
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
                                      fontFamily:
                                          theme.textTheme.bodySmall?.fontFamily,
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
            const SizedBox(height: LessonRadarChart._chipsGap),
            // One scrolling line, not a Wrap: a second chip line grew the
            // card with every lesson added, which is what kept this card and
            // the table beside it at different heights.
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var i = 0; i < spokes.length; i++)
                    Padding(
                      padding: EdgeInsetsDirectional.only(
                        end: i == spokes.length - 1 ? 0 : 8,
                      ),
                      child: ChartChip(
                        label: spokes[i].name,
                        dot: spokes[i].color,
                        activeColor: spokes[i].color,
                        selected: _selected == i,
                        onTap: () => setState(() {
                          _selected = _selected == i ? null : i;
                        }),
                      ),
                    ),
                ],
              ),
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
      child: ChartTipCard(
        title: spoke.name,
        lines: [
          '${faDurationPlain(spoke.seconds)}، ${faNum(share, fractionDigits: 1)}٪',
        ],
      ),
    );
  }
}
