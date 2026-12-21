import 'package:flutter/material.dart';

import '../../../core/formatting/fa_format.dart';
import '../../../core/painting/dashed_path.dart';
import '../models/range_stats.dart';
import '../../../shared/theme/app_theme.dart';
import './stats_type.dart';

/// Month-to-date days as horizontal bars, the 1st at the top and today at
/// the bottom.
///
/// Royal-blue month bars - [ChartColors.monthBlue] on light, monthBlueDark
/// on dark, via [ChartColors.monthBlueFor]. Deliberately not the page teal:
/// the user compared both and wants this chart blue (an explicit decision,
/// see AGENTS.md). Over a faint dashed value grid behind the tracks. Today
/// reads amber - the app's "right now" accent. Hovering a row lifts it to
/// full strength while the rest step back. Row heights stay tight (11px bar,
/// 4px gap) so a 31-day month costs no dead space.
class MonthlyBarsChart extends StatefulWidget {
  const MonthlyBarsChart({
    super.key,
    required this.dailyMinutes,
    this.comparison,
  });

  /// Month-to-date minutes, oldest-first, index 0 = the 1st. The last entry
  /// is today.
  final List<double> dailyMinutes;

  /// The month and the month before it, when the caller measured both. One
  /// line stating the change in words - a bare signed percentage reorders
  /// inside an RTL sentence and reads as a range dash.
  final PeriodComparison? comparison;

  @override
  State<MonthlyBarsChart> createState() => _MonthlyBarsChartState();
}

class _MonthlyBarsChartState extends State<MonthlyBarsChart> {
  int? _hot;

  static const _rowGap = 6.0;
  static const _barHeight = 22.0;
  static const _labelWidth = 30.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final blue = ChartColors.monthBlueFor(theme.brightness);
    final values = widget.dailyMinutes;
    var maxValue = 0.0;
    for (final value in values) {
      if (value > maxValue) maxValue = value;
    }
    final total = values.fold<double>(0, (sum, value) => sum + value);
    final subtitle = maxValue <= 0
        ? faInlineJoin([
            '${faNum(values.length)} روز',
            'بدون جلسه',
          ])
        : faInlineJoin([
            '${faNum(values.length)} روز',
            'سقف روز ${faMinutes((maxValue * 60).round())}',
          ]);
    final summary = total <= 0
        ? 'نمای روزانه ماه: هنوز جلسه‌ای ثبت نشده است'
        : 'نمای روزانه ماه: مجموع ${faNum(total.round())} دقیقه';
    final delta = widget.comparison?.deltaSummary();

    return Semantics(
      label: summary,
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('نمای روزانهٔ ماه', style: StatsType.chartTitle(context)),
            const SizedBox(height: 2),
            Text(subtitle, style: StatsType.micro(context)),
            if (delta != null) ...[
              const SizedBox(height: 2),
              Text(delta, style: StatsType.micro(context)),
            ],
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Day numbers, one per row.
                SizedBox(
                  width: _labelWidth,
                  child: Column(
                    children: [
                      for (var i = 0; i < values.length; i++)
                        Padding(
                          padding: EdgeInsets.only(
                            bottom: i == values.length - 1 ? 0 : _rowGap,
                          ),
                          child: SizedBox(
                            height: _barHeight,
                            child: Center(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  faNum(i + 1),
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    fontSize: 12,
                                    fontWeight: i == values.length - 1
                                        ? FontWeight.w800
                                        : null,
                                    color: i == values.length - 1
                                        ? ChartColors.amber
                                        : colors.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                // Tracks with the dashed value grid behind them.
                Expanded(
                  child: Stack(
                    children: [
                      Column(
                        children: [
                          for (var i = 0; i < values.length; i++)
                            Padding(
                              padding: EdgeInsets.only(
                                bottom: i == values.length - 1 ? 0 : _rowGap,
                              ),
                              // The value at the bar's end, not just in the
                              // tooltip: without an axis the lengths are
                              // uninterpretable in absolute terms. First in
                              // the row so that in RTL it lands on the right,
                              // where the bars fill from.
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 40,
                                    child: Text(
                                      faNum(values[i].round()),
                                      style:
                                          theme.textTheme.labelSmall?.copyWith(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: i == values.length - 1
                                            ? ChartColors.amber
                                            : colors.onSurfaceVariant,
                                      ),
                                      textAlign: TextAlign.start,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: _MonthRow(
                                      minutes: values[i],
                                      maxValue: maxValue,
                                      isToday: i == values.length - 1,
                                      blue: blue,
                                      dimmed: _hot != null && _hot != i,
                                      tooltip: faInlineJoin([
                                        'روز ${faNum(i + 1)}',
                                        faMinutes(
                                          (values[i] * 60).round(),
                                        ),
                                      ]),
                                      onEnter: () => setState(() => _hot = i),
                                      onExit: () => setState(() => _hot = null),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                      Positioned.fill(
                        child: IgnorePointer(
                          child: CustomPaint(
                            painter: _ValueGrid(
                              color:
                                  colors.outlineVariant.withValues(alpha: 0.55),
                            ),
                          ),
                        ),
                      ),
                    ],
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

class _MonthRow extends StatelessWidget {
  const _MonthRow({
    required this.minutes,
    required this.maxValue,
    required this.isToday,
    required this.blue,
    required this.dimmed,
    required this.tooltip,
    required this.onEnter,
    required this.onExit,
  });

  final double minutes;
  final double maxValue;
  final bool isToday;

  /// The month blue for the current brightness, chosen once in the parent
  /// so every row of a given theme draws the identical colour.
  final Color blue;
  final bool dimmed;
  final String tooltip;
  final VoidCallback onEnter;
  final VoidCallback onExit;

  @override
  Widget build(BuildContext context) {
    final base = isToday ? ChartColors.amber : blue;
    final strength = dimmed ? 0.40 : 1.0;
    final fraction = maxValue <= 0 ? 0.0 : (minutes / maxValue).clamp(0.0, 1.0);
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 250),
      child: MouseRegion(
        onEnter: (_) => onEnter(),
        onExit: (_) => onExit(),
        child: Container(
          height: _MonthlyBarsChartState._barHeight,
          decoration: BoxDecoration(
            color: Theme.of(context)
                .colorScheme
                .outlineVariant
                .withValues(alpha: 0.30),
            borderRadius: BorderRadius.circular(2),
          ),
          clipBehavior: Clip.antiAlias,
          child: fraction <= 0
              ? const SizedBox.expand()
              : Align(
                  alignment: Alignment.centerRight,
                  child: FractionallySizedBox(
                    widthFactor: fraction < 0.02 ? 0.02 : fraction,
                    // The month fill keeps its own gradient - the contract
                    // test reads it off the drawn bar on purpose (the blue is
                    // a user decision, see AGENTS.md) - squared to the sheet.
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.centerRight,
                          end: Alignment.centerLeft,
                          colors: [
                            base.withValues(alpha: strength),
                            base.withValues(alpha: strength * 0.75),
                          ],
                        ),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

/// Four dashed vertical rules at 0 / third / two-thirds / max, so a row's
/// length reads against a scale instead of against its neighbours.
class _ValueGrid extends CustomPainter {
  _ValueGrid({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (final fraction in const [0.0, 1 / 3, 2 / 3, 1.0]) {
      final x = size.width * (1 - fraction);
      canvas.drawPath(
        dashPath(
          Path()
            ..moveTo(x, 0)
            ..lineTo(x, size.height),
          3,
          3,
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ValueGrid oldDelegate) =>
      oldDelegate.color != color;
}
