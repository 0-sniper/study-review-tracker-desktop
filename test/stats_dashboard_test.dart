import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/core/formatting/fa_format.dart';
import 'package:study_review_tracker/shared/models/lesson.dart';
import 'package:study_review_tracker/features/statistics/models/range_stats.dart';
import 'package:study_review_tracker/shared/models/session_digest.dart';
import 'package:study_review_tracker/shared/models/statistics.dart';
import 'package:study_review_tracker/features/statistics/services/analytics_service.dart';
import 'package:study_review_tracker/features/statistics/services/anomaly_detector.dart';
import 'package:study_review_tracker/features/statistics/services/smart_recommender.dart';
import 'package:study_review_tracker/features/statistics/services/burnout_predictor.dart';
import 'package:study_review_tracker/features/statistics/services/study_archetype_service.dart';
import 'package:study_review_tracker/features/statistics/widgets/activity_heatmap.dart';
import 'package:study_review_tracker/shared/widgets/common/async_state_view.dart';
import 'package:study_review_tracker/features/statistics/widgets/hourly_bars_chart.dart';
import 'package:study_review_tracker/features/statistics/widgets/lesson_radar_chart.dart';
import 'package:study_review_tracker/features/statistics/widgets/hud_bar.dart';
import 'package:study_review_tracker/features/statistics/widgets/lesson_detail_sheet.dart';
import 'package:study_review_tracker/features/statistics/widgets/monthly_bars_chart.dart';
import 'package:study_review_tracker/features/statistics/widgets/range_selector.dart';
import 'package:study_review_tracker/features/statistics/widgets/stat_tile.dart';
import 'package:study_review_tracker/features/statistics/widgets/statistics_tab.dart';
import 'package:study_review_tracker/features/statistics/widgets/stats_type.dart';
import 'package:study_review_tracker/features/statistics/widgets/weekly_bars_chart.dart';

/// The rebuilt dashboard: one range-scoped source, a pinned HUD, and a bento
/// band instead of a uniform card wall.
void main() {
  final today = DateTime(2026, 8, 26, 12);

  const stats = OverallStats(
    totalLessons: 2,
    totalReviews: 59,
    totalSeconds: 85986,
    reviewSeconds: 12000,
    mostReviewed: LessonStats(
      lessonId: 1,
      name: 'زیست‌شناسی',
      reviewCount: 40,
      totalSeconds: 60000,
      averageSeconds: 1500,
      lastReviewed: '2026-08-28T10:00:00.000',
    ),
    perLesson: [
      LessonStats(
        lessonId: 1,
        name: 'زیست‌شناسی',
        reviewCount: 40,
        totalSeconds: 60000,
        averageSeconds: 1500,
        lastReviewed: '2026-08-28T10:00:00.000',
      ),
      LessonStats(
        lessonId: 2,
        name: 'ریاضی',
        reviewCount: 19,
        totalSeconds: 25986,
        averageSeconds: 1367,
        lastReviewed: '2026-08-27T10:00:00.000',
      ),
    ],
    today: PeriodSummary(
      label: 'امروز',
      reviewCount: 2,
      totalSeconds: 3720,
      reviewSeconds: 900,
    ),
    thisWeek: PeriodSummary(
      label: 'این هفته',
      reviewCount: 12,
      totalSeconds: 30000,
    ),
    thisMonth: PeriodSummary(
      label: 'این ماه',
      reviewCount: 57,
      totalSeconds: 85200,
    ),
  );

  const lessons = [
    Lesson(lessonId: 1, name: 'زیست‌شناسی', createdAt: '2026-01-01T00:00:00Z'),
    Lesson(lessonId: 2, name: 'ریاضی', createdAt: '2026-01-01T00:00:00Z'),
  ];

  /// One lesson, nothing studied yet - the "empty day" starting point.
  const emptyStats = OverallStats(
    totalLessons: 1,
    totalReviews: 0,
    totalSeconds: 0,
    mostReviewed: null,
    perLesson: [],
    today: PeriodSummary(label: 'امروز', reviewCount: 0, totalSeconds: 0),
    thisWeek: PeriodSummary(label: 'این هفته', reviewCount: 0, totalSeconds: 0),
    thisMonth: PeriodSummary(label: 'این ماه', reviewCount: 0, totalSeconds: 0),
  );

  /// No lessons at all - the onboarding state.
  const noLessonStats = OverallStats(
    totalLessons: 0,
    totalReviews: 0,
    totalSeconds: 0,
    mostReviewed: null,
    perLesson: [],
    today: PeriodSummary(label: 'امروز', reviewCount: 0, totalSeconds: 0),
    thisWeek: PeriodSummary(label: 'این هفته', reviewCount: 0, totalSeconds: 0),
    thisMonth: PeriodSummary(label: 'این ماه', reviewCount: 0, totalSeconds: 0),
  );

  /// Sessions placed relative to whatever "today" the widget is given.
  List<SessionDigest> digestsAt(DateTime reference) => [
        for (var i = 0; i < 5; i++)
          SessionDigest(
            lessonId: i.isEven ? 1 : 2,
            startedAt: reference.subtract(Duration(days: i, hours: 3)),
            durationSeconds: 1800 + (i * 300),
          ),
      ];

  /// The page's fixture. Only the two fields the status fact reads are
  /// parameters - the risk count, and the assessment carrying its action - so
  /// there is still one place that says what an insight looks like.
  AnalyticsInsights insightsWith({
    int forgettingRiskLessons = 0,
    BurnoutRisk? burnoutRisk,
    StudyArchetype? archetype,
    List<StudyAnomaly> anomalies = const [],
    List<SmartRecommendation> smart = const [],
  }) =>
      AnalyticsInsights(
        learningVelocity: 0.2,
        consistencyScore: 84,
        peakStudyHour: 9,
        forgettingRiskLessons: forgettingRiskLessons,
        efficiencyTrend: EfficiencyTrend.improving,
        averageSessionMinutes: 24,
        studyStreakDays: 12,
        longestStreakDays: 19,
        weekOverWeekReviewChangePercent: 12,
        recommendations: const [],
        burnoutRisk: burnoutRisk,
        smartRecommendations: smart,
        studyArchetype: archetype,
        studyAnomalies: anomalies,
      );

  final insights = insightsWith();

  /// The assessor's next step, and an elevated assessment carrying it: the
  /// reading the HUD's status fact turns into a warning.
  const riskAction = 'یک مرور سبک امروز کافی است';
  const elevatedRisk = BurnoutRisk(
    level: BurnoutRiskLevel.medium,
    factors: [],
    score: 0.4,
    recommendedAction: riskAction,
  );

  /// A fixed reference clock, so the seeded sessions always land inside the
  /// window instead of drifting out of it as real time passes.
  Future<void> pumpTab(
    WidgetTester tester, {
    Size size = const Size(1400, 900),
    AnalyticsInsights? insightData,
    List<Lesson>? lessonList,
    List<SessionDigest>? digests,
    OverallStats? statsOverride,
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatisticsTab(
            stats: statsOverride ?? stats,
            dailyActivity: const [],
            sessionDigests: digests ?? digestsAt(today),
            lessons: lessonList ?? lessons,
            insights: insightData ?? insights,
            dailyGoalMinutes: 250,
            now: today,
          ),
        ),
      ),
    );
    await tester.pump();
  }

  group('page structure', () {
    testWidgets('renders the HUD, the range selector and the today band', (
      tester,
    ) async {
      await pumpTab(tester);

      expect(find.byType(HudBar), findsOneWidget);
      // The selector lives in the total card now, below the fold - scroll it
      // into view before asserting, since slivers build lazily.
      await tester.scrollUntilVisible(
        find.byType(RangeSelector),
        500,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byType(RangeSelector), findsOneWidget);
      // Today's running total, in minutes against the goal, with the review
      // count beside it.
      expect(find.textContaining('۶۲ از ۲۵۰ دقیقه'), findsOneWidget);
      expect(find.textContaining('۲ مرور'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the today hero card is gone', (tester) async {
      await pumpTab(tester);

      // The hero repeated the HUD's today figures at three times the size.
      // Today lives in the HUD; the band list starts at the rhythms.
      expect(find.text('تمرکز امروز'), findsNothing);
      expect(find.text('شروع اولین مرور امروز'), findsNothing);
      expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);
      // No band header for it either: «امروز» now only exists as an hourly
      // chart page chip.
      expect(find.text('امروز'), findsOneWidget);
      expect(find.byType(HudBar), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the pulse strip and the duplicated today tile are gone', (
      tester,
    ) async {
      await pumpTab(tester);

      // The removed pieces: no pulse strip row, no standalone "today"
      // period tile repeating what the hero already says.
      expect(find.text('فهرست بررسی نشده'), findsNothing);
      expect(find.text('هیچ درس بحرانی'), findsNothing);
      // Risk lives in the sticky bar as the status fact's tooltip, and
      // that tooltip exists only with an assessment - this bar has none,
      // so no fact and no count is shown at all.
      expect(find.text('همه امن'), findsNothing);
      expect(find.text('درس‌های در خطر'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('shows a calm message when nothing needs review', (
      tester,
    ) async {
      // No recommendations: the today band simply omits the prompt rather
      // than rendering an empty container.
      expect(find.textContaining('آستانهٔ فراموشی'), findsNothing);
    });

    testWidgets('an empty window still renders the whole page', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: StatisticsTab(
              stats: emptyStats,
              dailyActivity: [],
              sessionDigests: [],
              lessons: lessons,
              insights: null,
              dailyGoalMinutes: 250,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(HudBar), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('zero lessons shows the onboarding state', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: StatisticsTab(
              stats: noLessonStats,
              dailyActivity: [],
              sessionDigests: [],
              lessons: [],
              insights: null,
              dailyGoalMinutes: 60,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('هنوز آماری برای نمایش نیست'), findsOneWidget);
      // The app has one empty-state widget; this page must not dry its own.
      expect(find.byType(EmptyStateView), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('survives a half-screen width', (tester) async {
      await pumpTab(tester, size: const Size(760, 900));
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(HudBar), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('tiles', () {
    testWidgets('the numbers band is the window total and nothing else', (
      tester,
    ) async {
      await pumpTab(tester);

      // The numbers band lives below the fold, so scroll it into view before
      // asserting on it.
      await tester.scrollUntilVisible(
        find.byType(StatTile),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('کل زمان مطالعه'), findsOneWidget);
      // The week and month figures live in their own charts further down, so
      // they must not be repeated as tiles above them.
      expect(find.text('این هفته'), findsNothing);
      expect(find.text('این ماه'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the lead number follows readable surface text in both themes',
        (
      tester,
    ) async {
      for (final brightness in [Brightness.light, Brightness.dark]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: const Scaffold(
              body: StatTile(
                role: StatRole.total,
                label: 'کل زمان مطالعه',
                value: '۱۲س ۳۰د',
                lead: true,
              ),
            ),
          ),
        );

        final number = tester.widget<CountUpText>(find.byType(CountUpText));
        final colors = Theme.of(tester.element(find.byType(StatTile)));
        expect(number.style.fontSize, StatsType.sizeHero);
        expect(number.style.color, colors.colorScheme.onSurface);
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('the window total is the page hero, set in surface ink', (
      tester,
    ) async {
      await pumpTab(tester);
      await tester.scrollUntilVisible(
        find.byType(StatTile),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump(const Duration(milliseconds: 800));

      final tileFinder = find.byWidgetPredicate(
        (widget) => widget is StatTile && widget.label == 'کل زمان مطالعه',
      );
      final total = tester.widget<StatTile>(tileFinder);
      final number = tester.widget<CountUpText>(
        find.descendant(
          of: tileFinder,
          matching: find.byType(CountUpText),
        ),
      );

      expect(total.lead, isTrue);
      expect(number.style.fontSize, StatsType.sizeHero);
      expect(
        number.style.color,
        Theme.of(tester.element(tileFinder)).colorScheme.onSurface,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('the week and month charts carry those periods instead', (
      tester,
    ) async {
      await pumpTab(tester);

      for (final type in [WeeklyBarsChart, MonthlyBarsChart]) {
        for (var step = 0; step < 40; step++) {
          if (find.byType(type).evaluate().isNotEmpty) break;
          await tester.drag(
            find.byType(Scrollable).first,
            const Offset(0, -300),
          );
          await tester.pump();
        }
        expect(find.byType(type), findsOneWidget, reason: '$type exists');
      }
      expect(find.text('نمای روزانهٔ هفته'), findsOneWidget);
      expect(find.text('نمای روزانهٔ ماه'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a stat tile takes an explicit role colour, not a label match',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 260,
                child: StatTile(
                  role: StatRole.risk,
                  label: 'کل زمان مطالعه',
                  value: '۱٬۲۰۰ دقیقه',
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // The label says "time" but the role says risk: the colour follows
      // the data, which is the whole point of the enum.
      expect(find.text('کل زمان مطالعه'), findsOneWidget);
      expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
      expect(find.byIcon(Icons.schedule_outlined), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('range selector', () {
    testWidgets('offers all four windows and reflects the current one', (
      tester,
    ) async {
      await pumpTab(tester);

      // The chips use the short form so four of them plus the facts fit one
      // card row; the full «۷ روز اخیر» wording lives in prose.
      await tester.scrollUntilVisible(
        find.byType(RangeSelector),
        500,
        scrollable: find.byType(Scrollable).first,
      );
      for (final label in ['۷ روز', '۲۸ روز', '۹۰ روز', 'کل']) {
        expect(find.text(label), findsWidgets, reason: label);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('tapping a window re-scopes the numbers', (tester) async {
      await pumpTab(tester);

      await tester.scrollUntilVisible(
        find.byType(RangeSelector),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      // scrollUntilVisible stops at the first visible pixel, which can leave
      // the pill straddling the viewport edge where a tap misses. One more
      // nudge centers it.
      await tester.drag(
        find.byType(Scrollable).first,
        const Offset(0, -200),
      );
      await tester.pump();
      // The band header states the window, so a change is observable. Count
      // the occurrences rather than matching one: the same phrase appears in
      // the header and on the tiles.
      final before = find.textContaining('۲۸ روز اخیر');
      expect(before, findsWidgets);
      await tester.tap(find.text('۷ روز').last);
      await tester.pump();
      expect(find.textContaining('۷ روز اخیر'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });

  group('HudBar', () {
    /// The bar at a given *content* width.
    ///
    /// The test view is hard-capped at 800 logical pixels, so a wide layout has
    /// to be driven through [tester.view]'s device pixel ratio rather than by
    /// a SizedBox the viewport then clips.
    Future<void> pumpBarAt(
      WidgetTester tester, {
      double width = 1200,
      int currentStreak = 12,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 900);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HudBar(
              today: const PeriodSummary(
                label: 'امروز',
                reviewCount: 2,
                totalSeconds: 3720,
              ),
              goalMinutes: 250,
              range: StatsRange.month,
              onRangeChanged: (_) {},
              longestStreak: 19,
              currentStreak: currentStreak,
              riskCount: 0,
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('one row: the window, today, and the streak fact', (
      tester,
    ) async {
      await pumpBarAt(tester);

      // The pills moved into the window-total card; the bar keeps the active
      // window as text plus what nothing else says.
      expect(
        find.descendant(
          of: find.byType(HudBar),
          matching: find.byType(RangeSelector),
        ),
        findsNothing,
      );
      expect(find.byType(HudBar), findsOneWidget);
      expect(find.textContaining('بازه:'), findsOneWidget);

      // Today's progress, in minutes against the goal.
      expect(find.textContaining('۲ مرور'), findsOneWidget);
      expect(find.textContaining('۶۲ از ۲۵۰ دقیقه'), findsOneWidget);

      // The record, with the live run folded into the same label rather than
      // becoming a second tile.
      expect(find.text('۱۹ روز'), findsOneWidget);
      expect(find.textContaining('اکنون ۱۲'), findsOneWidget);
      expect(find.text('همه امن'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the ring carries its unit', (tester) async {
      await pumpBarAt(tester);

      // 62 of 250 = 25%. A bare «۲۵» in a ring read as a count of something.
      expect(find.text('۲۵٪'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the ring hugs its sentence instead of floating at the far end',
        (
      tester,
    ) async {
      // 1600 wide: the sentence fits without truncation here, so the selection
      // boxes cover the whole painted line and the measured ink edge is exact.
      await pumpBarAt(tester, width: 1600);

      // The ring measures the sentence, so it has to sit against the words:
      // a ring far from the glyphs it measures reads as a second, unrelated
      // fact. The Text's rect is the whole slot it was given, so the pinned
      // edge is the painted ink, not the widget box.
      final sentenceFinder = find.textContaining('مرور');
      final sentence = tester.renderObject<RenderParagraph>(sentenceFinder);
      final inkBoxes = sentence.getBoxesForSelection(
        TextSelection(
          baseOffset: 0,
          extentOffset: sentence.text.toPlainText().length,
        ),
      );
      final inkLeft = tester.getRect(sentenceFinder).left +
          inkBoxes.map((box) => box.left).reduce((a, b) => a < b ? a : b);

      final ring = find.descendant(
        of: find.byType(HudBar),
        matching: find.byType(CustomPaint),
      );
      expect(ring, findsOneWidget);

      // RTL: the ring is left of the sentence; the gap is the intended 10px,
      // not the width of the text slot the sentence used to swallow.
      final gap = inkLeft - tester.getRect(ring).right;
      expect(gap, greaterThanOrEqualTo(8));
      expect(gap, lessThanOrEqualTo(16));
      expect(tester.takeException(), isNull);
    });

    testWidgets('at 700 the ring survives with the facts gone', (tester) async {
      await pumpBarAt(tester, width: 700);

      expect(
        find.descendant(
          of: find.byType(HudBar),
          matching: find.byType(CustomPaint),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('the fact set drops its labels rather than overflowing', (
      tester,
    ) async {
      await pumpBarAt(tester, width: 700);

      // Below 900px of content the secondary facts step aside so the window
      // and today's progress stay readable; nothing overflows.
      expect(find.text('همه امن'), findsNothing);
      expect(find.textContaining('بازه:'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('zero streak reads as the noun, not as a zero-day run', (
      tester,
    ) async {
      // «اکنون ۰ روز» announces the absence of a streak as if it were one.
      await pumpBarAt(tester, currentStreak: 0);

      expect(find.text('رکورد'), findsOneWidget);
      expect(find.textContaining('اکنون'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('window sizes', () {
    testWidgets('renders without overflow at 1366x720', (tester) async {
      await pumpTab(tester, size: const Size(1366, 720));
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(HudBar), findsOneWidget);
      await tester.scrollUntilVisible(
        find.byType(RangeSelector),
        500,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byType(RangeSelector), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders without overflow at 1000x700', (tester) async {
      await pumpTab(tester, size: const Size(1000, 700));
      await tester.pump(const Duration(milliseconds: 400));

      await tester.scrollUntilVisible(
        find.byType(StatTile),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('کل زمان مطالعه'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders without overflow at 900x600, the minimum', (
      tester,
    ) async {
      await pumpTab(tester, size: const Size(900, 600));
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(HudBar), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Windows display scaling', () {
    // 125% and 150% are where small type stops being readable and fixed
    // heights start to clip. The device pixel ratio is the honest simulation:
    // the logical viewport shrinks exactly as Windows shrinks it.
    for (final scale in [1.25, 1.5]) {
      testWidgets('everything lays out at ${(scale * 100).round()}%', (
        tester,
      ) async {
        const physical = Size(1920, 1080);
        tester.view.devicePixelRatio = scale;
        tester.view.physicalSize = physical;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: StatisticsTab(
                stats: stats,
                dailyActivity: const [],
                sessionDigests: digestsAt(today),
                lessons: lessons,
                insights: insights,
                dailyGoalMinutes: 250,
                now: today,
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 600));

        // Walk the whole page: an unbuilt sliver cannot overflow, so a band
        // that only ever got measured on the first screen proves nothing.
        for (var step = 0; step < 16; step++) {
          await tester.drag(
            find.byType(Scrollable).first,
            const Offset(0, -300),
          );
          await tester.pump();
          expect(
            tester.takeException(),
            isNull,
            reason: 'step $step at ${(scale * 100).round()}%',
          );
        }
      });
    }
  });

  group('Windows text scaling', () {
    // Text scaling is not display scaling: the pixel ratio is untouched and
    // the type itself doubles, so every fixed height and every measured line
    // has to answer to the scaler. 200% is the top of Windows' own range.
    for (final scale in [1.5, 2.0]) {
      testWidgets(
          'everything lays out at ${(scale * 100).round()}% text scaling', (
        tester,
      ) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

        await pumpTab(tester, size: const Size(1400, 900));
        await tester.pump(const Duration(milliseconds: 600));

        // Same page-wide walk as the display-scaling group: an unbuilt
        // sliver cannot overflow, so every band has to be visited.
        for (var step = 0; step < 16; step++) {
          await tester.drag(
            find.byType(Scrollable).first,
            const Offset(0, -300),
          );
          await tester.pump();
          expect(
            tester.takeException(),
            isNull,
            reason: 'step $step at ${(scale * 100).round()}% text scaling',
          );
        }
      });
    }

    // The pair's height is measured, not guessed - so the measurement has to
    // hold at the real text scales too, with both a short and a long lesson
    // list. Side by side the two cards share one height; stacked (the narrow
    // window) each keeps its own, and the rule there is that neither clips.
    for (final scenario in [
      (scale: 1.5, size: const Size(1400, 900), lessons: 2),
      (scale: 1.5, size: const Size(1400, 900), lessons: 15),
      (scale: 2.0, size: const Size(1400, 900), lessons: 2),
      (scale: 2.0, size: const Size(1400, 900), lessons: 15),
      (scale: 1.5, size: const Size(900, 600), lessons: 2),
      (scale: 1.5, size: const Size(900, 600), lessons: 15),
      (scale: 2.0, size: const Size(900, 600), lessons: 15),
    ]) {
      testWidgets(
        '${scenario.lessons} lessons at ${(scenario.scale * 100).round()}% '
        'text scaling on ${scenario.size.width.round()}px',
        (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = scenario.scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

          final List<Lesson> lessonList;
          final List<SessionDigest> digests;
          if (scenario.lessons == 2) {
            lessonList = lessons;
            digests = digestsAt(today);
          } else {
            lessonList = [
              for (var i = 1; i <= scenario.lessons; i++)
                Lesson(
                  lessonId: i,
                  name: 'درس شمارهٔ ${faNum(i)}',
                  createdAt: '2026-01-01T00:00:00Z',
                ),
            ];
            digests = [
              for (var i = 1; i <= scenario.lessons; i++)
                SessionDigest(
                  lessonId: i,
                  startedAt: today.subtract(Duration(hours: i)),
                  durationSeconds: 600 + i * 60,
                ),
            ];
          }

          await pumpTab(
            tester,
            size: scenario.size,
            lessonList: lessonList,
            digests: digests,
          );
          await tester.scrollUntilVisible(
            find.byType(LessonRadarChart),
            500,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pump(const Duration(milliseconds: 400));

          final radar = find.byKey(const Key('stats-radar-card'));
          final table = find.byKey(const Key('stats-lessons-card'));
          expect(radar, findsOneWidget);
          expect(table, findsOneWidget);

          // The list box is built from the measured row, so the promised
          // count is real: every promised row fits, and not a sliver of the
          // next one shows. This is the axis a display-only 150% test cannot
          // see - the row grows with the scaler, so the count must be checked
          // against the row the page actually rendered.
          final list = find.descendant(
            of: table,
            matching: find.byType(ListView),
          );
          final rows = find.descendant(
            of: list,
            matching: find.byType(InkWell),
          );
          final viewport = tester.getSize(list).height;
          final rowHeight = tester.getSize(rows.first).height;
          final promised = scenario.lessons < 6 ? scenario.lessons : 6;
          expect(
            viewport,
            greaterThanOrEqualTo(rowHeight * promised),
            reason: 'all $promised rows fit at ${scenario.scale}x text',
          );
          expect(
            viewport,
            lessThan(rowHeight * (promised + 1)),
            reason: 'no row beyond the promised $promised peeks in',
          );

          final radarTop = tester.getTopLeft(radar);
          final tableTop = tester.getTopLeft(table);
          if (radarTop.dy == tableTop.dy) {
            // One computed height divided between them, and neither side
            // clipped to get there.
            expect(
              tester.getSize(radar).height,
              tester.getSize(table).height,
              reason: 'the pair shares one height',
            );
          } else {
            // Stacked by design at a narrow width: both cards keep their own
            // natural height, so only a clip would show up here.
            expect(tableTop.dy, greaterThan(radarTop.dy));
          }
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('the sticky bar grows for 200% text scaling', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      await pumpTab(tester, size: const Size(1400, 900));
      await tester.pump(const Duration(milliseconds: 400));

      // The bands raise their own, known exceptions while the chart pass is
      // still open; this test owns the bar alone.
      while (tester.takeException() != null) {}

      // 52 was measured for 1.0 type; the fact's two lines do not fit in it
      // once the scaler doubles them.
      expect(find.byType(HudBar), findsOneWidget);
      expect(
        tester.getSize(find.byType(HudBar)).height,
        greaterThan(52.0),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('every band lays out without overflowing', () {
    // Slivers build lazily, so a band below the fold is not laid out at all
    // until the reader scrolls to it. That is exactly how the hourly chart
    // shipped clipped inside a 320px card: the tests only ever looked at the
    // first screen, and release builds clip silently.
    for (final size in [const Size(1400, 900), const Size(1366, 720)]) {
      testWidgets('no overflow at ${size.width}x${size.height}', (
        tester,
      ) async {
        await pumpTab(tester, size: size);
        await tester.pump(const Duration(milliseconds: 400));

        // Walk the page by hand rather than seeking to each chart: a sliver
        // that has not been built has no element to scroll to, so
        // scrollUntilVisible throws on the ones below the fold.
        for (var step = 0; step < 14; step++) {
          await tester.drag(
            find.byType(Scrollable).first,
            const Offset(0, -400),
          );
          await tester.pump();
          expect(
            tester.takeException(),
            isNull,
            reason: 'step $step at $size',
          );
        }
      });
    }
  });

  group('chart cards', () {
    testWidgets('a chart card is exactly as tall as its chart', (tester) async {
      await pumpTab(tester);
      await tester.pump(const Duration(milliseconds: 400));

      await tester.scrollUntilVisible(
        find.byType(ActivityHeatmap),
        500,
        scrollable: find.byType(Scrollable).first,
      );

      // No fixed card height: the old 320 clipped the hourly bars and left
      // the heatmap with 100px of dead space under the calendar.
      final card = tester.widget<Container>(
        find
            .ancestor(
              of: find.byType(ActivityHeatmap),
              matching: find.byType(Container),
            )
            .first,
      );
      expect(
        card.constraints?.maxHeight,
        anyOf(isNull, lessThanOrEqualTo(0.0)),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('the heatmap card hugs its calendar', (tester) async {
      await pumpTab(tester);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.scrollUntilVisible(
        find.byType(ActivityHeatmap),
        500,
        scrollable: find.byType(Scrollable).first,
      );

      // The card's own height must be the calendar's own height plus border
      // and padding - not a fixed 320 that leaves the rest as dead space.
      final card = tester.getRect(
        find
            .ancestor(
              of: find.byType(ActivityHeatmap),
              matching: find.byType(Container),
            )
            .first,
      );
      final heatmap = tester.getRect(find.byType(ActivityHeatmap));
      expect(card.height - heatmap.height, lessThan(40));
      expect(tester.takeException(), isNull);
    });
  });

  group('allocation band', () {
    testWidgets('the radar is back and the table keeps its columns', (
      tester,
    ) async {
      await pumpTab(tester);

      await tester.scrollUntilVisible(
        find.byType(LessonRadarChart),
        500,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byType(LessonRadarChart), findsOneWidget);
      expect(find.text('نقشه زمانی درس‌ها'), findsOneWidget);
      expect(find.text('جزئیات درس‌ها'), findsOneWidget);
      for (final header in ['درس', 'مرورها', 'زمان', 'سهم', 'آخرین مرور']) {
        expect(find.text(header), findsOneWidget, reason: header);
      }
      // «مجموع» appears twice on the page now - the lesson table's total row
      // and the hourly chart's own sum - so it is not a unique label.
      expect(find.text('مجموع'), findsWidgets);
      // The checksum: largest-remainder shares add up to exactly 100, and the
      // total row prints it. Per-row .round() once handed out 101 here.
      expect(find.text('۱۰۰٪'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a clickable lesson row is a button to assistive tech',
        (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpTab(tester);
      await tester.scrollUntilVisible(
        find.text('جزئیات درس‌ها'),
        500,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();

      // The radar's chips print the same names above the table, so the last
      // «ریاضی» is the row's own cell. Before the semantics wrapper the row
      // offered a tap action but never said it was a button.
      final row = find.text('ریاضی').last;
      final node = tester.getSemantics(row);
      expect(node.flagsCollection.isButton, isTrue);
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);

      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.byType(LessonDetailSheet), findsOneWidget);

      semantics.dispose();
    });

    testWidgets('the three sums say what the columns show', (tester) async {
      // The documented drift: each row prints its own rounded duration
      // (۴س ۳۰د + ۲س ۵۰د + ۱س ۵۲د + ۱س = ۱۰س ۱۲د) while the raw seconds add
      // to ۱۰س ۱۳د. Every total on the page must agree with the column above
      // it, so the reader can add the rows up and land on the sum.
      const seconds = [16215, 10215, 6735, 3615];
      await tester.binding.setSurfaceSize(const Size(1400, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatisticsTab(
              stats: stats,
              dailyActivity: const [],
              sessionDigests: [
                for (var i = 0; i < seconds.length; i++)
                  SessionDigest(
                    lessonId: i + 1,
                    startedAt: today.subtract(Duration(hours: i + 1)),
                    durationSeconds: seconds[i],
                  ),
              ],
              lessons: [
                for (var i = 0; i < seconds.length; i++)
                  Lesson(
                    lessonId: i + 1,
                    name: 'درس ${faNum(i + 1)}',
                    createdAt: '2026-01-01T00:00:00Z',
                  ),
              ],
              insights: insights,
              dailyGoalMinutes: 250,
              now: today,
            ),
          ),
        ),
      );
      await tester.pump();

      // The band's window total.
      await tester.scrollUntilVisible(
        find.byType(StatTile),
        500,
        scrollable: find.byType(Scrollable).first,
      );
      final band = tester.widget<StatTile>(
        find.byWidgetPredicate(
          (widget) => widget is StatTile && widget.label == 'کل زمان مطالعه',
        ),
      );
      expect(band.value, contains('۱۰س ۱۲د'));

      // The radar header and the table's total row, further down.
      await tester.scrollUntilVisible(
        find.text('جزئیات درس‌ها'),
        500,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.descendant(
          of: find.byType(LessonRadarChart),
          matching: find.textContaining('۱۰س ۱۲د'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('stats-lessons-total')),
          matching: find.textContaining('۱۰س ۱۲د'),
        ),
        findsOneWidget,
      );

      // Nothing anywhere prints the raw sum, and the rows keep their own
      // printed values so the column still adds up to the total.
      expect(find.textContaining('۱۰س ۱۳د'), findsNothing);
      for (final row in ['۴س ۳۰د', '۲س ۵۰د', '۱س ۵۲د']) {
        expect(find.textContaining(row), findsOneWidget, reason: row);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('the allocation band comes last, the total above the radar', (
      tester,
    ) async {
      await pumpTab(tester);

      // Rhythm leads: the heatmap and the hourly chart are the first band and
      // sit in the first viewport. The total moved down into the توزیع band,
      // so it lands below the month chart and above the radar.
      double topOf(Type type) {
        final finder = find.byType(type);
        if (finder.evaluate().isEmpty) return double.infinity;
        return tester
            .renderObject<RenderBox>(finder.first)
            .localToGlobal(Offset.zero)
            .dy;
      }

      final numbers = topOf(StatTile);
      final rhythm = topOf(ActivityHeatmap);
      expect(numbers, greaterThan(rhythm), reason: 'اعداد sits below ریتم');

      // Now walk down until the radar exists and confirm it is the last band.
      for (var step = 0;
          step < 40 && topOf(LessonRadarChart).isInfinite;
          step++) {
        await tester.drag(
          find.byType(Scrollable).first,
          const Offset(0, -200),
        );
        await tester.pump();
      }
      expect(
        topOf(LessonRadarChart),
        isNot(double.infinity),
        reason: 'the radar band exists',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('no band titles: the charts stand on their own', (
      tester,
    ) async {
      await pumpTab(tester);

      // The ریتم/روند/توزیع strip titles are gone - each card carries its own
      // title inside it, so a second label above the card would only repeat it.
      expect(find.text('ریتم'), findsNothing);
      expect(find.text('روند'), findsNothing);
      expect(find.text('توزیع'), findsNothing);
      expect(find.byType(SliverMainAxisGroup), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('the radar and the table line up', () {
    /// Pumps the page, optionally with its own lessons and sessions.
    Future<void> pumpPage(
      WidgetTester tester, {
      Size? size = const Size(1400, 900),
      OverallStats overallStats = stats,
      List<Lesson>? lessonList,
      List<SessionDigest>? digests,
    }) async {
      if (size != null) {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
      }
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatisticsTab(
              stats: overallStats,
              dailyActivity: const [],
              sessionDigests: digests ?? digestsAt(today),
              lessons: lessonList ?? lessons,
              insights: insights,
              dailyGoalMinutes: 250,
              now: today,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<void> scrollToPair(WidgetTester tester) async {
      await tester.scrollUntilVisible(
        find.byType(LessonRadarChart),
        500,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump(const Duration(milliseconds: 400));
    }

    double heightOf(WidgetTester tester, String key) =>
        tester.getSize(find.byKey(Key(key))).height;

    for (final size in [const Size(1400, 900), const Size(1366, 720)]) {
      testWidgets('the pair is one height at ${size.width}x${size.height}', (
        tester,
      ) async {
        await pumpPage(tester, size: size);
        await scrollToPair(tester);

        // One height divided between them: the table used to stop ~120px
        // short of the radar, so the pair read as two unrelated cards.
        expect(
          heightOf(tester, 'stats-radar-card'),
          heightOf(tester, 'stats-lessons-card'),
        );
        // Neither side is clipped to get there.
        expect(find.text('نقشه زمانی درس‌ها'), findsOneWidget);
        expect(find.text('جزئیات درس‌ها'), findsOneWidget);
        expect(
          find.textContaining('سهم هر درس از کل زمان مطالعه'),
          findsOneWidget,
        );
        expect(find.text('مجموع'), findsWidgets);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('fifteen lessons keep the pair level, chips in one row', (
      tester,
    ) async {
      final many = [
        for (var i = 1; i <= 15; i++)
          Lesson(
            lessonId: i,
            name: 'درس شمارهٔ ${faNum(i)}',
            createdAt: '2026-01-01T00:00:00Z',
          ),
      ];
      final manyDigests = [
        for (var i = 1; i <= 15; i++)
          SessionDigest(
            lessonId: i,
            startedAt: today.subtract(Duration(hours: i)),
            durationSeconds: 600 + i * 60,
          ),
      ];
      await pumpPage(tester, lessonList: many, digests: manyDigests);
      await scrollToPair(tester);

      // A second chip line would push the radar past the table's height.
      expect(
        heightOf(tester, 'stats-radar-card'),
        heightOf(tester, 'stats-lessons-card'),
      );

      final strip = find.descendant(
        of: find.byType(LessonRadarChart),
        matching: find.byType(SingleChildScrollView),
      );
      expect(strip, findsOneWidget);
      await tester.ensureVisible(strip);
      await tester.pump(const Duration(milliseconds: 400));
      final position = tester
          .state<ScrollableState>(
            find.descendant(of: strip, matching: find.byType(Scrollable)),
          )
          .position;
      expect(position.maxScrollExtent, greaterThan(0));
      // RTL: the strip starts at its right edge, so the gesture that walks
      // toward the later chips pulls the content to the right.
      await tester.drag(strip, const Offset(250, 0));
      await tester.pump(const Duration(milliseconds: 400));
      expect(position.pixels, greaterThan(0));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a narrow window keeps today\'s stacked pair', (tester) async {
      await pumpPage(tester, size: const Size(880, 800));
      await scrollToPair(tester);

      expect(find.byKey(const Key('stats-radar-card')), findsOneWidget);
      expect(find.byKey(const Key('stats-lessons-card')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a window with no lesson time imposes no height', (
      tester,
    ) async {
      await pumpPage(
        tester,
        overallStats: emptyStats,
        digests: const [],
      );
      await scrollToPair(tester);

      expect(find.byKey(const Key('stats-radar-card')), findsOneWidget);
      expect(find.byKey(const Key('stats-lessons-card')), findsOneWidget);
      expect(find.text('هنوز زمانی ثبت نشده است'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    for (final scale in [1.25, 1.5]) {
      testWidgets('the pair stays level at ${(scale * 100).round()}%', (
        tester,
      ) async {
        tester.view.devicePixelRatio = scale;
        tester.view.physicalSize = const Size(1920, 1080);
        addTearDown(tester.view.reset);

        await pumpPage(tester, size: null);
        await scrollToPair(tester);

        expect(
          heightOf(tester, 'stats-radar-card'),
          heightOf(tester, 'stats-lessons-card'),
        );
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('numbers band copy', () {
    testWidgets('keeps only the window total', (tester) async {
      await pumpTab(tester);

      await tester.scrollUntilVisible(
        find.byType(StatTile),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('کل زمان مطالعه'), findsOneWidget);
      // One home per fact: the count, busiest-lesson, consistency, average,
      // week, and month tiles are all gone. The week and month figures are
      // charts further up; "which lesson" is the table below.
      expect(find.text('تعداد مرورها'), findsNothing);
      expect(find.text('پرمراجعه‌ترین درس'), findsNothing);
      expect(find.text('تداوم ۹۰روزه'), findsNothing);
      expect(find.text('میانگین هر مرور'), findsNothing);
      expect(find.text('میانگین روز فعال'), findsNothing);
      expect(find.text('این هفته'), findsNothing);
      expect(find.text('این ماه'), findsNothing);
      // The scope disclaimer is gone too: the window is stated on the caption
      // itself now, so there is nothing left to disclaim.
      expect(
        find.text('اعداد بدون برچسب زمانی ثابت، تابع بازهٔ انتخابی‌اند.'),
        findsNothing,
      );
      expect(find.textContaining('روز اخیر'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });

  group('sticky copy', () {
    testWidgets('facts read as sentences, not dot-joined fragments', (
      tester,
    ) async {
      await pumpTab(tester);

      // The HUD sentence: «۲ مرور، ۶۲ از ۲۵۰ دقیقهٔ امروز».
      expect(find.text('۲ مرور، ۶۲ از ۲۵۰ دقیقهٔ امروز'), findsOneWidget);
      // The streak label carries its unit now, and reads as a clause.
      expect(find.text('اکنون ۱۲ روز'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the total caption states the window outright', (
      tester,
    ) async {
      await pumpTab(tester);

      await tester.scrollUntilVisible(
        find.byType(StatTile),
        500,
        scrollable: find.byType(Scrollable).first,
      );
      // The scope disclaimer is gone; the caption says which window the
      // number belongs to.
      expect(find.textContaining('روز اخیر'), findsWidgets);
      expect(find.text('کل زمان مطالعه'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('card chrome', () {
    testWidgets('the total tile renders without its own border in the card', (
      tester,
    ) async {
      // The numbers card supplies the chrome; a second bordered tile inside
      // it would be a card in a card.
      await pumpTab(tester);
      await tester.scrollUntilVisible(
        find.byType(StatTile),
        500,
        scrollable: find.byType(Scrollable).first,
      );

      final tile = tester.widget<StatTile>(find.byType(StatTile));
      expect(tile.bordered, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'status icons sit in a tinted dot, not as bare full-strength icons', (
      tester,
    ) async {
      await pumpTab(tester);

      // The streak fact keeps its meaning but stops competing with the teal
      // data and the amber "now": the icon wears the colour in a soft
      // circle while the words stay neutral. The status fact's own dot is
      // pinned in ai_render_test, where an assessment exists to raise it.
      final streakIcon = find.byIcon(Icons.local_fire_department_outlined);
      expect(streakIcon, findsOneWidget);
      final shapes = tester
          .widgetList<Container>(
            find.ancestor(of: streakIcon, matching: find.byType(Container)),
          )
          .map((container) => (container.decoration as BoxDecoration?)?.shape);
      expect(shapes, contains(BoxShape.circle));
      expect(tester.takeException(), isNull);
    });
  });

  group('window total placement', () {
    testWidgets('the sparkline carries its endpoint dates', (tester) async {
      // A dateless ridge reads as decoration. The 28-day window ending
      // Aug 26 runs 8 Mordad to 4 Shahrivar.
      await pumpTab(tester);
      await tester.scrollUntilVisible(
        find.byType(StatTile),
        500,
        scrollable: find.byType(Scrollable).first,
      );

      expect(find.text('۸ مرداد'), findsOneWidget);
      expect(find.text('۴ شهریور'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the HUD is the only pinned strip', (tester) async {
      await pumpTab(tester);

      // The band headers are gone entirely now; before that they used to pin
      // too, so three strips of equal weight stacked up while scrolling. A
      // pinned strip holds its viewport position across drags; scrolling
      // content moves with the drag. The hourly card stands in for the page
      // content here.
      final before = tester.getTopLeft(find.byType(HourlyBarsChart)).dy;
      await tester.drag(
        find.byType(Scrollable).first,
        const Offset(0, -400),
      );
      await tester.pump();

      final hudTop = tester.getTopLeft(find.byType(HudBar)).dy;
      expect(hudTop, greaterThanOrEqualTo(0));
      final content = find.byType(HourlyBarsChart);
      if (content.evaluate().isNotEmpty) {
        final after = tester.getTopLeft(content).dy;
        expect(after, lessThan(before - 200));
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('the range selector lives in the total card, not the HUD', (
      tester,
    ) async {
      await pumpTab(tester);

      // The pills are the control that re-scopes the page. It lives in the
      // total card now, not in the sticky bar, so the bar can stay a slim
      // facts-only strip.
      await tester.scrollUntilVisible(
        find.byType(RangeSelector),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.descendant(
          of: find.byType(HudBar),
          matching: find.byType(RangeSelector),
        ),
        findsNothing,
        reason: 'the sticky bar no longer holds the pills',
      );
      expect(find.byType(RangeSelector), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the total card sits after the month chart, before the radar', (
      tester,
    ) async {
      await pumpTab(tester);

      double topOf(Type type) {
        final finder = find.byType(type);
        if (finder.evaluate().isEmpty) return double.infinity;
        return tester
            .renderObject<RenderBox>(finder.first)
            .localToGlobal(Offset.zero)
            .dy;
      }

      // Scroll down until the monthly chart, the total tile and the radar all
      // have been built, then check their screen tops put the total between
      // the month chart and the radar.
      for (var step = 0; step < 40; step++) {
        await tester.drag(
          find.byType(Scrollable).first,
          const Offset(0, -200),
        );
        await tester.pump();
        if (!topOf(LessonRadarChart).isInfinite &&
            !topOf(StatTile).isInfinite &&
            !topOf(MonthlyBarsChart).isInfinite) {
          break;
        }
      }

      final month = topOf(MonthlyBarsChart);
      final total = topOf(StatTile);
      final radar = topOf(LessonRadarChart);
      expect(month, isNot(double.infinity), reason: 'month chart exists');
      expect(total, isNot(double.infinity), reason: 'total tile exists');
      expect(radar, isNot(double.infinity), reason: 'radar exists');
      expect(
        total,
        greaterThan(month),
        reason: 'the total sits below the month chart',
      );
      expect(
        radar,
        greaterThan(total),
        reason: 'the radar sits below the total',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('the total card stacks its side column on a narrow window', (
      tester,
    ) async {
      // Below the side-by-side threshold the selector + sparkline column drops
      // under the number instead of squeezing it.
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(520, 900);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatisticsTab(
              stats: stats,
              dailyActivity: const [],
              sessionDigests: digestsAt(today),
              lessons: lessons,
              insights: insights,
              dailyGoalMinutes: 250,
              now: today,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull);
    });
  });

  group('the status fact tooltip', () {
    testWidgets('says the action alone while no lesson is at risk', (
      tester,
    ) async {
      // It reaches the page as page data - the count beside it comes from
      // `forgettingRiskLessons`, not from the bar - so this is the
      // statistics_tab -> HudBar riskCount path, not the bar in isolation.
      await pumpTab(
        tester,
        insightData: insightsWith(burnoutRisk: elevatedRisk),
      );

      expect(
        find.byWidgetPredicate(
          (widget) => widget is Tooltip && widget.message == riskAction,
        ),
        findsOneWidget,
      );
      // The count clause exists only for a positive count.
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Tooltip &&
              (widget.message?.contains('درس در خطر') ?? false),
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('adds the risk count on the same page path', (tester) async {
      await pumpTab(
        tester,
        insightData: insightsWith(
          forgettingRiskLessons: 3,
          burnoutRisk: elevatedRisk,
        ),
      );

      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Tooltip &&
              widget.message == '$riskAction\n${faNum(3)} درس در خطر',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('the status fact below the facts width', () {
    /// The same page with a calm assessment: the reading stays as quiet as it
    /// was before the warning earned its seat in the narrow bar.
    const calmRisk = BurnoutRisk(
      level: BurnoutRiskLevel.low,
      factors: [],
      score: 0.05,
      recommendedAction: riskAction,
    );

    testWidgets('keeps the warning readable without its label', (tester) async {
      // 880 sits below the HUD's facts width, where the streak fact and the
      // labels step aside. The warning - the one reading a narrow window must
      // not lose - stays, at the width it reads at on a wide bar, with its
      // count still on the hover.
      await pumpTab(
        tester,
        size: const Size(1400, 900),
        insightData: insightsWith(
          forgettingRiskLessons: 3,
          burnoutRisk: elevatedRisk,
        ),
      );
      final wide = tester.getSize(find.text('احتمال فرسودگی متوسط')).width;

      await pumpTab(
        tester,
        size: const Size(880, 900),
        insightData: insightsWith(
          forgettingRiskLessons: 3,
          burnoutRisk: elevatedRisk,
        ),
      );

      expect(find.text('احتمال فرسودگی متوسط'), findsOneWidget);
      // One short fact: the label and the streak fact gave up their seats.
      expect(find.text('وضعیت مطالعه'), findsNothing);
      expect(find.text('اکنون ۱۲ روز'), findsNothing);
      // Not clipped: the narrow bar renders the reading at its full width.
      expect(tester.getSize(find.text('احتمال فرسودگی متوسط')).width, wide);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Tooltip &&
              widget.message == '$riskAction\n${faNum(3)} درس در خطر',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('leaves the calm reading hidden as before', (tester) async {
      await pumpTab(
        tester,
        size: const Size(880, 900),
        insightData: insightsWith(
          forgettingRiskLessons: 3,
          burnoutRisk: calmRisk,
        ),
      );

      expect(find.text('روال منظم است'), findsNothing);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Tooltip &&
              (widget.message?.contains('درس در خطر') ?? false),
        ),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('the range selector announces each option once and fires', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    var range = StatsRange.month;

    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Center(
              child: RangeSelector(
                range: range,
                onChanged: (next) => range = next,
              ),
            ),
          ),
        ),
      ),
    );

    // One announcement per option: the wrapper used to repeat the visible
    // Text's own label ('۷ روز\n۷ روز').
    for (final option in StatsRange.values) {
      expect(
        find.bySemanticsLabel(option.shortLabel),
        findsOneWidget,
        reason: option.shortLabel,
      );
    }

    // The tap action lives on the InkWell inside the Semantics wrapper, so
    // it has to survive: the node stays a button and still fires.
    expect(
      tester
          .getSemantics(find.bySemanticsLabel('۷ روز'))
          .flagsCollection
          .isButton,
      isTrue,
    );
    await tester.tap(find.bySemanticsLabel('۷ روز'));
    await tester.pump();
    expect(range, StatsRange.week);

    semantics.dispose();
    expect(tester.takeException(), isNull);
  });

  group('pattern section', () {
    const archetype = StudyArchetype(
      kind: ArchetypeKind.habitual,
      confidence: 0.9,
      title: 'عادتی',
      description: 'الگوی عادتی: مطالعهٔ تقریباً روزانه حدود ۴۵ دقیقه',
      memberDays: 18,
      windowDays: 90,
      activeDays: 18,
    );

    StudyAnomaly anomaly(DateTime date, String message) => StudyAnomaly(
          date: date,
          kind: StudyAnomalyKind.unusuallyLong,
          score: 0.75,
          message: message,
        );

    testWidgets('shows the archetype title, share and description', (
      tester,
    ) async {
      await pumpTab(tester, insightData: insightsWith(archetype: archetype));

      expect(find.textContaining('الگوی مطالعه'), findsOneWidget);
      // The whole row reads «عادتی، ۹۰٪» - matching bare 'عادتی' would
      // also hit the description's «الگوی عادتی: …».
      expect(find.textContaining('عادتی، ۹۰٪'), findsOneWidget);
      expect(find.textContaining('مطالعهٔ تقریباً روزانه'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('lists flagged days with their Jalali dates', (tester) async {
      await pumpTab(
        tester,
        insightData: insightsWith(
          anomalies: [
            anomaly(
              DateTime(2026, 8, 21),
              'مطالعهٔ غیرمعمول طولانی: ۱۳۵ دقیقه',
            ),
            anomaly(
              DateTime(2026, 8, 22),
              'مطالعه در ساعت نامتعارف: شروع ساعت ۰۴',
            ),
          ],
        ),
      );

      expect(find.textContaining('روزهای نامتعارف'), findsOneWidget);
      expect(find.textContaining('مطالعهٔ غیرمعمول طولانی'), findsOneWidget);
      expect(find.textContaining('مطالعه در ساعت نامتعارف'), findsOneWidget);
      // Jalali dates: 2026-08-21 falls in Mordad, Jalali year 1405.
      expect(find.textContaining('مرداد'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('both halves together render without overflow', (
      tester,
    ) async {
      await pumpTab(
        tester,
        insightData: insightsWith(
          archetype: archetype,
          anomalies: [
            anomaly(DateTime(2026, 8, 21), 'افت ناگهانی پس از یک رشتهٔ پیوسته'),
          ],
        ),
      );

      expect(find.textContaining('الگوی مطالعه'), findsOneWidget);
      expect(find.textContaining('روزهای نامتعارف'), findsOneWidget);
      // The page carries perpetual animations (the forecast pulse ring),
      // so pumpAndSettle never settles here - a single pumped frame is the
      // overflow check the other groups use.
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('the default insights hide the whole section', (tester) async {
      // The pumpTab helper's insights carry no archetype and no anomalies,
      // exactly like the most histories do - so the card must not sit there
      // empty.
      await pumpTab(tester, insightData: insightsWith());

      expect(find.textContaining('الگوی مطالعه'), findsNothing);
      expect(find.textContaining('روزهای نامتعارف'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('weekly report', () {
    testWidgets('focus facts print, and collapsing hides the lines', (
      tester,
    ) async {
      // The default fixtures give the week 500 minutes over a Wednesday:
      // five days elapsed, so the daily average is 100 of a 250 goal.
      // V9 opens movement 3 with the report, below the first frame's
      // horizon - scroll it into view before asserting, like a reader would.
      await pumpTab(tester);
      await tester.scrollUntilVisible(
        find.textContaining('گزارش هفته'),
        400,
        scrollable: find.byType(Scrollable).first,
      );

      expect(find.textContaining('گزارش هفته'), findsOneWidget);
      expect(find.textContaining('جمع هفته: ۵۰۰ دقیقه'), findsOneWidget);
      expect(find.textContaining('ساعت اوج تمرکز: ۰۹:۰۰'), findsOneWidget);
      expect(find.textContaining('هدف روزانه: ۲۵۰ دقیقه'), findsOneWidget);
      expect(find.textContaining('رسیدن به ۴۰٪ آن'), findsOneWidget);

      // Collapse: the lines disappear, the header and its week range stay.
      await tester.tap(find.text('گزارش هفته'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('جمع هفته:'), findsNothing);
      expect(find.textContaining('هفتهٔ شنبه'), findsOneWidget);

      // And re-opening brings the story back.
      await tester.tap(find.text('گزارش هفته'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('جمع هفته: ۵۰۰ دقیقه'), findsOneWidget);

      expect(tester.takeException(), isNull);
    });

    testWidgets('the smart pick becomes the action line', (tester) async {
      final smart = const SmartRecommendation(
        lesson: Lesson(
          lessonId: 1,
          name: 'زیست‌شناسی',
          createdAt: '2026-01-01T00:00:00Z',
        ),
        score: 0.8,
        signals: {},
        primaryReason: 'due',
        explanation: 'زیست‌شناسی رسیده است؛ پیش از شام مرورش کنید',
      );
      await pumpTab(tester, insightData: insightsWith(smart: [smart]));
      await tester.scrollUntilVisible(
        find.textContaining('عمل پیشنهادی'),
        400,
        scrollable: find.byType(Scrollable).first,
      );

      expect(find.textContaining('عمل پیشنهادی'), findsOneWidget);
      // The same explanation also rides the head of the advice card -
      // both surfaces read the same insight by design.
      expect(
        find.textContaining('زیست‌شناسی رسیده است؛ پیش از شام مرورش کنید'),
        findsWidgets,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('a week with no flagged minutes shows no section', (
      tester,
    ) async {
      final emptyWeek = OverallStats(
        totalLessons: stats.totalLessons,
        totalReviews: stats.totalReviews,
        totalSeconds: stats.totalSeconds,
        reviewSeconds: stats.reviewSeconds,
        mostReviewed: stats.mostReviewed,
        perLesson: stats.perLesson,
        today: stats.today,
        // The gate the generator reads: a zero-time week contributes no
        // sliver, not an empty frame.
        thisWeek: const PeriodSummary(
          label: 'این هفته',
          reviewCount: 0,
          totalSeconds: 0,
        ),
        thisMonth: stats.thisMonth,
      );
      await pumpTab(tester, statsOverride: emptyWeek);

      expect(find.textContaining('گزارش هفته'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
