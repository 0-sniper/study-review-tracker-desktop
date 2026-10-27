import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/formatting/fa_format.dart';
import '../../core/formatting/jalali.dart';
import '../../services/fsrs_optimizer.dart';
import '../../models/lesson.dart';
import '../../models/range_stats.dart';
import '../../models/review_session.dart';
import '../../models/session_digest.dart';
import '../../models/statistics.dart';
import '../../services/analytics_service.dart';
import '../../services/anomaly_detector.dart';
import '../../services/completion_predictor.dart';
import '../../services/insight_generator.dart';
import '../../services/smart_recommender.dart';
import '../../services/stats_range_service.dart';
import '../../theme/app_theme.dart';
import '../activity_heatmap.dart';
import '../common/stat_sparkline.dart';
import '../forecast_fan_chart.dart';
import '../hourly_bars_chart.dart';
import '../lesson_radar_chart.dart';
import 'ai_pattern_panels.dart';
import 'backtest_card.dart';
import 'hud_bar.dart';
import 'lesson_detail_sheet.dart';
import 'monthly_bars_chart.dart';
import 'range_selector.dart';
import 'stat_tile.dart';
import 'stats_type.dart';
import 'weekly_bars_chart.dart';
import 'weekly_report_card.dart';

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
    this.calibration,
    this.flaggedSessions = const [],
    this.reviewIntervalRounds = 0,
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

  /// The latest calibration outcome, whose held-out window (the most recent
  /// graded reviews, never trained on) the card prints as the evidence for
  /// the fit. Null hides the card entirely (most tests do that); a rejected
  /// fit shows the card's not-enough-data state instead of nothing.
  final FsrsCalibration? calibration;

  /// The graded (flagged) sessions the insights pass already consumed, kept
  /// so the lesson detail sheet can answer "how long does this lesson's next
  /// round usually take" from the completion predictor without another
  /// database query - the per-lesson question is answered by calling the
  /// service, the same way the page reaches the FSRS APIs.
  final List<ReviewSession> flaggedSessions;

  /// How many review rounds the user configured (`reviewIntervalsDays`
  /// length). The detail sheet predicts the lesson's completion date against
  /// this target, because the chain itself never ends - the *plan* does.
  final int reviewIntervalRounds;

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

  /// Opens one lesson's own story, scoped to the active window - including
  /// what the pooled round chains say about its next step.
  void _openDetail(RangeStats stats, LessonRangeStats lesson) {
    LessonDetailSheet.show(
      context,
      lesson: lesson,
      dailyMinutes: stats.dailyMinutesFor(lesson.lessonId),
      peakHour: stats.lessonPeakHour[lesson.lessonId],
      currentRound: _currentRoundOf(lesson.lessonId),
      roundTimeline: _timelineFor(lesson.lessonId),
      roundTimelines: _timelinesOf(),
      targetRounds: widget.reviewIntervalRounds,
      now: widget.now,
    );
  }

  // The completion predictor's answer per lesson, memoized between builds:
  // Kaplan-Meier is cheap but not free to redo on every repaint. Keyed on the
  // list the view model produced - a fresh refresh produces a fresh list, so
  // the cache cannot survive stale data.
  Map<int, RoundTimeline>? _timelines;
  List<ReviewSession>? _timelinesSource;

  Map<int, RoundTimeline> _timelinesOf() {
    final source = widget.flaggedSessions;
    if (_timelinesSource == null || !identical(_timelinesSource, source)) {
      _timelinesSource = source;
      _timelines = source.isEmpty
          ? const <int, RoundTimeline>{}
          : const CompletionPredictor().timelines(
              flaggedSessions: source,
              now: widget.now ?? DateTime.now(),
            );
    }
    return _timelines!;
  }

  /// The latest round this lesson has actually recorded - its position in
  /// the chain. Null when the lesson has no round-carrying review at all;
  /// a plain study lesson has no place in this question.
  int? _currentRoundOf(int lessonId) {
    var round = 0;
    for (final session in widget.flaggedSessions) {
      final explicit = session.reviewRound;
      if (session.lessonId == lessonId &&
          explicit != null &&
          explicit > round) {
        round = explicit;
      }
    }
    return round > 0 ? round : null;
  }

  /// The pooled median story for the step this lesson faces next (round r
  /// to r+1), or null when the pool cannot answer - a missing step already
  /// means "not enough evidence" in the predictor itself.
  RoundTimeline? _timelineFor(int lessonId) {
    final current = _currentRoundOf(lessonId);
    if (current == null) return null;
    return _timelinesOf()[current];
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

    final radarLessons = _radarLessons(rangeStats);

    // The anomaly pass reads the whole history, so the panel is scoped to the
    // page's own window here - the same window every other card obeys.
    final windowAnomalies = insights == null
        ? const <StudyAnomaly>[]
        : filterAnomaliesInRange(
            anomalies: insights.studyAnomalies,
            range: _range,
            now: widget.now ?? DateTime.now(),
          );

    // The week's own three sentences, composed from the same insights pass
    // everything else on this page reads - so the report can never tell a
    // different story than the cards around it. Null report or an empty
    // week simply contributes no sliver, never an empty frame.
    final weeklyReport = insights == null
        ? null
        : const InsightGenerator().generate(
            insights: insights,
            stats: stats,
            dailyGoalMinutes: widget.dailyGoalMinutes,
            now: widget.now ?? DateTime.now(),
            // The calendar week's own previous half, from the same window the
            // numbers band totals.
            weekComparison: rangeStats.thisWeek,
            // The pattern card above already prints these sentences beside
            // their dates and advice; the report must not reprint one as its
            // enemy.
            shownAnomalyMessages: {
              for (final anomaly in windowAnomalies) anomaly.message,
            },
          );

    // The radar's time, and so the height it shares with the table: with no
    // lesson time there is nothing to draw and each card keeps its own.
    final radarSeconds = rangeStats.perLesson.fold<int>(
      0,
      (sum, lesson) => sum + lesson.totalSeconds,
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
                height: HudBar.heightFor(context),
                child: HudBar(
                  today: stats.today,
                  goalMinutes: widget.dailyGoalMinutes,
                  range: _range,
                  onRangeChanged: _setRange,
                  longestStreak: insights?.longestStreakDays ?? 0,
                  currentStreak: insights?.studyStreakDays ?? 0,
                  riskCount: insights?.forgettingRiskLessons ?? 0,
                  burnout: insights?.burnoutRisk,
                ),
              ),
            ),

            // --- Advice ---------------------------------------------------
            // The smart engine's top pick answers "what now"; the analytics
            // recommendations answer "why", with the numbers attached (days
            // since the last review, this week's share of attention). Both
            // were computed on every refresh; only the first had a surface.
            if (insights != null &&
                (insights.smartRecommendations.isNotEmpty ||
                    insights.recommendations.isNotEmpty))
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
                  child: _Card(
                    child: _Advice(
                      top: insights.smartRecommendations.isEmpty
                          ? null
                          : insights.smartRecommendations.first,
                      recommendations: insights.recommendations,
                    ),
                  ),
                ),
              ),

            // --- Backtest -----------------------------------------------
            // The calibration's own held-out evidence for "your fit helps":
            // default vs fitted penalties on the recent reviews the search
            // never trained on. Null hides the card; a rejected fit shows
            // the card's not-enough-data state instead of nothing.
            if (widget.calibration != null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
                  child: BacktestCard(calibration: widget.calibration),
                ),
              ),

            // --- Pattern ---------------------------------------------------
            // The measurement the insights pass extracts from the same daily
            // feed the charts below draw: the archetype the chosen history
            // falls into, and the days that genuinely broke the reader's own
            // baseline. A missing half hides rather than showing an empty
            // frame; the whole card hides when both are empty.
            if (insights != null &&
                (insights.studyArchetype != null || windowAnomalies.isNotEmpty))
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
                  child: _Card(
                    child: StudyPatternSection(
                      archetype: insights.studyArchetype,
                      anomalies: windowAnomalies,
                    ),
                  ),
                ),
              ),

            // --- Weekly report ---------------------------------------------
            // The report's home: under the pattern card, one collapsible
            // card, the week's total from the same source the numbers band
            // prints.
            if (weeklyReport != null && !weeklyReport.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
                  child: _Card(
                    child: WeeklyReportCard(report: weeklyReport),
                  ),
                ),
              ),

            // --- Rhythm ---------------------------------------------------
            // The heatmap always shows the last 4 weeks from the 90-day
            // activity feed, independent of the range - a 7-day window cannot
            // fill a 4-week calendar, and scoping it would only blank cells.
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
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

            // --- Trend ----------------------------------------------------
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
                child: _Card(
                  child: ForecastFanChart(
                    days: _trailing(rangeStats.dailySeries, 7),
                    dailyGoalMinutes: widget.dailyGoalMinutes,
                  ),
                ),
              ),
            ),

            // --- Allocation ----------------------------------------------
            // Week and month day-charts, then the window total (which now
            // carries the range pills), then the radar and table that answer
            // "which lessons". Each card takes its own height so a 31-row month
            // never leaves dead space beside it.
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
                child: _Card(
                  child: WeeklyBarsChart(
                    dailyMinutes: rangeStats.thisWeek.dailyMinutes,
                    comparison: rangeStats.thisWeek,
                  ),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
                child: _Card(
                  child: MonthlyBarsChart(
                    dailyMinutes: rangeStats.thisMonth.dailyMinutes,
                    comparison: rangeStats.thisMonth,
                  ),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
                child: _NumbersBand(
                  rangeStats: rangeStats,
                  range: _range,
                  onRangeChanged: _setRange,
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 20, 24, 160),
                child: _ChartPair(
                  // Both sides' content, stated to the pixel, under the
                  // pair's own width and text scale, plus the card's chrome -
                  // so the table can fill the same box instead of stopping
                  // ~200px short, and neither side clips at large text.
                  fixedHeightOf: radarSeconds <= 0
                      ? null
                      : (pairWidth) {
                          final contentWidth = math.max(
                            0.0,
                            _Card.contentWidthOf(
                              (pairWidth - _ChartPair._gap) / 2,
                            ),
                          );
                          return _Card.verticalPadding +
                              math.max(
                                LessonRadarChart.contentHeightOf(
                                  context,
                                  maxWidth: contentWidth,
                                  // The real total, so the header's width
                                  // budget is the one the card will use.
                                  lessons: radarLessons,
                                ),
                                _LessonTable.contentHeightOf(
                                  context,
                                  lessons: rangeStats.perLesson,
                                  // The card below opens each row's detail
                                  // sheet, so the chevron takes its width.
                                  interactive: true,
                                  maxWidth: contentWidth,
                                ),
                              );
                        },
                  left: _Card(
                    key: const Key('stats-radar-card'),
                    child: LessonRadarChart(lessons: radarLessons),
                  ),
                  right: _Card(
                    key: const Key('stats-lessons-card'),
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
  const _Card({super.key, required this.child});

  /// The card's own vertical chrome, shared with the height a paired card is
  /// given: two places measuring the same padding is how they drift apart.
  /// The hairline border sits inside the box as well, so it counts here too -
  /// leaving it out handed each card 2px less than its content was measured
  /// for.
  static const double _padTop = 12;
  static const double _padBottom = 14;
  static const double _padSide = 14;
  static const double _borderWidth = 1;
  static const double verticalPadding = _padTop + _padBottom + 2 * _borderWidth;

  /// The width this card's child really gets: the padding and the hairline
  /// border are both inside the card's box, so a measurement that subtracts
  /// only [_padSide] wraps words 2px later than the layout does.
  static double contentWidthOf(double cardWidth) =>
      cardWidth - 2 * (_padSide + _borderWidth);

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        // A hairline, not a rule: every card on the page wears this same
        // border, so it reads as one surface treatment rather than seven
        // competing frames.
        border: Border.all(
          width: _borderWidth,
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.45),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      padding:
          const EdgeInsets.fromLTRB(_padSide, _padTop, _padSide, _padBottom),
      // No Flexible or Expanded here: the card lives in a sliver, so the
      // height is unbounded and a flex child would throw. Every child that
      // scrolls declares its own height.
      child: child,
    );
  }
}

/// The advice the analytics pass computes, finally shown: the smart engine's
/// top pick ("what now") with the reason behind it, and the rest of the
/// lesson recommendations under it ("which lessons need attention, and why").
///
/// The two engines overlap by design - the smart recommender ranks the
/// analytics recommendations among its own signals - so each lesson is shown
/// once: the top pick's lesson carries the analytics sentence when one exists
/// (it is the quantified one: how many days since the last review, what share
/// of this week's attention the lesson got), and the remaining analytics
/// recommendations follow underneath. Nothing computed is dropped, and
/// nothing is said twice.
class _Advice extends StatelessWidget {
  const _Advice({this.top, required this.recommendations});

  /// The highest-ranked smart recommendation, or null when its engine has
  /// nothing to say (an empty history, for instance).
  final SmartRecommendation? top;

  /// Every lesson recommendation the analytics pass produced, ranked most
  /// urgent first and already capped by the service.
  final List<LessonRecommendation> recommendations;

  /// The analytics sentence about [lessonId], when the pass wrote one. In
  /// that case it is the head's reason: it carries the same "needs attention"
  /// verdict as the smart explanation, with the measurements that produced it.
  String? _messageFor(int? lessonId) {
    if (lessonId == null) return null;
    for (final recommendation in recommendations) {
      if (recommendation.lessonId == lessonId) return recommendation.message;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final head = top;
    final headLessonId = head?.lesson.lessonId;
    final headReason = _messageFor(headLessonId) ?? head?.explanation;
    final rest = [
      for (final recommendation in recommendations)
        if (recommendation.lessonId != headLessonId) recommendation,
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: ChartColors.interactive.withValues(alpha: 0.20),
              ),
              child: Icon(
                head == null
                    ? Icons.list_alt_outlined
                    : Icons.auto_awesome_outlined,
                size: 15,
                color: ChartColors.interactive,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    head == null ? 'پیشنهادهای مرور' : 'بعدی بخوان',
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  if (head != null) ...[
                    Text(
                      head.lesson.name,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      headReason ?? '',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
        if (rest.isNotEmpty) ...[
          const SizedBox(height: 10),
          Divider(
            height: 1,
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < rest.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            _AdviceRow(recommendation: rest[i]),
          ],
        ],
      ],
    );
  }
}

/// One analytics recommendation. The service already wrote the whole
/// sentence - lesson name, urgency and reason included - so the row adds
/// only the colour that tells a forgetting risk from a balance nudge.
class _AdviceRow extends StatelessWidget {
  const _AdviceRow({required this.recommendation});

  final LessonRecommendation recommendation;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final critical = recommendation.urgency == RetentionUrgency.critical;
    final accent = critical ? ChartColors.negative : ChartColors.amber;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 8,
          height: 8,
          margin: const EdgeInsets.only(top: 5),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: accent,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            recommendation.message,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

/// Two charts side by side on a wide window, stacked on a narrow one.
///
/// Natural heights are still the default: the old fixed 320 clipped the
/// hourly bars and left the heatmap staring at 100px of dead space.
///
/// Where the two sides are meant to read as one block - the radar and the
/// lesson table - the caller passes [fixedHeightOf], computed from the cards'
/// own content rather than guessed. `IntrinsicHeight` cannot do this (every
/// chart below sizes itself with a [LayoutBuilder], which has no intrinsic
/// dimensions) and a bare stretch throws in the sliver's unbounded height,
/// so the height is measured once and stated.
class _ChartPair extends StatelessWidget {
  const _ChartPair({
    required this.left,
    required this.right,
    this.fixedHeightOf,
  });

  final Widget left;
  final Widget right;

  /// Computes the height both cards take when they sit side by side, from
  /// the pair's own width, or null to let each keep its natural height (the
  /// stacked layout, an empty radar). The width is handed in rather than
  /// read from the window: the page sits beside a sidebar, and both cards
  /// have to measure their text against the width they will really get.
  final double Function(double maxWidth)? fixedHeightOf;

  /// Below this the two charts stop fitting side by side and reading as a pair.
  /// 880 is roughly 700px of content after the 300px sidebar - below that a
  /// chart is narrower than a chart should be and the pair stacks.
  static const _sideBySide = 880;

  // 20, not 16: the page's own spec makes negative space active, and paired
  // cards need the gap to read as a pair rather than one split card.
  static const _gap = 20.0;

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
            children: [left, const SizedBox(height: _gap), right],
          );
        }
        final height = fixedHeightOf?.call(constraints.maxWidth);
        if (height != null) {
          return SizedBox(
            height: height,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: left),
                const SizedBox(width: _gap),
                Expanded(child: right),
              ],
            ),
          );
        }
        // Natural heights where no shared height is known: a chart that
        // measures itself cannot be stretched to a sibling's height without
        // either cropping or padding it.
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: left),
            const SizedBox(width: _gap),
            Expanded(child: right),
          ],
        );
      },
    );
  }
}

/// A text block's height when laid out in [maxWidth] at [scaler] - the
/// measurement both paired cards' heights are built from. An empty block
/// takes no height (the total row's last cell is a bare spacer).
double _textBlockHeight(
  TextStyle? style,
  String text,
  TextScaler scaler,
  double maxWidth,
) {
  if (text.isEmpty) return 0;
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.rtl,
    textScaler: scaler,
  )..layout(maxWidth: maxWidth);
  return painter.height;
}

/// The height of one flexed cell row: each cell is measured at its flex
/// share of [maxWidth], and the row is as tall as its tallest cell.
double _cellsHeight({
  required TextStyle style,
  required TextScaler scaler,
  required double maxWidth,
  required List<(int, String)> cells,
}) {
  final flexTotal = cells.fold<int>(0, (sum, cell) => sum + cell.$1);
  var tallest = 0.0;
  for (final cell in cells) {
    final width = maxWidth * cell.$1 / flexTotal;
    final height = _textBlockHeight(style, cell.$2, scaler, width);
    tallest = math.max(tallest, height);
  }
  return tallest;
}

/// A compact lesson table: درس، مرورها، زمان، سهم، آخرین مرور, plus a total
/// row. A row tap opens that lesson's own story.
class _LessonTable extends StatelessWidget {
  const _LessonTable({required this.lessons, this.onOpen});

  final List<LessonRangeStats> lessons;

  /// Opens the detail sheet for one lesson.
  final ValueChanged<LessonRangeStats>? onOpen;

  /// The row's own chrome, named once: the accent bar and its gap, the
  /// trailing chevron, and the padding above and below the content. The row
  /// builder and the height measurement both read these, so neither can drift.
  static const double _rowPadV = 8;
  static const double _accentWidth = 6;
  static const double _accentHeight = 22;
  static const double _accentGap = 9;
  static const double _chevronSize = 16;

  /// Past this many rows the table scrolls inside its own box rather than
  /// stretching the card down the whole page.
  static const _maxVisibleRows = 6;

  /// The card's copy and gaps, named once: [contentHeightOf] measures these
  /// exact strings in these exact gaps, so changing a label or a space moves
  /// the predicted height with the layout instead of leaving it stale.
  static const String _title = 'جزئیات درس‌ها';
  static const String _subtitle = 'روی هر ردیف بزنید تا روندش باز شود';
  static const List<String> _headers = [
    'درس',
    'مرورها',
    'زمان',
    'سهم',
    'آخرین مرور',
  ];

  /// The five column widths and alignments: one list drives both rows and the
  /// measurement, so a column that changes flex changes its measured budget.
  static const List<int> _flexes = [3, 2, 2, 2, 3];
  static const List<TextAlign> _aligns = [
    TextAlign.start,
    TextAlign.center,
    TextAlign.center,
    TextAlign.center,
    TextAlign.end,
  ];

  static const double _titleGap = 2;
  static const double _headerGap = 12;
  static const double _headerBottom = 6;
  static const double _bodySlack = 4;
  static const double _dividerExtent = 1;
  static const double _totalGap = 10;

  /// One row's cells, zipped from [texts] and the one flex list.
  static List<(int, String)> _cells(List<String> texts) => [
        for (var i = 0; i < texts.length; i++) (_flexes[i], texts[i]),
      ];

  /// The height of one row at the live [TextScaler] and [maxWidth]: the
  /// tallest cell among the rows, measured at the width its column really
  /// gets, plus the row's own padding. A date or duration that folds at 150%
  /// grows the row instead of being clipped, so `_maxVisibleRows` is delivered
  /// rather than assumed from a 42px constant.
  static double _rowHeightOf(
    BuildContext context, {
    required List<LessonRangeStats> lessons,
    required double maxWidth,
    required bool interactive,
  }) {
    final scaler = MediaQuery.textScalerOf(context);
    final theme = Theme.of(context);
    final nameStyle = theme.textTheme.bodyMedium;
    final cellStyle = theme.textTheme.bodySmall;
    final cellsWidth = math.max(
      0.0,
      maxWidth - _accentWidth - _accentGap - (interactive ? _chevronSize : 0),
    );
    final flexTotal = _flexes.fold<int>(0, (sum, flex) => sum + flex);
    final percents = largestRemainderPercents([
      for (final lesson in lessons) lesson.totalSeconds,
    ]);
    var tallest = _accentHeight;
    for (var index = 0; index < lessons.length; index++) {
      final lesson = lessons[index];
      final cells = [
        // The name is one ellipsized line, so it never wraps.
        _textBlockHeight(nameStyle, lesson.name, scaler, double.infinity),
        _textBlockHeight(
          cellStyle,
          faNum(lesson.reviewCount),
          scaler,
          cellsWidth * _flexes[1] / flexTotal,
        ),
        _textBlockHeight(
          cellStyle,
          faDuration(lesson.totalSeconds),
          scaler,
          cellsWidth * _flexes[2] / flexTotal,
        ),
        _textBlockHeight(
          cellStyle,
          faPercent(percents[index]),
          scaler,
          cellsWidth * _flexes[3] / flexTotal,
        ),
        _textBlockHeight(
          cellStyle,
          lesson.lastReviewed == null ? '—' : faDatePlain(lesson.lastReviewed!),
          scaler,
          cellsWidth * _flexes[4] / flexTotal,
        ),
      ];
      for (final height in cells) {
        tallest = math.max(tallest, height);
      }
    }
    return tallest + 2 * _rowPadV;
  }

  /// The list box's height: [visible] whole rows, the dividers between them,
  /// and the rounding allowance. One expression for both the laid-out box and
  /// the shared pair height.
  static double _bodyHeightOf(double rowHeight, int visible) => visible == 0
      ? _bodySlack
      : rowHeight * visible + _dividerExtent * (visible - 1) + _bodySlack;

  /// The total row's five values, computed from the same folds the build
  /// prints: a count or duration wider than a stand-in sample folds onto a
  /// line here exactly as it does in the card.
  static List<String> _totalTexts(List<LessonRangeStats> lessons) {
    final totalSeconds =
        lessons.fold<int>(0, (sum, lesson) => sum + lesson.totalSeconds);
    return [
      'مجموع',
      faNum(lessons.fold<int>(0, (sum, lesson) => sum + lesson.reviewCount)),
      // The sum of the rows as printed, not of their raw seconds: the reader
      // must be able to add the column up.
      faDurationTotal([
        for (final lesson in lessons) lesson.totalSeconds,
      ]),
      // The checksum: the column above adds up to exactly 100 because every
      // share comes from [largestRemainderPercents].
      totalSeconds > 0 ? faPercent(100) : '',
      '',
    ];
  }

  /// The exact height of this card's content at the current text scale and
  /// [maxWidth] - the table-side counterpart of
  /// [LessonRadarChart.contentHeightOf], so the pair's shared height clears
  /// whichever card is taller.
  ///
  /// Every word is measured from the same strings and flex shares the build
  /// lays out, at the width it will really get: the title and subtitle get the
  /// card's full width, and each header/total cell gets its own column - at
  /// 200% the «مرورها» and total cells fold onto a second line, and a
  /// measurement that missed that left the column 71px short of its box.
  static double contentHeightOf(
    BuildContext context, {
    required List<LessonRangeStats> lessons,
    required bool interactive,
    required double maxWidth,
  }) {
    final scaler = MediaQuery.textScalerOf(context);
    final micro = StatsType.micro(context);
    final label = StatsType.label(context);
    final visible = lessons.length.clamp(0, _maxVisibleRows);
    final title = _textBlockHeight(
      StatsType.chartTitle(context),
      _title,
      scaler,
      maxWidth,
    );
    final subtitle = _textBlockHeight(micro, _subtitle, scaler, maxWidth);
    final header = _cellsHeight(
      style: micro,
      scaler: scaler,
      maxWidth: maxWidth,
      cells: _cells(_headers),
    );
    final totalRow = _cellsHeight(
      style: label,
      scaler: scaler,
      maxWidth: maxWidth,
      cells: _cells(_totalTexts(lessons)),
    );
    final rowHeight = _rowHeightOf(
      context,
      lessons: lessons,
      maxWidth: maxWidth,
      interactive: interactive,
    );
    return title +
        _titleGap +
        subtitle +
        _headerGap +
        _headerBottom +
        header +
        _bodyHeightOf(rowHeight, visible) +
        _dividerExtent +
        _totalGap +
        totalRow;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final totals = _totalTexts(lessons);
    // Largest remainder, computed once: per-row .round() handed out 101 for
    // 34/31/19/17, and the radar below must print the same shares.
    final percents = largestRemainderPercents([
      for (final lesson in lessons) lesson.totalSeconds,
    ]);
    final visible = lessons.length.clamp(0, _maxVisibleRows);
    // The body scrolls inside a fixed box: the card sits in a sliver, where
    // an Expanded list would be asked to fill an unbounded height.
    return LayoutBuilder(
      builder: (context, constraints) {
        // A bounded height means the pair handed this card a shared height:
        // the spare space goes above the total row, so it sits on the card's
        // floor instead of the table stopping short of it.
        final bounded = constraints.hasBoundedHeight;
        final rowHeight = _rowHeightOf(
          context,
          lessons: lessons,
          maxWidth: constraints.maxWidth,
          interactive: onOpen != null,
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: bounded ? MainAxisSize.max : MainAxisSize.min,
          children: [
            Text(_title, style: StatsType.chartTitle(context)),
            const SizedBox(height: _titleGap),
            Text(_subtitle, style: StatsType.micro(context)),
            const SizedBox(height: _headerGap),
            Padding(
              padding: const EdgeInsets.only(bottom: _headerBottom),
              child: Row(
                children: [
                  for (var i = 0; i < _headers.length; i++)
                    Expanded(
                      flex: _flexes[i],
                      child: Text(
                        _headers[i],
                        style: StatsType.micro(context),
                        textAlign: _aligns[i],
                      ),
                    ),
                ],
              ),
            ),
            SizedBox(
              height: _bodyHeightOf(rowHeight, visible),
              child: ListView.separated(
                padding: EdgeInsets.zero,
                itemCount: lessons.length,
                separatorBuilder: (_, __) => Divider(
                  height: 1,
                  color: colors.outlineVariant.withValues(alpha: 0.5),
                ),
                itemBuilder: (context, index) {
                  final lesson = lessons[index];
                  return SizedBox(
                    height: rowHeight,
                    child: _TableRow(
                      lesson: lesson,
                      sharePercent: percents[index],
                      onOpen: onOpen == null ? null : () => onOpen!(lesson),
                    ),
                  );
                },
              ),
            ),
            if (bounded) const Spacer(),
            Divider(height: _dividerExtent, color: colors.outlineVariant),
            Padding(
              padding: const EdgeInsets.only(top: _totalGap),
              child: Row(
                key: const Key('stats-lessons-total'),
                children: [
                  for (var i = 0; i < totals.length; i++)
                    Expanded(
                      flex: _flexes[i],
                      child: totals[i].isEmpty
                          ? const SizedBox()
                          : Text(
                              totals[i],
                              style: StatsType.label(context),
                              textAlign: _aligns[i],
                            ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _TableRow extends StatelessWidget {
  const _TableRow({
    required this.lesson,
    required this.sharePercent,
    this.onOpen,
  });

  final LessonRangeStats lesson;

  /// Whole-percent share of the window total, from [largestRemainderPercents],
  /// so the column adds up to exactly 100.
  final int sharePercent;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = lessonColor(lesson.lessonId);
    return InkWell(
      onTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: _LessonTable._rowPadV),
        child: Row(
          children: [
            // The lesson's own colour, matching the sidebar avatar and the
            // stacked bar segment - one identity across the app.
            Container(
              width: _LessonTable._accentWidth,
              height: _LessonTable._accentHeight,
              decoration: BoxDecoration(
                color: accent,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
            const SizedBox(width: _LessonTable._accentGap),
            Expanded(
              flex: _LessonTable._flexes[0],
              child: Text(
                lesson.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium,
              ),
            ),
            Expanded(
              flex: _LessonTable._flexes[1],
              child: Text(
                faNum(lesson.reviewCount),
                style: theme.textTheme.bodySmall,
                textAlign: TextAlign.center,
              ),
            ),
            Expanded(
              flex: _LessonTable._flexes[2],
              child: Text(
                faDuration(lesson.totalSeconds),
                style: theme.textTheme.bodySmall,
                textAlign: TextAlign.center,
              ),
            ),
            Expanded(
              flex: _LessonTable._flexes[3],
              child: Text(
                faPercent(sharePercent),
                style: theme.textTheme.bodySmall,
                textAlign: TextAlign.center,
              ),
            ),
            Expanded(
              flex: _LessonTable._flexes[4],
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
                size: _LessonTable._chevronSize,
                color: theme.colorScheme.onSurfaceVariant,
              ),
          ],
        ),
      ),
    );
  }
}

/// The numbers band: one full-width headline tile.
///
/// «این هفته» / «این ماه» used to sit here as two more tiles. They are not
/// repeated above their own day-charts any more - the week chart and the
/// month chart below carry those periods, shape included - so the band keeps
/// exactly one fact: the window total.
class _NumbersBand extends StatelessWidget {
  const _NumbersBand({
    required this.rangeStats,
    required this.range,
    required this.onRangeChanged,
  });

  final RangeStats rangeStats;
  final StatsRange range;
  final ValueChanged<StatsRange> onRangeChanged;

  /// Below this the selector and sparkline drop under the number rather than
  /// squeezing it. Matches the reasoning in [_ChartPair].
  static const _sideBySide = 560;

  /// Day plus month name («۱۲ مهر»): enough to date a sparkline endpoint
  /// inside one window, where the year never changes.
  static String _shortDate(DateTime date) {
    final jalali = Jalali.fromDateTime(date);
    return '${faNum(jalali.day)} ${jalali.monthName}';
  }

  @override
  Widget build(BuildContext context) {
    final dailyMinutes = [
      for (final day in rangeStats.dailySeries) day.totalSeconds / 60.0,
    ];

    final number = StatTile(
      role: StatRole.total,
      label: 'کل زمان مطالعه',
      // The same figure the table's sum row prints, from the same per-lesson
      // rows: a headline that disagrees with the column below it is the bug
      // this page already had once.
      value: faDurationTotal([
        for (final lesson in rangeStats.perLesson) lesson.totalSeconds,
      ]),
      // The window is stated on the number itself, so the page does not need
      // a footnote explaining that the bare figures follow the chosen range.
      // The model's line doubles as the empty state.
      caption: rangeStats.headline,
      lead: true,
      // The card below supplies the chrome and the sparkline, so this tile
      // renders its number block only - one card style on the page.
      bordered: false,
    );

    final side = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        RangeSelector(range: range, onChanged: onRangeChanged),
        const SizedBox(height: 12),
        // A bounded box, not a full-width ribbon: stretched across the page
        // the sparkline flattened into a shapeless band.
        SizedBox(
          width: 300,
          height: 64,
          child: StatSparkline(values: dailyMinutes),
        ),
        // Endpoints, so the ridge reads as a dated series rather than a
        // decoration. Day + month is enough at this width; the year never
        // changes inside one window.
        if (rangeStats.dailySeries.isNotEmpty)
          SizedBox(
            width: 300,
            child: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  // Flexible + ellipsis: at 200% two full dates are wider
                  // than the 300px sparkline box, and a truncated month name
                  // still beats an overflow strip.
                  Flexible(
                    child: Text(
                      _shortDate(rangeStats.dailySeries.first.date),
                      style: StatsType.micro(context),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      _shortDate(rangeStats.dailySeries.last.date),
                      style: StatsType.micro(context),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );

    return _Card(
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < _sideBySide) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [number, const SizedBox(height: 16), side],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: number),
              const SizedBox(width: 20),
              side,
            ],
          );
        },
      ),
    );
  }
}
