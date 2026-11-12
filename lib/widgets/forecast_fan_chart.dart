import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/formatting/fa_format.dart';
import '../core/formatting/jalali.dart';
import '../core/painting/dashed_path.dart';
import '../models/statistics.dart';
import '../theme/app_theme.dart';
import 'common/chart_chip.dart';
import 'common/chart_tip_card.dart';
import 'stats/stats_type.dart';

/// The x-axis label for one history column: the Jalali day of the month, in
/// Persian digits. `DateTime.day` is Gregorian and printed ۲۸ ۲۹ ۳۰ ۱ ۲ ۳ ۴
/// under a Jalali calendar - the wrong month's days on every column.
String fanDayLabel(DateTime date) => faNum(Jalali.fromDateTime(date).day);

/// A study-tracker port of the beUI "price target fan": a trailing week of
/// daily columns walks into a "now" dot, then three dashed projections fan
/// out to a horizon.
///
/// **Every mark on the y axis is minutes in one day.** The history is one
/// column per day at that day's own minutes, and the three projections are
/// the daily pace they assume - best day, average day, slowest day - so the
/// goal line and the columns can be compared directly.
///
/// The history used to be a *cumulative* line. That made the chart lie about
/// effort: a 241-minute day only showed up as a steep slope, and a 120-minute
/// day drawn higher on the page read as "more study" - the opposite of the
/// truth. A cumulative history also forced the fan to plot horizon totals, so
/// the daily goal line was drawn against per-day data and never lined up with
/// anything.
///
/// The horizon defaults to 3 days: at 7 days the mean scenario always
/// lands on exactly 2x "now" (+100% no matter the data) and one outlier
/// day blows the whole fan up. Three days keeps every scenario readable.
///
/// The coordinate system stays LTR even though the surrounding Persian UI
/// is RTL, otherwise the history/fan order reads backwards.
class ForecastFanChart extends StatefulWidget {
  const ForecastFanChart({
    super.key,
    required this.days,
    this.horizonDays = 3,
    this.dailyGoalMinutes = 0,
  });

  final List<DailyActivity> days;

  /// How many days ahead the three scenarios project.
  final int horizonDays;

  /// The user's own daily target. Drawn on the fan as a horizontal
  /// reference so the projection is compared to the goal that produced it,
  /// not to an abstract scale. 0 hides the line.
  final int dailyGoalMinutes;

  @override
  State<ForecastFanChart> createState() => _ForecastFanChartState();
}

/// One projection: the daily rate it assumes, and where that rate came from.
///
/// Public so tests can assert the scale directly instead of sampling pixels.
class FanScenario {
  const FanScenario({
    required this.label,
    required this.paceHint,
    required this.pacePerDay,
    required this.color,
  });

  /// e.g. «خوش‌بینانه».
  final String label;

  /// e.g. «بهترین روز» - explains where the pace comes from.
  final String paceHint;
  final double pacePerDay;

  /// The projected daily rate, and the height the curve settles at. The
  /// horizon total is [pacePerDay] * [ForecastFanChart.horizonDays], shown in
  /// the header rather than on the axis.
  double get level => pacePerDay;
  final Color color;
}

/// The numbers behind one chart: the per-day history, the three projected
/// rates, and the single per-day ceiling everything is drawn against.
///
/// Public so a test can assert the scale that the columns are painted on -
/// the invariant that a taller day is drawn taller.
class FanChartData {
  FanChartData({
    required List<DailyActivity> days,
    required this.horizonDays,
    int dailyGoalMinutes = 0,
  }) {
    dailyMinutes = [
      for (final day in days) day.totalSeconds / 60.0,
    ];
    // The window total, for the header's "adds over the horizon" figure and
    // the share labels - never for the y axis.
    total = dailyMinutes.fold<double>(0, (sum, minutes) => sum + minutes);

    // **Today is excluded from every pace.** A day still in progress is not a
    // slow day: at 09:00 a 22-minute today read as the user's "slowest day"
    // and dragged the cautious scenario flat, and it dragged the mean down
    // with it, so the whole fan started under-stating the user. Completed
    // days only - the fan is a statement about what a finished day looks
    // like.
    final completed = dailyMinutes.length > 1
        ? dailyMinutes.sublist(0, dailyMinutes.length - 1)
        : dailyMinutes;
    completedMinutes = completed;

    // The "now" anchor the fan springs from: the mean completed day, not
    // today's running total. Starting the fan at a half-finished day made
    // every projection look like a collapse.
    now = completed.isEmpty
        ? 0.0
        : completed.fold<double>(0, (sum, minutes) => sum + minutes) /
            completed.length;

    final best = completed.isEmpty ? 0.0 : completed.reduce(math.max);
    // The cautious pace reads over active days only: a missed day is not a
    // "slow day", and letting one zero pin the whole scenario flat would
    // punish an otherwise steady week.
    final activeMinutes = completed.where((minutes) => minutes > 0);
    final low = activeMinutes.isEmpty ? 0.0 : activeMinutes.reduce(math.min);
    final mean = now;
    scenarios = [
      FanScenario(
        label: 'خوش‌بینانه',
        paceHint: 'بهترین روز',
        pacePerDay: best,
        color: const Color(0xFF4C7D3B),
      ),
      FanScenario(
        label: 'موردانتظار',
        paceHint: 'میانگین روزها',
        pacePerDay: mean,
        color: ChartColors.tealBright,
      ),
      FanScenario(
        label: 'محتاطانه',
        paceHint: 'کم‌کارترین روز',
        pacePerDay: low,
        color: const Color(0xFFDE8A2E),
      ),
    ];
    // Everything on the axis is a single day, so the goal line is the daily
    // goal itself - previously a 3-day total, which could not line up with
    // the per-day columns at all.
    goalPerDay = dailyGoalMinutes.toDouble();
    // The axis belongs to the data: the busiest completed day and the mean
    // set the ceiling, never the goal. A 480-minute goal above a 60-minute
    // week used to crush every column into the bottom eighth of the plot.
    final dataCeiling = math.max(best, now);
    yMax = dataCeiling <= 0 ? 30.0 : dataCeiling * 1.15;
  }

  late final List<double> dailyMinutes;

  /// The window minus its last (in-progress) day. Every pace is measured on
  /// these, and the fan springs from their mean.
  late final List<double> completedMinutes;

  /// The window's total minutes - for the header figure and the tooltips,
  /// never for a y coordinate.
  late final double total;

  /// The mean **completed** day: the anchor the fan springs from. Not
  /// today's running total, which would make the fan read as a drop.
  late final double now;
  late final List<FanScenario> scenarios;
  late final double yMax;

  /// The user's own daily goal in minutes per day, 0 when unset.
  late final double goalPerDay;

  /// Horizon length in days, for splitting the plot between history columns
  /// and future slots.
  final int horizonDays;

  /// True when the goal sits above the plotted axis. The painter then skips
  /// the goal line - drawn off-chart it could never be compared with a
  /// column - and the header names it instead.
  bool get goalAboveChart => goalPerDay > yMax;
}

/// Pixel geometry for a concrete chart size. History takes one pitch per day
/// and the fan one pitch per horizon day, so the future never reads longer
/// than the past - the old 56/44 split gave 3 future slots nearly twice the
/// room of 7 history days.
///
/// Public so a test can assert "a taller day is drawn taller" as geometry
/// rather than by sampling pixels.
class FanChartGeometry {
  FanChartGeometry({required this.data, required this.size});

  final FanChartData data;
  final Size size;

  static const double padLeft = 46;
  static const double padRight = 68;
  static const double padTop = 10;
  static const double padBottom = 26;

  /// Clamped: on an absurdly narrow card the pads alone exceed the width,
  /// and an inverted plot would mirror every coordinate.
  double get plotWidth => math.max(40.0, size.width - padLeft - padRight);
  double get plotHeight => math.max(40.0, size.height - padTop - padBottom);

  /// One day's lane, shared by history columns and future slots alike.
  double get _pitch {
    final slots = data.dailyMinutes.length + data.horizonDays;
    if (slots <= 0) return plotWidth;
    return plotWidth / slots;
  }

  double get historyWidth => _pitch * data.dailyMinutes.length;

  /// The fan springs from the last bar's own centre, not from half a slot
  /// beside it - the guide, the dot and the column visibly agree on "now".
  double get nowX => data.dailyMinutes.isEmpty
      ? padLeft + historyWidth
      : historyX(data.dailyMinutes.length - 1);
  double get endX => padLeft + plotWidth;
  double get baseY => size.height - padBottom;

  double y(double value) =>
      padTop + (1 - (value / data.yMax).clamp(0.0, 1.0)) * plotHeight;

  /// Centre of one day's column, oldest at the reading start.
  double historyX(int index) {
    final n = data.dailyMinutes.length;
    if (n <= 1) return padLeft + (historyWidth - _barSlot) / 2;
    return padLeft + ((index + 0.5) / n) * historyWidth;
  }

  /// Lane each column gets: the whole history width split by the day count.
  double get _barSlot => data.dailyMinutes.isEmpty
      ? historyWidth
      : historyWidth / data.dailyMinutes.length;

  /// Centre of one future day's slot, k = 0, 1, ... The fan curves are
  /// continuous, but the slots give the axis its ticks and keep the future
  /// honest about its length: one pitch each, like history.
  double futureX(int k) => nowX + (k + 0.5) * _pitch;

  /// Column width, leaving a visible gap so a week of bars reads as seven
  /// separate days rather than one block.
  double get barWidth => math.min(_barSlot - 6, 26);

  /// The top edge of one day's column, in the chart's own coordinates. The
  /// height a reader actually sees: [barTop] - [baseY].
  double barTop(int index) => y(data.dailyMinutes[index]);

  /// The drawn height of one day's column, in pixels.
  double barHeight(int index) => baseY - barTop(index);

  double get nowY => y(data.now);

  /// Quadratic control point for a scenario's projection curve.
  Offset controlPoint(FanScenario scenario) {
    final ty = y(scenario.level);
    return Offset(
      nowX + (endX - nowX) * 0.5,
      nowY + (ty - nowY) * 0.15,
    );
  }

  /// Point on a scenario's curve at t (0 = now, 1 = horizon).
  Offset curvePoint(FanScenario scenario, double t) {
    final c = controlPoint(scenario);
    final end = Offset(endX, y(scenario.level));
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
    required this.historyColor,
    required this.dayDates,
    required this.horizonDays,
    this.fontFamily,
  });

  final FanChartData data;
  final FanChartGeometry geo;
  final double historyProgress;
  final double fanProgress;
  final int? hotIndex;
  final int? scrubIndex;

  final Color gridColor;
  final Color labelColor;
  final Color surfaceColor;

  /// The history series' blue - columns, the newest column's outline, the
  /// «امروز» axis mark, the scrub dot and the now anchor. The user asked for
  /// the same blue as the month chart, deliberately not the page teal, so
  /// the widget picks [ChartColors.monthBlueFor] and hands it in.
  final Color historyColor;

  /// One date per history day, for the weekday letters on the x axis.
  final List<DateTime> dayDates;
  final int horizonDays;
  final String? fontFamily;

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
          // TextPainter does not inherit the theme's font, so without this
          // the axis labels fell back to the platform face beside Vazirmatn.
          fontFamily: fontFamily,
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
    // Gridlines + value labels, in minutes per day. Consecutive values
    // rounding to the same integer (a sub-4-minute week) collapse into one
    // label instead of printing a stack of identical «۰»s.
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
        Offset(FanChartGeometry.padLeft, lineY),
        Offset(geo.endX, lineY),
        grid,
      );
      _text(
        canvas,
        faNum(rounded),
        at: Offset(FanChartGeometry.padLeft - 7, lineY),
        align: TextAlign.right,
        size: 11,
      );
    }

    // X axis: the day of the month under each column, so the week reads as a
    // calendar instead of an anonymous slope. Single weekday letters were
    // unreadable at this size - «ج» and «چ» differ by one dot, and so do «ش»,
    // «س» and «ی» - and the last column's letter duplicated the «امروز» mark
    // sitting next to it. Only the last number carries weight.
    for (var i = 0; i < data.dailyMinutes.length; i++) {
      final isLast = i == data.dailyMinutes.length - 1;
      _text(
        canvas,
        // The last column's own day number is its "today" mark: the guide,
        // the dot and the column visibly agree, so a second «امروز» label
        // half a slot beside it would only ask which one is today.
        isLast
            ? '${fanDayLabel(dayDates[i])} · امروز'
            : fanDayLabel(dayDates[i]),
        at: Offset(geo.historyX(i), geo.baseY + 12),
        align: TextAlign.center,
        size: 11,
        weight: isLast ? FontWeight.w800 : FontWeight.w500,
        color: isLast ? historyColor : null,
      );
    }
    // One tick per future day, on the same pitch as history.
    for (var k = 0; k < data.horizonDays; k++) {
      final tickX = geo.futureX(k);
      if (tickX > geo.endX) break;
      canvas.drawLine(
        Offset(tickX, geo.baseY),
        Offset(tickX, geo.baseY + 4),
        grid,
      );
    }
    _text(
      canvas,
      '${faNum(horizonDays)} روز بعد',
      at: Offset(geo.endX, geo.baseY + 12),
      align: TextAlign.center,
      size: 11,
    );

    // The user's own daily goal, on the same per-day scale as the columns -
    // so a bar either clears this line or it does not. Skipped when the goal
    // sits above the axis: a line off-chart answers nothing, and the header
    // names it instead.
    if (data.goalPerDay > 0 && !data.goalAboveChart) {
      final goalY = geo.y(data.goalPerDay);
      canvas.drawPath(
        dashPath(
          Path()
            ..moveTo(FanChartGeometry.padLeft, goalY)
            ..lineTo(geo.endX, goalY),
          6,
          4,
        ),
        Paint()
          ..color = const Color(0xFFDE8A2E).withValues(alpha: 0.85)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4,
      );
      _text(
        canvas,
        'هدف روزی ${faNum(data.goalPerDay.round())}',
        at: Offset(geo.endX, goalY - 9),
        align: TextAlign.right,
        size: 11,
        color: const Color(0xFFDE8A2E),
        weight: FontWeight.w800,
      );
    }

    // The "now" guide.
    final guide = Paint()
      ..color = gridColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(geo.nowX, FanChartGeometry.padTop),
      Offset(geo.nowX, geo.baseY),
      guide,
    );

    // History: one column per day, at that day's own minutes. This is the
    // fix for the cumulative line, where a 241-minute day read as a slope
    // and a 120-minute day drawn higher on the page looked like more study.
    if (data.dailyMinutes.isNotEmpty) {
      canvas.save();
      canvas.clipRect(
        Rect.fromLTRB(
          0,
          0,
          FanChartGeometry.padLeft + geo.historyWidth * historyProgress,
          size.height,
        ),
      );
      for (var i = 0; i < data.dailyMinutes.length; i++) {
        final minutes = data.dailyMinutes[i];
        final top = geo.y(minutes);
        // An empty day still gets a 2px stub: "no study" and "no bar at all"
        // should look the same, and a zero-height rect would not.
        final height = math.max(2.0, geo.baseY - top);
        final rect = RRect.fromRectAndCorners(
          Rect.fromLTRB(
            geo.historyX(i) - geo.barWidth / 2,
            geo.baseY - height,
            geo.historyX(i) + geo.barWidth / 2,
            geo.baseY,
          ),
          topLeft: const Radius.circular(4),
          topRight: const Radius.circular(4),
        );
        final isNewest = i == data.dailyMinutes.length - 1;
        canvas.drawRRect(
          rect,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: minutes > 0
                  ? [
                      historyColor,
                      historyColor.withValues(alpha: 0.55),
                    ]
                  : [
                      gridColor.withValues(alpha: 0.5),
                      gridColor.withValues(alpha: 0.5),
                    ],
            ).createShader(rect.outerRect),
        );
        // The goal line is the comparison the whole chart exists for, so the
        // days that clear it are named.
        if (data.goalPerDay > 0 && minutes >= data.goalPerDay) {
          canvas.drawCircle(
            Offset(geo.historyX(i), geo.baseY - height - 5),
            2.4,
            Paint()..color = const Color(0xFFDE8A2E),
          );
        }
        if (isNewest) {
          canvas.drawRRect(
            rect,
            Paint()
              ..color = historyColor
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.4,
          );
        }
      }
      canvas.restore();
      // The baseline the columns stand on, so they never float.
      canvas.drawLine(
        Offset(FanChartGeometry.padLeft, geo.baseY),
        Offset(geo.endX, geo.baseY),
        Paint()
          ..color = gridColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    }

    // Scrub crosshair on the history.
    if (scrubIndex != null &&
        scrubIndex! >= 0 &&
        scrubIndex! < data.dailyMinutes.length) {
      final x = geo.historyX(scrubIndex!);
      final pointY = geo.y(data.dailyMinutes[scrubIndex!]);
      canvas.drawLine(
        Offset(x, FanChartGeometry.padTop),
        Offset(x, geo.baseY),
        Paint()
          ..color = gridColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
      canvas.drawCircle(
        Offset(x, pointY),
        4,
        Paint()..color = historyColor,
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
          geo.y(scenario.level),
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
      final end = Offset(geo.endX, geo.y(scenario.level));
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
      // The end label is the daily rate, matching the axis and the columns.
      _text(
        canvas,
        faNum(scenario.level.round()),
        at: end + const Offset(9, 0),
        align: TextAlign.left,
        size: 11,
        color: scenario.color.withValues(alpha: dim ? 0.45 : 1),
        weight: FontWeight.w700,
      );
    }
    canvas.restore();

    // The "now" anchor, joining the newest column to the fan's start. It
    // lands as the history arrives. (The slow pulse ring lives in
    // [_NowPulsePainter] on its own layer, so this painter sleeps once the
    // entrance lands instead of repainting at 60fps forever.)
    final dotScale = historyProgress.clamp(0.0, 1.0);
    if (dotScale > 0) {
      canvas.drawCircle(
        Offset(geo.nowX, geo.nowY),
        4.2 * dotScale,
        Paint()..color = historyColor,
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
      oldDelegate.dayDates != dayDates ||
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

  void _onHover(
    Offset local,
    Size size,
    FanChartData data,
    FanChartGeometry geo,
  ) {
    // A hover over an empty chart has nothing to own; without this the
    // scrub tip below would index into an empty day list.
    if (data.dailyMinutes.isEmpty) return;
    if (local.dx <= geo.nowX + 6) {
      var nearest = 0;
      for (var i = 1; i < data.dailyMinutes.length; i++) {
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
    final data = FanChartData(
      days: widget.days,
      horizonDays: widget.horizonDays,
      dailyGoalMinutes: widget.dailyGoalMinutes,
    );

    final shown =
        _hotIndex == null ? data.scenarios[1] : data.scenarios[_hotIndex!];
    // What the scenario ADDS over the horizon: the daily rate times the days.
    // Stated as a total because that is the actionable figure ("۱۲۲ دقیقه in
    // 3 days"), while the axis itself stays in minutes per day.
    final gain = shown.pacePerDay * widget.horizonDays;

    final summary = data.dailyMinutes.isEmpty
        ? 'پیش‌بینی ${faNum(widget.horizonDays)} روز آینده: هنوز داده‌ای ثبت نشده است'
        // Say the paces come from *completed* days - the whole point of
        // excluding today is that a half-finished day is not a pace.
        : 'ساعت‌های مطالعهٔ روزانهٔ ${faNum(data.dailyMinutes.length)} روز اخیر '
            '(مجموع ${faNum(data.total.round())} دقیقه). ریتم هر روز در '
            '${faNum(widget.horizonDays)} روز آینده، بر پایهٔ '
            '${faNum(data.completedMinutes.length)} روز کامل‌شده: خوش‌بینانه '
            '${faNum(data.scenarios[0].level.round())}، موردانتظار '
            '${faNum(data.scenarios[1].level.round())}، محتاطانه '
            '${faNum(data.scenarios[2].level.round())} دقیقه';

    return Semantics(
      label: summary,
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'پیش‌بینی روند مطالعه',
              style: StatsType.chartTitle(context),
            ),
            const SizedBox(height: 2),
            Text(
              'هر ستون دقیقهٔ همان روز $kMiddleDot خط‌چین‌ها ریتم '
              '${faNum(widget.horizonDays)} روز آینده',
              style: StatsType.micro(context),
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
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      'روزی ≈${faNum(shown.pacePerDay.round())} دقیقه',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: shown.color,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                // The goal lives above the plotted axis: no line could show
                // it, so the header says where it is instead. Same chip
                // shape as the pace chip, in the goal line's own orange.
                if (data.goalAboveChart)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(
                        0xFFDE8A2E,
                      ).withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      'هدف ${faNum(data.goalPerDay.round())}، بالاتر از نمودار',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: const Color(0xFFDE8A2E),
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
            const SizedBox(height: 10),
            SizedBox(
              height: 210,
              child: RepaintBoundary(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final size = Size(constraints.maxWidth, 210);
                    final geo = FanChartGeometry(data: data, size: size);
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
                                      historyColor: ChartColors.monthBlueFor(
                                        colors.brightness,
                                      ),
                                      dayDates: [
                                        for (final day in widget.days) day.date,
                                      ],
                                      horizonDays: widget.horizonDays,
                                      fontFamily:
                                          theme.textTheme.bodySmall?.fontFamily,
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
                                      color: ChartColors.monthBlueFor(
                                        colors.brightness,
                                      ),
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

  /// Floating readout for the scrubbed history day, placed beside its column.
  Widget _scrubTip(FanChartData data, FanChartGeometry geo) {
    final index = _scrubIndex!;
    if (index < 0 || index >= widget.days.length) {
      return const SizedBox.shrink();
    }
    final day = widget.days[index];
    final minutes = data.dailyMinutes[index];
    final at = chartTipPlacement(
      anchor: Offset(geo.historyX(index), geo.y(minutes)),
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
            '${faNum(minutes.round())} دقیقه',
            '${faNum(day.reviewCount)} مرور',
          ],
        ),
      ),
    );
  }

  /// Floating readout for the hovered projection, beside its end dot.
  Widget _hotTip(
    FanChartData data,
    FanChartGeometry geo,
    FanScenario scenario,
  ) {
    final at = chartTipPlacement(
      anchor: Offset(geo.endX, geo.y(scenario.level)),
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
            'روزی ${faNum(scenario.pacePerDay.round())} دقیقه',
            'مجموع ${faNum((scenario.pacePerDay * widget.horizonDays).round())} '
                'دقیقه در ${faNum(widget.horizonDays)} روز',
          ],
        ),
      ),
    );
  }
}
