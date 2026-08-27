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
    required this.dailyGoalMinutes,
  });

  final OverallStats? stats;
  final List<DailyActivity> dailyActivity;
  final AnalyticsInsights? insights;
  final int dailyGoalMinutes;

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
          'برای دیدن آمار، یک درس اضافه کنید و حداقل یک مرور ثبت کنید.',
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
        _DailyFocusCard(
          today: s.today,
          goalMinutes: dailyGoalMinutes,
        ),
        const SizedBox(height: 16),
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
              label: 'کل زمان مطالعه',
              value: formatDuration(s.totalSeconds),
            ),
            _StatCard(
              icon: Icons.fact_check_outlined,
              label: 'کل مرورها',
              value: '${s.totalReviews}',
            ),
            _StatCard(
              icon: Icons.emoji_events_outlined,
              label: 'پرمراجعه‌ترین درس',
              value: s.mostReviewed?.name ?? '\u2014',
            ),
            _StatCard(
              icon: Icons.speed_outlined,
              label: 'میانگین هر جلسه',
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
              value: formatStudySummary(
                totalSeconds: s.today.totalSeconds,
                reviewCount: s.today.reviewCount,
              ),
            ),
            _StatCard(
              icon: Icons.calendar_view_week_outlined,
              label: s.thisWeek.label,
              value: formatStudySummary(
                totalSeconds: s.thisWeek.totalSeconds,
                reviewCount: s.thisWeek.reviewCount,
              ),
            ),
            _StatCard(
              icon: Icons.calendar_month_outlined,
              label: s.thisMonth.label,
              value: formatStudySummary(
                totalSeconds: s.thisMonth.totalSeconds,
                reviewCount: s.thisMonth.reviewCount,
              ),
            ),
          ],
        ),
        if (insights != null) ...[
          const SizedBox(height: 24),
          Text('بینش‌های مطالعه', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          _ResponsiveStatGrid(
            children: [
              _StatCard(
                icon: Icons.local_fire_department_outlined,
                label: 'تداوم مطالعه',
                value: _formatStreak(insights!.studyStreakDays),
              ),
              _StatCard(
                icon: Icons.equalizer_outlined,
                label: 'تداوم ۲۸روزه',
                value: '${insights!.consistencyScore}%',
              ),
              _StatCard(
                icon: Icons.schedule_outlined,
                label: 'بهترین زمان مرور',
                value: _formatPeakHour(insights!.peakStudyHour),
              ),
              _StatCard(
                icon: _trendIcon(insights!.efficiencyTrend),
                label: 'روند مرور',
                value: _trendLabel(insights!.efficiencyTrend),
              ),
              _StatCard(
                icon: Icons.psychology_alt_outlined,
                label: 'درس‌های غیرفعال ۷+ روز',
                value: '${insights!.forgettingRiskLessons}',
              ),
            ],
          ),
        ],
        const SizedBox(height: 24),
        Text('جزئیات هر درس', style: theme.textTheme.titleMedium),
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
    if (days == 0) return 'از امروز شروع کنید';
    return '$days روز';
  }

  String _formatPeakHour(int? hour) {
    if (hour == null) return 'در حال شکل‌گیری';
    return '${hour.toString().padLeft(2, '0')}:00';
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
        return 'رو به رشد';
      case EfficiencyTrend.declining:
        return 'نیازمند توجه';
      case EfficiencyTrend.stable:
        return 'پایدار';
    }
  }
}

class _DailyFocusCard extends StatelessWidget {
  const _DailyFocusCard({required this.today, required this.goalMinutes});

  final PeriodSummary today;
  final int goalMinutes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final targetSeconds = goalMinutes * 60;
    final studiedSeconds = today.totalSeconds;
    final complete = studiedSeconds >= targetSeconds;
    final progress = complete ? 1.0 : studiedSeconds / targetSeconds;
    final percentage = complete ? 100 : (progress * 100).round();
    final remaining = (targetSeconds - studiedSeconds).clamp(0, targetSeconds);

    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        gradient: LinearGradient(
          colors: [
            colors.primary,
            Color.lerp(colors.primary, colors.tertiary, 0.56)!,
          ],
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
        ),
        boxShadow: [
          BoxShadow(
            color: colors.primary.withValues(alpha: 0.22),
            blurRadius: 28,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Row(
        children: [
          SizedBox(
            height: 86,
            width: 86,
            child: Stack(
              alignment: Alignment.center,
              children: [
                SizedBox(
                  height: 86,
                  width: 86,
                  child: CircularProgressIndicator(
                    value: progress,
                    strokeWidth: 8,
                    strokeCap: StrokeCap.round,
                    color: Colors.white,
                    backgroundColor: Colors.white.withValues(alpha: 0.22),
                  ),
                ),
                Text(
                  '$percentage٪',
                  textDirection: TextDirection.ltr,
                  style: theme.textTheme.titleLarge?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 20),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  complete ? 'هدف امروز کامل شد' : 'تمرکز امروز',
                  style: theme.textTheme.titleLarge?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  '${formatDuration(studiedSeconds)} از $goalMinutes دقیقه',
                  textDirection: TextDirection.ltr,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: Colors.white.withValues(alpha: 0.92),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  complete
                      ? '${today.reviewCount} مرور امروز ثبت شده است.'
                      : '${formatDuration(remaining)} تا رسیدن به هدف باقی مانده است.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: Colors.white.withValues(alpha: 0.82),
                  ),
                ),
              ],
            ),
          ),
          Icon(
            complete
                ? Icons.workspace_premium_outlined
                : Icons.auto_graph_rounded,
            color: Colors.white.withValues(alpha: 0.92),
            size: 30,
          ),
        ],
      ),
    );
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
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
        decoration: BoxDecoration(
          color: _hovered
              ? colors.primaryContainer.withValues(alpha: 0.34)
              : Colors.transparent,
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
