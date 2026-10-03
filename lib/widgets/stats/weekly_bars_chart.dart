import 'package:flutter/material.dart';

import '../../core/formatting/fa_format.dart';
import '../../core/formatting/jalali.dart';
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
  const WeeklyBarsChart({super.key, required this.dailyMinutes});

  /// Oldest-first minutes per day, index 0 = Saturday. Length is the days
  /// elapsed so far (1..7); the tail is the future.
  final List<double> dailyMinutes;

  @override
  State<WeeklyBarsChart> createState() => _WeeklyBarsChartState();
}

class _WeeklyBarsChartState extends State<WeeklyBarsChart> {
  int? _hot;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final values = widget.dailyMinutes.length > 7
        ? widget.dailyMinutes
            .sublist(widget.dailyMinutes.length - 7)
        : widget.dailyMinutes;
    var maxValue = 0.0;
    for (final value in values) {
      if (value > maxValue) maxValue = value;
    }
    final total = values.fold<double>(0, (sum, value) => sum + value);
    final summary = total <= 0
        ? 'نمای روزانه هفته: هنوز جلسه‌ای ثبت نشده است'
        : 'نمای روزانه هفته: مجموع ${faNum(total.round())} دقیقه';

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
            const SizedBox(height: 12),
            SizedBox(
              height: 132,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var i = 0; i < 7; i++)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: _WeekSlot(
                          weekday: Jalali.weekDayNames[i],
                          minutes:
                              i < values.length ? values[i] : null,
                          maxValue: maxValue,
                          // The last elapsed day is today.
                          isToday: i == values.length - 1,
                          dimmed: _hot != null && _hot != i,
                          onEnter: () => setState(() => _hot = i),
                          onExit: () => setState(() => _hot = null),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Container(height: 1, color: colors.outlineVariant),
            const SizedBox(height: 4),
            Row(
              children: [
                for (var i = 0; i < 7; i++)
                  Expanded(
                    child: Center(
                      child: Text(
                        Jalali.weekDayNames[i][0],
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 10,
                          fontWeight:
                              i == values.length - 1
                                  ? FontWeight.w800
                                  : null,
                          color: i == values.length - 1
                              ? ChartColors.amber
                              : i < values.length
                                  ? colors.onSurfaceVariant
                                  : colors.onSurfaceVariant.withValues(
                                      alpha: 0.45,
                                    ),
                        ),
                      ),
                    ),
                  ),
              ],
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

  final String weekday;

  /// Null for days past today: a blank slot, not a zero bar.
  final double? minutes;
  final double maxValue;
  final bool isToday;
  final bool dimmed;
  final VoidCallback onEnter;
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    // Days past today are blank slots, not zero bars.
    if (minutes == null) return const SizedBox.shrink();
    final base = isToday ? ChartColors.amber : ChartColors.teal;
    final strength = dimmed ? 0.40 : 1.0;
    final height = maxValue <= 0
        ? 2.0
        : (3 + (minutes! / maxValue) * 121).clamp(3.0, 124.0);
    final bar = minutes! <= 0
        ? Container(
            height: 2,
            width: double.infinity,
            decoration: BoxDecoration(
              color: base.withValues(alpha: 0.22),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(2),
              ),
            ),
          )
        : Container(
            height: height,
            width: double.infinity,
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
        faMinutes((minutes! * 60).round()),
      ]),
      waitDuration: const Duration(milliseconds: 250),
      child: MouseRegion(
        onEnter: (_) => onEnter(),
        onExit: (_) => onExit(),
        child: Align(
          alignment: Alignment.bottomCenter,
          child: bar,
        ),
      ),
    );
  }
}
