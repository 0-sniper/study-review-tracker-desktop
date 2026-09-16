import 'package:flutter/material.dart';

import '../models/statistics.dart';
import '../services/analytics_service.dart';
import '../theme/app_theme.dart';
import '../core/formatting/fa_format.dart';
import 'activity_heatmap.dart';
import 'common/async_state_view.dart';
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
      return const SkeletonList(count: 5, itemHeight: 96);
    }

    if (s.totalLessons == 0) {
      return const EmptyStateView(
        icon: Icons.insights_outlined,
        title: 'هنوز آماری برای نمایش نیست',
        message:
            'یک درس اضافه کنید و اولین مرور را ثبت کنید تا نمودارها '
            'و بینش‌ها ساخته شوند.',
      );
    }

    final isNarrow = MediaQuery.sizeOf(context).width < 700;
    final trailingWeek = dailyActivity.length >= 7
        ? dailyActivity.sublist(dailyActivity.length - 7)
        : dailyActivity;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 156),
      children: [
        _DailyFocusCard(today: s.today, goalMinutes: dailyGoalMinutes),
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
                        child: _cardPadded(
                          ActivityHeatmap(days: dailyActivity),
                        ),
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
              value: faDuration(s.totalSeconds),
            ),
            _StatCard(
              icon: Icons.fact_check_outlined,
              label: 'کل مرورها',
              value: faNum(s.totalReviews),
            ),
            _StatCard(
              icon: Icons.emoji_events_outlined,
              label: 'پرمراجعه‌ترین درس',
              value: s.mostReviewed?.name ?? '\u2014',
            ),
            _StatCard(
              icon: Icons.speed_outlined,
              label: 'میانگین هر جلسه',
              value: faDuration(s.averageSessionSeconds),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _ResponsiveStatGrid(
          children: [
            _StatCard(
              icon: Icons.today_outlined,
              label: s.today.label,
              value: faStudySummary(
                totalSeconds: s.today.totalSeconds,
                reviewCount: s.today.reviewCount,
              ),
            ),
            _StatCard(
              icon: Icons.calendar_view_week_outlined,
              label: s.thisWeek.label,
              value: faStudySummary(
                totalSeconds: s.thisWeek.totalSeconds,
                reviewCount: s.thisWeek.reviewCount,
              ),
            ),
            _StatCard(
              icon: Icons.calendar_month_outlined,
              label: s.thisMonth.label,
              value: faStudySummary(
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
                value: faPercent(insights!.consistencyScore),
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
                value: faNum(insights!.forgettingRiskLessons),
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
      child: Padding(padding: const EdgeInsets.all(16), child: child),
    );
  }

  String _formatStreak(int days) {
    if (days == 0) return 'از امروز شروع کنید';
    return '${faNum(days)} روز';
  }

  String _formatPeakHour(int? hour) {
    if (hour == null) return 'در حال شکل‌گیری';
    return ltr(toPersianDigits('${hour.toString().padLeft(2, '0')}:00'));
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

    final personalSummary = today.reviewCount == 0
        ? 'اولین مرور امروز، روند شخصی شما را آغاز می‌کند.'
        : complete
        ? 'هدف شخصی امروز شما با ${faNum(today.reviewCount)} مرور کامل شد.'
        : '${faDurationPlain(remaining)} تا هدف شخصی امروزتان باقی مانده است.';

    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        gradient: LinearGradient(
          colors: [
            const Color(0xFF087F87),
            Color.lerp(const Color(0xFF087F87), colors.primary, 0.62)!,
            const Color(0xFF145F9D),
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
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 720;
          final progressRing = _FocusProgressRing(
            progress: progress,
            percentage: percentage,
            targetMinutes: goalMinutes,
          );
          final metrics = _FocusMetrics(
            studiedSeconds: studiedSeconds,
            reviewCount: today.reviewCount,
          );
          final personalPanel = _PersonalProgressPanel(
            complete: complete,
            summary: personalSummary,
          );

          if (compact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  textDirection: TextDirection.rtl,
                  children: [
                    progressRing,
                    const SizedBox(width: 18),
                    Expanded(child: metrics),
                  ],
                ),
                const SizedBox(height: 16),
                Divider(color: Colors.white.withValues(alpha: 0.2), height: 1),
                const SizedBox(height: 14),
                personalPanel,
              ],
            );
          }

          return Row(
            textDirection: TextDirection.ltr,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(width: 210, child: personalPanel),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 22),
                child: SizedBox(
                  height: 88,
                  child: VerticalDivider(
                    color: Colors.white.withValues(alpha: 0.2),
                    width: 1,
                  ),
                ),
              ),
              Expanded(child: metrics),
              const SizedBox(width: 22),
              progressRing,
            ],
          );
        },
      ),
    );
  }
}

class _FocusProgressRing extends StatelessWidget {
  const _FocusProgressRing({
    required this.progress,
    required this.percentage,
    required this.targetMinutes,
  });

  final double progress;
  final int percentage;
  final int targetMinutes;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      height: 102,
      width: 102,
      child: Stack(
        alignment: Alignment.center,
        children: [
          SizedBox(
            height: 102,
            width: 102,
            child: CircularProgressIndicator(
              value: progress,
              strokeWidth: 8,
              strokeCap: StrokeCap.round,
              color: const Color(0xFFA0F1D7),
              backgroundColor: Colors.white.withValues(alpha: 0.2),
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                faPercent(percentage),
                style: theme.textTheme.titleLarge?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                'هدف ${faNum(targetMinutes)} دقیقه',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: Colors.white.withValues(alpha: 0.8),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FocusMetrics extends StatelessWidget {
  const _FocusMetrics({
    required this.studiedSeconds,
    required this.reviewCount,
  });

  final int studiedSeconds;
  final int reviewCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'تمرکز امروز',
            style: theme.textTheme.titleLarge?.copyWith(
              color: Colors.white,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 18,
            runSpacing: 8,
            children: [
              _FocusMetric(
                icon: Icons.schedule_outlined,
                label: 'زمان مطالعه',
                value: faDurationPlain(studiedSeconds),
              ),
              _FocusMetric(
                icon: Icons.fact_check_outlined,
                label: 'مرورهای امروز',
                value: faNum(reviewCount),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FocusMetric extends StatelessWidget {
  const _FocusMetric({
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
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 18, color: const Color(0xFFA0F1D7)),
        const SizedBox(width: 7),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: Colors.white.withValues(alpha: 0.72),
              ),
            ),
            Text(
              value,
              style: theme.textTheme.titleSmall?.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _PersonalProgressPanel extends StatelessWidget {
  const _PersonalProgressPanel({required this.complete, required this.summary});

  final bool complete;
  final String summary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
            ),
            child: Icon(
              complete
                  ? Icons.workspace_premium_outlined
                  : Icons.auto_graph_rounded,
              color: const Color(0xFFFFD477),
              size: 24,
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  complete ? 'رشد شخصی امروز' : 'مسیر شخصی شما',
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  summary,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: Colors.white.withValues(alpha: 0.82),
                    height: 1.45,
                  ),
                ),
              ],
            ),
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
    final colors = theme.colorScheme;
    final accent = _accentColor(colors);

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        decoration: BoxDecoration(
          border: Border.all(color: accent.withValues(alpha: 0.15)),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          textDirection: TextDirection.rtl,
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(15),
              ),
              child: Icon(icon, color: accent, size: 23),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    value,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Color _accentColor(ColorScheme colors) {
    if (label.contains('زمان')) return const Color(0xFF0E8A83);
    if (label.contains('مرور')) return const Color(0xFFDE8A2E);
    if (label.contains('تداوم')) return const Color(0xFF7C65C7);
    if (label.contains('غیرفعال')) return const Color(0xFFC25767);
    if (label.contains('درس')) return const Color(0xFF4C7D3B);
    return colors.primary;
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
                  child: Text('مرورها', textAlign: TextAlign.center),
                ),
                Expanded(
                  flex: 3,
                  child: Text('زمان کل', textAlign: TextAlign.center),
                ),
                Expanded(
                  flex: 3,
                  child: Text('میانگین', textAlign: TextAlign.center),
                ),
                Expanded(
                  flex: 3,
                  child: Text('آخرین مرور', textAlign: TextAlign.end),
                ),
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
                    color: colors.outlineVariant.withValues(alpha: 0.6),
                  ),
                )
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
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              flex: 2,
              child: _TableMetric(
                value: faNum(lesson.reviewCount),
                label: 'جلسه',
              ),
            ),
            Expanded(
              flex: 3,
              child: _TableMetric(value: faDuration(lesson.totalSeconds)),
            ),
            Expanded(
              flex: 3,
              child: _TableMetric(
                value: lesson.reviewCount > 0
                    ? faDuration(lesson.averageSeconds)
                    : '—',
              ),
            ),
            Expanded(
              flex: 3,
              child: Text(
                lesson.lastReviewed == null
                    ? '—'
                    : faDate(DateTime.parse(lesson.lastReviewed!)),
                textAlign: TextAlign.end,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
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
        Text(
          value,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        if (label != null)
          Text(
            label!,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
      ],
    );
  }
}
