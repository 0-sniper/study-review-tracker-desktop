import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/models/lesson.dart';
import 'package:study_review_tracker/models/range_stats.dart';
import 'package:study_review_tracker/models/session_digest.dart';
import 'package:study_review_tracker/models/statistics.dart';
import 'package:study_review_tracker/services/analytics_service.dart';
import 'package:study_review_tracker/services/burnout_predictor.dart';
import 'package:study_review_tracker/services/insight_generator.dart';
import 'package:study_review_tracker/services/smart_recommender.dart';

// Behavioral locks for the AI services: burnout levels, recommender
// ordering, and Persian-copy guarantees (no Latin digits, clamped
// percentages, fixed typos).
void main() {
  const lessons = [
    Lesson(lessonId: 1, name: 'ریاضی', createdAt: '2026-01-01T00:00:00Z'),
    Lesson(lessonId: 2, name: 'شیمی', createdAt: '2026-01-01T00:00:00Z'),
  ];

  AnalyticsInsights insightsFor({
    EfficiencyTrend trend = EfficiencyTrend.stable,
    int streak = 0,
    int longest = 0,
    int? wow,
    int observed = 30,
  }) {
    return AnalyticsInsights(
      learningVelocity: 1.0,
      consistencyScore: 50,
      peakStudyHour: 9,
      forgettingRiskLessons: 0,
      efficiencyTrend: trend,
      averageSessionMinutes: 25,
      studyStreakDays: streak,
      longestStreakDays: longest,
      weekOverWeekReviewChangePercent: wow,
      observedDays: observed,
      recommendations: const [],
    );
  }

  List<DailyActivity> activeDays(int count, {DateTime? end}) {
    final last = end ?? DateTime(2026, 10, 1);
    return List.generate(
      count,
      (i) => DailyActivity(
        date: DateTime(last.year, last.month, last.day - (count - 1 - i)),
        reviewCount: 1,
        totalSeconds: 3600,
      ),
    );
  }

  List<DailyActivity> zeroDays(int count, {DateTime? end}) {
    final last = end ?? DateTime(2026, 10, 1);
    return List.generate(
      count,
      (i) => DailyActivity(
        date: DateTime(last.year, last.month, last.day - (count - 1 - i)),
        reviewCount: 0,
        totalSeconds: 0,
      ),
    );
  }

  List<SessionDigest> uniformSessions(int count) {
    return List.generate(
      count,
      (i) => SessionDigest(
        lessonId: 1,
        startedAt: DateTime(2026, 9, 1 + i),
        durationSeconds: 900,
      ),
    );
  }

  group('burnout levels', () {
    test('a collapsed habit reads as high risk', () {
      final risk = const BurnoutPredictor().analyze(
        dailyActivity: zeroDays(30),
        sessions: uniformSessions(5),
        insights: insightsFor(
          trend: EfficiencyTrend.declining,
          streak: 0,
          longest: 30,
          wow: -50,
        ),
      );
      expect(risk.level, BurnoutRiskLevel.high);
      expect(risk.isElevated, isTrue);
    });

    test('a steady habit reads as low risk', () {
      final risk = const BurnoutPredictor().analyze(
        dailyActivity: activeDays(30),
        sessions: uniformSessions(5),
        insights: insightsFor(
          trend: EfficiencyTrend.improving,
          streak: 30,
          longest: 30,
          wow: 20,
        ),
        dailyGoalMinutes: 60,
      );
      expect(risk.level, BurnoutRiskLevel.low);
      expect(risk.isElevated, isFalse);
    });

    test('a wobbling habit reads as medium risk', () {
      final mixed = [...zeroDays(12), ...activeDays(18)];
      final risk = const BurnoutPredictor().analyze(
        dailyActivity: mixed,
        sessions: uniformSessions(5),
        insights: insightsFor(
          trend: EfficiencyTrend.declining,
          streak: 5,
          longest: 20,
          wow: -20,
        ),
      );
      expect(risk.level, BurnoutRiskLevel.medium);
    });

    test('missed goals raise the score, kept goals do not', () {
      final missed = const BurnoutPredictor().analyze(
        dailyActivity: zeroDays(7),
        sessions: uniformSessions(5),
        insights: insightsFor(streak: 0, longest: 7, observed: 7),
        dailyGoalMinutes: 60,
      );
      final noGoal = const BurnoutPredictor().analyze(
        dailyActivity: zeroDays(7),
        sessions: uniformSessions(5),
        insights: insightsFor(streak: 0, longest: 7, observed: 7),
      );
      expect(missed.score, greaterThan(noGoal.score));
    });
  });

  group('recommender ordering', () {
    test('an overdue forgetting lesson outranks a fresh one', () {
      const withRec = AnalyticsInsights(
        learningVelocity: 0,
        consistencyScore: 0,
        peakStudyHour: null,
        forgettingRiskLessons: 1,
        efficiencyTrend: EfficiencyTrend.stable,
        averageSessionMinutes: 0,
        studyStreakDays: 0,
        longestStreakDays: 0,
        weekOverWeekReviewChangePercent: null,
        observedDays: 0,
        recommendations: [
          LessonRecommendation(
            lessonId: 2,
            lessonName: 'شیمی',
            retentionEstimate: 0.1,
            daysSinceLastReview: 60,
            reviewCount: 3,
            urgency: RetentionUrgency.critical,
            message: 'در خطر فراموشی',
            reason: RecommendationReason.forgetting,
          ),
        ],
      );
      final sessions = [
        SessionDigest(
          lessonId: 1,
          startedAt: DateTime(2026, 10, 1),
          durationSeconds: 1800,
        ),
        SessionDigest(
          lessonId: 2,
          startedAt: DateTime(2026, 8, 1),
          durationSeconds: 1800,
        ),
      ];
      final out = SmartRecommender().recommend(
        lessons: lessons,
        sessions: sessions,
        dailyActivity: activeDays(30),
        rangeStats: RangeStats.forRange(
          range: StatsRange.quarter,
          digests: sessions,
          lessons: lessons,
          now: DateTime(2026, 10, 1),
        ),
        insights: withRec,
        baseIntervalsDays: const [7],
      );
      expect(out.first.lesson.lessonId, 2);
      expect(out.first.explanation, isNotEmpty);
    });
  });

  group('Persian copy', () {
    const insights = AnalyticsInsights(
      learningVelocity: 2.5,
      consistencyScore: 84,
      peakStudyHour: 9,
      forgettingRiskLessons: 1,
      efficiencyTrend: EfficiencyTrend.improving,
      averageSessionMinutes: 24,
      studyStreakDays: 12,
      longestStreakDays: 19,
      weekOverWeekReviewChangePercent: -12,
      observedDays: 30,
      recommendations: [],
    );

    test('weekly summary leaks no Latin digits', () {
      const gen = InsightGenerator();
      final text = gen.weeklySummary(
        insights: insights,
        dailyGoalMinutes: 60,
        totalSessions: 12,
        activeDays: 6,
        totalMinutes: 754,
        lessonMinutes: const {1: 400, 2: 354},
      );
      expect(RegExp(r'[0-9]').hasMatch(text), isFalse);
    });

    test('retention above 1.0 still prints ۱۰۰٪, never ۱۵۰٪', () {
      const gen = InsightGenerator();
      final text = gen.lessonDetail(
        lessonName: 'شیمی',
        totalMinutes: 100,
        reviewCount: 5,
        currentStreak: 3,
        longestStreak: 5,
        avgSessionMinutes: 20,
        daysSinceLastReview: 0,
        retentionEstimate: 1.5,
        nextIntervalDays: 12,
      );
      expect(text, contains('۱۰۰٪'));
      expect(text, contains('مرور بعدی'));
      expect(text, contains('رکورد فعلی'));
    });
  });
}
