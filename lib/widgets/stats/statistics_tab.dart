import 'package:flutter/material.dart';

import '../../core/formatting/fa_format.dart';
import '../../models/lesson.dart';
import '../../models/range_stats.dart';
import '../../models/session_digest.dart';
import '../../models/statistics.dart';
import '../../services/analytics_service.dart';
import '../../services/stats_range_service.dart';
import '../../theme/app_theme.dart';
import '../activity_heatmap.dart';
import '../forecast_fan_chart.dart';
import '../hourly_bars_chart.dart';
import 'bento_grid.dart';
import 'band_header.dart';
import 'hud_bar.dart';
import 'insight_tile.dart';
import 'lesson_detail_sheet.dart';
import 'lesson_stacked_bar.dart';
import 'period_card.dart';
import 'range_selector.dart';
import 'stat_tile.dart';
import 'stats_type.dart';

/// The statistics dashboard.
///
/// Rebuilt around one idea: a single range-scoped [RangeStats] feeds every
/// number and every chart, so "how am I doing" has one answer at one scale
/// instead of four differently-windowed answers stacked down the page. The
/// window itself is the reader's to choose, and the choice is remembered.
///
/// The page is a `CustomScrollView` because the band headers are pinned
/// slivers - the reader always knows which chapter of the dashboard they
/// are in, without a jump bar or an extra tap.
class StatisticsTab extends StatefulWidget {
  const StatisticsTab({
    super.key,
    required this.stats,
    required this.dailyActivity,
    this.sessionDigests = const [],
    this.lessons = const [],
    required this.insights,
    required this.dailyGoalMinutes,
    this.onLessonSelected,
    this.onStartToday,
    this.now,
  });

  final OverallStats? stats;
  final List<DailyActivity> dailyActivity;

  /// Wall-clock reference, injectable so tests can freeze "today" instead of
  /// racing midnight. Production passes nothing and gets [DateTime.now].
  final DateTime? now;

  /// Every session's lesson, local start, and duration. `RangeStats`
  /// aggregates these in memory for any window, so switching ranges costs
  /// no query.
  final List<SessionDigest> sessionDigests;

  /// Lesson names, for the radar and the detail sheet.
  final List<Lesson> lessons;

  final AnalyticsInsights? insights;
  final int dailyGoalMinutes;

  final ValueChanged<int>? onLessonSelected;
  final VoidCallback? onStartToday;

  @override
  State<StatisticsTab> createState() => _StatisticsTabState();
}

class _StatisticsTabState extends State<StatisticsTab>
    with AutomaticKeepAliveClientMixin {
  final _scrollController = ScrollController();
  final _rangeService = const StatsRangeService();

  StatsRange _range = StatsRange.defaultRange;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _restoreRange();
  }

  Future<void> _restoreRange() async {
    final saved = await _rangeService.load();
    if (!mounted) return;
    setState(() => _range = saved);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _setRange(StatsRange range) {
    setState(() => _range = range);
    _rangeService.save(range);
  }

  /// Opens one lesson's own story, scoped to the active window.
  void _openDetail(RangeStats stats, LessonRangeStats lesson) {
    LessonDetailSheet.show(
      context,
      lesson: lesson,
      dailyMinutes: stats.dailyMinutesFor(lesson.lessonId),
      peakHour: stats.lessonPeakHour[lesson.lessonId],
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final stats = widget.stats;
    final insights = widget.insights;

    if (stats == null) {
      return const Center(child: CircularProgressIndicator());
    }

    if (stats.totalLessons == 0) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.insights_outlined, size: 48),
              const SizedBox(height: 12),
              Text(
                'هنوز آماری برای نمایش نیست',
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 6),
              Text(
                'یک درس اضافه کنید و اولین مرور را ثبت کنید تا نمودارها ساخته شوند.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      );
    }

    // The one source of truth for this window.
    final rangeStats = RangeStats.forRange(
      range: _range,
      digests: widget.sessionDigests,
      lessons: widget.lessons,
      now: widget.now,
    );

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scrollbar(
        controller: _scrollController,
        thumbVisibility: true,
        child: CustomScrollView(
          controller: _scrollController,
          slivers: [
            // --- HUD: one authoritative reading of right now -------------
            SliverToBoxAdapter(
              child: HudBar(
                today: stats.today,
                goalMinutes: widget.dailyGoalMinutes,
                window: _range,
                longestStreak: insights?.longestStreakDays ?? 0,
                currentStreak: insights?.studyStreakDays ?? 0,
                peakHour: rangeStats.peakHour,
                riskCount: insights?.forgettingRiskLessons ?? 0,
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Row(
                  children: [
                    RangeSelector(
                      range: _range,
                      onChanged: _setRange,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        rangeStats.headline,
                        style: StatsType.micro(context),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // --- Today ----------------------------------------------------
            SliverMainAxisGroup(
              slivers: [
                SliverBandHeader(
                  icon: Icons.wb_sunny_outlined,
                  title: 'امروز',
                  trailing: 'هدف ${faNum(widget.dailyGoalMinutes)} دقیقه',
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: _TodayBand(
                      stats: stats,
                      goalMinutes: widget.dailyGoalMinutes,
                      recommendation: insights?.recommendations.firstOrNull,
                      onLessonSelected: widget.onLessonSelected,
                      onStartToday: widget.onStartToday,
                    ),
                  ),
                ),
              ],
            ),

            // --- Rhythm ---------------------------------------------------
            // The heatmap always shows the last 4 weeks from the 90-day
            // activity feed, independent of the range - a 7-day window cannot
            // fill a 4-week calendar, and scoping it would only blank cells.
            SliverMainAxisGroup(
              slivers: [
                SliverBandHeader(
                  icon: Icons.auto_graph_rounded,
                  title: 'ریتم',
                  trailing: _range.label,
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: _ChartPair(
                      left: _Card(
                        title: 'ساعات مطالعه',
                        subtitle:
                            'هر میله یک ساعت $kMiddleDot میانگین به‌عنوان مرجع',
                        child: HourlyBarsChart(
                          digests: widget.sessionDigests,
                          hoursForPage: rangeStats.hourlyPages,
                        ),
                      ),
                      right: _Card(
                        title: null,
                        subtitle: null,
                        child: ActivityHeatmap(days: widget.dailyActivity),
                      ),
                    ),
                  ),
                ),
              ],
            ),

            // --- Trend ----------------------------------------------------
            SliverMainAxisGroup(
              slivers: [
                SliverBandHeader(
                  icon: Icons.show_chart_rounded,
                  title: 'روند',
                  trailing: _range.label,
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: _Card(
                      title: null,
                      subtitle: null,
                      child: ForecastFanChart(
                        days: _trailing(rangeStats.dailySeries, 7),
                        dailyGoalMinutes: widget.dailyGoalMinutes,
                      ),
                    ),
                  ),
                ),
              ],
            ),

            // --- Allocation ----------------------------------------------
            SliverMainAxisGroup(
              slivers: [
                SliverBandHeader(
                  icon: Icons.pie_chart_outline_rounded,
                  title: 'توزیع',
                  trailing: _range.label,
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: _ChartPair(
                      left: _Card(
                        title: 'سهم هر درس',
                        subtitle: 'از کل زمان این بازه',
                        child: LessonStackedBar(
                          lessons: rangeStats.perLesson,
                        ),
                      ),
                      right: _Card(
                        title: 'جزئیات درس‌ها',
                        subtitle: 'روی هر ردیف بزنید تا روندش باز شود',
                        child: _LessonTable(
                          lessons: rangeStats.perLesson,
                          onOpen: (lesson) => _openDetail(rangeStats, lesson),
                          onTap: widget.onLessonSelected,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),

            // --- Numbers --------------------------------------------------
            SliverMainAxisGroup(
              slivers: [
                SliverBandHeader(
                  icon: Icons.tag_rounded,
                  title: 'اعداد',
                  trailing: _range.label,
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 160),
                    child: _NumbersBand(
                      rangeStats: rangeStats,
                      insights: insights,
                      onOpenLesson: (lesson) => _openDetail(rangeStats, lesson),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// The fan reads a trailing week regardless of the page window: a
  /// 90-day ridge would compress the recent shape into a straight line.
  static List<DailyActivity> _trailing(
    List<DailyActivity> series,
    int days,
  ) {
    if (series.length <= days) return series;
    return series.sublist(series.length - days);
  }
}

/// Title + optional subtitle over a chart, in one card.
class _Card extends StatelessWidget {
  const _Card({required this.child, this.title, this.subtitle});

  final Widget child;
  final String? title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.6),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (title != null) ...[
            Text(title!, style: StatsType.chartTitle(context)),
            if (subtitle != null) ...[
              const SizedBox(height: 2),
              Text(subtitle!, style: StatsType.micro(context)),
            ],
            const SizedBox(height: 12),
          ],
          // No Flexible here: the card lives in a sliver, so the height is
          // unbounded and an Expanded child would throw. Every child that
          // scrolls declares its own height.
          child,
        ],
      ),
    );
  }
}

/// Two charts side by side on a wide window, stacked on a narrow one.
///
/// A fixed height rather than `IntrinsicHeight`: the pair lives in a sliver,
/// and equal-height cards are worth a constant, not a full extra layout pass
/// over every chart in the band.
class _ChartPair extends StatelessWidget {
  const _ChartPair({required this.left, required this.right});

  final Widget left;
  final Widget right;

  /// Fills the card around whichever chart needs the room; the hourly bars
  /// carry a fixed plot height, the heatmap and the table size to the frame.
  static const _height = 320.0;

  @override
  Widget build(BuildContext context) {
    final stacked = MediaQuery.sizeOf(context).width < 900;
    if (stacked) {
      return Column(
        children: [left, const SizedBox(height: 12), right],
      );
    }
    return SizedBox(
      height: _height,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: left),
          const SizedBox(width: 12),
          Expanded(child: right),
        ],
      ),
    );
  }
}

/// Today: the goal, the running total, and the one thing to do next.
class _TodayBand extends StatelessWidget {
  const _TodayBand({
    required this.stats,
    required this.goalMinutes,
    required this.recommendation,
    this.onLessonSelected,
    this.onStartToday,
  });

  final OverallStats stats;
  final int goalMinutes;
  final LessonRecommendation? recommendation;
  final ValueChanged<int>? onLessonSelected;
  final VoidCallback? onStartToday;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final target = goalMinutes * 60;
    final studied = stats.today.totalSeconds;
    final remaining = (target - studied).clamp(0, target);
    final complete = target > 0 && studied >= target;

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: const LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [Color(0xFF0B3F3A), Color(0xFF146D65), Color(0xFF234F5B)],
        ),
        boxShadow: [
          BoxShadow(
            color: colors.primary.withValues(alpha: 0.18),
            blurRadius: 16,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          const Positioned.fill(child: _DotGrid()),
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'تمرکز امروز',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: Colors.white.withValues(alpha: 0.72),
                            ),
                          ),
                          const SizedBox(height: 4),
                          _TimeRow(seconds: studied),
                          Text(
                            complete
                                ? 'هدف امروز کامل شد'
                                : '${faNum(remaining ~/ 60)} دقیقه تا هدف باقی مانده',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: Colors.white.withValues(alpha: 0.78),
                            ),
                          ),
                        ],
                      ),
                    ),
                    _GoalRing(
                      progress: target <= 0
                          ? 0.0
                          : (studied / target).clamp(0.0, 1.0),
                      complete: complete,
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                _GoalBar(
                  totalSeconds: studied,
                  reviewSeconds: stats.today.reviewSeconds,
                  targetSeconds: target,
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _Chip(
                      dot: const Color(0xFFA0F1D7),
                      label:
                          'مطالعه ${faNum(stats.today.studySeconds ~/ 60)} دقیقه',
                    ),
                    _Chip(
                      dot: const Color(0xFFFFD477),
                      label:
                          'مرور ${faNum(stats.today.reviewSeconds ~/ 60)} دقیقه',
                    ),
                    _Chip(
                      icon: Icons.fact_check_outlined,
                      label: '${faNum(stats.today.reviewCount)} مرور',
                    ),
                  ],
                ),
                if (studied == 0 && onStartToday != null) ...[
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: onStartToday,
                    icon: const Icon(Icons.play_arrow_rounded, size: 19),
                    label: const Text('شروع اولین مرور امروز'),
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFA0F1D7),
                      foregroundColor: const Color(0xFF0B3F3A),
                    ),
                  ),
                ],
                // The recommendation lives here rather than in its own card:
                // "what should I do" and "how am I doing" are one question.
                if (recommendation != null) ...[
                  const SizedBox(height: 16),
                  _Recommendation(
                    recommendation: recommendation!,
                    onTap: onLessonSelected == null
                        ? null
                        : () => onLessonSelected!(recommendation!.lessonId),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Animated hero time: minutes counted up on first paint, reused by the
/// today band (the HUD keeps its own compact `۰ از ۴۸۰ دقیقه` line).
class _TimeRow extends StatelessWidget {
  const _TimeRow({required this.seconds});

  final int seconds;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        CountUpText(
          value: seconds ~/ 60,
          format: (shown) => faNum(shown.round()),
          style: theme.textTheme.displaySmall?.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.w800,
                fontSize: 40,
              ) ??
              const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w800,
                fontSize: 40,
              ),
        ),
        const SizedBox(width: 6),
        Text(
          'دقیقه',
          style: theme.textTheme.titleMedium?.copyWith(
            color: Colors.white.withValues(alpha: 0.78),
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}

class _DotGrid extends StatelessWidget {
  const _DotGrid();
  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(painter: _DotGridPainter()),
    );
  }
}

class _DotGridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final dot = Paint()..color = const Color(0x1AFFFFFF);
    const step = 22.0;
    for (var y = step / 2; y < size.height; y += step) {
      for (var x = step / 2; x < size.width; x += step) {
        canvas.drawCircle(Offset(x, y), 1.1, dot);
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _GoalRing extends StatelessWidget {
  const _GoalRing({required this.progress, required this.complete});

  final double progress;
  final bool complete;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 92,
      height: 92,
      child: Stack(
        alignment: Alignment.center,
        children: [
          RepaintBoundary(
            child: CustomPaint(
              size: const Size(92, 92),
              painter: _GoalRingPainter(progress: progress),
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                complete ? '✓' : faPercent((progress * 100).round()),
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                    ),
              ),
              Text(
                'از هدف',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: Colors.white.withValues(alpha: 0.7),
                    ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _GoalRingPainter extends CustomPainter {
  _GoalRingPainter({required this.progress});

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    const radius = 40.0;
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = const Color(0x33FFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 7,
    );
    if (progress <= 0) return;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -1.5708,
      3.14159 * 2 * progress.clamp(0.0, 1.0),
      false,
      Paint()
        ..color = const Color(0xFFA0F1D7)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 7
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _GoalRingPainter oldDelegate) =>
      oldDelegate.progress != progress;
}

class _GoalBar extends StatelessWidget {
  const _GoalBar({
    required this.totalSeconds,
    required this.reviewSeconds,
    required this.targetSeconds,
  });

  final int totalSeconds;
  final int reviewSeconds;
  final int targetSeconds;

  @override
  Widget build(BuildContext context) {
    const study = Color(0xFFA0F1D7);
    const review = Color(0xFFFFD477);
    return LayoutBuilder(
      builder: (context, constraints) {
        final progress = targetSeconds <= 0
            ? 0.0
            : (totalSeconds / targetSeconds).clamp(0.0, 1.0);
        final width = constraints.maxWidth * progress;
        // The two segments split the filled part, so the bar always ends at
        // the same place the header's percentage describes.
        final reviewShare = totalSeconds <= 0
            ? 0.0
            : (reviewSeconds / totalSeconds).clamp(0.0, 1.0);
        return ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: Container(
            height: 9,
            color: Colors.white.withValues(alpha: 0.16),
            alignment: Alignment.centerRight,
            child: SizedBox(
              width: width,
              child: Row(
                children: [
                  Expanded(
                    flex: ((1 - reviewShare) * 1000).round().clamp(0, 1000),
                    child: const ColoredBox(color: study),
                  ),
                  Expanded(
                    flex: (reviewShare * 1000).round().clamp(0, 1000),
                    child: const ColoredBox(color: review),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({this.dot, this.icon, required this.label});

  final Color? dot;
  final IconData? icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dot != null)
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
            )
          else if (icon != null)
            Icon(icon, size: 14, color: const Color(0xFFA0F1D7)),
          const SizedBox(width: 6),
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: Colors.white.withValues(alpha: 0.9),
                  fontWeight: FontWeight.w700,
                ),
          ),
        ],
      ),
    );
  }
}

class _Recommendation extends StatelessWidget {
  const _Recommendation({required this.recommendation, this.onTap});

  final LessonRecommendation recommendation;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final critical = recommendation.urgency == RetentionUrgency.critical;
    final accent = critical ? const Color(0xFFFF8A8A) : const Color(0xFFA0F1D7);
    return Material(
      color: Colors.white.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Icon(
                critical
                    ? Icons.warning_amber_rounded
                    : Icons.auto_awesome_outlined,
                color: accent,
                size: 20,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  recommendation.message,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Colors.white.withValues(alpha: 0.92),
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ),
              if (onTap != null) ...[
                const SizedBox(width: 6),
                const Icon(
                  Icons.chevron_left_rounded,
                  color: Colors.white70,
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

/// A compact lesson table with a total row: درس، مرورها، زمان، سهم، آخرین
/// مرور. A row tap opens that lesson's own story; the chevron-free row is
/// deliberate - the detail sheet that follows is the payoff.
class _LessonTable extends StatelessWidget {
  const _LessonTable({required this.lessons, this.onOpen, this.onTap});

  final List<LessonRangeStats> lessons;

  /// Opens the detail sheet for one lesson.
  final ValueChanged<LessonRangeStats>? onOpen;

  /// Jumps to the lesson in the review tab. Null in contexts without
  /// navigation (widget tests).
  final ValueChanged<int>? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final total =
        lessons.fold<int>(0, (sum, lesson) => sum + lesson.totalSeconds);
    final totalReviews =
        lessons.fold<int>(0, (sum, lesson) => sum + lesson.reviewCount);
    // The body scrolls inside a fixed box: the card sits in a sliver, where
    // an Expanded list would be asked to fill an unbounded height.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(
            children: [
              Expanded(
                flex: 3,
                child: Text('درس', style: StatsType.micro(context)),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  'مرورها',
                  style: StatsType.micro(context),
                  textAlign: TextAlign.center,
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  'زمان',
                  style: StatsType.micro(context),
                  textAlign: TextAlign.center,
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  'سهم',
                  style: StatsType.micro(context),
                  textAlign: TextAlign.center,
                ),
              ),
              Expanded(
                flex: 3,
                child: Text(
                  'آخرین مرور',
                  style: StatsType.micro(context),
                  textAlign: TextAlign.end,
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          height: lessons.length > 4 ? 214 : 42.0 * lessons.length + 8,
          child: ListView.separated(
            padding: EdgeInsets.zero,
            itemCount: lessons.length,
            separatorBuilder: (_, __) => Divider(
              height: 1,
              color: colors.outlineVariant.withValues(alpha: 0.5),
            ),
            itemBuilder: (context, index) {
              final lesson = lessons[index];
              return _TableRow(
                lesson: lesson,
                share: total <= 0 ? 0 : lesson.totalSeconds / total,
                onOpen: onOpen == null ? null : () => onOpen!(lesson),
              );
            },
          ),
        ),
        Divider(height: 1, color: colors.outlineVariant),
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Row(
            children: [
              Expanded(
                flex: 3,
                child: Text('مجموع', style: StatsType.label(context)),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  faNum(totalReviews),
                  style: StatsType.label(context),
                  textAlign: TextAlign.center,
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  faDuration(total),
                  style: StatsType.label(context),
                  textAlign: TextAlign.center,
                ),
              ),
              const Expanded(flex: 2, child: SizedBox()),
              const Expanded(flex: 3, child: SizedBox()),
            ],
          ),
        ),
      ],
    );
  }
}

class _TableRow extends StatelessWidget {
  const _TableRow({required this.lesson, required this.share, this.onOpen});

  final LessonRangeStats lesson;

  /// 0..1 share of the window total, for the سهم column.
  final double share;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = lessonColor(lesson.lessonId);
    return InkWell(
      onTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            // The lesson's own colour, matching the sidebar avatar and the
            // stacked bar segment - one identity across the app.
            Container(
              width: 6,
              height: 22,
              decoration: BoxDecoration(
                color: accent,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            const SizedBox(width: 9),
            Expanded(
              flex: 3,
              child: Text(
                lesson.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium,
              ),
            ),
            Expanded(
              flex: 2,
              child: Text(
                faNum(lesson.reviewCount),
                style: theme.textTheme.bodySmall,
                textAlign: TextAlign.center,
              ),
            ),
            Expanded(
              flex: 2,
              child: Text(
                faDuration(lesson.totalSeconds),
                style: theme.textTheme.bodySmall,
                textAlign: TextAlign.center,
              ),
            ),
            Expanded(
              flex: 2,
              child: Text(
                faPercent((share * 100).round()),
                style: theme.textTheme.bodySmall,
                textAlign: TextAlign.center,
              ),
            ),
            Expanded(
              flex: 3,
              child: Text(
                lesson.lastReviewed == null
                    ? '—'
                    : faDatePlain(lesson.lastReviewed!),
                style: theme.textTheme.bodySmall,
                textAlign: TextAlign.end,
              ),
            ),
            if (onOpen != null)
              Icon(
                Icons.chevron_left_rounded,
                size: 16,
                color: theme.colorScheme.onSurfaceVariant,
              ),
          ],
        ),
      ),
    );
  }
}

/// The numbers band: one lead tile, two period cards, four compact totals
/// and four insight tiles. Bento rather than a uniform grid, so a 1000px
/// window gives four ~250px tiles instead of two 500px ones.
class _NumbersBand extends StatelessWidget {
  const _NumbersBand({
    required this.rangeStats,
    required this.insights,
    this.onOpenLesson,
  });

  final RangeStats rangeStats;
  final AnalyticsInsights? insights;

  /// Opens a lesson's own story from the busiest-lesson tile.
  final ValueChanged<LessonRangeStats>? onOpenLesson;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dailyMinutes = [
      for (final day in rangeStats.dailySeries) day.totalSeconds / 60.0,
    ];
    final top =
        rangeStats.perLesson.isEmpty ? null : rangeStats.perLesson.first;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BentoGrid(
          children: [
            BentoTile(
              span: 2,
              child: StatTile(
                role: StatRole.total,
                label: 'کل زمان مطالعه',
                value: faDuration(rangeStats.totalSeconds),
                caption: '${rangeStats.activeDays} روز فعال $kMiddleDot '
                    '${faNum(rangeStats.totalReviews)} مرور',
                spark: dailyMinutes,
                lead: true,
              ),
            ),
            BentoTile(child: PeriodCard(period: rangeStats.thisWeek)),
            BentoTile(child: PeriodCard(period: rangeStats.thisMonth)),
            BentoTile(
              child: StatTile(
                role: StatRole.reviews,
                label: 'تعداد مرورها',
                value: faNum(rangeStats.totalReviews),
                numericValue: rangeStats.totalReviews,
                caption:
                    'میانگین ${faDuration(rangeStats.averageSessionSeconds)}',
              ),
            ),
            BentoTile(
              child: StatTile(
                role: StatRole.lesson,
                label: 'پرمراجعه‌ترین درس',
                value: top?.name ?? '—',
                caption: top == null ? null : faDuration(top.totalSeconds),
                // The busiest lesson opens its own story; the review jump
                // stays on the row itself, so neither gesture is hidden.
                onTap: top == null || onOpenLesson == null
                    ? null
                    : () => onOpenLesson!(top),
              ),
            ),
            if (insights != null) ...[
              BentoTile(
                child: InsightTile(
                  role: StatRole.rhythm,
                  label: 'رکورد ۹۰ روز اخیر',
                  value: '${faNum(insights!.longestStreakDays)} روز',
                  caption:
                      insights!.studyStreakDays < insights!.longestStreakDays
                          ? 'اکنون ${faNum(insights!.studyStreakDays)} روز'
                          : null,
                  fraction: insights!.longestStreakDays == 0
                      ? 0
                      : (insights!.studyStreakDays /
                              insights!.longestStreakDays)
                          .clamp(0.0, 1.0),
                ),
              ),
              BentoTile(
                child: InsightTile(
                  role: StatRole.goal,
                  label: 'تداوم ۹۰روزه',
                  value: faPercent(insights!.consistencyScore),
                  fraction: insights!.consistencyScore / 100,
                ),
              ),
              BentoTile(
                child: InsightTile(
                  role: StatRole.time,
                  label: 'بهترین ساعت مرور',
                  value: rangeStats.peakHour == null
                      ? '—'
                      : ltr(
                          '${toPersianDigits(rangeStats.peakHour!.toString().padLeft(2, '0'))}:۰۰',
                        ),
                ),
              ),
              BentoTile(
                child: InsightTile(
                  role: StatRole.risk,
                  label: 'درس‌های در خطر',
                  value: insights!.forgettingRiskLessons == 0
                      ? 'همه امن'
                      : '${faNum(insights!.forgettingRiskLessons)} درس',
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        Text(
          'اعداد بدون برچسب زمانی ثابت، تابع بازهٔ انتخابی‌اند.',
          style: theme.textTheme.labelSmall?.copyWith(
            color: colors.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
