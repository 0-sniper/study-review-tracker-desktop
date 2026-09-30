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
import '../lesson_radar_chart.dart';
import 'bento_grid.dart';
import 'band_header.dart';
import 'hud_bar.dart';
import 'insight_tile.dart';
import 'lesson_detail_sheet.dart';
import 'period_card.dart';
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
            // --- Control bar: window selector + "right now", both sticky ---
            // One pinned row instead of three stacked strips. It is a pinned
            // sliver rather than plain chrome so the control that re-scopes
            // the whole page never scrolls out of reach.
            SliverPersistentHeader(
              pinned: true,
              delegate: _HudDelegate(
                height: HudBar.height,
                child: HudBar(
                  today: stats.today,
                  goalMinutes: widget.dailyGoalMinutes,
                  range: _range,
                  onRangeChanged: _setRange,
                  longestStreak: insights?.longestStreakDays ?? 0,
                  currentStreak: insights?.studyStreakDays ?? 0,
                  riskCount: insights?.forgettingRiskLessons ?? 0,
                ),
              ),
            ),

            // --- Numbers --------------------------------------------------
            // First band: the headline figures are what the page is opened
            // for. They used to sit third, below two charts.
            SliverMainAxisGroup(
              slivers: [
                SliverBandHeader(
                  icon: Icons.tag_rounded,
                  title: 'اعداد',
                  trailing: rangeStats.headline,
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
                    child: _NumbersBand(
                      rangeStats: rangeStats,
                      insights: insights,
                      onOpenLesson: (lesson) => _openDetail(rangeStats, lesson),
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
                const SliverBandHeader(
                  icon: Icons.auto_graph_rounded,
                  title: 'ریتم',
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
                    child: _ChartPair(
                      left: _Card(
                        child: HourlyBarsChart(
                          digests: widget.sessionDigests,
                          hoursForPage: rangeStats.hourlyPages,
                        ),
                      ),
                      right: _Card(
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
                const SliverBandHeader(
                  icon: Icons.show_chart_rounded,
                  title: 'روند',
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
                    child: _Card(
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
            // Last: it is the drill-down, and nothing after it should push it
            // off the first screen of the page.
            SliverMainAxisGroup(
              slivers: [
                const SliverBandHeader(
                  icon: Icons.pie_chart_outline_rounded,
                  title: 'توزیع',
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 16, 24, 160),
                    child: _ChartPair(
                      left: _Card(
                        child: LessonRadarChart(
                          lessons: _radarLessons(rangeStats),
                        ),
                      ),
                      right: _Card(
                        child: _LessonTable(
                          lessons: rangeStats.perLesson,
                          onOpen: (lesson) => _openDetail(rangeStats, lesson),
                        ),
                      ),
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

  /// The radar needs [LessonStats]; [RangeStats] carries the windowed
  /// numbers, so they are adapted here rather than duplicated in the model.
  static List<LessonStats> _radarLessons(RangeStats stats) => [
        for (final lesson in stats.perLesson)
          LessonStats(
            lessonId: lesson.lessonId,
            name: lesson.name,
            reviewCount: lesson.reviewCount,
            totalSeconds: lesson.totalSeconds,
            averageSeconds: lesson.averageSeconds.toDouble(),
            lastReviewed: lesson.lastReviewed?.toIso8601String(),
          ),
      ];
}

/// A fixed-extent pinned sliver for the control bar.
///
/// [SliverPersistentHeader] with equal min and max extents: the bar has one
/// height and does not stretch or shrink while pinned.
class _HudDelegate extends SliverPersistentHeaderDelegate {
  _HudDelegate({required this.height, required this.child});

  final double height;
  final Widget child;

  @override
  double get minExtent => height;

  @override
  double get maxExtent => height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) =>
      child;

  @override
  bool shouldRebuild(covariant _HudDelegate oldDelegate) =>
      oldDelegate.height != height || oldDelegate.child != child;
}

/// A chart in one card. The chart owns its own title - every chart here
/// already prints one, and a second header above it is what made the cards
/// read as "title, then title".
class _Card extends StatelessWidget {
  const _Card({required this.child});

  final Widget child;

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
      // No Flexible or Expanded here: the card lives in a sliver, so the
      // height is unbounded and a flex child would throw. Every child that
      // scrolls declares its own height.
      child: child,
    );
  }
}

/// Two charts side by side on a wide window, stacked on a narrow one.
///
/// Each card takes its own height. The old fixed 320 clipped the hourly bars
/// (whose header, chips and axis need more) and left the heatmap staring at
/// 100px of dead space; `IntrinsicHeight` would force both to the taller one
/// and put the same dead space back in the shorter card. Natural heights are
/// the only option that neither crops a chart nor pads it.
class _ChartPair extends StatelessWidget {
  const _ChartPair({required this.left, required this.right});

  final Widget left;
  final Widget right;

  /// Below this the two charts stop fitting side by side and reading as a pair.
  /// 880 is roughly 700px of content after the 300px sidebar - below that a
  /// chart is narrower than a chart should be and the pair stacks.
  static const _sideBySide = 880;

  @override
  Widget build(BuildContext context) {
    // Measured on the card's own width, not the window's: the page sits beside
    // a 300px sidebar, so a 1400px window only has 1100px of content and
    // deciding from the window kept the charts side by side when they should
    // have stacked.
    return LayoutBuilder(
      builder: (context, constraints) {
        final sideBySide = constraints.maxWidth >= _sideBySide;
        if (!sideBySide) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [left, const SizedBox(height: 16), right],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: left),
            const SizedBox(width: 16),
            Expanded(child: right),
          ],
        );
      },
    );
  }
}

/// A compact lesson table: درس، مرورها، زمان، سهم، آخرین مرور, plus a total
/// row. A row tap opens that lesson's own story.
class _LessonTable extends StatelessWidget {
  const _LessonTable({required this.lessons, this.onOpen});

  final List<LessonRangeStats> lessons;

  /// Opens the detail sheet for one lesson.
  final ValueChanged<LessonRangeStats>? onOpen;

  /// One row's height, so the list is exactly as tall as the rows it holds
  /// until the table outgrows the card and starts scrolling.
  static const _rowHeight = 42.0;

  /// Past this many rows the table scrolls inside its own box rather than
  /// stretching the card down the whole page.
  static const _maxVisibleRows = 6;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final total =
        lessons.fold<int>(0, (sum, lesson) => sum + lesson.totalSeconds);
    final totalReviews =
        lessons.fold<int>(0, (sum, lesson) => sum + lesson.reviewCount);
    final visible = lessons.length.clamp(0, _maxVisibleRows);
    // The body scrolls inside a fixed box: the card sits in a sliver, where
    // an Expanded list would be asked to fill an unbounded height.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('جزئیات درس‌ها', style: StatsType.chartTitle(context)),
        const SizedBox(height: 2),
        Text(
          'روی هر ردیف بزنید تا روندش باز شود',
          style: StatsType.micro(context),
        ),
        const SizedBox(height: 12),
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
          height: _rowHeight * visible + 4,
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

  /// A coefficient of variation over fewer days than this is a sample, not a
  /// habit. Below it the tile says «داده کافی نیست» instead of scoring.
  static const int _minDaysForConsistency = 7;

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
                  // The streak record and the risk count live in the sticky
                  // control bar now. They used to appear here *and* there,
                  // which is two homes for one fact and two chances for them
                  // to disagree.
                  role: StatRole.rhythm,
                  label: 'تداوم ۹۰روزه',
                  // A consistency score built from a coefficient of variation
                  // over *every* day in the window reads 0% whenever there is
                  // more than one idle day - which is the normal case, and it
                  // sat next to "۲۷ روز فعال" like a contradiction. Fewer than
                  // 7 days of history is not a consistency, it is a sample:
                  // say so rather than scoring it.
                  value: insights!.observedDays < _minDaysForConsistency
                      ? 'داده کافی نیست'
                      : faPercent(insights!.consistencyScore),
                  fraction: insights!.observedDays < _minDaysForConsistency
                      ? null
                      : insights!.consistencyScore / 100,
                ),
              ),
              BentoTile(
                child: InsightTile(
                  role: StatRole.time,
                  label: 'میانگین هر مرور',
                  value: rangeStats.averageSessionSeconds <= 0
                      ? '—'
                      : '${faNum((rangeStats.averageSessionSeconds / 60).round())} دقیقه',
                ),
              ),
              BentoTile(
                child: InsightTile(
                  role: StatRole.reviews,
                  label: 'میانگین روز فعال',
                  value: rangeStats.activeDays == 0
                      ? '—'
                      : '${faNum((rangeStats.averageDailySeconds / 60).round())} دقیقه',
                  caption: '${faNum(rangeStats.activeDays)} روز فعال',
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
