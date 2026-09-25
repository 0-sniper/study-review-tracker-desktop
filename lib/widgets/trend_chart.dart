import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../core/formatting/fa_format.dart';
import '../models/statistics.dart';
import '../theme/app_theme.dart';

class TrendChart extends StatelessWidget {
  const TrendChart({super.key, required this.days});

  final List<DailyActivity> days;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // Pinned teal (see ChartColors): the data visual keeps its classic
    // color while the app primary is free to be something else.
    const color = ChartColors.teal;

    final spots = <FlSpot>[
      for (var i = 0; i < days.length; i++)
        FlSpot(i.toDouble(), days[i].totalSeconds / 60.0),
    ];

    var maxMinutes = 0.0;
    for (final day in days) {
      final minutes = day.totalSeconds / 60.0;
      if (minutes > maxMinutes) maxMinutes = minutes;
    }
    final chartMaxY = maxMinutes <= 0 ? 30.0 : maxMinutes * 1.3;
    final gridInterval = chartMaxY / 4;
    final averageMinutes = days.isEmpty
        ? 0.0
        : days.fold<double>(0, (sum, d) => sum + d.totalSeconds / 60.0) /
            days.length;

    final dayLabels = [for (final d in days) faWeekdayLetter(d.date)];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('روند مطالعهٔ ۷ روز گذشته', style: theme.textTheme.titleMedium),
        const SizedBox(height: 2),
        Text('دقیقه‌های مطالعه در هر روز', style: theme.textTheme.bodySmall),
        const SizedBox(height: 16),
        SizedBox(
          height: 180,
          // fl_chart paints an expensive layer; isolate it so ancestor
          // rebuilds (theme, tab switches) do not repaint the chart.
          // The coordinate system stays LTR even though the surrounding
          // Persian UI is RTL, otherwise labels and spots can be visually
          // paired with the adjacent calendar day.
          child: RepaintBoundary(
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: LineChart(
                LineChartData(
                  minX: 0,
                  maxX: (days.isEmpty ? 1 : days.length - 1).toDouble(),
                  minY: 0,
                  maxY: chartMaxY,
                  gridData: FlGridData(
                    show: true,
                    drawVerticalLine: false,
                    horizontalInterval: gridInterval,
                  ),
                  borderData: FlBorderData(show: false),
                  extraLinesData: ExtraLinesData(
                    horizontalLines: [
                      if (averageMinutes > 0)
                        HorizontalLine(
                          y: averageMinutes,
                          color: ChartColors.tealBright.withValues(
                            alpha: 0.85,
                          ),
                          strokeWidth: 1.4,
                          dashArray: [6, 5],
                          label: HorizontalLineLabel(
                            show: true,
                            alignment: Alignment.topRight,
                            padding: const EdgeInsets.only(right: 4, bottom: 3),
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: ChartColors.tealBright,
                              fontWeight: FontWeight.w700,
                            ),
                            labelResolver: (_) =>
                                'میانگین ${faNum(averageMinutes, fractionDigits: 1)} د',
                          ),
                        ),
                    ],
                  ),
                  lineTouchData: LineTouchData(
                    handleBuiltInTouches: true,
                    touchTooltipData: LineTouchTooltipData(
                      tooltipRoundedRadius: 12,
                      tooltipPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      tooltipMargin: 14,
                      fitInsideHorizontally: true,
                      fitInsideVertically: true,
                      tooltipBorder: BorderSide(
                        color: theme.colorScheme.outlineVariant.withValues(
                          alpha: 0.9,
                        ),
                      ),
                      getTooltipColor: (_) => theme.colorScheme.inverseSurface,
                      getTooltipItems: (spots) => spots.map((spot) {
                        final index = spot.x.round();
                        final day = index >= 0 && index < days.length
                            ? days[index]
                            : null;
                        final date = day == null ? '' : faDatePlain(day.date);
                        return LineTooltipItem(
                          '${faNum(spot.y, fractionDigits: 1)} دقیقه\n',
                          TextStyle(
                            color: theme.colorScheme.onInverseSurface,
                            fontWeight: FontWeight.w800,
                            fontSize: 14,
                          ),
                          children: [
                            TextSpan(
                              text: date,
                              style: TextStyle(
                                color: theme.colorScheme.onInverseSurface
                                    .withValues(alpha: 0.76),
                                fontWeight: FontWeight.w500,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        );
                      }).toList(),
                    ),
                  ),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    rightTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 36,
                        interval: gridInterval,
                        getTitlesWidget: (value, meta) {
                          return SideTitleWidget(
                            axisSide: meta.axisSide,
                            child: Text(
                              '${faNum(value.round())} د',
                              style: theme.textTheme.bodySmall,
                            ),
                          );
                        },
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 26,
                        interval: 1,
                        getTitlesWidget: (value, meta) {
                          final index = value.round();
                          if (index < 0 || index >= dayLabels.length) {
                            return const SizedBox.shrink();
                          }
                          return SideTitleWidget(
                            axisSide: meta.axisSide,
                            child: Text(
                              dayLabels[index],
                              style: theme.textTheme.bodySmall,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  lineBarsData: [
                    LineChartBarData(
                      spots: spots,
                      isCurved: true,
                      gradient: const LinearGradient(
                        colors: [
                          ChartColors.teal,
                          ChartColors.tealBright,
                        ],
                      ),
                      barWidth: 3.5,
                      isStrokeCapRound: true,
                      dotData: FlDotData(
                        show: true,
                        getDotPainter: (spot, _, bar, index) {
                          // The week's peak day gets a haloed marker; every
                          // other dot stays a small ring so the line keeps a
                          // single visual hero.
                          final isPeak = maxMinutes > 0 &&
                              (spot.y - maxMinutes).abs() < 1e-9;
                          // "Today" is the last point - the one the user must
                          // find instantly. It gets its own amber ring, even
                          // when it is not the peak (mirrors the heatmap's
                          // latest-day ring).
                          final isToday = index == days.length - 1;
                          if (isToday) {
                            return FlDotCirclePainter(
                              radius: 5.5,
                              color: const Color(0xFFDE8A2E),
                              strokeWidth: 2.5,
                              strokeColor: theme.colorScheme.surface,
                            );
                          }
                          return FlDotCirclePainter(
                            radius: isPeak ? 6 : 3.2,
                            color: isPeak ? color : theme.colorScheme.surface,
                            strokeWidth: isPeak ? 2.5 : 2,
                            strokeColor:
                                isPeak ? theme.colorScheme.surface : color,
                          );
                        },
                      ),
                      belowBarData: BarAreaData(
                        show: true,
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            color.withValues(alpha: 0.35),
                            color.withValues(alpha: 0.0),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
