import 'package:flutter/material.dart';

import '../models/statistics.dart';
import '../theme/app_theme.dart';
import '../utils/time_utils.dart';
import 'activity_heatmap.dart';
import 'trend_chart.dart';

class StatisticsTab extends StatelessWidget {
  const StatisticsTab({
    super.key,
    required this.stats,
    required this.dailyActivity,
  });

  final OverallStats? stats;
  final List<DailyActivity> dailyActivity;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = stats;

    if (s == null) {
      return const Center(child: CircularProgressIndicator());
    }

    if (s.totalLessons == 0) {
      return Center(
        child: Text(
          'Add a lesson and log a review to see statistics.',
          style: theme.textTheme.bodyLarge,
        ),
      );
    }

    final isNarrow = MediaQuery.sizeOf(context).width < 700;
    final trailingWeek = dailyActivity.length >= 7
        ? dailyActivity.sublist(dailyActivity.length - 7)
        : dailyActivity;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
      children: [
        if (dailyActivity.isNotEmpty) ...[
          isNarrow
              ? Column(
                  children: [
                    _cardPadded(ActivityHeatmap(days: dailyActivity)),
                    const SizedBox(height: 12),
                    _cardPadded(TrendChart(days: trailingWeek)),
                  ],
                )
              : IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: _cardPadded(ActivityHeatmap(days: dailyActivity)),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _cardPadded(TrendChart(days: trailingWeek)),
                      ),
                    ],
                  ),
                ),
          const SizedBox(height: 24),
        ],
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _StatCard(
              icon: Icons.schedule_outlined,
              label: 'Total study time',
              value: formatDuration(s.totalSeconds),
            ),
            _StatCard(
              icon: Icons.fact_check_outlined,
              label: 'Total reviews',
              value: '${s.totalReviews}',
            ),
            _StatCard(
              icon: Icons.emoji_events_outlined,
              label: 'Most reviewed lesson',
              value: s.mostReviewed?.name ?? '\u2014',
            ),
            _StatCard(
              icon: Icons.speed_outlined,
              label: 'Average session',
              value: formatDuration(s.averageSessionSeconds),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _StatCard(
              icon: Icons.today_outlined,
              label: s.today.label,
              value:
                  '${s.today.reviewCount} \u00b7 ${formatDuration(s.today.totalSeconds)}',
            ),
            _StatCard(
              icon: Icons.calendar_view_week_outlined,
              label: s.thisWeek.label,
              value:
                  '${s.thisWeek.reviewCount} \u00b7 ${formatDuration(s.thisWeek.totalSeconds)}',
            ),
            _StatCard(
              icon: Icons.calendar_month_outlined,
              label: s.thisMonth.label,
              value:
                  '${s.thisMonth.reviewCount} \u00b7 ${formatDuration(s.thisMonth.totalSeconds)}',
            ),
          ],
        ),
        const SizedBox(height: 24),
        Text('Per-lesson breakdown', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        Card(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columns: const [
                DataColumn(label: Text('Lesson')),
                DataColumn(label: Text('Reviews'), numeric: true),
                DataColumn(label: Text('Total time')),
                DataColumn(label: Text('Average')),
                DataColumn(label: Text('Last reviewed')),
              ],
              rows: s.perLesson.map((lesson) {
                return DataRow(
                  cells: [
                    DataCell(
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircleAvatar(
                            radius: 10,
                            backgroundColor: lessonColor(lesson.lessonId),
                            foregroundColor: Colors.white,
                            child: Text(
                              lessonInitial(lesson.name),
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(lesson.name),
                        ],
                      ),
                    ),
                    DataCell(Text('${lesson.reviewCount}')),
                    DataCell(Text(formatDuration(lesson.totalSeconds))),
                    DataCell(
                      Text(
                        lesson.reviewCount > 0
                            ? formatDuration(lesson.averageSeconds)
                            : '\u2014',
                      ),
                    ),
                    DataCell(
                      Text(
                        lesson.lastReviewed != null
                            ? formatDateShort(
                                DateTime.parse(lesson.lastReviewed!),
                              )
                            : '\u2014',
                      ),
                    ),
                  ],
                );
              }).toList(),
            ),
          ),
        ),
      ],
    );
  }

  Widget _cardPadded(Widget child) {
    return Card(child: Padding(padding: const EdgeInsets.all(16), child: child));
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Container(
        width: 200,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: theme.colorScheme.primary, size: 22),
            const SizedBox(height: 12),
            Text(
              value,
              style: theme.textTheme.headlineSmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 4),
            Text(label, style: theme.textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}
