import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/formatting/fa_format.dart';
import '../core/painting/dashed_path.dart';
import '../models/statistics.dart';
import '../theme/app_theme.dart';
import 'common/chart_chip.dart';
import 'common/chart_tip_card.dart';

/// A study-tracker port of the beUI "price target fan": trailing history
/// walks into a "now" dot, then three dashed projections fan out to a
/// horizon. Here the history is cumulative study minutes over [days] and
/// the fan is where that total lands in [horizonDays] more days under three
/// paces drawn from the same week - best day, average day, slowest day.
///
/// The horizon defaults to 3 days: at 7 days the mean scenario always
/// lands on exactly 2x "now" (+100% no matter the data) and one outlier
/// day blows the whole fan up. Three days keeps every scenario readable.
///
/// The coordinate system stays LTR even though the surrounding Persian UI
/// is RTL, otherwise the history/fan order reads backwards.
class ForecastFanChart extends StatefulWidget {
  const ForecastFanChart({super.key, required this.days, this.horizonDays = 3});

  final List<DailyActivity> days;

  /// How many days ahead the three scenarios project.
  final int horizonDays;

  @override
  State<ForecastFanChart> createState() => _ForecastFanChartState();
}

class _Scenario {
  const _Scenario({
    required this.label,
    required this.paceHint,
    required this.pacePerDay,
    required this.target,
    required this.color,
  });

  /// e.g. «خوش‌بینانه».
  final String label;

  /// e.g. «بهترین روز» - explains where the pace comes from.
  final String paceHint;
  final double pacePerDay;

  /// Cumulative minutes at the horizon under this pace.
  final double target;
  final Color color;
}

class _FanData {
  _FanData({required List<DailyActivity> days, required int horizonDays}) {
    dailyMinutes = [
      for (final day in days) day.totalSeconds / 60.0,
    ];
    cumulative = <double>[];
    var run = 0.0;
    for (final minutes in dailyMinutes) {
      run += minutes;
      cumulative.add(run);
    }
    now = run;
    final best = dailyMinutes.isEmpty ? 0.0 : dailyMinutes.reduce(math.max);
    // The cautious pace reads over active days only: a missed day is not a
    // "slow day", and letting one zero pin the whole scenario flat would
    // punish an otherwise steady week.
    final activeMinutes = dailyMinutes.where((minutes) => minutes > 0);
    final low = activeMinutes.isEmpty ? 0.0 : activeMinutes.reduce(math.min);
    final mean = dailyMinutes.isEmpty ? 0.0 : now / dailyMinutes.length;
    scenarios = [
      _Scenario(
        label: 'خوش‌بینانه',
        paceHint: 'بهترین روز',
        pacePerDay: best,
        target: now + best * horizonDays,
        color: const Color(0xFF4C7D3B),
      ),
      _Scenario(
        label: 'موردانتظار',
        paceHint: 'میانگین روزها',
        pacePerDay: mean,
        target: now + mean * horizonDays,
        color: ChartColors.tealBright,
      ),
      _Scenario(
        label: 'محتاطانه',
        paceHint: 'کم‌کارترین روز',
        pacePerDay: low,
        target: now + low * horizonDays,
        color: const Color(0xFFDE8A2E),
      ),
    ];
    final top = math.max(
      now,
      scenarios.map((s) => s.target).reduce(math.max),
    );
    yMax = top <= 0 ? 30.0 : top * 1.1;
  }

  late final List<double> dailyMinutes;
  late final List<double> cumulative;
  late final double now;
  late final List<_Scenario> scenarios;
  late final double yMax;
}

/// Pixel geometry for a concrete chart size. The history owns the left 56%
/// of the plot width; the fan owns the rest.
class _FanGeometry {
  _FanGeometry({required this.data, required this.size});

  final _FanData data;
  final Size size;

  static const double padLeft = 46;
  static const double padRight = 68;
  static const double padTop = 10;
  static const double padBottom = 26;

  /// Clamped: on an absurdly narrow card the pads alone exceed the width,
  /// and an inverted plot would mirror every coordinate.
  double get plotWidth => math.max(40.0, size.width - padLeft - padRight);
  double get plotHeight => math.max(40.0, size.height - padTop - padBottom);
  double get historyWidth => plotWidth * 0.56;
  double get nowX => padLeft + historyWidth;
  double get endX => padLeft + plotWidth;
  double get baseY => size.height - padBottom;

  double y(double value) =>
      padTop + (1 - (value / data.yMax).clamp(0.0, 1.0)) * plotHeight;

  double historyX(int index) {
    final n = data.dailyMinutes.length;
    if (n <= 1) return nowX - 14;
    return padLeft + (index / (n - 1)) * (historyWidth - 14);
  }

  double get nowY => y(data.now);

  /// Quadratic control point for a scenario's projection curve.
  Offset controlPoint(_Scenario scenario) {
    final ty = y(scenario.target);
    return Offset(
      nowX + (endX - nowX) * 0.5,
      nowY + (ty - nowY) * 0.15,
    );
  }

  /// Point on a scenario's curve at t (0 = now, 1 = horizon).
  Offset curvePoint(_Scenario scenario, double t) {
    final c = controlPoint(scenario);
    final end = Offset(endX, y(scenario.target));
    final start = Offset(nowX, nowY);
    final a = Offset.lerp(start, c, t)!;
    final b = Offset.lerp(c, end, t)!;
    return Offset.lerp(a, b, t)!;
  }

  /// Round-numbered gridlines derived from the domain, at most four.
  List<double> get gridValues {
    final span = data.yMax;
    // pow returns num (an int for whole results) - toDouble, never cast.
    final mag =
        math.pow(10, (math.log(span / 3.2) / math.ln10).floor()).toDouble();
    final step = [1, 2, 2.5, 5, 10].map((m) => m * mag).firstWhere(
          (s) => span / s <= 4.2,
          orElse: () => 10 * mag,
        );
    final out = <double>[];
    for (var v = step; v <= data.yMax; v += step) {
      out.add(v);
    }
    return out;
  }
}

class _FanPainter extends CustomPainter {
  _FanPainter({
    required this.data,
    required this.geo,
    required this.historyProgress,
    required this.fanProgress,
    required this.hotIndex,
    required this.scrubIndex,
    required this.gridColor,
    required this.labelColor,
    required this.surfaceColor,
    required this.firstDate,
    required this.horizonDays,
  });

  final _FanData data;
  final _FanGeometry geo;
  final double historyProgress;
  final double fanProgress;
  final int? hotIndex;
  final int? scrubIndex;

  final Color gridColor;
  final Color labelColor;
  final Color surfaceColor;

  /// First history day (x-axis start label) and horizon length («N روز بعد»).
  final DateTime firstDate;
  final int horizonDays;

  static const _historyColor = ChartColors.teal;

  void _text(
    Canvas canvas,
    String value, {
    required Offset at,
    required TextAlign align,
    required double size,
    Color? color,
    FontWeight? weight,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: value,
        style: TextStyle(
          color: color ?? labelColor,
          fontSize: size,
          fontWeight: weight,
        ),
      ),
      textDirection: TextDirection.rtl,
    )..layout();
    final offset = switch (align) {
      TextAlign.center => at - Offset(painter.width / 2, painter.height / 2),
      TextAlign.right => at - Offset(painter.width, painter.height / 2),
      _ => at - Offset(0, painter.height / 2),
    };
    painter.paint(canvas, offset);
  }

  @override
  void paint(Canvas canvas, Size size) {
    // Gridlines + value labels. Consecutive values rounding to the same
    // integer (a sub-4-minute week) collapse into one label instead of
    // printing a stack of identical «۰»s.
    final grid = Paint()
      ..color = gridColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    int? lastRounded;
    for (final value in geo.gridValues) {
      final rounded = value.round();
      if (lastRounded == rounded) continue;
      lastRounded = rounded;
      final lineY = geo.y(value);
      canvas.drawLine(
        Offset(_FanGeometry.padLeft, lineY),
        Offset(geo.endX, lineY),
        grid,
      );
      _text(
        canvas,
        faNum(rounded),
        at: Offset(_FanGeometry.padLeft - 7, lineY),
        align: TextAlign.right,
        size: 10,
      );
    }

    // X labels: history start, now, horizon.
    if (data.dailyMinutes.isNotEmpty) {
      _text(
        canvas,
        faWeekdayLetter(firstDate),
        at: Offset(_FanGeometry.padLeft, geo.baseY + 12),
        align: TextAlign.left,
        size: 10,
      );
    }
    _text(
      canvas,
      'امروز',
      at: Offset(geo.nowX, geo.baseY + 12),
      align: TextAlign.center,
      size: 10,
      weight: FontWeight.w700,
    );
    _text(
      canvas,
      '${faNum(horizonDays)} روز بعد',
      at: Offset(geo.endX, geo.baseY + 12),
      align: TextAlign.center,
      size: 10,
    );

    // The "now" guide.
    final guide = Paint()
      ..color = gridColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(geo.nowX, _FanGeometry.padTop),
      Offset(geo.nowX, geo.baseY),
      guide,
    );

    // History polyline, revealed left to right.
    if (data.cumulative.isNotEmpty) {
      final line = Path();
      for (var i = 0; i < data.cumulative.length; i++) {
        final point = Offset(geo.historyX(i), geo.y(data.cumulative[i]));
        if (i == 0) {
          line.moveTo(point.dx, point.dy);
        } else {
          line.lineTo(point.dx, point.dy);
        }
      }
      line.lineTo(geo.nowX, geo.nowY);
      canvas.save();
      canvas.clipRect(
        Rect.fromLTRB(
          0,
          0,
          _FanGeometry.padLeft + geo.historyWidth * historyProgress + 14,
          size.height,
        ),
      );
      canvas.drawPath(
        line,
        Paint()
          ..color = _historyColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
      // Area wash under the history.
      final area = Path.from(line)
        ..lineTo(geo.nowX, geo.baseY)
        ..lineTo(_FanGeometry.padLeft, geo.baseY)
        ..close();
      canvas.drawPath(
        area,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              _historyColor.withValues(alpha: 0.30),
              _historyColor.withValues(alpha: 0.0),
            ],
          ).createShader(Rect.fromLTRB(0, 0, size.width, geo.baseY)),
      );
      canvas.restore();
    }

    // Scrub crosshair on the history.
    if (scrubIndex != null &&
        scrubIndex! >= 0 &&
        scrubIndex! < data.cumulative.length) {
      final x = geo.historyX(scrubIndex!);
      final pointY = geo.y(data.cumulative[scrubIndex!]);
      canvas.drawLine(
        Offset(x, _FanGeometry.padTop),
        Offset(x, geo.baseY),
        Paint()
          ..color = gridColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
      canvas.drawCircle(
        Offset(x, pointY),
        4,
        Paint()..color = _historyColor,
      );
      canvas.drawCircle(
        Offset(x, pointY),
        4,
        Paint()
          ..color = surfaceColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }

    // Fan projections, revealed from "now" outward.
    canvas.save();
    canvas.clipRect(
      Rect.fromLTRB(
        0,
        0,
        geo.nowX + (geo.endX - geo.nowX) * fanProgress,
        size.height,
      ),
    );
    for (var i = 0; i < data.scenarios.length; i++) {
      final scenario = data.scenarios[i];
      final on = hotIndex == i;
      final dim = hotIndex != null && !on;
      final path = Path()
        ..moveTo(geo.nowX, geo.nowY)
        ..quadraticBezierTo(
          geo.controlPoint(scenario).dx,
          geo.controlPoint(scenario).dy,
          geo.endX,
          geo.y(scenario.target),
        );
      canvas.drawPath(
        dashPath(path, 5, 4),
        Paint()
          ..color = scenario.color.withValues(alpha: dim ? 0.3 : 0.9)
          ..style = PaintingStyle.stroke
          ..strokeWidth = on ? 2.6 : 1.8
          ..strokeCap = StrokeCap.round,
      );
      if (on) {
        canvas.drawPath(
          path,
          Paint()
            ..color = scenario.color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.6
            ..strokeCap = StrokeCap.round,
        );
      }
      final end = Offset(geo.endX, geo.y(scenario.target));
      canvas.drawCircle(
        end,
        on ? 4.5 : 3.2,
        Paint()..color = surfaceColor,
      );
      canvas.drawCircle(
        end,
        on ? 4.5 : 3.2,
        Paint()
          ..color = scenario.color.withValues(alpha: dim ? 0.3 : 1)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8,
      );
      _text(
        canvas,
        faNum(scenario.target.round()),
        at: end + const Offset(9, 0),
        align: TextAlign.left,
        size: 11,
        color: scenario.color.withValues(alpha: dim ? 0.45 : 1),
        weight: FontWeight.w700,
      );
    }
    canvas.restore();

    // The "now" dot, landing as the history arrives. (The slow pulse ring
    // lives in [_NowPulsePainter] on its own layer, so this painter sleeps
    // once the entrance lands instead of repainting at 60fps forever.)
    final dotScale = historyProgress.clamp(0.0, 1.0);
    if (dotScale > 0) {
      canvas.drawCircle(
        Offset(geo.nowX, geo.nowY),
        4.2 * dotScale,
        Paint()..color = _historyColor,
      );
      canvas.drawCircle(
        Offset(geo.nowX, geo.nowY),
        4.2 * dotScale,
        Paint()
          ..color = surfaceColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _FanPainter oldDelegate) =>
      oldDelegate.historyProgress != historyProgress ||
      oldDelegate.fanProgress != fanProgress ||
      oldDelegate.hotIndex != hotIndex ||
      oldDelegate.scrubIndex != scrubIndex ||
      oldDelegate.gridColor != gridColor ||
      oldDelegate.labelColor != labelColor ||
      oldDelegate.surfaceColor != surfaceColor ||
      oldDelegate.firstDate != firstDate ||
      oldDelegate.horizonDays != horizonDays;
}

/// The live tail of the "now" dot: a slow ring leaving every few seconds.
/// Split from [_FanPainter] so the main chart paints once and sleeps while
/// only this tiny layer repaints.
class _NowPulsePainter extends CustomPainter {
  _NowPulsePainter({
    required this.center,
    required this.color,
    required this.phase,
  });

  final Offset center;
  final Color color;
  final double phase;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawCircle(
      center,
      4.2 + phase * 10,
      Paint()
        ..color = color.withValues(alpha: (1 - phase) * 0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
  }

  @override
  bool shouldRepaint(covariant _NowPulsePainter oldDelegate) =>
      oldDelegate.phase != phase ||
      oldDelegate.center != center ||
      oldDelegate.color != color;
}

class _ForecastFanChartState extends State<ForecastFanChart>
    with TickerProviderStateMixin, AutomaticKeepAliveClientMixin {
  late final AnimationController _entrance;
  late final AnimationController _pulse;
  late final Animation<double> _historyProgress;
  late final Animation<double> _fanProgress;
  int? _hotIndex;
  int? _scrubIndex;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _entrance = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    );
    // Hoisted: building a CurvedAnimation per frame inside the builder
    // allocates on every tick for no reason.
    _historyProgress = CurvedAnimation(
      parent: _entrance,
      curve: const Interval(0, 0.55),
    );
    _fanProgress = CurvedAnimation(
      parent: _entrance,
      curve: const Interval(0.45, 1),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Reduced motion shows the finished chart and drops the live ring.
    if (MediaQuery.disableAnimationsOf(context)) {
      _entrance.value = 1;
    } else {
      if (!_entrance.isCompleted && _entrance.value == 0) {
        _entrance.forward();
      }
      if (!_pulse.isAnimating) _pulse.repeat();
    }
  }

  @override
  void dispose() {
    _entrance.dispose();
    _pulse.dispose();
    super.dispose();
  }

  void _onHover(Offset local, Size size, _FanData data, _FanGeometry geo) {
    // A hover over an empty chart has nothing to own; without this the
    // scrub tip below would index into an empty day list.
    if (data.cumulative.isEmpty) return;
    if (local.dx <= geo.nowX + 6) {
      var nearest = 0;
      for (var i = 1; i < data.cumulative.length; i++) {
        if ((geo.historyX(i) - local.dx).abs() <
            (geo.historyX(nearest) - local.dx).abs()) {
          nearest = i;
        }
      }
      if (_scrubIndex != nearest || _hotIndex != null) {
        setState(() {
          _scrubIndex = nearest;
          _hotIndex = null;
        });
      }
      return;
    }
    // In the fan the nearest projection owns the pointer, so the readout
    // walks from high to mean to low as the pointer drifts. Right after
    // "now" the three curves still overlap, so picking one there would be
    // a guess - the pointer must clear a minimum spread first.
    final t = ((local.dx - geo.nowX) / (geo.endX - geo.nowX)).clamp(0.0, 1.0);
    final heights = [
      for (final scenario in data.scenarios) geo.curvePoint(scenario, t).dy,
    ];
    final spread = heights.reduce(math.max) - heights.reduce(math.min);
    if (spread < 24) {
      if (_hotIndex != null || _scrubIndex != null) {
        setState(() {
          _hotIndex = null;
          _scrubIndex = null;
        });
      }
      return;
    }
    var nearest = 0;
    var best = double.infinity;
    for (var i = 0; i < heights.length; i++) {
      final distance = (heights[i] - local.dy).abs();
      if (distance < best) {
        best = distance;
        nearest = i;
      }
    }
    if (_hotIndex != nearest || _scrubIndex != null) {
      setState(() {
        _hotIndex = nearest;
        _scrubIndex = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final data = _FanData(days: widget.days, horizonDays: widget.horizonDays);

    final shown =
        _hotIndex == null ? data.scenarios[1] : data.scenarios[_hotIndex!];
    // What the scenario ADDS over the horizon. The old "+42.9%" badge was
    // (mean*3)/(mean*7) = 3/7 for the mean scenario: constant, whatever the
    // data, and it compared a 7-day total with a 10-day one.
    final gain = shown.target - data.now;

    final summary = data.dailyMinutes.isEmpty
        ? 'پیش‌بینی ${faNum(widget.horizonDays)} روز آینده: هنوز داده‌ای ثبت نشده است'
        : 'پیش‌بینی مجموع تجمعی پس از ${faNum(widget.horizonDays)} روز آینده، از مجموع '
            '${faNum(data.now.round())} دقیقه ${faNum(data.dailyMinutes.length)} روز گذشته: '
            'خوش‌بینانه ${faNum(data.scenarios[0].target.round())}، '
            'موردانتظار ${faNum(data.scenarios[1].target.round())}، '
            'محتاطانه ${faNum(data.scenarios[2].target.round())} دقیقه';

    return Semantics(
      label: summary,
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('پیش‌بینی روند مطالعه', style: theme.textTheme.titleMedium),
            const SizedBox(height: 2),
            Text(
              'عملکرد ${faNum(data.dailyMinutes.length)} روز گذشته و سه سناریوی '
              '${faNum(widget.horizonDays)} روز آینده',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            // Header: the hot scenario owns the readout; the mean holds it
            // otherwise. A Wrap so long Persian strings fold instead of
            // overflowing on narrow cards.
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                Text(
                  '${faNum(gain.round())} دقیقه',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: shown.color,
                  ),
                ),
                if (data.dailyMinutes.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: shown.color.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      'روزی ≈${faNum(shown.pacePerDay.round())} دقیقه',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: shown.color,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                Text(
                  'مطالعهٔ اضافه در ${faNum(widget.horizonDays)} روز آینده '
                  '(سناریوی ${shown.label})',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'مجموع تجمعی از ${faNum(data.now.round())} به '
              '${faNum(shown.target.round())} دقیقه می‌رسد. محور عمودی: '
              'مجموع دقیقه‌های مطالعه از ابتدای بازه.',
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 190,
              child: RepaintBoundary(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final size = Size(constraints.maxWidth, 190);
                    final geo = _FanGeometry(data: data, size: size);
                    final reduce = MediaQuery.disableAnimationsOf(context);
                    return Stack(
                      children: [
                        Positioned.fill(
                          child: AnimatedBuilder(
                            animation: _entrance,
                            builder: (context, _) {
                              final historyProgress =
                                  reduce ? 1.0 : _historyProgress.value;
                              final fanProgress =
                                  reduce ? 1.0 : _fanProgress.value;
                              return MouseRegion(
                                onHover: (event) => _onHover(
                                  event.localPosition,
                                  size,
                                  data,
                                  geo,
                                ),
                                onExit: (_) => setState(() {
                                  _hotIndex = null;
                                  _scrubIndex = null;
                                }),
                                child: Directionality(
                                  textDirection: TextDirection.ltr,
                                  child: CustomPaint(
                                    painter: _FanPainter(
                                      data: data,
                                      geo: geo,
                                      historyProgress: historyProgress,
                                      fanProgress: fanProgress,
                                      hotIndex: _hotIndex,
                                      scrubIndex: _scrubIndex,
                                      gridColor: colors.outlineVariant,
                                      labelColor: colors.onSurfaceVariant,
                                      surfaceColor: colors.surface,
                                      firstDate: widget.days.isEmpty
                                          ? DateTime.now()
                                          : widget.days.first.date,
                                      horizonDays: widget.horizonDays,
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                        // The pulse ring on its own layer: it repaints alone
                        // while the chart above sleeps after the entrance.
                        // It joins once the now dot has landed. IgnorePointer:
                        // a full-size CustomPaint hit-tests itself and would
                        // otherwise swallow every hover aimed at the chart.
                        if (!reduce)
                          Positioned.fill(
                            child: IgnorePointer(
                              child: AnimatedBuilder(
                                animation: Listenable.merge([
                                  _entrance,
                                  _pulse,
                                ]),
                                builder: (context, _) {
                                  if (_historyProgress.value < 1) {
                                    return const SizedBox.shrink();
                                  }
                                  return CustomPaint(
                                    painter: _NowPulsePainter(
                                      center: Offset(geo.nowX, geo.nowY),
                                      color: ChartColors.teal,
                                      phase: _pulse.value,
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),
                        if (_scrubIndex != null) _scrubTip(data, geo),
                        if (_hotIndex != null && _scrubIndex == null)
                          _hotTip(data, geo, data.scenarios[_hotIndex!]),
                      ],
                    );
                  },
                ),
              ),
            ),
            const SizedBox(height: 10),
            // Scenario legend: the touch/keyboard path to the header readout
            // (hover alone would strand pointer-less users).
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var i = 0; i < data.scenarios.length; i++)
                  ChartChip(
                    label: data.scenarios[i].label,
                    dot: data.scenarios[i].color,
                    activeColor: data.scenarios[i].color,
                    selected: (_hotIndex ?? 1) == i,
                    onTap: () => setState(() {
                      _hotIndex = _hotIndex == i ? null : i;
                    }),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Floating readout for the scrubbed history day, placed beside its dot.
  Widget _scrubTip(_FanData data, _FanGeometry geo) {
    final index = _scrubIndex!;
    if (index < 0 || index >= widget.days.length) {
      return const SizedBox.shrink();
    }
    final day = widget.days[index];
    final at = chartTipPlacement(
      anchor: Offset(geo.historyX(index), geo.y(data.cumulative[index])),
      chartSize: geo.size,
    );
    return Positioned(
      left: at.dx,
      top: at.dy,
      // The readout is output, never input: a cursor landing on the card
      // must keep talking to the chart underneath, not to the card.
      child: IgnorePointer(
        child: ChartTipCard(
          title: faDatePlain(day.date),
          lines: [
            '${faNum(data.dailyMinutes[index].round())} دقیقه',
            'انباشته ${faNum(data.cumulative[index].round())} دقیقه',
          ],
        ),
      ),
    );
  }

  /// Floating readout for the hovered projection, beside its target dot.
  Widget _hotTip(_FanData data, _FanGeometry geo, _Scenario scenario) {
    final at = chartTipPlacement(
      anchor: Offset(geo.endX, geo.y(scenario.target)),
      chartSize: geo.size,
    );
    return Positioned(
      left: at.dx,
      top: at.dy,
      child: IgnorePointer(
        child: ChartTipCard(
          title: 'سناریوی ${scenario.label}',
          accent: scenario.color,
          lines: [
            '${faNum((scenario.target - data.now).round())} دقیقه در '
                '${faNum(widget.horizonDays)} روز',
            '${scenario.paceHint}: ${faNum(scenario.pacePerDay.round())} دقیقه در روز',
          ],
        ),
      ),
    );
  }
}
