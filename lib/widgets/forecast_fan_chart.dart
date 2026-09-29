import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/formatting/fa_format.dart';
import '../models/statistics.dart';
import '../theme/app_theme.dart';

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
    final low = dailyMinutes.isEmpty ? 0.0 : dailyMinutes.reduce(math.min);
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

  double get plotWidth => size.width - padLeft - padRight;
  double get plotHeight => size.height - padTop - padBottom;
  double get historyWidth => plotWidth * 0.56;
  double get nowX => padLeft + historyWidth;
  double get endX => size.width - padRight;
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

Path _dashPath(Path source, double dash, double gap) {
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

class _FanPainter extends CustomPainter {
  _FanPainter({
    required this.data,
    required this.geo,
    required this.historyProgress,
    required this.fanProgress,
    required this.hotIndex,
    required this.scrubIndex,
    required this.pulse,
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

  /// 0..1 pulse phase for the "now" ring; -1 disables the ring.
  final double pulse;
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
    // Gridlines + value labels.
    final grid = Paint()
      ..color = gridColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (final value in geo.gridValues) {
      final lineY = geo.y(value);
      canvas.drawLine(
        Offset(_FanGeometry.padLeft, lineY),
        Offset(geo.endX, lineY),
        grid,
      );
      _text(
        canvas,
        faNum(value.round()),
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
        _dashPath(path, 5, 4),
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

    // The "now" dot, landing as the history arrives.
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
      // The live tail: a slow ring leaving the dot every few seconds.
      if (pulse >= 0 && dotScale >= 1) {
        canvas.drawCircle(
          Offset(geo.nowX, geo.nowY),
          4.2 + pulse * 10,
          Paint()
            ..color = _historyColor.withValues(alpha: (1 - pulse) * 0.45)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _FanPainter oldDelegate) =>
      oldDelegate.historyProgress != historyProgress ||
      oldDelegate.fanProgress != fanProgress ||
      oldDelegate.hotIndex != hotIndex ||
      oldDelegate.scrubIndex != scrubIndex ||
      oldDelegate.pulse != pulse ||
      oldDelegate.gridColor != gridColor ||
      oldDelegate.labelColor != labelColor ||
      oldDelegate.surfaceColor != surfaceColor ||
      oldDelegate.firstDate != firstDate ||
      oldDelegate.horizonDays != horizonDays;
}

class _ForecastFanChartState extends State<ForecastFanChart>
    with TickerProviderStateMixin {
  late final AnimationController _entrance;
  late final AnimationController _pulse;
  int? _hotIndex;
  int? _scrubIndex;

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
    // walks from high to mean to low as the pointer drifts.
    final t = ((local.dx - geo.nowX) / (geo.endX - geo.nowX)).clamp(0.0, 1.0);
    var nearest = 0;
    var best = double.infinity;
    for (var i = 0; i < data.scenarios.length; i++) {
      final distance =
          (geo.curvePoint(data.scenarios[i], t).dy - local.dy).abs();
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
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final data = _FanData(days: widget.days, horizonDays: widget.horizonDays);

    final shown =
        _hotIndex == null ? data.scenarios[1] : data.scenarios[_hotIndex!];
    final pct =
        data.now > 0 ? (shown.target - data.now) / data.now * 100 : null;

    final summary = data.dailyMinutes.isEmpty
        ? 'پیش‌بینی ${faNum(widget.horizonDays)} روز آینده: هنوز داده‌ای ثبت نشده است'
        : 'پیش‌بینی ${faNum(widget.horizonDays)} روز آینده از مجموع '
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
                  '${faNum(shown.target.round())} دقیقه',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: shown.color,
                  ),
                ),
                if (pct != null)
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
                      rtl(
                        '${pct >= 0 ? '+' : '−'}${faNum(pct.abs(), fractionDigits: 1)}٪',
                      ),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: shown.color,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                Text(
                  'سناریوی ${shown.label} تا ${faNum(widget.horizonDays)} روز آینده',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 190,
              child: RepaintBoundary(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final size = Size(constraints.maxWidth, 190);
                    final geo = _FanGeometry(data: data, size: size);
                    return AnimatedBuilder(
                      animation: Listenable.merge([_entrance, _pulse]),
                      builder: (context, _) {
                        final reduce = MediaQuery.disableAnimationsOf(
                          context,
                        );
                        final historyProgress = reduce
                            ? 1.0
                            : CurvedAnimation(
                                parent: _entrance,
                                curve: const Interval(0, 0.55),
                              ).value;
                        final fanProgress = reduce
                            ? 1.0
                            : CurvedAnimation(
                                parent: _entrance,
                                curve: const Interval(0.45, 1),
                              ).value;
                        return Stack(
                          children: [
                            Positioned.fill(
                              child: MouseRegion(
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
                                      pulse: reduce ? -1 : _pulse.value,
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
                              ),
                            ),
                            if (_scrubIndex != null) _scrubTip(data, geo),
                            if (_hotIndex != null && _scrubIndex == null)
                              _hotTip(data, geo, data.scenarios[_hotIndex!]),
                          ],
                        );
                      },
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
                  _ScenarioChip(
                    scenario: data.scenarios[i],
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

  /// Floating readout for the scrubbed history day.
  Widget _scrubTip(_FanData data, _FanGeometry geo) {
    final index = _scrubIndex!;
    final day = widget.days[index];
    final x = geo.historyX(index);
    final left =
        (x + 12).clamp(0.0, math.max(0.0, geo.size.width - 150)).toDouble();
    return Positioned(
      left: left,
      top: 0,
      child: _TipCard(
        lines: [
          faDatePlain(day.date),
          '${faNum(data.dailyMinutes[index].round())} دقیقه',
          'انباشته ${faNum(data.cumulative[index].round())} دقیقه',
        ],
      ),
    );
  }

  /// Floating readout for the hovered projection.
  Widget _hotTip(_FanData data, _FanGeometry geo, _Scenario scenario) {
    final left = (geo.endX - 150)
        .clamp(0.0, math.max(0.0, geo.size.width - 150))
        .toDouble();
    return Positioned(
      left: left,
      top: 0,
      child: _TipCard(
        accent: scenario.color,
        lines: [
          'سناریوی ${scenario.label}',
          '${faNum(scenario.target.round())} دقیقه',
          '${scenario.paceHint}: ${faNum(scenario.pacePerDay.round())} دقیقه در روز',
        ],
      ),
    );
  }
}

class _TipCard extends StatelessWidget {
  const _TipCard({required this.lines, this.accent});

  final List<String> lines;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Container(
        width: 150,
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
              lines.first,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onInverseSurface.withValues(
                  alpha: 0.76,
                ),
              ),
            ),
            for (final line in lines.skip(1))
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

class _ScenarioChip extends StatelessWidget {
  const _ScenarioChip({
    required this.scenario,
    required this.selected,
    required this.onTap,
  });

  final _Scenario scenario;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: selected
          ? scenario.color.withValues(alpha: 0.16)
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
                  ? scenario.color.withValues(alpha: 0.7)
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
                  color: scenario.color,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                scenario.label,
                style: theme.textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  color:
                      selected ? scenario.color : theme.colorScheme.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
