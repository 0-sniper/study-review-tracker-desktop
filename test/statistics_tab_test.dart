import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/core/formatting/fa_format.dart';
import 'package:study_review_tracker/models/statistics.dart';
import 'package:study_review_tracker/services/analytics_service.dart';
import 'package:study_review_tracker/widgets/statistics_tab.dart';

void main() {
  const stats = OverallStats(
    totalLessons: 1,
    totalReviews: 59,
    totalSeconds: 85986,
    mostReviewed: LessonStats(
      lessonId: 1,
      name: 'زیست‌شناسی',
      reviewCount: 59,
      totalSeconds: 85986,
      averageSeconds: 1457.39,
      lastReviewed: '2026-08-28T10:00:00.000',
    ),
    perLesson: [
      LessonStats(
        lessonId: 1,
        name: 'زیست‌شناسی',
        reviewCount: 59,
        totalSeconds: 85986,
        averageSeconds: 1457.39,
        lastReviewed: '2026-08-28T10:00:00.000',
      ),
    ],
    today: PeriodSummary(label: 'امروز', reviewCount: 2, totalSeconds: 786),
    thisWeek: PeriodSummary(
      label: 'این هفته',
      reviewCount: 2,
      totalSeconds: 786,
    ),
    thisMonth: PeriodSummary(
      label: 'این ماه',
      reviewCount: 57,
      totalSeconds: 85200,
    ),
  );

  testWidgets('keeps Persian statistic cards clear at a half-screen width', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(900, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: StatisticsTab(
            stats: stats,
            dailyActivity: [],
            insights: null,
            dailyGoalMinutes: 60,
          ),
        ),
      ),
    );

    expect(find.text('امروز'), findsOneWidget);
    expect(find.text('این هفته'), findsOneWidget);
    expect(find.text('این ماه'), findsOneWidget);
    // faStudySummary wraps its output in an RTL bidi run (see
    // fa_format_test.dart), so the expected text must go through the same
    // function rather than hardcoding the plain string - an exact find.text
    // match would otherwise miss the invisible bidi control characters.
    expect(
      find.text(faStudySummary(totalSeconds: 786, reviewCount: 2)),
      findsNWidgets(2),
    );
    expect(
      find.text(faStudySummary(totalSeconds: 85200, reviewCount: 57)),
      findsOneWidget,
    );
    expect(find.text('مسیر شخصی شما'), findsOneWidget);
    expect(find.textContaining('کاربران'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows a calm message when nothing needs review', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: StatisticsTab(
            stats: stats,
            dailyActivity: [],
            insights: AnalyticsInsights(
              learningVelocity: 1.0,
              consistencyScore: 80,
              peakStudyHour: 14,
              forgettingRiskLessons: 0,
              efficiencyTrend: EfficiencyTrend.stable,
              averageSessionMinutes: 20,
              studyStreakDays: 3,
              longestStreakDays: 9,
              weekOverWeekReviewChangePercent: 15,
              recommendations: [],
            ),
            dailyGoalMinutes: 60,
          ),
        ),
      ),
    );

    expect(find.text('چیکار کنم؟'), findsOneWidget);
    expect(find.textContaining('فعلاً هیچ‌کدوم در آستانهٔ'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders recommendations and lets the user tap one', (
    tester,
  ) async {
    int? tappedLessonId;
    const message = '«زیست‌شناسی» فقط ۱ بار مرور شده و آخرین بار ۸ روز پیش '
        'بوده - در آستانهٔ فراموشیه، همین حالا مرورش کن.';

    // Tall surface: the page is long and the framework unmounts rows far
    // outside the scroll cache, so a tap-after-scroll needs everything
    // mounted at once.
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatisticsTab(
            stats: stats,
            dailyActivity: const [],
            insights: const AnalyticsInsights(
              learningVelocity: 1.0,
              consistencyScore: 80,
              peakStudyHour: 14,
              forgettingRiskLessons: 1,
              efficiencyTrend: EfficiencyTrend.stable,
              averageSessionMinutes: 20,
              studyStreakDays: 3,
              longestStreakDays: 9,
              weekOverWeekReviewChangePercent: -10,
              recommendations: [
                LessonRecommendation(
                  lessonId: 1,
                  lessonName: 'زیست‌شناسی',
                  retentionEstimate: 0.08,
                  daysSinceLastReview: 8,
                  reviewCount: 1,
                  urgency: RetentionUrgency.critical,
                  message: message,
                ),
              ],
            ),
            dailyGoalMinutes: 60,
            onLessonSelected: (id) => tappedLessonId = id,
          ),
        ),
      ),
    );

    expect(find.text(message), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('درس‌های در خطر بحرانی'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    // The label text now reflects the retention model, not a flat day count.
    expect(find.text('درس‌های در خطر بحرانی'), findsOneWidget);
    // Longest-streak and week-over-week cards, added alongside the
    // recommendation engine.
    expect(find.text('۹ روز'), findsOneWidget);
    expect(find.text(rtl(faPercent(-10))), findsOneWidget);

    await tester.tap(find.text(message));
    await tester.pump();

    expect(tappedLessonId, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'renders a balance recommendation alongside its own icon '
      'without crashing', (tester) async {
    int? tappedLessonId;
    const balanceMessage = 'این هفته بیشتر تمرکزت روی «ریاضی» بوده؛ به '
        '«شیمی» کمتر از ۱۰٪ از وقتت رسیده - بد نیست امروز بهش سر بزنی.';

    // Tall surface, same reason as the test above.
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatisticsTab(
            stats: stats,
            dailyActivity: const [],
            insights: const AnalyticsInsights(
              learningVelocity: 1.0,
              consistencyScore: 80,
              peakStudyHour: 14,
              forgettingRiskLessons: 0,
              efficiencyTrend: EfficiencyTrend.stable,
              averageSessionMinutes: 20,
              studyStreakDays: 0,
              longestStreakDays: 0,
              weekOverWeekReviewChangePercent: null,
              recommendations: [
                LessonRecommendation(
                  lessonId: 2,
                  lessonName: 'شیمی',
                  retentionEstimate: 1.0,
                  daysSinceLastReview: 0,
                  reviewCount: 1,
                  urgency: RetentionUrgency.moderate,
                  reason: RecommendationReason.balance,
                  message: balanceMessage,
                ),
              ],
            ),
            dailyGoalMinutes: 60,
            onLessonSelected: (id) => tappedLessonId = id,
          ),
        ),
      ),
    );

    expect(find.text(balanceMessage), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('از امروز شروع کنید'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    // Streak still zero, longest streak also zero -> the "no record yet"
    // placeholder, and week-over-week with no history -> the null-state copy.
    expect(find.text('از امروز شروع کنید'), findsOneWidget);
    expect(find.text('—'), findsOneWidget);
    expect(find.text('داده کافی نیست'), findsOneWidget);

    await tester.tap(find.text(balanceMessage));
    await tester.pump();

    expect(tappedLessonId, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('exposes a draggable scrollbar thumb on desktop', (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: StatisticsTab(
            stats: stats,
            dailyActivity: [],
            insights: null,
            dailyGoalMinutes: 60,
          ),
        ),
      ),
    );

    // Without an explicit Scrollbar+controller pair the page only moves with
    // the wheel; the thumb must be visible and share the list's controller.
    final scrollbar = tester.widget<Scrollbar>(find.byType(Scrollbar));
    expect(scrollbar.thumbVisibility, isTrue);
    expect(scrollbar.controller, isNotNull);
    final list = tester.widget<ListView>(find.byType(ListView));
    expect(list.controller, same(scrollbar.controller));
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty day hero offers a start CTA instead of just 0%', (
    tester,
  ) async {
    const zeroStats = OverallStats(
      totalLessons: 1,
      totalReviews: 59,
      totalSeconds: 85986,
      mostReviewed: null,
      perLesson: [
        LessonStats(
          lessonId: 1,
          name: 'زیست‌شناسی',
          reviewCount: 59,
          totalSeconds: 85986,
          averageSeconds: 1457.39,
          lastReviewed: '2026-08-28T10:00:00.000',
        ),
      ],
      today: PeriodSummary(label: 'امروز', reviewCount: 0, totalSeconds: 0),
      thisWeek: PeriodSummary(
        label: 'این هفته',
        reviewCount: 2,
        totalSeconds: 786,
      ),
      thisMonth: PeriodSummary(
        label: 'این ماه',
        reviewCount: 57,
        totalSeconds: 85200,
      ),
    );
    var started = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatisticsTab(
            stats: zeroStats,
            dailyActivity: const [],
            insights: null,
            dailyGoalMinutes: 60,
            onStartToday: () => started = true,
          ),
        ),
      ),
    );

    // The zero-study chips stay hidden while the count chip remains.
    expect(find.text('شروع اولین مرور امروز'), findsOneWidget);
    expect(find.text('۰ مرور'), findsOneWidget);

    await tester.tap(find.text('شروع اولین مرور امروز'));
    await tester.pump();

    expect(started, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('zero critical risk reads as good news, not a bare 0', (
    tester,
  ) async {
    // Tall surface: the risk card sits low on the page and ListView
    // unmounts rows far outside the scroll cache.
    await tester.binding.setSurfaceSize(const Size(800, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: StatisticsTab(
            stats: stats,
            dailyActivity: [],
            insights: AnalyticsInsights(
              learningVelocity: 1.0,
              consistencyScore: 80,
              peakStudyHour: 14,
              forgettingRiskLessons: 0,
              efficiencyTrend: EfficiencyTrend.stable,
              averageSessionMinutes: 20,
              studyStreakDays: 3,
              longestStreakDays: 9,
              weekOverWeekReviewChangePercent: 15,
              recommendations: [],
            ),
            dailyGoalMinutes: 60,
          ),
        ),
      ),
    );

    expect(find.text('درس‌های در خطر بحرانی'), findsOneWidget);
    expect(find.text('همهٔ درس‌ها امن‌اند'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
