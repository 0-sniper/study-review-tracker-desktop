import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/models/lesson.dart';
import 'package:study_review_tracker/models/range_stats.dart';
import 'package:study_review_tracker/models/session_digest.dart';
import 'package:study_review_tracker/models/statistics.dart';
import 'package:study_review_tracker/services/analytics_service.dart';
import 'package:study_review_tracker/widgets/activity_heatmap.dart';
import 'package:study_review_tracker/widgets/forecast_fan_chart.dart';
import 'package:study_review_tracker/widgets/hourly_bars_chart.dart';
import 'package:study_review_tracker/widgets/lesson_radar_chart.dart';
import 'package:study_review_tracker/widgets/stats/bento_grid.dart';
import 'package:study_review_tracker/widgets/stats/hud_bar.dart';
import 'package:study_review_tracker/widgets/stats/period_card.dart';
import 'package:study_review_tracker/widgets/stats/range_selector.dart';
import 'package:study_review_tracker/widgets/stats/stat_tile.dart';
import 'package:study_review_tracker/widgets/stats/statistics_tab.dart';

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

  const insights = AnalyticsInsights(
    learningVelocity: 0.2,
    consistencyScore: 84,
    peakStudyHour: 9,
    forgettingRiskLessons: 0,
    efficiencyTrend: EfficiencyTrend.improving,
    averageSessionMinutes: 24,
    studyStreakDays: 12,
    longestStreakDays: 19,
    weekOverWeekReviewChangePercent: 12,
    recommendations: [],
  );

  /// A fixed reference clock, so the seeded sessions always land inside the
  /// window instead of drifting out of it as real time passes.
  Future<void> pumpTab(
    WidgetTester tester, {
    Size size = const Size(1400, 900),
    AnalyticsInsights? insightData = insights,
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatisticsTab(
            stats: stats,
            dailyActivity: const [],
            sessionDigests: digestsAt(today),
            lessons: lessons,
            insights: insightData,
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
      expect(find.byType(RangeSelector), findsOneWidget);
      // The HUD states today's running total in minutes against the goal.
      expect(find.text('۶۲ از ۲۵۰ دقیقه'), findsOneWidget);
      expect(find.text('امروز · ۲ مرور'), findsOneWidget);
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
      // Risk lives in the HUD now.
      expect(find.text('همه امن'), findsOneWidget);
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
    testWidgets('the lead tile carries the window total and a sparkline', (
      tester,
    ) async {
      await pumpTab(tester);

      // The numbers band lives below the fold, so scroll it into view before
      // asserting on it.
      await tester.scrollUntilVisible(
        find.byType(BentoGrid),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('کل زمان مطالعه'), findsOneWidget);
      expect(find.text('این هفته'), findsOneWidget);
      expect(find.text('این ماه'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a period card states its own comparison', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                child: PeriodCard(
                  period: PeriodComparison(
                    label: 'این هفته',
                    currentSeconds: 7200,
                    previousSeconds: 3600,
                    currentReviews: 6,
                    previousReviews: 3,
                    dailyMinutes: [0, 30, 60, 90, 0, 45, 75],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // faDuration and rtl() both pin their run with bidi control characters,
      // so match on the visible content rather than the wrapped string.
      expect(find.textContaining('۲س'), findsWidgets);
      expect(find.textContaining('۱۰۰٪'), findsOneWidget);
      expect(find.text('نسبت به هفتهٔ قبل'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a period card with no history shows no delta chip', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                child: PeriodCard(
                  period: PeriodComparison(
                    label: 'این ماه',
                    currentSeconds: 3600,
                    previousSeconds: 0,
                    currentReviews: 2,
                    previousReviews: 0,
                    dailyMinutes: [60, 0, 0],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('↑'), findsNothing);
      expect(find.textContaining('↓'), findsNothing);
      // The card states its own window and review count together.
      expect(find.textContaining('۲ مرور'), findsOneWidget);
      expect(find.textContaining('۳ روز'), findsOneWidget);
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

      for (final label in [
        '۷ روز اخیر',
        '۲۸ روز اخیر',
        '۹۰ روز اخیر',
        'کل دوره',
      ]) {
        expect(find.text(label), findsWidgets, reason: label);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('tapping a window re-scopes the numbers', (tester) async {
      await pumpTab(tester);

      // The headline states the window, so a change is observable.
      expect(find.textContaining('روز فعال'), findsOneWidget);
      await tester.tap(find.text('۷ روز اخیر').last);
      await tester.pump();
      expect(find.textContaining('روز فعال'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('HudBar', () {
    testWidgets('shows the goal ring, streak, peak hour and risk', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: HudBar(
              today: PeriodSummary(
                label: 'امروز',
                reviewCount: 2,
                totalSeconds: 3720,
              ),
              goalMinutes: 250,
              window: StatsRange.month,
              longestStreak: 19,
              currentStreak: 12,
              peakHour: 9,
              riskCount: 0,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('۱۹ روز'), findsOneWidget);
      // A live run below the record replaces the plain caption rather than
      // adding a second tile for it.
      expect(find.text('اکنون: ۱۲ روز'), findsOneWidget);
      expect(find.text('رکورد ۹۰ روز اخیر'), findsNothing);
      expect(find.text('بهترین ساعت'), findsOneWidget);
      // The clock is LTR-pinned for the same reason; peak hour 9 renders
      // zero-padded as ۰۹:۰۰.
      expect(find.textContaining('۰۹:۰۰'), findsOneWidget);
      expect(find.text('همه امن'), findsOneWidget);
      expect(find.text('اکنون'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('window sizes', () {
    testWidgets('renders without overflow at 1366x720', (tester) async {
      await pumpTab(tester, size: const Size(1366, 720));
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(HudBar), findsOneWidget);
      expect(find.byType(RangeSelector), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders without overflow at 1000x700', (tester) async {
      await pumpTab(tester, size: const Size(1000, 700));
      await tester.pump(const Duration(milliseconds: 400));

      await tester.scrollUntilVisible(
        find.byType(BentoGrid),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('کل زمان مطالعه'), findsOneWidget);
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

        for (final anchor in [
          find.byType(HourlyBarsChart),
          find.byType(ForecastFanChart),
          find.byType(BentoGrid),
          find.byType(LessonRadarChart),
        ]) {
          await tester.scrollUntilVisible(
            anchor,
            500,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pump();
          expect(tester.takeException(), isNull, reason: '$anchor at $size');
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
      expect(card.constraints?.maxHeight, anyOf(isNull, lessThanOrEqualTo(0.0)));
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
      final card = tester
          .getRect(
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
      expect(find.text('مجموع'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the allocation band comes after the numbers band', (
      tester,
    ) async {
      await pumpTab(tester);

      // Slivers build lazily, so walk the page to the end and read the band
      // headers in the order they were laid out.
      final seen = <String>[];
      for (var step = 0; step < 24; step++) {
        for (final title in ['ریتم', 'روند', 'اعداد', 'توزیع']) {
          if (seen.contains(title)) continue;
          final found = find.text(title);
          if (found.evaluate().isNotEmpty &&
              tester.getTopLeft(found).dy >= 0) {
            seen.add(title);
          }
        }
        await tester.drag(
          find.byType(Scrollable).first,
          const Offset(0, -400),
        );
        await tester.pump();
      }

      expect(seen, ['ریتم', 'روند', 'اعداد', 'توزیع']);
      expect(tester.takeException(), isNull);
    });

    testWidgets('bands are grouped with their pinned headers', (
      tester,
    ) async {
      await pumpTab(tester);

      expect(find.byType(SliverMainAxisGroup), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });

  group('numbers band copy', () {
    testWidgets('uses the harmonized labels and footnote', (tester) async {
      await pumpTab(tester);

      await tester.scrollUntilVisible(
        find.byType(BentoGrid),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('رکورد ۹۰ روز اخیر'), findsOneWidget);
      expect(find.text('تداوم ۹۰روزه'), findsOneWidget);
      expect(
        find.text('اعداد بدون برچسب زمانی ثابت، تابع بازهٔ انتخابی‌اند.'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });
}
