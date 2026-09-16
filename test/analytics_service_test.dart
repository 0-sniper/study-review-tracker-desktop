import 'package:flutter_test/flutter_test.dart';
import 'package:study_review_tracker/models/session_digest.dart';
import 'package:study_review_tracker/models/statistics.dart';
import 'package:study_review_tracker/services/analytics_service.dart';

void main() {
  final service = AnalyticsService();

  // calculateInsights takes a SessionDigest - lessonId and local start time
  // only - rather than a full ReviewSession, since that's all the analytics
  // pass ever needed. durationSeconds is unused by any of the calculations
  // exercised here, so it is dropped rather than carried along for no reason.
  SessionDigest session({required int lessonId, required DateTime start}) {
    return SessionDigest(lessonId: lessonId, startedAt: start);
  }

  OverallStats stats({required int reviews, required int totalSeconds}) {
    const summary = PeriodSummary(
      label: 'Today',
      reviewCount: 0,
      totalSeconds: 0,
    );
    return OverallStats(
      totalLessons: 3,
      totalReviews: reviews,
      totalSeconds: totalSeconds,
      mostReviewed: null,
      perLesson: const [],
      today: summary,
      thisWeek: summary,
      thisMonth: summary,
    );
  }

  test('derives actionable insights from study history', () {
    final now = DateTime(2026, 8, 28, 14);
    final dailyActivity = List.generate(
      7,
      (index) => DailyActivity(
        date: DateTime(
          now.year,
          now.month,
          now.day,
        ).subtract(Duration(days: 6 - index)),
        reviewCount: 2,
        totalSeconds: 30 * 60,
      ),
    );
    final peakHour = now.subtract(const Duration(hours: 1));
    final insights = service.calculateInsights(
      sessions: [
        session(lessonId: 1, start: peakHour),
        session(lessonId: 1, start: peakHour.add(const Duration(minutes: 10))),
        session(lessonId: 2, start: now.subtract(const Duration(days: 8))),
      ],
      dailyActivity: dailyActivity,
      overallStats: stats(reviews: 4, totalSeconds: 2 * 60 * 60),
      now: now,
    );

    expect(insights.learningVelocity, 2.0);
    expect(insights.consistencyScore, 100);
    // The peak hour is rendered as a local clock time. ReviewRepository
    // converts to local before building a SessionDigest, so peakHour (already
    // local here) needs no further conversion for this comparison.
    expect(insights.peakStudyHour, peakHour.hour);
    expect(insights.forgettingRiskLessons, 1);
    expect(insights.efficiencyTrend, EfficiencyTrend.stable);
    expect(insights.averageSessionMinutes, 30.0);
    expect(insights.studyStreakDays, 7);
  });

  test('buckets the peak study hour in local time, not UTC', () {
    // 22:00 local on a machine at a non-zero UTC offset falls on a different
    // UTC hour (and often a different UTC day).
    final lateEvening = DateTime(2026, 8, 28, 22);
    final insights = service.calculateInsights(
      sessions: [
        session(lessonId: 1, start: lateEvening),
        session(
          lessonId: 1,
          start: lateEvening.add(const Duration(minutes: 5)),
        ),
      ],
      dailyActivity: const [],
      overallStats: stats(reviews: 2, totalSeconds: 1200),
    );

    expect(insights.peakStudyHour, 22);
  });

  test('returns a calm empty state when no reviews have been logged', () {
    final now = DateTime(2026, 8, 28, 14);
    final insights = service.calculateInsights(
      sessions: const [],
      dailyActivity: List.generate(
        7,
        (index) => DailyActivity(
          date: DateTime(
            now.year,
            now.month,
            now.day,
          ).subtract(Duration(days: 6 - index)),
          reviewCount: 0,
          totalSeconds: 0,
        ),
      ),
      overallStats: stats(reviews: 0, totalSeconds: 0),
    );

    expect(insights.learningVelocity, 0.0);
    expect(insights.consistencyScore, 0);
    expect(insights.peakStudyHour, isNull);
    expect(insights.forgettingRiskLessons, 0);
    expect(insights.averageSessionMinutes, 0.0);
    expect(insights.studyStreakDays, 0);
  });
}
