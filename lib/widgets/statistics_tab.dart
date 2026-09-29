import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/session_digest.dart';
import '../models/statistics.dart';
import '../services/analytics_service.dart';
import '../theme/app_theme.dart';
import '../core/formatting/fa_format.dart';
import '../core/layout/app_breakpoints.dart';
import 'activity_heatmap.dart';
import 'common/async_state_view.dart';
import 'forecast_fan_chart.dart';
import 'hourly_bars_chart.dart';
import 'lesson_radar_chart.dart';

class StatisticsTab extends StatefulWidget {
  const StatisticsTab({
    super.key,
    required this.stats,
    required this.dailyActivity,
    this.sessionDigests = const [],
    required this.insights,
    required this.dailyGoalMinutes,
    this.onLessonSelected,
    this.onStartToday,
  });

  final OverallStats? stats;
  final List<DailyActivity> dailyActivity;

  /// Every session's lesson, local start, and duration - feeds the hourly
  /// chart's in-memory bucketing. Defaults to empty (hourly chart then
  /// shows its empty state) so existing call sites keep compiling.
  final List<SessionDigest> sessionDigests;

  final AnalyticsInsights? insights;
  final int dailyGoalMinutes;

  /// Called when a recommendation card is tapped, with the lesson id it
  /// points at. HomeScreen wires this to select the lesson and jump to the
  /// Review tab, so a recommendation is something the user can act on
  /// immediately rather than just information to read.
  final ValueChanged<int>? onLessonSelected;

  /// Called when the empty-day hero CTA ("start today's first review") is
  /// tapped. Same destination as [onLessonSelected] (the Review tab) but
  /// without a lesson - the point is starting, not picking.
  final VoidCallback? onStartToday;

  @override
  State<StatisticsTab> createState() => _StatisticsTabState();
}

class _StatisticsTabState extends State<StatisticsTab> {
  final _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.stats;

    if (s == null) {
      return const SkeletonList(count: 5, itemHeight: 96);
    }

    if (s.totalLessons == 0) {
      return const EmptyStateView(
        icon: Icons.insights_outlined,
        title: 'هنوز آماری برای نمایش نیست',
        message: 'یک درس اضافه کنید و اولین مرور را ثبت کنید تا نمودارها '
            'و بینش‌ها ساخته شوند.',
      );
    }

    final isNarrow = MediaQuery.sizeOf(context).width < AppBreakpoints.narrow;
    final dailyActivity = widget.dailyActivity;
    final insights = widget.insights;
    final trailingWeek = dailyActivity.length >= 7
        ? dailyActivity.sublist(dailyActivity.length - 7)
        : dailyActivity;

    // Explicit Scrollbar + controller pair: without it there is no draggable
    // thumb on desktop and the page only moves with the wheel.
    return Scrollbar(
      controller: _scrollController,
      thumbVisibility: true,
      child: ListView(
        controller: _scrollController,
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 156),
        children: [
          _DailyFocusCard(
            today: s.today,
            goalMinutes: widget.dailyGoalMinutes,
            onStartToday: widget.onStartToday,
          ),
          const SizedBox(height: 12),
          _PulseStrip(stats: s, insights: insights),
          const SizedBox(height: 16),
          if (insights != null) ...[
            _RecommendationsCard(
              recommendations: insights.recommendations,
              onLessonTap: widget.onLessonSelected,
            ),
            const SizedBox(height: 16),
          ],
          if (dailyActivity.isNotEmpty) ...[
            isNarrow
                ? Column(
                    children: [
                      _cardPadded(ActivityHeatmap(days: dailyActivity)),
                      const SizedBox(height: 12),
                      _cardPadded(ForecastFanChart(days: trailingWeek)),
                      const SizedBox(height: 12),
                      _cardPadded(LessonRadarChart(lessons: s.perLesson)),
                      const SizedBox(height: 12),
                      _cardPadded(
                        HourlyBarsChart(digests: widget.sessionDigests),
                      ),
                    ],
                  )
                : Column(
                    children: [
                      IntrinsicHeight(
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
                              child: _cardPadded(
                                ForecastFanChart(days: trailingWeek),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              child: _cardPadded(
                                LessonRadarChart(lessons: s.perLesson),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: _cardPadded(
                                HourlyBarsChart(
                                  digests: widget.sessionDigests,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
            const SizedBox(height: 24),
          ],
          _ResponsiveStatGrid(
            children: [
              _StatCard(
                icon: Icons.schedule_outlined,
                label: 'کل زمان مطالعه',
                value: faDuration(s.totalSeconds),
                subtitle: _studyReviewSplit(s.studySeconds, s.reviewSeconds),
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
                largeValue: false,
              ),
              _StatCard(
                icon: Icons.speed_outlined,
                label: 'میانگین هر جلسه',
                value: faDuration(s.averageSessionSeconds),
                largeValue: false,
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
                subtitle: _studyReviewSplit(
                  s.today.studySeconds,
                  s.today.reviewSeconds,
                ),
              ),
              _StatCard(
                icon: Icons.calendar_view_week_outlined,
                label: s.thisWeek.label,
                value: faStudySummary(
                  totalSeconds: s.thisWeek.totalSeconds,
                  reviewCount: s.thisWeek.reviewCount,
                ),
                subtitle: _studyReviewSplit(
                  s.thisWeek.studySeconds,
                  s.thisWeek.reviewSeconds,
                ),
              ),
              _StatCard(
                icon: Icons.calendar_month_outlined,
                label: s.thisMonth.label,
                value: faStudySummary(
                  totalSeconds: s.thisMonth.totalSeconds,
                  reviewCount: s.thisMonth.reviewCount,
                ),
                subtitle: _studyReviewSplit(
                  s.thisMonth.studySeconds,
                  s.thisMonth.reviewSeconds,
                ),
              ),
            ],
          ),
          if (insights != null) ...[
            const SizedBox(height: 24),
            const _SectionHeader(
              icon: Icons.insights_outlined,
              title: 'بینش‌های مطالعه',
            ),
            const SizedBox(height: 10),
            _ResponsiveStatGrid(
              children: [
                _StatCard(
                  icon: Icons.local_fire_department_outlined,
                  label: 'تداوم مطالعه',
                  value: _formatStreak(insights.studyStreakDays),
                  insight: true,
                ),
                _StatCard(
                  icon: Icons.emoji_events_outlined,
                  label: 'رکورد تداوم',
                  value: _formatLongestStreak(insights.longestStreakDays),
                  insight: true,
                ),
                _StatCard(
                  icon: Icons.equalizer_outlined,
                  label: 'تداوم ۲۸روزه',
                  value: faPercent(insights.consistencyScore),
                  insight: true,
                ),
                _StatCard(
                  icon: Icons.schedule_outlined,
                  label: 'بهترین زمان مرور',
                  value: _formatPeakHour(insights.peakStudyHour),
                  insight: true,
                  largeValue: false,
                ),
                _StatCard(
                  icon: _trendIcon(insights.efficiencyTrend),
                  label: 'روند مرور (بلندمدت)',
                  value: _trendLabel(insights.efficiencyTrend),
                  insight: true,
                  largeValue: false,
                ),
                _StatCard(
                  icon: _weekOverWeekIcon(
                    insights.weekOverWeekReviewChangePercent,
                  ),
                  label: 'نسبت به هفتهٔ قبل (۷ روز اخیر)',
                  value: _formatWeekOverWeek(
                    insights.weekOverWeekReviewChangePercent,
                  ),
                  insight: true,
                  largeValue: false,
                ),
                _StatCard(
                  icon: Icons.psychology_alt_outlined,
                  label: 'درس‌های در خطر بحرانی',
                  value: _formatRiskCount(insights.forgettingRiskLessons),
                  insight: true,
                  largeValue: false,
                ),
              ],
            ),
          ],
          const SizedBox(height: 24),
          const _SectionHeader(
            icon: Icons.table_chart_outlined,
            title: 'جزئیات هر درس',
          ),
          const SizedBox(height: 10),
          _LessonBreakdownCard(
            lessons: s.perLesson,
            riskByLessonId: {
              for (final rec in insights?.recommendations ??
                  const <LessonRecommendation>[])
                rec.lessonId: rec.urgency,
            },
            onLessonTap: widget.onLessonSelected,
          ),
        ],
      ),
    );
  }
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

/// Zero critical-risk lessons is good news, not an empty widget - it gets
/// the same welcoming-copy pattern [_formatStreak] uses for a zero streak,
///
/// instead of a bare «۰» that reads like a broken tile.
String _formatRiskCount(int count) {
  if (count == 0) return 'همهٔ درس‌ها امن‌اند';
  return '${faNum(count)} درس';
}

/// The best run anywhere in the window, distinct from [_formatStreak]
/// (the run still going today) - a personal record worth keeping visible
/// even on a day the current streak has reset to zero.
String _formatLongestStreak(int days) {
  if (days == 0) return '—';
  return '${faNum(days)} روز';
}

IconData _weekOverWeekIcon(int? percent) {
  if (percent == null || percent == 0) return Icons.trending_flat_outlined;
  return percent > 0
      ? Icons.trending_up_outlined
      : Icons.trending_down_outlined;
}

/// Percent change in reviews between the most recent 7 days and the 7
/// before - a precise complement to [_trendLabel]'s coarser whole-window
/// read. The direction is carried by [_weekOverWeekIcon]'s icon rather than
/// an arrow glyph in the text, since a directional symbol mixed with
/// Persian digits in an RTL string is exactly the kind of pairing that
/// reorders unpredictably without a bidi wrapper.
String _formatWeekOverWeek(int? percent) {
  if (percent == null) return 'داده کافی نیست';
  if (percent == 0) return 'بدون تغییر';
  return rtl(faPercent(percent));
}

String _formatPeakHour(int? hour) {
  if (hour == null) return 'در حال شکل‌گیری';
  return ltr(toPersianDigits('${hour.toString().padLeft(2, '0')}:00'));
}

/// "مطالعه X • مرور Y" for the total/period cards. One rtl-pinned string so
/// the Persian digits inside each duration can't reorder around the bullet.
String _studyReviewSplit(int studySeconds, int reviewSeconds) {
  return rtl(
    'مطالعه ${faDurationPlain(studySeconds)} • '
    'مرور ${faDurationPlain(reviewSeconds)}',
  );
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

/// A one-line glanceable strip answering "what should I worry about right
/// now" without scrolling: today's time, the personal-best streak, and the
/// critical-risk count. It summarizes cards that live further down the page
/// rather than replacing them.
class _PulseStrip extends StatelessWidget {
  const _PulseStrip({required this.stats, required this.insights});

  final OverallStats stats;
  final AnalyticsInsights? insights;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final risk = insights?.forgettingRiskLessons ?? 0;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: Wrap(
            spacing: 22,
            runSpacing: 8,
            children: [
              _PulseFact(
                icon: Icons.today_outlined,
                text: 'امروز ${faDurationPlain(stats.today.totalSeconds)} · '
                    '${faNum(stats.today.reviewCount)} مرور',
              ),
              _PulseFact(
                icon: Icons.local_fire_department_outlined,
                text:
                    'رکورد ${_formatLongestStreak(insights?.longestStreakDays ?? 0)}',
              ),
              _PulseFact(
                icon: risk > 0
                    ? Icons.warning_amber_rounded
                    : Icons.check_circle_outline_rounded,
                iconColor: risk > 0 ? colors.error : colors.primary,
                text: risk > 0 ? '${faNum(risk)} درس بحرانی' : 'هیچ درس بحرانی',
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PulseFact extends StatelessWidget {
  const _PulseFact({required this.icon, required this.text, this.iconColor});

  final IconData icon;
  final String text;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          icon,
          size: 16,
          color: iconColor ?? theme.colorScheme.primary,
        ),
        const SizedBox(width: 6),
        Text(
          text,
          style: theme.textTheme.labelSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}

/// Editorial section header: a small gradient icon medallion, the title, and
/// a hairline that fades out toward the inline-end - a magazine-style rule
/// that separates the page's chapters without a heavy divider.
class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.icon, required this.title});

  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Row(
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topRight,
              end: Alignment.bottomLeft,
              colors: [
                colors.primary,
                colors.primary.withValues(alpha: 0.65),
              ],
            ),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, color: colors.onPrimary, size: 17),
        ),
        const SizedBox(width: 9),
        Text(
          title,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Container(
            height: 1.5,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  colors.outlineVariant.withValues(alpha: 0.9),
                  colors.outlineVariant.withValues(alpha: 0.0),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DailyFocusCard extends StatelessWidget {
  const _DailyFocusCard({
    required this.today,
    required this.goalMinutes,
    this.onStartToday,
  });

  final PeriodSummary today;
  final int goalMinutes;
  final VoidCallback? onStartToday;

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
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
        boxShadow: [
          // Kept shallow on purpose: a wide blur here is repainted with every
          // ancestor rebuild, and 16px reads the same as 28px on this card.
          BoxShadow(
            color: colors.primary.withValues(alpha: 0.18),
            blurRadius: 16,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Stack(
        children: [
          const Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.centerRight,
                  end: Alignment.centerLeft,
                  colors: [
                    Color(0xFF0B3F3A),
                    Color(0xFF146D65),
                    Color(0xFF234F5B),
                  ],
                ),
              ),
            ),
          ),
          // Static dot-grid + glow texture. Pure decoration, painted once.
          const Positioned.fill(child: _FocusBackdrop()),
          Padding(
            padding: const EdgeInsets.all(22),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final compact = constraints.maxWidth < 720;
                final progressRing = _FocusProgressRing(
                  progress: progress,
                  percentage: percentage,
                  targetMinutes: goalMinutes,
                );
                final metrics = _FocusMetrics(
                  today: today,
                  goalMinutes: goalMinutes,
                  progress: progress,
                  onStartToday: onStartToday,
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
                      Divider(
                        color: Colors.white.withValues(alpha: 0.2),
                        height: 1,
                      ),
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
          ),
        ],
      ),
    );
  }
}

/// Static backdrop for the focus hero: a soft mint glow bleeding in from the
/// top-start corner over a faint dot grid. Decorative only - no data, no
/// animation, painted once inside its own repaint boundary.
class _FocusBackdrop extends StatelessWidget {
  const _FocusBackdrop();

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(painter: _FocusBackdropPainter()),
    );
  }
}

class _FocusBackdropPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final glowRect = Rect.fromCircle(
      center: Offset(size.width * 0.12, -size.height * 0.25),
      radius: size.width * 0.42,
    );
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0x33A0F1D7), Color(0x00A0F1D7)],
        ).createShader(glowRect),
    );
    final dot = Paint()..color = const Color(0x1AFFFFFF);
    const step = 20.0;
    for (var y = step / 2; y < size.height; y += step) {
      for (var x = step / 2; x < size.width; x += step) {
        canvas.drawCircle(Offset(x, y), 1.1, dot);
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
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
      height: 116,
      width: 116,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // The gauge repaints only when progress changes; the percentage
          // label above it is a separate widget so text never repaints with
          // the canvas.
          RepaintBoundary(
            child: CustomPaint(
              size: const Size(116, 116),
              painter: _GaugePainter(progress: progress),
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

/// An instrument-style gauge: hairline track, rounded mint progress arc, and
/// a ring of tick marks that light up as the goal fills. Symmetric, so it is
/// direction-neutral in the RTL layout.
class _GaugePainter extends CustomPainter {
  _GaugePainter({required this.progress});

  final double progress;

  static const _tickCount = 48;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    const gaugeRadius = 47.0;
    final track = Paint()
      ..color = const Color(0x33FFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 8;
    canvas.drawCircle(center, gaugeRadius, track);

    final litTicks = (progress.clamp(0.0, 1.0) * _tickCount).round();
    for (var i = 0; i < _tickCount; i++) {
      final angle = (i / _tickCount) * math.pi * 2 - math.pi / 2;
      final lit = i < litTicks;
      final tick = Paint()
        ..color = lit ? const Color(0xFFA0F1D7) : const Color(0x2EFFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = lit ? 2.4 : 1.6
        ..strokeCap = StrokeCap.round;
      final inner = gaugeRadius + 8;
      final outer = gaugeRadius + (lit ? 14 : 12);
      canvas.drawLine(
        center + Offset(math.cos(angle), math.sin(angle)) * inner,
        center + Offset(math.cos(angle), math.sin(angle)) * outer,
        tick,
      );
    }

    if (progress > 0) {
      final arc = Paint()
        ..color = const Color(0xFFA0F1D7)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 8
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: gaugeRadius),
        -math.pi / 2,
        progress.clamp(0.0, 1.0) * math.pi * 2,
        false,
        arc,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _GaugePainter oldDelegate) =>
      oldDelegate.progress != progress;
}

class _FocusMetrics extends StatelessWidget {
  const _FocusMetrics({
    required this.today,
    required this.goalMinutes,
    required this.progress,
    this.onStartToday,
  });

  final PeriodSummary today;
  final int goalMinutes;
  final double progress;
  final VoidCallback? onStartToday;

  static const _studyFill = Color(0xFFA0F1D7);
  static const _reviewFill = Color(0xFFFFD477);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final studiedSeconds = today.totalSeconds;
    // Width share of each segment inside the filled part of the goal bar.
    final studyShare = studiedSeconds <= 0
        ? 0.0
        : (today.studySeconds / studiedSeconds).clamp(0.0, 1.0);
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
          const SizedBox(height: 6),
          // One RichText instead of a baseline Row: the two spans share the
          // text baseline by construction, and a single Text wraps instead
          // of overflowing when the hero is squeezed (e.g. an 800px window
          // where the wider gauge leaves the headline ~1px short).
          Text.rich(
            TextSpan(
              text: '${faDurationPlain(studiedSeconds)} ',
              style: theme.textTheme.headlineSmall?.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.w800,
              ),
              children: [
                TextSpan(
                  text: 'از ${faNum(goalMinutes)} دقیقه هدف',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: Colors.white.withValues(alpha: 0.76),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 9),
          LayoutBuilder(
            builder: (context, constraints) {
              final fillWidth = constraints.maxWidth * progress.clamp(0.0, 1.0);
              final studyWidth = fillWidth * studyShare;
              return ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: Container(
                  height: 9,
                  color: Colors.white.withValues(alpha: 0.16),
                  alignment: Alignment.centerRight,
                  child: SizedBox(
                    width: fillWidth,
                    child: Row(
                      textDirection: TextDirection.rtl,
                      children: [
                        SizedBox(
                          width: studyWidth,
                          child: const ColoredBox(color: _studyFill),
                        ),
                        const Expanded(
                          child: ColoredBox(color: _reviewFill),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 12),
          // Zero-value chips carry no information (e.g. "مطالعه ۰ث" on an
          // untouched day), so they are hidden instead of stating the
          // obvious. The review-count chip always stays - "۰ مرور" is the
          // actual news of an empty day.
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (today.studySeconds > 0)
                _FocusLegendChip(
                  dot: _studyFill,
                  label: 'مطالعه ${faDurationPlain(today.studySeconds)}',
                ),
              if (today.reviewSeconds > 0)
                _FocusLegendChip(
                  dot: _reviewFill,
                  label: 'مرور ${faDurationPlain(today.reviewSeconds)}',
                ),
              _FocusLegendChip(
                icon: Icons.fact_check_outlined,
                label: '${faNum(today.reviewCount)} مرور',
              ),
            ],
          ),
          // An untouched day gets an action, not just a 0%: one tap starts
          // the day in the Review tab.
          if (studiedSeconds == 0 && onStartToday != null) ...[
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: onStartToday,
              icon: const Icon(Icons.play_arrow_rounded, size: 19),
              label: const Text('شروع اولین مرور امروز'),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFA0F1D7),
                foregroundColor: const Color(0xFF0B3F3A),
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 12,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// A small pill for the hero legend: a color dot (or icon) plus a short
/// label, readable on the dark gradient without another metric row.
class _FocusLegendChip extends StatelessWidget {
  const _FocusLegendChip({this.dot, this.icon, required this.label});

  final Color? dot;
  final IconData? icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dot != null)
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: dot,
                shape: BoxShape.circle,
              ),
            )
          else if (icon != null)
            Icon(icon, size: 14, color: const Color(0xFFA0F1D7)),
          const SizedBox(width: 6),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: Colors.white.withValues(alpha: 0.9),
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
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

/// The "what should I do right now" card - the direct answer to the request
/// this feature came from: recommendations synthesized from each lesson's
/// estimated retention (see AnalyticsService), ranked most urgent first, and
/// tappable to jump straight to that lesson.
///
/// Deliberately a fully local, offline computation - no network call, no API
/// key, no per-request cost. The tradeoff is that "message" is a templated
/// sentence built from a heuristic retention estimate, not a model-generated
/// one; see AnalyticsService's doc comments for what the estimate is and is
/// not.
class _RecommendationsCard extends StatelessWidget {
  const _RecommendationsCard({
    required this.recommendations,
    required this.onLessonTap,
  });

  final List<LessonRecommendation> recommendations;
  final ValueChanged<int>? onLessonTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.auto_awesome_outlined,
                  color: colors.primary,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Text('چیکار کنم؟', style: theme.textTheme.titleMedium),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'بر اساس فاصلهٔ مرورها و تعداد دفعاتِ هر درس، نه یک قانون '
              'ثابت برای همه.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            if (recommendations.isEmpty)
              _RecommendationRow(
                icon: Icons.check_circle_outline_rounded,
                iconColor: colors.primary,
                text: 'وضعیت مرور درس‌هات خوبه؛ فعلاً هیچ‌کدوم در آستانهٔ '
                    'فراموشی نیست.',
                onTap: null,
              )
            else
              for (var i = 0; i < recommendations.length; i++) ...[
                if (i > 0) const SizedBox(height: 8),
                _RecommendationRow(
                  icon: _iconFor(recommendations[i]),
                  iconColor: _iconColorFor(recommendations[i], colors),
                  text: recommendations[i].message,
                  lessonId: recommendations[i].lessonId,
                  onTap: onLessonTap,
                  rank: i + 1,
                ),
              ],
          ],
        ),
      ),
    );
  }

  /// A balance recommendation is a distinct kind of concern (lopsided recent
  /// attention, not this lesson's own forgetting risk) and gets its own icon
  /// regardless of urgency; forgetting-based ones still read by urgency.
  IconData _iconFor(LessonRecommendation recommendation) {
    if (recommendation.reason == RecommendationReason.balance) {
      return Icons.balance_outlined;
    }
    return recommendation.urgency == RetentionUrgency.critical
        ? Icons.warning_amber_rounded
        : Icons.info_outline_rounded;
  }

  Color _iconColorFor(LessonRecommendation recommendation, ColorScheme colors) {
    if (recommendation.reason == RecommendationReason.balance) {
      return colors.secondary;
    }
    return recommendation.urgency == RetentionUrgency.critical
        ? colors.error
        : colors.tertiary;
  }
}

class _RecommendationRow extends StatelessWidget {
  const _RecommendationRow({
    required this.icon,
    required this.iconColor,
    required this.text,
    required this.onTap,
    this.lessonId,
    this.rank,
  });

  final IconData icon;
  final Color iconColor;
  final String text;
  final int? lessonId;
  final ValueChanged<int>? onTap;

  /// 1-based urgency rank shown as a small pill when the row points at a
  /// lesson. Null for the calm "nothing to do" state.
  final int? rank;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final tappable = onTap != null && lessonId != null;
    // The rank pill carries the lesson's own color (same mapping as the
    // sidebar avatars and the breakdown table); urgency stays on the edge
    // bar so the two signals never fight.
    final lessonTint = lessonId == null ? iconColor : lessonColor(lessonId);

    return Material(
      color: colors.surfaceContainerHighest.withValues(alpha: 0.4),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: tappable ? () => onTap!(lessonId!) : null,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border(
              right: BorderSide(
                color: rank == null
                    ? Colors.transparent
                    : iconColor.withValues(alpha: 0.75),
                width: 3,
              ),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (rank != null) ...[
                Container(
                  width: 24,
                  height: 24,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: lessonTint.withValues(alpha: 0.16),
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    faNum(rank!),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: lessonTint,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Icon(icon, color: iconColor, size: 20),
              const SizedBox(width: 10),
              Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
              if (tappable) ...[
                const SizedBox(width: 6),
                Icon(
                  Icons.chevron_left_rounded,
                  color: colors.onSurfaceVariant,
                  size: 18,
                ),
              ],
            ],
          ),
        ),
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
    this.subtitle,
    this.insight = false,
    this.largeValue = true,
  });

  final IconData icon;
  final String label;
  final String value;

  /// Optional second line (e.g. the study/review split). Static text only.
  final String? subtitle;

  /// True for derived analyses (the insights grid) as opposed to raw totals.
  /// Insight tiles get a stronger tint and an accent hairline so the two
  /// grids read as different chapters, not one long uniform block.
  final bool insight;

  /// Key numbers (totals, streaks) render large; secondary ones (peak hour,
  /// trend words, lesson names) step down a size so the eye knows what
  /// matters.
  final bool largeValue;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final accent = _accentColor(colors);

    return Card(
      clipBehavior: Clip.antiAlias,
      child: IntrinsicHeight(
        child: Row(
          textDirection: TextDirection.rtl,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Signature accent spine: a 4px gradient bar on the inline-start
            // edge that gives every tile a colored identity without tinting
            // the whole surface.
            Container(
              width: 4,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [accent, accent.withValues(alpha: 0.25)],
                ),
              ),
            ),
            Expanded(
              // A whisper of the accent across the body keeps wide tiles
              // from feeling empty while the text stays fully legible.
              // Insight tiles get a deeper tint plus an accent hairline so
              // the two grids are visually distinct chapters.
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: insight ? 0.09 : 0.05),
                  border: insight
                      ? Border.all(
                          color: accent.withValues(alpha: 0.30),
                        )
                      : null,
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 13, 12, 13),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: accent.withValues(alpha: 0.13),
                              borderRadius: BorderRadius.circular(11),
                            ),
                            child: Icon(icon, color: accent, size: 19),
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              label,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 9),
                      Text(
                        value,
                        style: (largeValue
                                ? theme.textTheme.titleLarge
                                : theme.textTheme.titleMedium)
                            ?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (subtitle != null && subtitle!.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          subtitle!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Color _accentColor(ColorScheme colors) {
    if (label.contains('زمان')) return const Color(0xFF0E8A83);
    if (label.contains('مرور') || label.contains('قبل')) {
      return const Color(0xFFDE8A2E);
    }
    if (label.contains('تداوم')) return const Color(0xFF7C65C7);
    if (label.contains('خطر')) return const Color(0xFFC25767);
    if (label.contains('درس')) return const Color(0xFF4C7D3B);
    return colors.primary;
  }
}

class _LessonBreakdownCard extends StatelessWidget {
  const _LessonBreakdownCard({
    required this.lessons,
    required this.riskByLessonId,
    this.onLessonTap,
  });

  final List<LessonStats> lessons;

  /// Retention urgency per lesson, from the same recommendations behind
  /// «چیکار کنم؟». Lessons missing from the map have no active concern.
  final Map<int, RetentionUrgency> riskByLessonId;

  /// Tapping a row selects that lesson and jumps to the Review tab - the
  /// same action as tapping a recommendation, which is what makes the table
  /// actionable instead of just a report.
  final ValueChanged<int>? onLessonTap;

  /// Risk-first ordering: critical lessons surface at the top, then
  /// moderate ones, then everything else in the service's own order (most
  /// reviewed first). The table answers "who needs me today", not just
  /// "what happened".
  List<LessonStats> _orderedLessons() {
    int rank(LessonStats lesson) {
      return switch (riskByLessonId[lesson.lessonId]) {
        RetentionUrgency.critical => 0,
        RetentionUrgency.moderate => 1,
        null => 2,
      };
    }

    final ordered = List<LessonStats>.of(lessons);
    // Dart's sort is stable, so equal ranks keep the incoming order.
    ordered.sort((a, b) => rank(a).compareTo(rank(b)));
    return ordered;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final ordered = _orderedLessons();
    final maxTotal = ordered.fold<int>(
      0,
      (max, lesson) => lesson.totalSeconds > max ? lesson.totalSeconds : max,
    );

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
          for (var index = 0; index < ordered.length; index++)
            _LessonBreakdownRow(
              lesson: ordered[index],
              showDivider: index < ordered.length - 1,
              timeShare: maxTotal <= 0
                  ? 0.0
                  : (ordered[index].totalSeconds / maxTotal).clamp(0.0, 1.0),
              urgency: riskByLessonId[ordered[index].lessonId],
              onTap: onLessonTap,
            ),
        ],
      ),
    );
  }
}

class _LessonBreakdownRow extends StatefulWidget {
  const _LessonBreakdownRow({
    required this.lesson,
    required this.showDivider,
    required this.timeShare,
    this.urgency,
    this.onTap,
  });

  final LessonStats lesson;
  final bool showDivider;

  /// This lesson's share of the longest total time in the table (0..1),
  /// rendered as a faint wash behind the row so the eye can compare lessons
  /// without reading every number.
  final double timeShare;

  /// Retention urgency from the recommendations engine, if any. Shown as a
  /// small dot by the avatar so at-risk lessons stand out in the list.
  final RetentionUrgency? urgency;

  /// Row tap jumps to the lesson (see [_LessonBreakdownCard.onLessonTap]).
  /// Null in contexts without navigation (e.g. widget tests).
  final ValueChanged<int>? onTap;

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
    final onTap = widget.onTap;

    // Card is a Material ancestor, so InkWell ripple works here. Rows only
    // navigate when a handler is wired (the app); without one they are
    // plain report rows (widget tests).
    return InkWell(
      onTap: onTap == null ? null : () => onTap(lesson.lessonId),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Stack(
          children: [
            // Share-of-time wash: grows from the inline-start edge in the
            // lesson's own color, so rows are comparable at a glance.
            Positioned.fill(
              child: Align(
                alignment: Alignment.centerRight,
                child: FractionallySizedBox(
                  widthFactor: widget.timeShare,
                  child: Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.centerRight,
                        end: Alignment.centerLeft,
                        colors: [
                          lessonColor(lesson.lessonId).withValues(alpha: 0.16),
                          lessonColor(
                            lesson.lessonId,
                          ).withValues(alpha: 0.0),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            AnimatedContainer(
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
                        if (widget.urgency != null)
                          Tooltip(
                            message: widget.urgency == RetentionUrgency.critical
                                ? 'در خطر بحرانی فراموشی - برای مرور ضربه بزنید'
                                : 'مرورش نزدیک است - برای مرور ضربه بزنید',
                            child: Container(
                              width: 9,
                              height: 9,
                              decoration: BoxDecoration(
                                color:
                                    widget.urgency == RetentionUrgency.critical
                                        ? colors.error
                                        : const Color(0xFFDE8A2E),
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                        if (widget.urgency != null) const SizedBox(width: 8),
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
