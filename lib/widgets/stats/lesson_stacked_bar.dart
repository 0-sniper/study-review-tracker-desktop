import 'package:flutter/material.dart';

import '../../core/formatting/fa_format.dart';
import '../../models/range_stats.dart';
import '../../theme/app_theme.dart';

/// A 100% stacked bar of time share per lesson, busiest first.
///
/// Replaces the radar: a share reads as a length on one baseline, not as an
/// angle on a polygon, and a screen reader gets the same numbers as text.
/// RTL so the busiest lesson sits at the reading start (right).
class LessonStackedBar extends StatelessWidget {
  const LessonStackedBar({super.key, required this.lessons});

  final List<LessonRangeStats> lessons;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ordered = List<LessonRangeStats>.of(lessons)
      ..sort((a, b) => b.totalSeconds.compareTo(a.totalSeconds));
    final total = ordered.fold<int>(0, (sum, l) => sum + l.totalSeconds);

    if (ordered.isEmpty || total <= 0) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 48),
        child: Center(
          child: Text(
            'هنوز زمانی ثبت نشده است',
            style: theme.textTheme.bodySmall,
          ),
        ),
      );
    }

    final summary = 'توزیع زمانی درس‌ها: ${[
      for (final lesson in ordered)
        '${lesson.name} ${faDurationPlain(lesson.totalSeconds)}',
    ].join('، ')}';

    return Semantics(
      label: summary,
      child: Directionality(
        textDirection: TextDirection.rtl,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: Row(
                children: [
                  for (final lesson in ordered)
                    Expanded(
                      flex: ((lesson.totalSeconds / total * 1000).round())
                          .clamp(1, 1000),
                      child: Tooltip(
                        message:
                            '${lesson.name} $kMiddleDot '
                            '${faDurationPlain(lesson.totalSeconds)} $kMiddleDot '
                            '${faNum(lesson.totalSeconds / total * 100, fractionDigits: 1)}٪',
                        waitDuration: const Duration(milliseconds: 250),
                        child: Container(
                          height: 18,
                          color: lessonColor(lesson.lessonId),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final lesson in ordered)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: lessonColor(lesson.lessonId),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        '${lesson.name} ${faNum(lesson.totalSeconds / total * 100, fractionDigits: 0)}٪',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
