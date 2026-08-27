import 'package:flutter/material.dart';

import '../models/statistics.dart';
import '../services/analytics_service.dart';
import '../theme/app_theme.dart';
import '../utils/time_utils.dart';
import 'activity_heatmap.dart';
import 'trend_chart.dart';

class StatisticsTab extends StatelessWidget {
  const StatisticsTab({
    super.key,
    required this.stats,
    required this.dailyActivity,
    required this.insights,
  });

  final OverallStats? stats;
  final List<DailyActivity> dailyActivity;
  final AnalyticsInsights? insights;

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
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 156),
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
                        child:
                            _cardPadded(ActivityHeatmap(days: dailyActivity)),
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
        _ResponsiveStatGrid(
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
        _ResponsiveStatGrid(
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
        if (insights != null) ...[
          const SizedBox(height: 24),
          Text('Study insights', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          _ResponsiveStatGrid(
            children: [
              _StatCard(
                icon: Icons.local_fire_department_outlined,
                label: 'Current study streak',
                value: _formatStreak(insights!.studyStreakDays),
              ),
              _StatCard(
                icon: Icons.equalizer_outlined,
                label: '28-day consistency',
                value: '${insights!.consistencyScore}%',
              ),
              _StatCard(
                icon: Icons.schedule_outlined,
                label: 'Peak review time',
                value: _formatPeakHour(insights!.peakStudyHour),
              ),
              _StatCard(
                icon: _trendIcon(insights!.efficiencyTrend),
                label: 'Review momentum',
                value: _trendLabel(insights!.efficiencyTrend),
              ),
              _StatCard(
                icon: Icons.psychology_alt_outlined,
                label: 'Lessons inactive 7+ days',
                value: '${insights!.forgettingRiskLessons}',
              ),
            ],
          ),
        ],
        const SizedBox(height: 24),
        Text('Per-lesson breakdown', style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        _LessonBreakdownCard(lessons: s.perLesson),
      ],
    );
  }

  Widget _cardPadded(Widget child) {
    return Card(
        child: Padding(padding: const EdgeInsets.all(16), child: child));
  }

  String _formatStreak(int days) {
    if (days == 0) return 'Start today';
    return '$days day${days == 1 ? '' : 's'}';
  }

  String _formatPeakHour(int? hour) {
    if (hour == null) return 'Building pattern';
    final period = hour >= 12 ? 'PM' : 'AM';
    final displayHour = hour % 12 == 0 ? 12 : hour % 12;
    return '$displayHour $period';
  }

  IconData _trendIcon(EfficiencyTrend trend) {
    switch (trend) {
      case EfficiencyTrend.improving:
        return Icons.trending_up_outlined;
      case EfficiencyTrend.declining:
        return Icons.trending_down_outlined;
      case EfficiencyTrend.stable:
        return Icons.trending_flat_outlined;
    }
  }

  String _trendLabel(EfficiencyTrend trend) {
    switch (trend) {
      case EfficiencyTrend.improving:
        return 'Improving';
      case EfficiencyTrend.declining:
        return 'Needs attention';
      case EfficiencyTrend.stable:
        return 'Steady';
    }
  }
}

class _ResponsiveStatGrid extends StatelessWidget {
  const _ResponsiveStatGrid({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final desiredColumns = constraints.maxWidth >= 1080
            ? 4
            : constraints.maxWidth >= 620
                ? 2
                : 1;
        final columns = desiredColumns.clamp(1, children.length);
        const spacing = 12.0;
        final cardWidth =
            (constraints.maxWidth - (spacing * (columns - 1))) / columns;

        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final child in children)
              SizedBox(width: cardWidth, child: child),
          ],
        );
      },
    );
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

class _LessonBreakdownCard extends StatelessWidget {
  const _LessonBreakdownCard({required this.lessons});

  final List<LessonStats> lessons;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
            color: colors.surfaceContainerHighest.withValues(alpha: 0.44),
            child: const Row(
              children: [
                Expanded(flex: 4, child: Text('درس')),
                Expanded(
                    flex: 2,
                    child: Text('مرورها', textAlign: TextAlign.center)),
                Expanded(
                    flex: 3,
                    child: Text('زمان کل', textAlign: TextAlign.center)),
                Expanded(
                    flex: 3,
                    child: Text('میانگین', textAlign: TextAlign.center)),
                Expanded(
                    flex: 3,
                    child: Text('آخرین مرور', textAlign: TextAlign.end)),
              ],
            ),
          ),
          for (var index = 0; index < lessons.length; index++)
            _LessonBreakdownRow(
              lesson: lessons[index],
              showDivider: index < lessons.length - 1,
            ),
        ],
      ),
    );
  }
}

class _LessonBreakdownRow extends StatefulWidget {
  const _LessonBreakdownRow({required this.lesson, required this.showDivider});

  final LessonStats lesson;
  final bool showDivider;

  @override
  State<_LessonBreakdownRow> createState() => _LessonBreakdownRowState();
}

class _LessonBreakdownRowState extends State<_LessonBreakdownRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final lesson = widget.lesson;

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        color: _hovered
            ? colors.primaryContainer.withValues(alpha: 0.34)
            : Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
        decoration: BoxDecoration(
          border: widget.showDivider
              ? Border(
                  bottom: BorderSide(
                      color: colors.outlineVariant.withValues(alpha: 0.6)))
              : null,
        ),
        child: Row(
          children: [
            Expanded(
              flex: 4,
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 16,
                    backgroundColor: lessonColor(lesson.lessonId),
                    foregroundColor: Colors.white,
                    child: Text(
                      lessonInitial(lesson.name),
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      lesson.name,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              flex: 2,
              child:
                  _TableMetric(value: '${lesson.reviewCount}', label: 'جلسه'),
            ),
            Expanded(
              flex: 3,
              child: _TableMetric(value: formatDuration(lesson.totalSeconds)),
            ),
            Expanded(
              flex: 3,
              child: _TableMetric(
                value: lesson.reviewCount > 0
                    ? formatDuration(lesson.averageSeconds)
                    : '—',
              ),
            ),
            Expanded(
              flex: 3,
              child: Text(
                lesson.lastReviewed == null
                    ? '—'
                    : formatDateShort(DateTime.parse(lesson.lastReviewed!)),
                textAlign: TextAlign.end,
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: colors.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TableMetric extends StatelessWidget {
  const _TableMetric({required this.value, this.label});

  final String value;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(value,
            style: theme.textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w700)),
        if (label != null)
          Text(label!,
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      ],
    );
  }
}
