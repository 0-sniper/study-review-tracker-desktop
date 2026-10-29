import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/formatting/fa_format.dart';
import '../../core/formatting/jalali.dart';
import '../../models/range_stats.dart';
import '../../theme/app_theme.dart';
import 'stats_type.dart';

/// The current week as seven columns, Saturday to Friday.
///
/// Teal, because teal is the app's study-data colour everywhere else - a
/// monochrome ink strip read as heavy chrome next to the teal charts. Today
/// takes the amber accent; hovering a bar lifts it to full strength while
/// the rest step back. Days past today are the future, not zeros, so they
/// render as blank slots with dimmed letters rather than flat "empty" bars.
class WeeklyBarsChart extends StatefulWidget {
  const WeeklyBarsChart({
    super.key,
    required this.dailyMinutes,
    this.comparison,
  });

  /// Oldest-first minutes per day, index 0 = Saturday. Length is the days
  /// elapsed so far (1..7); the tail is the future.
  final List<double> dailyMinutes;

  /// The week and the week before it, when the caller measured both. Renders
  /// one line stating the change in words; a week with no previous total
  /// says nothing at all rather than «از صفر».
  final PeriodComparison? comparison;

  @override
  State<WeeklyBarsChart> createState() => _WeeklyBarsChartState();
}

class _WeeklyBarsChartState extends State<WeeklyBarsChart> {
  int? _hot;

  /// The value label's single-line height at the current text scale. The
  /// label over each bar is labelSmall at 11px/w700, so that is what is
  /// measured - the slot's tallest allowed line, not a guess at one.
  static double _valueLineHeight(ThemeData theme, BuildContext context) {
    final painter = TextPainter(
      text: TextSpan(
        text: '۹',
        style: theme.textTheme.labelSmall?.copyWith(
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.rtl,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    return painter.height;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final values = widget.dailyMinutes.length > 7
        ? widget.dailyMinutes.sublist(widget.dailyMinutes.length - 7)
        : widget.dailyMinutes;
    var maxValue = 0.0;
    for (final value in values) {
      if (value > maxValue) maxValue = value;
    }
    final total = values.fold<double>(0, (sum, value) => sum + value);
    final summary = total <= 0
        ? 'نمای روزانه هفته: هنوز جلسه‌ای ثبت نشده است'
        : 'نمای روزانه هفته: مجموع ${faNum(total.round())} دقیقه';
    final delta = widget.comparison?.deltaSummary();

    return Semantics(
      label: summary,
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('نمای روزانهٔ هفته', style: StatsType.chartTitle(context)),
            const SizedBox(height: 2),
            Text(
              // One separator definition for the whole page ($kMiddleDot) -
              // this line used to carry the only raw '·' literal.
              'هر میله یک روز $kMiddleDot شنبه تا جمعه',
              style: StatsType.micro(context),
            ),
            if (delta != null) ...[
              const SizedBox(height: 2),
              Text(delta, style: StatsType.micro(context)),
            ],
            const SizedBox(height: 12),
            // Elapsed days only, as fixed-width columns centred as a group:
            // seven full-width slots left 60% of the card blank early in the
            // week and read as broken. Future days render nothing at all - not
            // even a blank slot - so "no bar" always means "no study".
            // 132 at 1.0: a 106px bar, the 4px gap above it, and the value
            // line. Both the value line and the gap are text-scaled, so the
            // box is measured against the scaler - a fixed 132 clipped the
            // tallest column to «۱۰ ساع…»'s line box at 200%.
            SizedBox(
              height: math.max(
                132,
                _valueLineHeight(theme, context) + 4 + 106,
              ),
              child: Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (var i = 0; i < values.length; i++)
                      _WeekSlot(
                        weekday: Jalali.weekDayNames[i],
                        minutes: values[i],
                        maxValue: maxValue,
                        // The last elapsed day is today.
                        isToday: i == values.length - 1,
                        dimmed: _hot != null && _hot != i,
                        onEnter: () => setState(() => _hot = i),
                        onExit: () => setState(() => _hot = null),
                      ),
                  ],
                ),
              ),
            ),
            Container(height: 1, color: colors.outlineVariant),
            const SizedBox(height: 4),
            Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < values.length; i++)
                    SizedBox(
                      width: _WeekSlot.slotWidth,
                      child: Center(
                        child: Text(
                          Jalali.weekDayNames[i][0],
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: 11,
                            fontWeight:
                                i == values.length - 1 ? FontWeight.w800 : null,
                            color: i == values.length - 1
                                ? ChartColors.amber
                                : colors.onSurfaceVariant,
                          ),
                        ),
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
}

class _WeekSlot extends StatelessWidget {
  const _WeekSlot({
    required this.weekday,
    required this.minutes,
    required this.maxValue,
    required this.isToday,
    required this.dimmed,
    required this.onEnter,
    required this.onExit,
  });

  /// One column's width. The bar inside is narrower and centred; the value
  /// label above it needs the room more than the bar does.
  static const double slotWidth = 56;

  /// The bar itself: one width everywhere, so a Monday bar and a Saturday
  /// bar read as the same unit. Full-column bars made one wide bar look
  /// heavier than three narrow ones for no reason.
  static const double barWidth = 28;

  final String weekday;

  /// Always set - the row only builds slots for elapsed days, so there is no
  /// "future" case left to represent.
  final double minutes;
  final double maxValue;
  final bool isToday;
  final bool dimmed;
  final VoidCallback onEnter;
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final base = isToday ? ChartColors.amber : ChartColors.teal;
    final strength = dimmed ? 0.40 : 1.0;
    final height = maxValue <= 0
        ? 2.0
        : (3 + (minutes / maxValue) * 103).clamp(3.0, 106.0);
    final bar = minutes <= 0
        ? Container(
            height: 2,
            width: barWidth,
            decoration: BoxDecoration(
              color: base.withValues(alpha: 0.22),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(2),
              ),
            ),
          )
        : Container(
            height: height,
            width: barWidth,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  base.withValues(alpha: strength),
                  base.withValues(alpha: strength * 0.62),
                ],
              ),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(4),
              ),
            ),
          );

    return Tooltip(
      message: faDotJoin([
        weekday,
        faMinutes((minutes * 60).round()),
      ]),
      waitDuration: const Duration(milliseconds: 250),
      child: MouseRegion(
        onEnter: (_) => onEnter(),
        onExit: (_) => onExit(),
        child: SizedBox(
          width: slotWidth,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // The value on the bar, not just in the tooltip: without an
              // axis the chart's only reader is this number.
              //
              // One line, scaled down to the slot's 56px: three digits at
              // 200% are 66 wide, and letting them wrap pushed the bar out
              // of the measured plot box.
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  faNum(minutes.round()),
                  maxLines: 1,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color:
                        isToday ? ChartColors.amber : colors.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              bar,
            ],
          ),
        ),
      ),
    );
  }
}
