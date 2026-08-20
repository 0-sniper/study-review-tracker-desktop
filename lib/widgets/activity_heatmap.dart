import 'package:flutter/material.dart';

import '../models/statistics.dart';
import '../utils/time_utils.dart';

/// A GitHub-style contribution grid: one cell per day, shaded by how many
/// reviews happened that day. Reads left-to-right, top-to-bottom, oldest to
/// newest. Cell intensity uses fixed thresholds (0 / 1 / 2-3 / 4+) rather
/// than scaling to the busiest day, so a single very heavy day doesn't wash
/// out every other cell to near-empty by comparison.
class ActivityHeatmap extends StatelessWidget {
  const ActivityHeatmap({super.key, required this.days});

  /// Oldest first, today last - as returned by
  /// ReviewRepository.getDailyActivity.
  final List<DailyActivity> days;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final trailingWindow = days.length >= 7
        ? days.sublist(days.length - 7)
        : days;
    final avgSecondsPerDay = trailingWindow.isEmpty
        ? 0
        : trailingWindow.fold<int>(0, (sum, d) => sum + d.totalSeconds) /
              trailingWindow.length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${days.length}-day activity',
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 2),
        Text(
          'An overview of your consistency',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 16),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 7,
            mainAxisSpacing: 6,
            crossAxisSpacing: 6,
          ),
          itemCount: days.length,
          itemBuilder: (context, index) {
            final day = days[index];
            return Tooltip(
              message:
                  '${formatDateShort(day.date)}: '
                  '${day.reviewCount} review${day.reviewCount == 1 ? '' : 's'}',
              child: AspectRatio(
                aspectRatio: 1,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: _cellColor(theme, day.reviewCount),
                    borderRadius: BorderRadius.circular(4),
                    boxShadow: day.reviewCount > 3
                        ? [
                            BoxShadow(
                              color: theme.colorScheme.primary.withValues(
                                alpha: 0.5,
                              ),
                              blurRadius: 8,
                            ),
                          ]
                        : null,
                  ),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 12),
        Text(
          'Daily average (7 days): ${formatDuration(avgSecondsPerDay)}',
          style: theme.textTheme.labelLarge?.copyWith(
            color: theme.colorScheme.primary,
          ),
        ),
      ],
    );
  }

  Color _cellColor(ThemeData theme, int count) {
    final primary = theme.colorScheme.primary;
    if (count == 0) return theme.colorScheme.onSurface.withValues(alpha: 0.04);
    if (count <= 1) return primary.withValues(alpha: 0.3);
    if (count <= 3) return primary.withValues(alpha: 0.7);
    return primary;
  }
}
