import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/models/lesson.dart';
import 'package:study_review_tracker/models/range_stats.dart';
import 'package:study_review_tracker/models/statistics.dart';
import 'package:study_review_tracker/services/analytics_service.dart';
import 'package:study_review_tracker/services/burnout_predictor.dart';
import 'package:study_review_tracker/services/smart_recommender.dart';
import 'package:study_review_tracker/widgets/stats/hud_bar.dart';
import 'package:study_review_tracker/widgets/stats/statistics_tab.dart';

// The AI outputs must surface in the UI: an elevated burnout risk gets a
// fact in the sticky HUD, and the top smart recommendation gets a "read
// next" card at the top of the statistics page. Both stay hidden when
// there is nothing to say.
void main() {
  const lessons = [
    Lesson(lessonId: 1, name: 'زیست‌شناسی', createdAt: '2026-01-01T00:00:00Z'),
    Lesson(lessonId: 2, name: 'شیمی', createdAt: '2026-01-01T00:00:00Z'),
  ];

  const stats = OverallStats(
    totalLessons: 2,
    totalReviews: 59,
    totalSeconds: 85986,
    mostReviewed: null,
    perLesson: [],
    today: PeriodSummary(label: 'امروز', reviewCount: 2, totalSeconds: 3720),
    thisWeek:
        PeriodSummary(label: 'این هفته', reviewCount: 12, totalSeconds: 30000),
    thisMonth:
        PeriodSummary(label: 'این ماه', reviewCount: 57, totalSeconds: 85200),
  );

  const baseInsights = AnalyticsInsights(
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

  Future<void> pumpHud(
    WidgetTester tester, {
    BurnoutRisk? burnout,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1366, 900);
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
            currentStreak: 12,
            riskCount: 0,
            burnout: burnout,
          ),
        ),
      ),
    );
  }

  group('HudBar burnout fact', () {
    testWidgets('shows a burnout fact when risk is elevated', (tester) async {
      await pumpHud(
        tester,
        burnout: const BurnoutRisk(
          level: BurnoutRiskLevel.high,
          factors: [],
          score: 0.7,
          recommendedAction: 'هدف روزانه را کاهش دهید',
        ),
      );
      expect(find.text('فرسودگی بالا'), findsOneWidget);
    });

    testWidgets('hides the burnout fact when risk is low or unknown',
        (tester) async {
      await pumpHud(tester);
      expect(find.text('فرسودگی بالا'), findsNothing);
      expect(find.text('فرسودگی متوسط'), findsNothing);
    });
  });

  group('next-read card', () {
    Future<void> pumpTab(
      WidgetTester tester,
      AnalyticsInsights insights,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1366, 900);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatisticsTab(
              stats: stats,
              dailyActivity: const [],
              sessionDigests: const [],
              lessons: lessons,
              insights: insights,
              dailyGoalMinutes: 250,
              now: DateTime(2026, 10, 1),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('surfaces the top smart recommendation', (tester) async {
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
        smartRecommendations: [
          SmartRecommendation(
            lesson: Lesson(
              lessonId: 2,
              name: 'شیمی',
              createdAt: '2026-01-01T00:00:00Z',
            ),
            score: 0.8,
            signals: {'retention': 1.0},
            primaryReason: 'retention',
            explanation: 'این درس در خطر فراموشی است.',
          ),
        ],
      );
      await pumpTab(tester, insights);
      expect(find.text('بعدی بخوان'), findsOneWidget);
      expect(find.text('شیمی'), findsWidgets);
    });

    testWidgets('stays hidden when there is no recommendation', (tester) async {
      await pumpTab(tester, baseInsights);
      expect(find.text('بعدی بخوان'), findsNothing);
    });
  });
}
