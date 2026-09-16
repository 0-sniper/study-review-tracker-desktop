import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/core/formatting/fa_format.dart';
import 'package:study_review_tracker/models/statistics.dart';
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
    today: PeriodSummary(
      label: 'امروز',
      reviewCount: 2,
      totalSeconds: 786,
    ),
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
}
