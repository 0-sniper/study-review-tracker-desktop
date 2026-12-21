import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/features/review/models/daily_plan.dart';
import 'package:study_review_tracker/features/review/models/due_review.dart';
import 'package:study_review_tracker/shared/models/lesson.dart';
import 'package:study_review_tracker/features/statistics/services/analytics_service.dart';
import 'package:study_review_tracker/features/statistics/services/anomaly_detector.dart';
import 'package:study_review_tracker/features/statistics/services/burnout_predictor.dart';
import 'package:study_review_tracker/features/review/services/daily_plan_service.dart';
import 'package:study_review_tracker/features/statistics/services/smart_recommender.dart';

void main() {
  final now = DateTime(2026, 11, 6, 12);

  Lesson lesson(int id, String name) => Lesson(
        lessonId: id,
        name: name,
        createdAt: '2026-01-01T00:00:00Z',
      );

  DueReview due(int id, DateTime dueAt) => DueReview(
        lesson: lesson(id, 'درس $id'),
        dueAt: dueAt,
        reviewCount: 1,
        sessionId: id,
      );

  AnalyticsInsights insightsFor({
    double averageMinutes = 10,
    BurnoutRisk? burnout,
    List<StudyAnomaly> anomalies = const [],
    List<SmartRecommendation> recommendations = const [],
  }) =>
      AnalyticsInsights(
        learningVelocity: 1,
        consistencyScore: 50,
        peakStudyHour: 9,
        forgettingRiskLessons: 0,
        efficiencyTrend: EfficiencyTrend.stable,
        averageSessionMinutes: averageMinutes,
        studyStreakDays: 1,
        longestStreakDays: 1,
        weekOverWeekReviewChangePercent: null,
        recommendations: const [],
        burnoutRisk: burnout,
        smartRecommendations: recommendations,
        studyAnomalies: anomalies,
      );

  const highBurnout = BurnoutRisk(
    level: BurnoutRiskLevel.high,
    factors: [],
    score: 0.8,
    recommendedAction: '',
  );

  group('DailyPlanService', () {
    test('keeps the queue order and explains overdue and today', () {
      final plan = const DailyPlanService().build(
        dueReviews: [
          due(1, now.subtract(const Duration(days: 3))),
          due(2, now.subtract(const Duration(days: 1))),
          due(3, now.add(const Duration(hours: 2))),
        ],
        insights: insightsFor(),
        dailyGoalMinutes: 60,
        now: now,
      );

      expect(plan.items.map((item) => item.lessonId).toList(), [1, 2, 3]);
      expect(
        plan.items.map((item) => item.isOverdue).toList(),
        [true, true, false],
      );
      expect(plan.items.first.reason, contains('۳'));
      expect(plan.items.last.reason, 'امروز سررسید');
      expect(plan.totalMinutes, 30);
    });

    test('stops at the daily goal budget', () {
      final plan = const DailyPlanService().build(
        dueReviews: [
          due(1, now.subtract(const Duration(days: 1))),
          due(2, now.subtract(const Duration(days: 1))),
        ],
        insights: insightsFor(),
        dailyGoalMinutes: 15,
        now: now,
      );

      expect(plan.items, hasLength(1));
      expect(plan.totalMinutes, 10);
    });

    test('says how many due reviews the five-item cap left out', () {
      final plan = const DailyPlanService().build(
        dueReviews: [
          for (var i = 1; i <= 8; i++)
            due(i, now.subtract(Duration(days: 1, hours: i))),
        ],
        insights: insightsFor(averageMinutes: 5),
        dailyGoalMinutes: 200,
        now: now,
      );

      expect(plan.items, hasLength(DailyPlanService.maxItems));
      expect(plan.dueReviewCount, 8);
      expect(plan.hiddenReviewCount, 3);
      expect(plan.isTruncated, isTrue);
      expect(plan.truncationNote, contains('۳'));
      expect(RegExp(r'[0-9]').hasMatch(plan.truncationNote), isFalse);
    });

    test('a plan that lists every due review carries no truncation note', () {
      final plan = const DailyPlanService().build(
        dueReviews: [due(1, now.subtract(const Duration(days: 1)))],
        insights: insightsFor(),
        dailyGoalMinutes: 30,
        now: now,
      );

      expect(plan.hiddenReviewCount, 0);
      expect(plan.isTruncated, isFalse);
      expect(plan.truncationNote, isEmpty);
    });

    test('keeps the first overdue item even when one review exceeds the goal',
        () {
      final plan = const DailyPlanService().build(
        dueReviews: [due(1, now.subtract(const Duration(days: 1)))],
        insights: insightsFor(averageMinutes: 30),
        dailyGoalMinutes: 5,
        now: now,
      );

      expect(plan.items, hasLength(1));
      expect(plan.totalMinutes, 30);
    });

    test('a high burnout risk lightens and caps the plan without reordering',
        () {
      final plan = const DailyPlanService().build(
        dueReviews: [
          due(1, now.subtract(const Duration(days: 2))),
          due(2, now.subtract(const Duration(days: 1))),
        ],
        insights: insightsFor(burnout: highBurnout),
        dailyGoalMinutes: 30,
        now: now,
      );

      expect(plan.tone, DailyPlanTone.light);
      expect(plan.items, hasLength(1));
      expect(plan.totalMinutes, 10);
    });

    test('a high burnout cap is exactly sixty percent of the goal', () {
      final plan = const DailyPlanService().build(
        dueReviews: [
          due(1, now.subtract(const Duration(days: 2))),
          due(2, now.subtract(const Duration(days: 2))),
          due(3, now.subtract(const Duration(days: 2))),
        ],
        insights: insightsFor(averageMinutes: 5, burnout: highBurnout),
        dailyGoalMinutes: 10,
        now: now,
      );

      expect(plan.items, hasLength(1));
      expect(plan.totalMinutes, 5);
    });

    test('a recent sudden drop sets the recovery tone', () {
      final plan = const DailyPlanService().build(
        dueReviews: [due(1, now)],
        insights: insightsFor(
          anomalies: [
            StudyAnomaly(
              date: now.subtract(const Duration(days: 1)),
              kind: StudyAnomalyKind.suddenDrop,
              score: 0.9,
              message: 'افت',
            ),
          ],
        ),
        dailyGoalMinutes: 30,
        now: now,
      );

      expect(plan.tone, DailyPlanTone.recovery);
    });

    test('falls back to the top recommendation when nothing is due', () {
      final recommended = lesson(7, 'فیزیک');
      final plan = const DailyPlanService().build(
        dueReviews: const [],
        insights: insightsFor(
          recommendations: [
            SmartRecommendation(
              lesson: recommended,
              score: 0.9,
              signals: const {},
              primaryReason: 'retention',
              explanation: 'کمترین حافظه',
            ),
          ],
        ),
        dailyGoalMinutes: 30,
        now: now,
      );

      expect(plan.items, isEmpty);
      expect(plan.fallbackLessonId, 7);
      expect(plan.fallbackLessonName, 'فیزیک');
      expect(plan.fallbackReason, 'کمترین حافظه');
      expect(plan.totalMinutes, 15);
      expect(plan.headline, contains('۱۵'));
    });

    test('without insights it still plans the due queue', () {
      final plan = const DailyPlanService().build(
        dueReviews: [due(1, now.subtract(const Duration(days: 1)))],
        insights: null,
        dailyGoalMinutes: 30,
        now: now,
      );

      expect(plan.items, hasLength(1));
      expect(plan.tone, DailyPlanTone.normal);
      expect(plan.fallbackLessonId, isNull);
    });

    test('is empty when there is neither a due item nor a recommendation', () {
      final plan = const DailyPlanService().build(
        dueReviews: const [],
        insights: insightsFor(),
        dailyGoalMinutes: 30,
        now: now,
      );

      expect(plan.isEmpty, isTrue);
    });

    test('is deterministic for the same inputs', () {
      final reviews = [due(1, now.subtract(const Duration(days: 1)))];
      final insights = insightsFor();

      final first = const DailyPlanService().build(
        dueReviews: reviews,
        insights: insights,
        dailyGoalMinutes: 30,
        now: now,
      );
      final second = const DailyPlanService().build(
        dueReviews: reviews,
        insights: insights,
        dailyGoalMinutes: 30,
        now: now,
      );

      expect(first.headline, second.headline);
      expect(first.items.single.lessonId, second.items.single.lessonId);
      expect(first.items.single.reason, second.items.single.reason);
    });

    test('display copy uses Persian digits only', () {
      final plan = const DailyPlanService().build(
        dueReviews: [due(1, now.subtract(const Duration(days: 3)))],
        insights: insightsFor(),
        dailyGoalMinutes: 30,
        now: now,
      );

      expect(RegExp(r'[0-9]').hasMatch(plan.headline), isFalse);
      expect(RegExp(r'[0-9]').hasMatch(plan.items.single.reason), isFalse);
    });
  });
}
