import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/statistics.dart';
import '../utils/time_utils.dart';

/// A compact, responsive activity calendar. The grid derives its cell width
/// from the available card width, while its vertical footprint remains stable.
class ActivityHeatmap extends StatelessWidget {
  const ActivityHeatmap({super.key, required this.days});

  final List<DailyActivity> days;

  static const _weekdays = ['د', 'س', 'چ', 'پ', 'ج', 'ش', 'ی'];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final totalSeconds = days.fold<int>(0, (sum, day) => sum + day.totalSeconds);
    final totalReviews = days.fold<int>(0, (sum, day) => sum + day.reviewCount);
    final firstWeekdayOffset = days.isEmpty ? 0 : days.first.date.weekday - 1;
    final weekCount = ((firstWeekdayOffset + days.length) / 7).ceil().clamp(1, 8);
    final cells = _buildCalendarCells(weekCount);

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 300;
        final showWeekdayLabels = constraints.maxWidth >= 250;
        const gap = 5.0;
        final labelWidth = showWeekdayLabels ? 20.0 : 0.0;
        final availableWidth = math.max(
          0.0,
          constraints.maxWidth - labelWidth - (gap * (weekCount - 1)),
        );
        final cellSize = (availableWidth / weekCount).clamp(18.0, compact ? 25.0 : 30.0);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _HeatmapHeader(
              compact: compact,
              days: days.length,
              reviews: totalReviews,
              total: formatDuration(totalSeconds),
            ),
            SizedBox(height: compact ? 12 : 16),
            SizedBox(
              height: cellSize * 7,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (showWeekdayLabels)
                    SizedBox(
                      width: labelWidth,
                      child: Column(
                        children: [
                          for (final label in _weekdays)
                            SizedBox(
                              height: cellSize,
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: Text(
                                  label,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: colors.onSurfaceVariant.withValues(alpha: 0.8),
                                    fontSize: compact ? 9 : 10,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  for (var week = 0; week < weekCount; week++) ...[
                    if (week > 0) const SizedBox(width: gap),
                    SizedBox(
                      width: cellSize,
                      child: Column(
                        children: [
                          for (var weekday = 0; weekday < 7; weekday++)
                            _ActivityCell(
                              day: cells[week * 7 + weekday],
                              size: cellSize,
                              color: _cellColor(theme, cells[week * 7 + weekday]?.reviewCount ?? 0),
                            ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  List<DailyActivity?> _buildCalendarCells(int weekCount) {
    if (days.isEmpty) return List<DailyActivity?>.filled(weekCount * 7, null);
    final firstWeekdayOffset = days.first.date.weekday - 1;
    final cells = List<DailyActivity?>.filled(weekCount * 7, null);
    for (var index = 0; index < days.length; index++) {
      final target = firstWeekdayOffset + index;
      if (target < cells.length) cells[target] = days[index];
    }
    return cells;
  }

  Color _cellColor(ThemeData theme, int count) {
    final primary = theme.colorScheme.primary;
    if (count == 0) return theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.46);
    if (count == 1) return primary.withValues(alpha: 0.30);
    if (count <= 3) return primary.withValues(alpha: 0.62);
    return primary.withValues(alpha: 0.92);
  }
}

class _HeatmapHeader extends StatelessWidget {
  const _HeatmapHeader({
    required this.compact,
    required this.days,
    required this.reviews,
    required this.total,
  });

  final bool compact;
  final int days;
  final int reviews;
  final String total;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Row(
      children: [
        Container(
          width: compact ? 30 : 34,
          height: compact ? 30 : 34,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: colors.primaryContainer,
          ),
          child: Icon(
            Icons.calendar_month_rounded,
            size: compact ? 17 : 19,
            color: colors.onPrimaryContainer,
          ),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'فعالیت روزانه',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 1),
              Text(
                '$days روز اخیر · $reviews مرور',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
        Text(
          total,
          textDirection: TextDirection.ltr,
          style: theme.textTheme.labelLarge?.copyWith(
            color: colors.primary,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }
}

class _ActivityCell extends StatelessWidget {
  const _ActivityCell({required this.day, required this.size, required this.color});

  final DailyActivity? day;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    if (day == null) return SizedBox(width: double.infinity, height: size);
    final theme = Theme.of(context);
    final details = '${formatDateShort(day!.date)}\n${day!.reviewCount} مرور · ${formatDuration(day!.totalSeconds)}';

    return Tooltip(
      message: details,
      waitDuration: const Duration(milliseconds: 250),
      child: SizedBox(
        width: double.infinity,
        height: size,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(
                color: day!.reviewCount > 0
                    ? theme.colorScheme.primary.withValues(alpha: 0.18)
                    : theme.colorScheme.outlineVariant.withValues(alpha: 0.32),
              ),
              boxShadow: day!.reviewCount >= 4
                  ? [
                      BoxShadow(
                        color: theme.colorScheme.primary.withValues(alpha: 0.16),
                        blurRadius: 7,
                      ),
                    ]
                  : null,
            ),
          ),
        ),
      ),
    );
  }
}
