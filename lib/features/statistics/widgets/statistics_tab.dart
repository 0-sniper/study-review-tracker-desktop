import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/formatting/fa_format.dart';
import '../../../core/formatting/jalali.dart';
import '../../review/services/fsrs_optimizer.dart';
import '../../../shared/models/lesson.dart';
import '../models/range_stats.dart';
import '../../../shared/models/review_session.dart';
import '../../../shared/models/session_digest.dart';
import '../../../shared/models/statistics.dart';
import '../services/analytics_service.dart';
import '../services/anomaly_detector.dart';
import '../services/completion_predictor.dart';
import '../services/insight_generator.dart';
import '../services/smart_recommender.dart';
import '../services/stats_range_service.dart';
import '../../../shared/theme/app_theme.dart';
import './activity_heatmap.dart';
import '../../../shared/widgets/common/async_state_view.dart';
import '../../../shared/widgets/common/editorial_plate.dart';
import '../../../shared/widgets/common/stat_sparkline.dart';
import './forecast_fan_chart.dart';
import './hourly_bars_chart.dart';
import './lesson_radar_chart.dart';
import './ai_pattern_panels.dart';
import './backtest_card.dart';
import './hud_bar.dart';
import './lesson_detail_sheet.dart';
import './monthly_bars_chart.dart';
import './range_selector.dart';
import './stat_tile.dart';
import './stats_type.dart';
import './weekly_bars_chart.dart';
import './weekly_report_card.dart';

/// The statistics dashboard.
///
/// Rebuilt around one idea: a single range-scoped [RangeStats] feeds every
/// number and every chart, so "how am I doing" has one answer at one scale
/// instead of four differently-windowed answers stacked down the page. The
/// window itself is the reader's to choose, and the choice is remembered.
///
/// The page reads as one analytical instrument panel (V10): the forecast
/// opens the sheet as a full-width instrument whose own header carries the
/// horizon readout, and the advice reads as the console band fused beneath
/// it; the rhythm instruments dock in a leaning pair; the interpretation is
/// typeset open on the paper in a deck beneath them - no permanent margin
/// lane to starve when a section is short; the comparison closes into one
/// frame whose week panel carries the weekly report as its own caption; the
/// ledger (the window total, then the lesson annex) closes the page. Amber
/// numerals fused with the section rules carry the reading order ۰۱–۰۹; the
/// one pinned sliver is the HUD, the lede band that opens the sheet.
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
    this.dismissedRecommendationLessonIds = const <int>{},
    this.onTopRecommendationShown,
    this.onDismissRecommendation,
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

  /// Lessons whose top suggestion was dismissed on the current local day, so
  /// the pick skips them and shows the next one.
  final Set<int> dismissedRecommendationLessonIds;

  /// Called once per insights pass after the top suggestion is rendered, so
  /// the local recommendation log records a real exposure.
  final void Function(SmartRecommendation recommendation, int rank)?
      onTopRecommendationShown;

  /// Called with the lesson id when the reader dismisses the top suggestion.
  final ValueChanged<int>? onDismissRecommendation;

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

  /// The first smart suggestion that is not dismissed for today.
  SmartRecommendation? _topRecommendation(AnalyticsInsights? insights) {
    if (insights == null) return null;
    for (final recommendation in insights.smartRecommendations) {
      final lessonId = recommendation.lesson.lessonId;
      if (lessonId == null) continue;
      if (widget.dismissedRecommendationLessonIds.contains(lessonId)) continue;
      return recommendation;
    }
    return null;
  }

  Object? _shownInsights;
  String? _shownRecommendationKey;

  /// Reports the visible top pick once per insights pass, after the frame.
  void _announceTopShown(AnalyticsInsights? insights) {
    final callback = widget.onTopRecommendationShown;
    if (callback == null || insights == null) return;
    final top = _topRecommendation(insights);
    final lessonId = top?.lesson.lessonId;
    if (top == null || lessonId == null) return;
    final rank = insights.smartRecommendations.indexOf(top);
    final key = '$lessonId:${top.primaryReason}';
    if (identical(_shownInsights, insights) && _shownRecommendationKey == key) {
      return;
    }
    _shownInsights = insights;
    _shownRecommendationKey = key;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      callback(top, rank);
    });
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
      // Same replay as the struggling card: the page's own insights, not a
      // second pass that could disagree with it.
      memory: widget.insights?.lessonMemory[lesson.lessonId],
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
    final stats = widget.stats;
    final insights = widget.insights;

    if (stats == null) {
      return const Center(child: CircularProgressIndicator());
    }

    if (stats.totalLessons == 0) {
      // The shared medallion-and-two-lines empty state, not a private one: the
      // bare 48px glyph this page drew in the default icon colour was the only
      // empty state in the app without the round tint behind it.
      return const EmptyStateView(
        icon: Icons.insights_outlined,
        title: 'هنوز آماری برای نمایش نیست',
        message:
            'یک درس اضافه کنید و اولین مرور را ثبت کنید تا نمودارها ساخته شوند.',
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
    final topRecommendation = _topRecommendation(insights);
    _announceTopShown(insights);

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

    final hud = HudBar(
      today: stats.today,
      goalMinutes: widget.dailyGoalMinutes,
      range: _range,
      onRangeChanged: _setRange,
      longestStreak: insights?.longestStreakDays ?? 0,
      currentStreak: insights?.studyStreakDays ?? 0,
      riskCount: insights?.forgettingRiskLessons ?? 0,
      burnout: insights?.burnoutRisk,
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
            //
            // Stacked (a large text scale) it is a plain sliver instead: a
            // pinned header needs one stated height before any width is known,
            // and the stacked bar's height is exactly how many lines its facts
            // wrap to.
            if (HudBar.stacksFacts(context))
              SliverToBoxAdapter(child: hud)
            else
              SliverPersistentHeader(
                pinned: true,
                delegate: _HudDelegate(
                  height: HudBar.heightFor(context),
                  child: hud,
                ),
              ),

            // --- Movement 1: the instrument, then its console --------------
            // V10: the forecast still opens the sheet - the page's
            // forward-looking statement - but as an instrument whose own
            // header carries the horizon readout, with the decision fused
            // into a console band beneath it: the smart pick on one side,
            // the ranked reasons on the other. Trajectory and decision
            // share the first screen at every width.
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // The lede band's own 2px rule is this section's rule -
                    // the numeral rides alone above the plate instead of
                    // drawing a second one.
                    _PlateHead(_zoneNo(1), ruled: false),
                    _Card(
                      child: ForecastFanChart(
                        days: _trailing(rangeStats.dailySeries, 7),
                        dailyGoalMinutes: widget.dailyGoalMinutes,
                      ),
                    ),
                    // The smart engine's top pick answers "what now"; the
                    // analytics recommendations answer "why", with the
                    // numbers attached. Both were computed on every refresh;
                    // only the first had a surface.
                    if (insights != null &&
                        (topRecommendation != null ||
                            insights.recommendations.isNotEmpty)) ...[
                      const SizedBox(height: 24),
                      _Advice(
                        top: topRecommendation,
                        recommendations: insights.recommendations,
                        onDismiss: topRecommendation?.lesson.lessonId != null &&
                                widget.onDismissRecommendation != null
                            ? () => widget.onDismissRecommendation!(
                                  topRecommendation!.lesson.lessonId!,
                                )
                            : null,
                      ),
                    ],
                  ],
                ),
              ),
            ),

            // --- Movement 2: the instrument dock, then the deck -------------
            // V10: the rhythm instruments lean further toward the hourly
            // chart (7:5 - twenty-four columns need the wider track), each
            // carrying its numeral on the plate; the interpretation moves
            // out of the permanent margin lane into the annotation deck
            // below - pattern and model trust side by side on open paper,
            // divided by one hairline. A narrow window stacks the dock
            // first, then the deck: charts before words, at every width.
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(height: 26),
                    _ChartPair(
                      flexes: (7, 5),
                      minSideBySide: 640,
                      left: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _PlateHead(_zoneNo(3), ruled: false, tight: true),
                          _Card(
                            child: HourlyBarsChart(
                              digests: widget.sessionDigests,
                              hoursForPage: rangeStats.hourlyPages,
                            ),
                          ),
                        ],
                      ),
                      // The heatmap always shows the last 4 weeks from the
                      // 90-day activity feed, independent of the range - a
                      // 7-day window cannot fill a 4-week calendar, and
                      // scoping it would only blank cells.
                      right: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _PlateHead(_zoneNo(4), ruled: false, tight: true),
                          _Card(
                            child: ActivityHeatmap(
                              days: widget.dailyActivity,
                            ),
                          ),
                        ],
                      ),
                    ),
                    // The annotation deck: the words that interpret the
                    // instruments above, open on the paper.
                    ..._buildDeck(
                      insights: insights,
                      windowAnomalies: windowAnomalies,
                    ),
                  ],
                ),
              ),
            ),

            // --- Movement 3: the comparative frame --------------------------
            // V10: one plate, two internal panels; the week's own report
            // typesets as the week panel's caption - inside the frame it
            // describes - instead of an intro stacked above the pair. The
            // frame's 2px rule is the page's major division here. Each
            // chart keeps its natural height; the row aligns at the top.
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _PlateHead(_zoneNo(7), major: true),
                    _Card(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final hasReport =
                              weeklyReport != null && !weeklyReport.isEmpty;
                          final weekPanel = Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              WeeklyBarsChart(
                                dailyMinutes: rangeStats.thisWeek.dailyMinutes,
                                comparison: rangeStats.thisWeek,
                              ),
                              if (hasReport) ...[
                                const SizedBox(height: 12),
                                Divider(
                                  height: 1,
                                  color: Theme.of(context)
                                      .colorScheme
                                      .outlineVariant
                                      .withValues(alpha: 0.5),
                                ),
                                WeeklyReportCard(report: weeklyReport),
                              ],
                            ],
                          );
                          final monthChart = MonthlyBarsChart(
                            dailyMinutes: rangeStats.thisMonth.dailyMinutes,
                            comparison: rangeStats.thisMonth,
                          );
                          if (constraints.maxWidth < 880) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                weekPanel,
                                const SizedBox(height: 20),
                                monthChart,
                              ],
                            );
                          }
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(flex: 5, child: weekPanel),
                              const SizedBox(width: 20),
                              Expanded(flex: 7, child: monthChart),
                            ],
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // --- Movement 4: the ledger --------------------------------
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _PlateHead(_zoneNo(8)),
                    _NumbersBand(
                      rangeStats: rangeStats,
                      range: _range,
                      onRangeChanged: _setRange,
                    ),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 96),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _PlateHead(_zoneNo(9), major: true),
                    _ChartPair(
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
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The annotation deck: the pattern and the model's trust - the words that
  /// interpret the instruments above them - typeset open on the paper. Two
  /// columns divided by one hairline on a wide window, stacked on a narrow
  /// one. This replaces the permanent margin lane: nothing here reserves
  /// width, so a short section starves nothing beside it.
  List<Widget> _buildDeck({
    required AnalyticsInsights? insights,
    required List<StudyAnomaly> windowAnomalies,
  }) {
    final sections = <Widget>[];

    // --- 05 - the pattern -------------------------------------------------
    // The archetype the chosen history falls into, and the days that
    // genuinely broke the reader's own baseline. A missing half hides rather
    // than showing an empty frame.
    if (insights != null &&
        (insights.studyArchetype != null ||
            windowAnomalies.isNotEmpty ||
            insights.strugglingLessons.isNotEmpty)) {
      sections.add(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            _PlateHead(_zoneNo(5)),
            StudyPatternSection(
              archetype: insights.studyArchetype,
              anomalies: windowAnomalies,
              strugglingLessons: insights.strugglingLessons,
            ),
          ],
        ),
      );
    }

    // --- 06 - the model's trust --------------------------------------------
    // The calibration's own held-out evidence. Null hides it; a rejected fit
    // shows the card's not-enough-data state instead of nothing.
    if (widget.calibration != null) {
      sections.add(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            _PlateHead(_zoneNo(6)),
            BacktestCard(calibration: widget.calibration),
          ],
        ),
      );
    }

    if (sections.isEmpty) return const <Widget>[];
    if (sections.length == 1) {
      // A lone section keeps the reading measure instead of stretching a
      // line of 12px text across the whole row.
      return [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: sections.single,
          ),
        ),
      ];
    }
    return [
      LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 720) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                sections[0],
                const SizedBox(height: 24),
                sections[1],
              ],
            );
          }
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: sections[0]),
                VerticalDivider(
                  width: 48,
                  indent: 4,
                  endIndent: 4,
                  color: Theme.of(context)
                      .colorScheme
                      .outlineVariant
                      .withValues(alpha: 0.5),
                ),
                Expanded(child: sections[1]),
              ],
            ),
          );
        },
      ),
    ];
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

/// A chart on one plate. The chart owns its own title - every chart here
/// already prints one, and a second header above it is what made the cards
/// read as "title, then title".
///
/// The plate is the shared [EditorialPlate]: flat surface, hairline body,
/// and the ink section rule across the top. Its geometry lives there in one
/// place, because the paired heights below are measured from it.
class _Card extends StatelessWidget {
  const _Card({super.key, required this.child});

  /// The plate's own vertical chrome, shared with the height a paired plate
  /// is given: two places measuring the same padding is how they drift
  /// apart. Stated once in [EditorialPlate]; re-exported here so the pair's
  /// arithmetic keeps one name.
  static const double verticalPadding = EditorialPlate.verticalPadding;

  /// The width this plate's child really gets - delegated to the one owner
  /// of the geometry.
  static double contentWidthOf(double cardWidth) =>
      EditorialPlate.contentWidthOf(cardWidth);

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return EditorialPlate(child: child);
  }
}

/// The advice console: the smart engine's top pick ("what now") with the
/// reason behind it on one side, and the rest of the lesson recommendations
/// ("which lessons need attention, and why") on the other - one band between
/// hairlines, so the decision reads as part of the instrument above it
/// rather than a card after it. On a narrow window the band stacks: pick,
/// then the ranked reasons.
///
/// The two engines overlap by design - the smart recommender ranks the
/// analytics recommendations among its own signals - so each lesson is shown
/// once: the top pick's lesson carries the analytics sentence when one exists
/// (it is the quantified one: how many days since the last review, what share
/// of this week's attention the lesson got), and the remaining analytics
/// recommendations follow on the other side. Nothing computed is dropped, and
/// nothing is said twice.
class _Advice extends StatelessWidget {
  const _Advice({
    this.top,
    required this.recommendations,
    this.onDismiss,
  });

  /// The highest-ranked smart recommendation, or null when its engine has
  /// nothing to say (an empty history, for instance).
  final SmartRecommendation? top;

  /// Dismisses the top pick for the local day; null when the surface is
  /// read-only or the pick has no lesson id.
  final VoidCallback? onDismiss;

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
    final colors = theme.colorScheme;
    final head = top;
    final headLessonId = head?.lesson.lessonId;
    final headReason = _messageFor(headLessonId) ?? head?.explanation;
    final rest = [
      for (final recommendation in recommendations)
        if (recommendation.lessonId != headLessonId) recommendation,
    ];

    final pickColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Text(
              _zoneNo(2),
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 1,
                color: ChartColors.amber,
              ),
            ),
            const SizedBox(width: 10),
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: ChartColors.interactive.withValues(alpha: 0.2),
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
              child: Text(
                head == null ? 'پیشنهادهای مرور' : 'بعدی بخوان',
                style: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            if (head != null && onDismiss != null)
              IconButton(
                tooltip: 'رد کردن این پیشنهاد',
                onPressed: onDismiss,
                icon: const Icon(Icons.close_rounded, size: 18),
                color: colors.onSurfaceVariant,
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              ),
          ],
        ),
        if (head != null) ...[
          const SizedBox(height: 8),
          Text(
            head.lesson.name,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            headReason ?? '',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ],
    );

    Widget recsBlock(List<LessonRecommendation> rows) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < rows.length; i++) ...[
              if (i > 0) const SizedBox(height: 10),
              _AdviceRow(recommendation: rows[i]),
            ],
          ],
        );

    return Container(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: colors.outlineVariant.withValues(alpha: 0.5)),
          bottom: BorderSide(
            color: colors.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
      ),
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 720) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                pickColumn,
                if (rest.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Divider(
                    height: 1,
                    color: colors.outlineVariant.withValues(alpha: 0.5),
                  ),
                  const SizedBox(height: 10),
                  recsBlock(rest),
                ],
              ],
            );
          }
          final half = (rest.length + 1) ~/ 2;
          final recsSide = rest.length < 2
              ? recsBlock(rest)
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: recsBlock(rest.sublist(0, half))),
                    const SizedBox(width: 24),
                    Expanded(child: recsBlock(rest.sublist(half))),
                  ],
                );
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(width: 300, child: pickColumn),
                const SizedBox(width: 24),
                Container(
                  width: 1,
                  color: colors.outlineVariant.withValues(alpha: 0.5),
                ),
                const SizedBox(width: 24),
                Expanded(child: recsSide),
              ],
            ),
          );
        },
      ),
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
    this.flexes = const (1, 1),
    this.minSideBySide = _defaultSideBySide,
  });

  final Widget left;
  final Widget right;

  /// Computes the height both cards take when they sit side by side, from
  /// the pair's own width, or null to let each keep its natural height (the
  /// stacked layout, an empty radar). The width is handed in rather than
  /// read from the window: the page sits beside a sidebar, and both cards
  /// have to measure their text against the width they will really get.
  final double Function(double maxWidth)? fixedHeightOf;

  /// The two sides' flex shares. The comparative spread gives the month the
  /// wider track (5:7) and the rhythm pair leans toward the hourly chart's
  /// twenty-four columns (6:5) - a pair is not always an even split.
  final (int, int) flexes;

  /// Below this pair width the two charts stop fitting side by side and
  /// reading as a pair. The default is tuned for even splits of a full
  /// content row; a leaning pair (the rhythm pair, whose narrow side must
  /// still hold a 7-column calendar) sits closer together.
  static const _defaultSideBySide = 880.0;
  final double minSideBySide;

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
        final sideBySide = constraints.maxWidth >= minSideBySide;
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
                Expanded(flex: flexes.$1, child: left),
                const SizedBox(width: _gap),
                Expanded(flex: flexes.$2, child: right),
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
            Expanded(flex: flexes.$1, child: left),
            const SizedBox(width: _gap),
            Expanded(flex: flexes.$2, child: right),
          ],
        );
      },
    );
  }
}

/// The instrument head: the amber numeral fused with the section rule - the
/// numbering the page reads by, without ever printing a second title above a
/// chart's own. [ruled] false leaves the numeral alone: the plate's own ink
/// rule then carries the section (and under the lede band, the band's rule
/// already does). [tight] pulls the numeral onto its plate for the paired
/// instruments; [major] opens a movement with the 2px ink rule the lede band
/// carries.
class _PlateHead extends StatelessWidget {
  const _PlateHead(
    this.number, {
    this.ruled = true,
    this.major = false,
    this.tight = false,
  });

  final String number;

  /// Major transitions (the comparative frame, the annex) open with the
  /// 2px ink rule and the widest gap, so the page's big divisions read at
  /// a glance.
  final bool major;

  final bool ruled;

  final bool tight;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      // Not const on purpose: the insets follow the head's mode.
      padding: EdgeInsets.only(
        top: major ? 40 : (tight ? 6 : 24),
        bottom: tight ? 6 : 8,
      ),
      child: Row(
        children: [
          Text(
            number,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 1,
              color: ChartColors.amber,
            ),
          ),
          if (ruled) ...[
            const SizedBox(width: 10),
            Expanded(
              child: Container(
                height: major ? 2 : 1,
                color: major ? colors.onSurface : colors.outlineVariant,
              ),
            ),
          ],
        ],
      ),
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

/// The two-digit Persian zone number: 1 → «۰۱». The marks are typeset
/// ornament, numbered in reading order down the page.
String _zoneNo(int number) => faNum(number).padLeft(2, '۰');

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
    final row = Padding(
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
    );
    if (onOpen == null) return row;
    // A clickable row is a button to assistive technology, not only a tap
    // target: the InkWell alone exposed the tap action but never the role.
    return Semantics(
      button: true,
      child: InkWell(onTap: onOpen, child: row),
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
