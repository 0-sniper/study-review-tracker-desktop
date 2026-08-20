import 'package:flutter/material.dart';

import '../models/statistics.dart';
import '../utils/time_utils.dart';

/// A desktop-friendly 4-week activity calendar. Unlike a generic GridView,
/// its height is explicit and it preserves weekday orientation, so the chart
/// remains readable in a resizable statistics panel.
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: colors.primaryContainer,
              ),
              child: Icon(Icons.calendar_month_rounded, color: colors.onPrimaryContainer),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('فعالیت روزانه', style: theme.textTheme.titleMedium),
                  Text(
                    '${days.length} روز اخیر · $totalReviews مرور',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Text(
              formatDuration(totalSeconds),
              textDirection: TextDirection.ltr,
              style: theme.textTheme.labelLarge?.copyWith(
                color: colors.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        LayoutBuilder(
          builder: (context, constraints) {
            const labelWidth = 24.0;
            const gap = 6.0;
            final rawSize = (constraints.maxWidth - labelWidth - (gap * (weekCount - 1))) / weekCount;
            // The calendar must fit inside its card vertically. Width should
            // not inflate day cells beyond the seven-row desktop layout.
            final cellSize = rawSize.clamp(22.0, 28.0);

            return SizedBox(
              height: cellSize * 7,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                SizedBox(
                  width: labelWidth,
                  child: Column(
                    children: [
                      for (final label in _weekdays)
                        SizedBox(
                          height: cellSize,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              label,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.onSurfaceVariant,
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
            );
          },
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Text('کم', style: theme.textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant)),
            const SizedBox(width: 6),
            for (final count in [0, 1, 2, 4]) ...[
              Container(
                width: 15,
                height: 15,
                margin: const EdgeInsets.only(right: 4),
                decoration: BoxDecoration(
                  color: _cellColor(theme, count),
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ],
            const SizedBox(width: 2),
            Text('زیاد', style: theme.textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant)),
            const Spacer(),
            Text(
              'هر خانه یک روز است',
              style: theme.textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
            ),
          ],
        ),
      ],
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
    if (count == 0) return theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.5);
    if (count == 1) return primary.withValues(alpha: 0.28);
    if (count <= 3) return primary.withValues(alpha: 0.58);
    return primary.withValues(alpha: 0.9);
  }
}

class _ActivityCell extends StatelessWidget {
  const _ActivityCell({required this.day, required this.size, required this.color});

  final DailyActivity? day;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    if (day == null) return SizedBox(height: size);
    final theme = Theme.of(context);
    final details = '${formatDateShort(day!.date)}\n${day!.reviewCount} مرور · ${formatDuration(day!.totalSeconds)}';

    return Tooltip(
      message: details,
      waitDuration: const Duration(milliseconds: 250),
      child: SizedBox(
        height: size,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 5),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: day!.reviewCount > 0
                    ? theme.colorScheme.primary.withValues(alpha: 0.18)
                    : theme.colorScheme.outlineVariant.withValues(alpha: 0.35),
              ),
              boxShadow: day!.reviewCount >= 4
                  ? [
                      BoxShadow(
                        color: theme.colorScheme.primary.withValues(alpha: 0.18),
                        blurRadius: 10,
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
